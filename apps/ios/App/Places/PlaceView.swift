import RunnerCore
import SwiftUI

/// One route or hill: where it is, how every attempt went, and a race of the
/// best ones.
struct PlaceView: View {
    let id: PlaceID
    let history: HistoryModel
    let source: any RunSource
    @State private var hidesEnds: Bool
    @State private var drawing: PlaceDrawing?
    @State private var isRacing = false
    @State private var isNaming = false
    @State private var name = ""
    private let format = RunFormat.current

    init(id: PlaceID, history: HistoryModel, source: any RunSource, hidesEnds: Bool) {
        self.id = id
        self.history = history
        self.source = source
        _hidesEnds = State(initialValue: hidesEnds)
    }

    var body: some View {
        Group {
            if let place = history.place(id) {
                page(place)
            } else {
                // Such as after its runs were deleted in Health.
                VStack(spacing: 24) {
                    Icon("route", size: 64)
                    Text("Not there anymore")
                }
                .foregroundStyle(Theme.muted)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.paper)
        .navigationTitle(Text(verbatim: ""))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func page(_ place: MyPlace) -> some View {
        let key = PlaceDrawing.Key(attempt: place.attempts.best, isHill: place.isHill, hidesEnds: hidesEnds)
        // Never the one of before, which can still have the ends.
        let shown = drawing.flatMap { $0.key == key ? $0 : nil }
        return MapPage(height: 290) {
            PlaceMap(drawing: shown, hidesEnds: $hidesEnds)
        } content: {
            VStack(alignment: .leading, spacing: 20) {
                PlaceHeader(place: place, format: format)
                AttemptChart(attempts: place.attempts, format: format)
                AttemptList(place: place, history: history, hidesEnds: hidesEnds, format: format)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .safeAreaInset(edge: .bottom) {
            // It needs someone to race, and a way to show it on. While that is
            // read again it keeps its place, so the list doesn't jump.
            if place.attempts.count > 1, shown?.way.part.isEmpty != true { raceButton.disabled(shown == nil) }
        }
        .toolbar { RoundBarItem { nameButton(place) } }
        .alert("Name", isPresented: $isNaming) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Save") { history.name(place, name) }
        }
        .task(id: key) {
            let new = await PlaceDrawing.make(key, from: history)
            if !Task.isCancelled { drawing = new }
        }
        .fullScreenCover(isPresented: $isRacing) {
            RaceView(place: place, hidesEnds: hidesEnds, history: history, source: source, format: format)
        }
    }

    private var raceButton: some View {
        Button { isRacing = true } label: { GoldCircle(icon: "play", size: 60) }
            .buttonStyle(.plain)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .accessibilityLabel("Race")
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(Theme.paper)
    }

    private func nameButton(_ place: MyPlace) -> some View {
        Button {
            name = place.name ?? ""
            isNaming = true
        } label: { SideCircle(icon: "pencil", size: 36) }
            .buttonStyle(.plain)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .accessibilityLabel("Edit name")
    }
}

/// The name, how long it is, and the best, usual and latest time.
private struct PlaceHeader: View {
    let place: MyPlace
    let format: RunFormat
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let attempts = place.attempts
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(place.title(format)).font(Theme.serif(.title)).foregroundStyle(Theme.ink)
                row { details }.foregroundStyle(Theme.muted)
            }
            row {
                figure("trophy", "Best", format.duration(attempts.best.time))
                figure("repeat", "Usual", format.duration(attempts.usual))
                figure("history", "Latest", format.duration(attempts.latest.time))
            }
            .foregroundStyle(Theme.ink)
        }
        .font(.subheadline)
    }

    @ViewBuilder private var details: some View {
        // Without a name, the distance is the title.
        if place.name != nil { figure("route", "Distance", place.distance(format)) }
        if case .hill(let hill) = place {
            figure("mountain", "Climb", format.height(hill.climb))
            figure("trending-up", "Average grade", format.percent(hill.grade))
        }
        figure("hash", "Attempts", "\(place.attempts.count)")
    }

    private func row(@ViewBuilder _ figures: () -> some View) -> some View {
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
        return layout { figures() }
    }

    private func figure(_ icon: String, _ label: String, _ value: String) -> some View {
        Figure(icon: icon, label: label, value: value).frame(maxWidth: .infinity, alignment: .leading)
    }
}
