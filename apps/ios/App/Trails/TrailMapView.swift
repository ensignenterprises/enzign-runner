import RunnerCore
import SwiftUI

/// Every trail on one map, around the phone or wherever it is moved to.
struct TrailMapView: View {
    let model: TrailMapModel
    @Bindable var trails: TrailsModel
    @State private var showsFilter = false
    @State private var showsRegions = false
    @Environment(\.dismiss) private var dismiss
    private let format = RunFormat.current

    var body: some View {
        MapCanvas(
            lines: model.lines, markers: trails.whereabouts.fix.map { [$0.marker] } ?? [],
            // Someone looking at a trail doesn't want the map to move away.
            camera: model.wasMoved || model.spot != nil ? .free : .fit, fitKey: model.version, focus: model.focus,
            // The status bar with the buttons, and the credit or the trail.
            insets: EdgeInsets(top: 110, leading: 12, bottom: model.spot == nil ? 36 : 150, trailing: 12),
            onMove: { model.moved() }, opening: model.camera, onSettle: { model.settled(latitude: $0, longitude: $1, camera: $2) },
            onTap: { model.tap(latitude: $0, longitude: $1, reach: $2) }
        )
        .ignoresSafeArea()
        .overlay(alignment: .top) { buttons }
        .overlay(alignment: .bottom) {
            VStack(alignment: .trailing, spacing: 8) {
                MapCredit()
                if let spot = model.spot { card(spot) }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.horizontal, 12)
            .padding(.bottom, 4)
        }
        .background(Theme.paper)
        .toolbar(.hidden, for: .navigationBar)
        .task { await trails.load() }
        .task(id: model.query) { await model.search(model.query) }
        .task { await trails.whereabouts.follow() }
        .sheet(isPresented: $showsFilter) { TrailFilterSheet(filter: $trails.filter, showsSaved: $trails.showsSaved, format: format) }
        .sheet(isPresented: $showsRegions) { RegionSheet(model: trails) }
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            MapToggle(icon: "chevron-left", label: "Back") { dismiss() }
            Spacer(minLength: 0)
            if model.isElsewhere, trails.whereabouts.fix != nil {
                MapToggle(icon: "locate", label: "Near me") { model.showNearMe() }
            }
            MapToggle(icon: "search", label: "Search") {
                trails.wantsSearch = true
                dismiss()
            }
            MapToggle(icon: "funnel", label: "Filter", isOn: trails.filter.isOn || trails.showsSaved) { showsFilter = true }
            MapToggle(icon: "layers", label: "Regions") { showsRegions = true }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }

    private func card(_ found: TrailList.Found) -> some View {
        NavigationLink(value: Page.trail(found.id)) {
            TrailRow(
                found: found, saved: trails.saved(found.id), isFavorite: trails.favorites.contains(found.id),
                reach: trails.reach(of: found.id), format: format
            )
            .padding(.horizontal, 12)
            .background(Theme.paper, in: .rect(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).stroke(Theme.line) }
        }
        .buttonStyle(.plain)
    }
}
