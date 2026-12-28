import RunnerCore
import SwiftUI

/// Trails around the phone, or wherever the map is moved to. It covers the map
/// of runs in the same tab.
struct TrailsView: View {
    @Bindable var model: TrailsModel
    @State private var isSearching = false
    @State private var showsFilter = false
    @State private var showsRegions = false
    @FocusState private var isTyping: Bool
    private let format = RunFormat.current

    var body: some View {
        VStack(spacing: 0) {
            if !model.isLoaded {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.regions.isEmpty, model.saved.isEmpty {
                RegionList(model: model).padding(.top, 60)
            } else {
                map.frame(maxWidth: .infinity, maxHeight: .infinity)
                list.frame(height: 300)
            }
        }
        .overlay(alignment: .top) { switches }
        .background(Theme.paper)
        .toolbar(.hidden, for: .navigationBar)
        .task { await model.load() }
        // The text stays while another tab is open.
        .onAppear { isSearching = !model.filter.text.isEmpty }
        .task(id: model.query) { await model.search(model.query) }
        .task { await model.whereabouts.follow() }
        .sheet(isPresented: $showsFilter) { TrailFilterSheet(filter: $model.filter, format: format) }
        .sheet(isPresented: $showsRegions) {
            RegionList(model: model).padding(.top, 20).background(Theme.paper).presentationDetents([.medium, .large])
        }
    }

    private var hasTrails: Bool { model.isLoaded && !(model.regions.isEmpty && model.saved.isEmpty) }

    private var switches: some View {
        HStack(spacing: 8) {
            MapToggle(icon: "signpost", label: "Trails", isOn: true) { model.isOpen = false }
            if hasTrails {
                MapToggle(icon: "search", label: isSearching ? "End search" : "Search", isOn: isSearching) { toggleSearch() }
                MapToggle(icon: "funnel", label: "Filter", isOn: model.filter.isOn) { showsFilter = true }
                Spacer(minLength: 0)
                if model.isElsewhere, model.whereabouts.fix != nil {
                    MapToggle(icon: "locate", label: "Near me") { model.showNearMe() }
                }
                MapToggle(icon: "layers", label: "Regions") { showsRegions = true }
            } else {
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }

    private var map: some View {
        MapCanvas(
            lines: model.lines, markers: model.whereabouts.fix.map { [$0.marker] } ?? [],
            camera: model.wasMoved ? .free : .fit, fitKey: model.version, focus: model.focus,
            // The status bar with the switches, and the credit.
            insets: EdgeInsets(top: 110, leading: 12, bottom: 36, trailing: 12),
            onMove: { model.moved() }, opening: model.camera, onSettle: { model.settled(latitude: $0, longitude: $1, camera: $2) },
            onTap: { model.tap(latitude: $0, longitude: $1, reach: $2) }
        )
        .ignoresSafeArea(edges: .top)
        .overlay(alignment: .bottomTrailing) { MapCredit().padding(8) }
    }

    // MARK: List

    private var list: some View {
        let shown = model.spot.map { [$0] } ?? model.found
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                if isSearching {
                    searchField
                } else {
                    // More than these are not looked for.
                    Figure(icon: "hash", label: "Trails", value: "\(shown.count)\(shown.count == 200 ? "+" : "")")
                        .foregroundStyle(Theme.ink)
                    Spacer(minLength: 8)
                }
                if model.spot != nil { MapToggle(icon: "x", label: "Show all") { model.showAll() } }
                if !model.saved.isEmpty || model.showsSaved {
                    IconToggle(icon: "download", label: "Saved offline", isOn: model.showsSaved) { model.showsSaved.toggle() }
                }
            }
            .frame(minHeight: 44)
            .padding(.horizontal, 20)
            .padding(.top, 8)
            if shown.isEmpty {
                VStack(spacing: 16) {
                    Icon("signpost", size: 40)
                    Text("No trails")
                }
                .foregroundStyle(Theme.muted)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                rows(shown)
            }
        }
    }

    private func rows(_ shown: [TrailList.Found]) -> some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(shown) { found in
                    NavigationLink(value: Page.trail(found.id)) {
                        TrailRow(found: found, isSaved: model.saved(found.id) != nil, format: format)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
        }
        .scrollDismissesKeyboard(.immediately)
        // Another search starts at its top.
        .id(model.version)
    }

    private var searchField: some View {
        TextField("Search", text: $model.filter.text)
            .focused($isTyping)
            .autocorrectionDisabled()
            .submitLabel(.search)
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(Theme.surface, in: .rect(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).stroke(Theme.lineStrong) }
            .accessibilityLabel("Trail or park")
    }

    private func toggleSearch() {
        isSearching.toggle()
        isTyping = isSearching
        if !isSearching { model.filter.text = "" }
    }
}

/// What to look for: how hard, how long and how much climb.
private struct TrailFilterSheet: View {
    @Binding var filter: TrailFilter
    let format: RunFormat

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                row(Trail.Level.allCases, in: $filter.levels, icon: \.icon, text: \.name)
                row(TrailFilter.Length.allCases, in: $filter.lengths, icon: { _ in "route" }) { length in
                    text(length.range(in: filter.units)) { "\(Int(($0 / format.units.length).rounded())) \(format.units.symbol)" }
                }
                row(TrailFilter.Climb.allCases, in: $filter.climbs, icon: { _ in "mountain" }) { climb in
                    text(climb.range(in: filter.units)) { format.height($0) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
            .padding(.top, 12)
        }
        .background(Theme.paper)
        .presentationDetents([.height(260), .large])
        .presentationDragIndicator(.visible)
    }

