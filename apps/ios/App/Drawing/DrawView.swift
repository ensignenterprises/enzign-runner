import RunnerCore
import SwiftUI

/// Taps along paths to draw a hike, and then gives it a name.
struct DrawView: View {
    @State private var model: DrawModel
    @State private var isNaming = false
    @State private var isAskingToLeave = false
    @State private var isAskingToDelete = false
    @State private var isStillThere = false
    /// Where a tap found no path. It shows for a moment.
    @State private var lost: CGPoint?
    @Environment(\.dismiss) private var dismiss
    private let whereabouts: Whereabouts
    private let format = RunFormat.current
    /// With the id of the hike, or nil when it was deleted.
    private let onDone: (String?) -> Void

    init(_ start: DrawModel.Start, trails: TrailsModel, history: HistoryModel, onDone: @escaping (String?) -> Void) {
        _model = State(initialValue: DrawModel(start, trails: trails, history: history))
        whereabouts = trails.whereabouts
        self.onDone = onDone
    }

    var body: some View {
        Group {
            if isNaming, let board = model.board, let trail = model.trail {
                NameHikeView(model: model, board: board, trail: trail, onBack: { isNaming = false }, onDone: { onDone($0) })
            } else {
                VStack(spacing: 0) {
                    ZStack { map }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .overlay(alignment: .top) { buttons }
                    panel
                }
            }
        }
        .background(Theme.paper)
        .toolbar(.hidden, for: .navigationBar)
        .task { await model.load() }
        .task { await whereabouts.follow() }
        .onDisappear { model.close() }
    }

    // MARK: Map

