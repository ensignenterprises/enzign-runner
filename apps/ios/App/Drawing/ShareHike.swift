import CoreTransferable
import RunnerCore
import SwiftUI
import UniformTypeIdentifiers

/// A hike as a file for a friend. It opens in this app, and in other maps.
struct HikeDocument: Transferable {
    let name: String
    let data: Data

    init?(_ trail: Trail) {
        guard let data = try? HikeFile.data(trail) else { return nil }
        (name, self.data) = (trail.name, data)
    }

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .hike) { $0.data }
            .suggestedFileName { "\($0.name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")).geojson" }
    }
}

extension UTType {
    /// GeoJSON, as declared in Info.plist.
    static let hike = UTType(importedAs: "public.geojson", conformingTo: .json)
}

/// Who gets a hike: a friend, with a file, or everyone, through GitHub.
struct ShareHikeSheet: View {
    let trail: Trail
    let toEveryone: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 4) {
            if let file = HikeDocument(trail) {
                ShareLink(item: file, preview: SharePreview(trail.name)) { row("send", "Friend") }.buttonStyle(.plain)
            }
            Button {
                dismiss()
                toEveryone()
            } label: { row("globe", "Everyone") }
                .buttonStyle(.plain)
        }
        .padding(.horizontal, 20)
        .padding(.top, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Theme.surface)
        .presentationDetents([.height(180), .medium])
        .presentationDragIndicator(.visible)
    }

    private func row(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 14) {
            Icon(icon)
            Text(text).font(.title3)
            Spacer(minLength: 0)
        }
        .foregroundStyle(Theme.ink)
        .frame(minHeight: 56)
        .contentShape(.rect)
    }
}

/// What everyone will see of a hike, before GitHub opens with it.
struct PublishView: View {
    let id: String
    let trails: TrailsModel
    let onSent: () -> Void
    @State private var problem: String?
    @State private var isAsking = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        Group {
            if let trail = trails.trail(id) {
                page(trail)
            } else {
                NothingHere(icon: "signpost", text: "Not there anymore")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.paper)
        .navigationTitle(Text(verbatim: ""))
        .navigationBarTitleDisplayMode(.inline)
        // Nobody tells the app what happened on GitHub.
        .confirmationDialog("Did you create it on GitHub?", isPresented: $isAsking, titleVisibility: .visible) {
            Button("Yes, it's sent") {
                trails.markSent(id)
                onSent()
            }
            Button("Not yet", role: .cancel) {}
        }
        // GitHub needs to know the state it is in.
        .task { if trails.catalog == nil { await trails.loadCatalog() } }
    }

    private func page(_ trail: Trail) -> some View {
        MapPage(height: 300) {
            TrailPageMap(trail: trail, saved: trails.saved(trail.id))
        } content: {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(trail.name).font(Theme.serif(.largeTitle)).accessibilityAddTraits(.isHeader)
                    if let notes = trail.notes { Text(notes).foregroundStyle(Theme.muted) }
                }
                Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 16) {
                    row("globe", "Public", ["Route", "Name", "Notes", "GitHub name"])
                    row("scale", "License", ["Open license"])
                    row("lock", "Stays here", ["Recording", "Times", "Heart rate"]).foregroundStyle(Theme.muted)
                }
                if let problem { Figure(icon: "triangle-alert", label: "Problem", value: problem) }
            }
            .foregroundStyle(Theme.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
        .safeAreaInset(edge: .bottom) {
            Button { send(trail) } label: {
                HStack(spacing: 10) {
                    Icon("external-link")
                    Text(verbatim: "GitHub").fontWeight(.medium)
                }
                .foregroundStyle(Theme.onAccent)
                .padding(.horizontal, 24)
                .frame(minHeight: 52)
                .background(Theme.accent, in: .capsule)
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(Theme.paper)
        }
    }

    private func row(_ icon: String, _ label: String, _ words: [String]) -> some View {
        GridRow {
            Icon(icon)
            Text(words.joined(separator: "   ")).frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label): \(words.joined(separator: ", "))")
    }

    private func send(_ trail: Trail) {
        problem = nil
        guard let region = trails.regionName(of: trail) else { return problem = (trails.problem ?? .nowhere).text }
        do {
            let page = try HikeFile.page(for: trail, region: region, repository: "ensignenterprises/enzign-runner")
            openURL(page) { isOpen in
                if isOpen { isAsking = true } else { problem = "Can't open GitHub" }
            }
        } catch HikeFile.Refusal.link {
            problem = "No links or @ in it"
        } catch HikeFile.Refusal.long {
            problem = "Needs shorter notes"
        } catch {
            problem = "Needs a longer name"
        }
    }
}
