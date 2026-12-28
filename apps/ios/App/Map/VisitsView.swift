import RunnerCore
import SwiftUI

/// Everywhere the owner has been. It shows where they live, so nothing here
/// can be shared.
struct VisitsView: View {
    @Bindable var model: MapModel
    let history: HistoryModel
    let activity: ActivityModel
    @Environment(\.dismiss) private var dismiss
    private let format = RunFormat.current

    /// What the map depends on. While runs are being read, it changes only each
    /// time twice as many are done.
    private struct Source: Equatable {
        let filter: VisitFilter
        let revision: Int?
        let doublings: Int?
    }

    private var source: Source {
        let progress = history.progress
        return Source(
            filter: model.filter, revision: progress == nil ? history.history.revision : nil,
            doublings: progress?.doublings
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                if let shown = model.shown, !shown.lines.isEmpty {
                    canvas(shown).ignoresSafeArea(edges: .top)
                } else {
                    noMap
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .top) { switches }
            if !model.runs.isEmpty { list.frame(height: 260) }
        }
        .background(Theme.paper)
        .toolbar(.hidden, for: .navigationBar)
        .task(id: source) { await model.update(from: history) }
    }

    // MARK: Map

    private func canvas(_ shown: MapModel.Drawing) -> some View {
        MapCanvas(
            lines: shown.lines, markers: marker.map { [$0] } ?? [], camera: model.wasMoved ? .free : .fit,
            // Staying framed on the whole routes would give the hidden ends away.
            fitKey: model.version, focus: shown.opening,
            // The status bar with the switches, and the legend.
            insets: EdgeInsets(top: 110, leading: 12, bottom: 56, trailing: 12),
            onMove: { model.moved() }, opening: model.camera, onSettle: { _, _, camera in model.settled(camera) },
            onTap: { model.tap(latitude: $0, longitude: $1, reach: $2) }
        )
        .overlay(alignment: .bottomLeading) { VisitLegend().padding(.leading, 20).padding(.bottom, 12) }
    }

    private var marker: MapCanvas.Marker? {
        model.spot.map {
            MapCanvas.Marker(
                id: "spot", latitude: $0.latitude, longitude: $0.longitude, style: .dot, label: "×\($0.runs.count)"
            )
        }
    }

    @ViewBuilder private var noMap: some View {
        // The last map may be out of date, and more runs may still come.
        if history.progress != nil || model.shown?.filter != model.filter {
            ProgressView()
        } else {
            VStack(spacing: 24) {
                Icon("map", size: 64)
                Text("No routes")
            }
            .foregroundStyle(Theme.muted)
        }
    }

    private var switches: some View {
        HStack(spacing: 8) {
            MapToggle(icon: "chevron-left", label: "Back") { dismiss() }
            if !history.history.runs.isEmpty {
                MapToggle(icon: "route", label: "Runs", isOn: model.filter.showsRuns) { model.filter.showsRuns.toggle() }
                MapToggle(icon: "footprints", label: "Hikes", isOn: model.filter.showsHikes) {
                    model.filter.showsHikes.toggle()
                }
                yearMenu
                Spacer(minLength: 0)
                MapToggle(
                    icon: model.filter.hidesEnds ? "eye-off" : "eye", label: "Hide starts and finishes",
                    isOn: model.filter.hidesEnds
                ) { model.filter.hidesEnds.toggle() }
            } else {
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }

    @ViewBuilder private var yearMenu: some View {
        let years = VisitFilter.years(of: history.history.runs), year = model.filter.year
        // One year is the same as all of them.
        if years.count > 1 || year != nil {
            Menu {
                Picker("Year", selection: $model.filter.year) {
                    Text("All years").tag(nil as Int?)
                    ForEach(years, id: \.self) { year in Text(verbatim: "\(year)").tag(year as Int?) }
                }
                .pickerStyle(.inline)
            } label: {
                HStack(spacing: 6) {
                    Icon("calendar")
                    if let year { Text(verbatim: "\(year)").font(.subheadline).monospacedDigit() }
                }
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .foregroundStyle(year == nil ? Theme.muted : Theme.ink)
                .padding(.horizontal, 12)
                .frame(minWidth: 44, minHeight: 44)
                .background(year == nil ? Theme.paper : Theme.surface, in: .rect(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).stroke(year == nil ? Theme.line : Theme.lineStrong) }
            }
            .accessibilityLabel("Year")
            .accessibilityValue(year.map { String($0) } ?? "All years")
        }
    }

    // MARK: List

    private var list: some View {
        let places = model.shelf == .runs ? [] : model.places(in: history.places)
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                count(places.count).foregroundStyle(Theme.ink)
                Spacer(minLength: 8)
                if model.spot != nil { MapToggle(icon: "x", label: "Show all") { model.showAll() } }
                // Without any, the list would be empty.
                if !history.places.routes.isEmpty || model.shelf == .routes {
                    IconToggle(icon: "route", label: "My routes", isOn: model.shelf == .routes) { model.toggle(.routes) }
                }
                if !history.places.hills.isEmpty || model.shelf == .hills {
                    IconToggle(icon: "mountain", label: "My hills", isOn: model.shelf == .hills) { model.toggle(.hills) }
                }
            }
            .frame(minHeight: 44)
            .padding(.horizontal, 20)
            .padding(.top, 8)
            ScrollView {
                LazyVStack(spacing: 0) {
                    if model.shelf == .runs { runRows } else { placeRows(places) }
                }
                .padding(.horizontal, 20)
            }
            // Another street or another list starts at its top.
            .id(model.spot)
            .id(model.shelf)
        }
    }

    private func count(_ places: Int) -> Figure {
        switch model.shelf {
        case .runs: Figure(icon: "hash", label: model.spot == nil ? "On the map" : "Passed here", value: "\(model.runs.count)")
        case .routes: Figure(icon: "hash", label: "Routes", value: "\(places)")
        case .hills: Figure(icon: "hash", label: "Hills", value: "\(places)")
        }
    }

    private var runRows: some View {
        ForEach(model.runs) { run in
            NavigationLink(value: Page.run(run, hidesEnds: model.filter.hidesEnds)) {
                // The outline would show the ends that are hidden above it.
                RunRow(
                    run: run, outline: model.filter.hidesEnds ? nil : activity.outlines[run.id],
                    format: format, date: Theme.fullDate
                )
            }
            .buttonStyle(.plain)
            .task { await activity.appeared(run) }
        }
    }

    private func placeRows(_ places: [MyPlace]) -> some View {
        ForEach(places) { place in
            NavigationLink(value: Page.place(place.id, hidesEnds: model.filter.hidesEnds)) {
                PlaceRow(place: place, hidesEnds: model.filter.hidesEnds, format: format)
            }
            .buttonStyle(.plain)
        }
    }
}

/// How many runs each line stands for.
private struct VisitLegend: View {
    var body: some View {
        HStack(spacing: 6) {
            ForEach(VisitMap.Level.allCases, id: \.self) { level in
                Capsule().fill(level.color).frame(width: 14, height: level.width)
                Text(verbatim: "\(level.least)\(level == .always ? "+" : "")")
            }
        }
        .font(.caption)
        .monospacedDigit()
        .foregroundStyle(Theme.ink)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Theme.paper, in: .rect(cornerRadius: 8))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Brighter lines mean more runs: 1, 2, 4, and 10 or more")
    }
}