    @ViewBuilder private var map: some View {
        if let board = model.board {
            TrailMap(
                saved: board, fix: whereabouts.fix, drawing: model.drawing, framing: model.framing,
                insets: EdgeInsets(top: 60, leading: 12, bottom: 24, trailing: 12),
                onSettle: { model.settled(latitude: $0, longitude: $1) }, onTap: { tap($0, $1, $2, $3) }
            )
            // Another download is another map.
            .id(board.folder)
            .ignoresSafeArea(edges: .top)
            .overlay(alignment: .topLeading) {
                if let lost {
                    Icon("triangle-alert", size: 18)
                        .foregroundStyle(Theme.ink)
                        .padding(6)
                        .background(Theme.paper, in: .rect(cornerRadius: 8))
                        .position(lost)
                        .ignoresSafeArea(edges: .top)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .overlay(alignment: .bottomTrailing) { MapCredit().padding(8) }
            .accessibilityElement()
            .accessibilityLabel("Map")
            .accessibilityValue(spoken)
            .accessibilityActions { spokenSteps }
            .accessibilityIdentifier("drawing map")
        } else if case .failed(let problem) = model.state {
            EmptyStateView(icon: "triangle-alert", action: "Try again", text: problem.text, isMain: false) { Task { await model.load() } }
        } else {
            LoadingRing(share: share ?? 0)
        }
    }

    private var share: Double? {
        if case .loading(let share) = model.state { share } else { nil }
    }

    private func tap(_ latitude: Double, _ longitude: Double, _ reach: Double, _ point: CGPoint) {
        Task {
            lost = nil
            guard await model.tap(latitude: latitude, longitude: longitude, reach: reach) == false else { return }
            lost = point
            AccessibilityNotification.Announcement("No path there").post()
            try? await Task.sleep(for: .seconds(1.2))
            if lost == point { lost = nil }
        }
    }

    // MARK: Without seeing the map

    private var spoken: String {
        var parts = [model.trail.map(format.spokenTrail) ?? (model.isEmpty ? "Nothing drawn" : "Too short so far")]
        if !model.drawing.missing.isEmpty {
            parts.append("Parts of the recording are left out, such as around its start")
        }
        return parts.joined(separator: ". ")
    }

    /// The paths to choose from, instead of pointing at them.
    @ViewBuilder private var spokenSteps: some View {
        if model.isEmpty {
            if let fix = whereabouts.fix {
                Button("Start on the closest path") {
                    announce { await model.tap(latitude: fix.latitude, longitude: fix.longitude, reach: HikeDraft.reach) }
                }
            }
        } else {
            ForEach(model.steps) { step in
                Button("\(format.total(step.meters)) \(step.direction)") { announce { await model.go(step) } }
            }
        }
    }

    private func announce(_ change: @escaping @MainActor () async -> Bool?) {
        Task {
            let isDone = await change() == true
            AccessibilityNotification.Announcement(isDone ? spoken : "No path there").post()
        }
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            MapToggle(icon: "x", label: "Close") {
                if model.hasChanged || (model.isNew && !model.isEmpty) { isAskingToLeave = true } else { dismiss() }
            }
            .confirmationDialog("Discard the changes?", isPresented: $isAskingToLeave, titleVisibility: .visible) {
                Button("Discard", role: .destructive) { dismiss() }
            }
            Spacer(minLength: 0)
            if model.board != nil, let share {
                LoadingRing(share: share).frame(width: 44, height: 44).background(Theme.paper, in: .rect(cornerRadius: 8))
            } else if model.isFar {
                MapToggle(icon: "download", label: "Load the paths here") { Task { await model.loadMore() } }
            }
            if !model.isNew {
                MapToggle(icon: "trash-2", label: "Delete hike") { isAskingToDelete = true }
                    .confirmationDialog("Delete this hike?", isPresented: $isAskingToDelete, titleVisibility: .visible) {
                        Button("Delete hike", role: .destructive) {
                            if model.delete() { onDone(nil) } else { isStillThere = true }
                        }
                    }
                    .alert("Storage full", isPresented: $isStillThere) {}
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }

    // MARK: Below the map

    private var panel: some View {
        VStack(spacing: 14) {
            HStack(spacing: 8) {
                if let trail = model.trail {
                    TrailFigures(trail: trail, format: format)
                    Spacer(minLength: 0)
                    if let level = trail.level { Icon(level.icon).foregroundStyle(Theme.level(level)).accessibilityElement(children: .ignore).accessibilityLabel(level.name) }
                } else {
                    HStack(spacing: 16) {
                        Figure(icon: "route", label: "Length", value: "–")
                        Figure(icon: "mountain", label: "Climb", value: "–")
                        Figure(icon: "clock", label: "Time", value: "–")
                    }
                    .foregroundStyle(Theme.muted)
                    Spacer(minLength: 0)
                }
            }
            .font(.title3)
            Group {
                if let heights = model.trail?.heights, heights.count > 1 {
                    TrailProfile(heights: heights, format: format)
                } else if model.isEmpty, model.isReady {
                    HStack(spacing: 10) {
                        Icon("pointer", size: 24)
                        Text("Tap a path")
                    }
                    .foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    // Keeps its height, so the map doesn't jump.
                    Theme.line.frame(height: 1).frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
            .frame(height: 118)
            HStack(spacing: 0) {
                IconToggle(icon: "undo-2", label: "Undo", isOn: false) { Task { await model.undo() } }
                    .disabled(model.isEmpty || !model.isReady)
                    .opacity(model.isEmpty || !model.isReady ? 0.4 : 1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    Task {
                        await model.finishChange()
                        if model.trail != nil { isNaming = true }
                    }
                } label: { MainCircle(icon: "check", size: 60) }
                    .buttonStyle(.plain)
                    .disabled(model.trail == nil || !model.isReady)
                    .opacity(model.trail == nil || !model.isReady ? 0.4 : 1)
                    .accessibilityLabel("Done")
                Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .background(Theme.paper)
    }
}

/// Fills up while something loads.
struct LoadingRing: View {
    let share: Double

    var body: some View {
        ZStack {
            Circle().stroke(Theme.line, lineWidth: 2.5)
            Circle().trim(from: 0, to: max(0.04, share)).stroke(Theme.ink, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 28, height: 28)
        .accessibilityElement()
        .accessibilityLabel("Loading the map")
        .accessibilityValue("\(Int(share * 100))%")
    }
}

/// The name and notes of a hike. Everything else is worked out.
private struct NameHikeView: View {
    @Bindable var model: DrawModel
    let board: SavedTrail
    let trail: Trail
    let onBack: () -> Void
    let onDone: (String) -> Void
    @State private var hasFailed = false
    private let format = RunFormat.current

    var body: some View {
        MapPage(height: 300) {
            HikeMap(board: board, line: model.drawing.line)
        } content: {
            VStack(alignment: .leading, spacing: 16) {
                field(TextField("Name", text: $model.name), font: Theme.serif(.title2))
                    .submitLabel(.done)
                    .onChange(of: model.name) { _, name in
                        if name.unicodeScalars.count > HikeFile.longestName { model.name = HikeFile.cleaned(name, longest: HikeFile.longestName) ?? "" }
                    }
                if let level = trail.level {
                    HStack(spacing: 6) {
                        Icon(level.icon, size: 16).foregroundStyle(Theme.level(level))
                        Text(level.name)
                    }
                    .foregroundStyle(Theme.muted)
                    .accessibilityElement(children: .combine)
                }
                TrailFigures(trail: trail, format: format).font(.title3)
                field(TextField("Notes", text: $model.notes, axis: .vertical).lineLimit(3...8), font: .body)
                    .onChange(of: model.notes) { _, notes in
                        if notes.unicodeScalars.count > HikeFile.longestNotes { model.notes = HikeFile.cleaned(notes, longest: HikeFile.longestNotes) ?? "" }
                    }
                if hasFailed { Figure(icon: "triangle-alert", label: "Problem", value: "Storage full") }
            }
            .foregroundStyle(Theme.ink)
            .padding(20)
        }
        .scrollDismissesKeyboard(.interactively)
        .overlay(alignment: .topLeading) {
            MapToggle(icon: "chevron-left", label: "Back", action: onBack).padding(.leading, 20).padding(.top, 8)
        }
        .safeAreaInset(edge: .bottom) {
            Button {
                if let id = model.save() { onDone(id) } else { hasFailed = true }
            } label: { MainCircle(icon: "check", size: 60) }
                .buttonStyle(.plain)
                .disabled(!model.canSave)
                .opacity(model.canSave ? 1 : 0.4)
                .accessibilityLabel("Save")
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(Theme.paper)
        }
    }

    private func field(_ field: some View, font: Font) -> some View {
        field
            .font(font)
            .padding(12)
            .background(Theme.surface, in: .rect(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).stroke(Theme.lineStrong) }
    }
}

/// A drawn hike on the map it was drawn on.
struct HikeMap: View {
    let board: SavedTrail
    let line: [RouteTrack.Place]

    var body: some View {
        TrailMap(
            saved: board, drawing: TrailMap.Drawing(line: line, stops: Array(line.prefix(1))), framing: line, isInteractive: false,
            insets: EdgeInsets(top: 60, leading: 12, bottom: 24, trailing: 12)
        )
        .id(board.folder)
        .accessibilityHidden(true)
        .overlay(alignment: .bottomTrailing) { MapCredit().padding(8) }
    }
}