    private func row<Choice: Hashable>(
        _ choices: [Choice], in chosen: Binding<Set<Choice>>, icon: @escaping (Choice) -> String, text: @escaping (Choice) -> String
    ) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { chips(choices, in: chosen, icon: icon, text: text) }
            VStack(alignment: .leading, spacing: 8) { chips(choices, in: chosen, icon: icon, text: text) }
        }
    }

    private func chips<Choice: Hashable>(
        _ choices: [Choice], in chosen: Binding<Set<Choice>>, icon: @escaping (Choice) -> String, text: @escaping (Choice) -> String
    ) -> some View {
        ForEach(choices, id: \.self) { choice in
            let isOn = chosen.wrappedValue.contains(choice)
            Button {
                chosen.wrappedValue.formSymmetricDifference([choice])
            } label: {
                Chip(icon: icon(choice), text: text(choice), isOn: isOn).fixedSize()
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isOn ? .isSelected : [])
        }
    }

    private func text(_ range: Range<Double>, _ number: (Double) -> String) -> String {
        if range.lowerBound == 0 { return "<\(number(range.upperBound))" }
        if range.upperBound == .infinity { return ">\(number(range.lowerBound))" }
        // Its neighbors have the unit, and three with it are too wide for a phone.
        return [range.lowerBound, range.upperBound].map { number($0).split(separator: " ").first ?? "" }.joined(separator: "–")
    }
}

/// The regions whose trails can be on the phone.
private struct RegionList: View {
    let model: TrailsModel
    private let format = RunFormat.current

    var body: some View {
        Group {
            if model.catalog != nil {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if let problem = model.problem {
                            Figure(icon: "triangle-alert", label: "Problem", value: problem.text).padding(.vertical, 10)
                        }
                        ForEach(model.offered) { region in row(region) }
                    }
                    .padding(.horizontal, 20)
                }
            } else if let problem = model.problem {
                EmptyStateView(icon: "triangle-alert", action: "Try again", text: problem.text, isMain: false) {
                    Task { await model.loadCatalog() }
                }
            } else {
                ProgressView()
            }
        }
        .foregroundStyle(Theme.ink)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task { if model.catalog == nil { await model.loadCatalog() } }
    }

    private func row(_ region: TrailCatalog.Region) -> some View {
        let here = model.region(region.id)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(region.name).font(Theme.serif(.title3))
                    if region.id == model.hereID {
                        Icon("locate", size: 16).foregroundStyle(Theme.muted)
                    }
                }
                HStack(spacing: 16) {
                    Figure(icon: "hash", label: "Trails", value: "\(region.count)")
                    Figure(icon: "download", label: "Size", value: format.size(region.trails.bytes))
                }
                .font(.subheadline)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            if let here, model.downloads[region.id] == nil {
                if model.isOutdated(region) {
                    MapToggle(icon: "refresh-cw", label: "Update \(region.name)") { model.download(region) }
                }
                MapToggle(icon: "trash-2", label: "Remove \(region.name)") { model.remove(here) }
            } else {
                DownloadButton(
                    share: model.downloads[region.id], label: "Download \(region.name)", doneLabel: "",
                    start: { model.download(region) }, stop: { model.cancel(region.id) }
                )
            }
        }
        .padding(.vertical, 10)
    }
}
