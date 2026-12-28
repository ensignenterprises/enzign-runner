import RunnerCore
import SwiftUI

/// The regions whose trails can be on the phone.
struct RegionRows: View {
    let model: TrailsModel
    private let format = RunFormat.current

    var body: some View {
        Group {
            if model.catalog != nil {
                VStack(spacing: 0) {
                    if let problem = model.problem {
                        Figure(icon: "triangle-alert", label: "Problem", value: problem.text).padding(.vertical, 10)
                    }
                    ForEach(model.offered) { region in row(region) }
                }
            } else if let problem = model.problem {
                EmptyStateView(icon: "triangle-alert", action: "Try again", text: problem.text, isMain: false) {
                    Task { await model.loadCatalog() }
                }
                .padding(.vertical, 24)
            } else {
                ProgressView().padding(.vertical, 40)
            }
        }
        .foregroundStyle(Theme.ink)
        .frame(maxWidth: .infinity)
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
                    share: model.downloads[region.id], label: "Download \(region.name)",
                    start: { model.download(region) }, stop: { model.cancel(region.id) }
                )
            }
        }
        .padding(.vertical, 10)
    }
}

struct RegionSheet: View {
    let model: TrailsModel

    var body: some View {
        ScrollView { RegionRows(model: model).padding(.horizontal, 20).padding(.top, 20) }
            .background(Theme.paper)
            .presentationDetents([.medium, .large])
    }
}
