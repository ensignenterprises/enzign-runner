import RunnerCore
import SwiftUI

/// What opens on top of the first screen.
enum Page: Hashable {
    /// The effort is the part of the run to light up. A map that hides starts
    /// and finishes opens the run without them too.
    case run(HealthRun, effort: BestEffort? = nil, hidesEnds: Bool = false)
    case records(Activity)
    case place(PlaceID, hidesEnds: Bool)
    /// It opens on the current week, month or year.
    case recap(Period, Activity)
    /// Everywhere the owner ran or hiked.
    case visits(Activity)
    /// Every past hike.
    case hikes
    case trail(String)
    case trailMap
    case draw(DrawModel.Start)
    /// Everything friends sent.
    case friends
    /// From a group's page, it shows what that group got.
    case friend(SharedOuting.Key, in: UUID? = nil)
    case group(UUID, Activity)
    case groupPeople(UUID)
    case groupShare(UUID)
    /// With an invite, if one was opened.
    case joinGroup(String?)
}

private enum RootTab { case running, hiking }

struct RootView: View {
    let activity: ActivityModel
    let history: HistoryModel
    let record: RecordModel
    let trails: TrailsModel
    let friends: FriendsModel
    let groups: GroupsModel
    let terms: TermsModel
    @State private var tab = RootTab.running
    /// Kept here, because each page goes away while the other is open.
    @State private var period = Period.week
    @State private var runMap = MapModel(.run)
    @State private var hikeMap = MapModel(.hike)
    @State private var trailMap: TrailMapModel
    @State private var hikes = HikesModel()
    @State private var pictures = TrailPictures()
    @State private var path: [Page] = []
    /// Why a file didn't open.
    @State private var problem: String?
    /// A file was opened in the middle of a drawing.
    @State private var isAdded = false
    @Environment(\.scenePhase) private var scenePhase

    init(activity: ActivityModel, history: HistoryModel, record: RecordModel, trails: TrailsModel, friends: FriendsModel, groups: GroupsModel, terms: TermsModel) {
        (self.activity, self.history, self.record, self.trails) = (activity, history, record, trails)
        (self.friends, self.groups, self.terms) = (friends, groups, terms)
        _trailMap = State(initialValue: TrailMapModel(trails: trails))
    }

    /// A run that was cut off comes first, so that nobody loses it over new terms.
    private var asksForTerms: Bool { !terms.isAgreed && !record.isOpen }

    var body: some View {
        // Not on top of the pages, because VoiceOver could still reach them.
        ZStack {
            if asksForTerms { WelcomeView { terms.agree() } } else { pages }
        }
        .tint(Theme.ink)
        .preferredColorScheme(Theme.current.isLight ? .light : .dark)
        .environment(pictures)
        .environment(friends)
        .environment(groups)
        .environment(hikes)
        .environment(trails)
        .task(id: hikes.source(history, trails)) { await hikes.update(from: history, trails) }
        .task(id: scenePhase) {
            if scenePhase == .background { history.pause() }
            if scenePhase == .active { terms.load() }
            // During a run the list is out of sight, and reading it costs battery.
            guard scenePhase == .active, !record.isOpen else { return }
            friends.load()
            history.refresh()
            await activity.refresh()
            let before = activity.runs
            await record.wake()
            await activity.refresh()
            // A run that just moved to Health has a new id.
            if activity.runs != before, !record.isOpen { history.refresh() }
        }
        .task(id: groupWork) {
            guard groupWork.isActive, groups.hasWork else { return }
            // Several of these change right after each other.
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { await syncGroups() }
        }
        .onChange(of: record.isOpen) { _, isOpen in
            if isOpen { history.pause() } else { history.refresh() }
        }
        .fullScreenCover(isPresented: .constant(record.isOpen)) {
            RecordView(model: record)
        }
        .onOpenURL { open($0) }
        .alert(problem ?? "", isPresented: Binding { problem != nil } set: { if !$0 { problem = nil } }) {}
        .alert("Added to your favorites", isPresented: $isAdded) {}
        .onChange(of: record.finished) { _, id in
            guard let id else { return }
            Task {
                await activity.refresh()
                if let run = activity.run(recordedAs: id) { path = [.run(run)] }
            }
        }
    }

    private var pages: some View {
        NavigationStack(path: $path) {
            tabs
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .safeAreaInset(edge: .bottom) { BottomBar(tab: $tab, progress: history.progress) { record.open(tab == .hiking ? .hike : .run) } }
                .background(Theme.paper)
                .navigationDestination(for: Page.self) { page in
                    switch page {
                    case .run(let run, let effort, let hidesEnds):
                        RunView(
                            run: run, trail: hikes.trails[run.id], source: activity.source, history: history, effort: effort,
                            hidesEnds: hidesEnds
                        )
                    case .records(let activity):
                        RecordsView(activity, model: history, friends: friends)
                    case .place(let id, let hidesEnds):
                        PlaceView(id: id, history: history, source: activity.source, hidesEnds: hidesEnds)
                    case .recap(let period, let kind):
                        RecapView(period, of: kind, history: history, source: activity.source)
                    case .visits(let kind):
                        VisitsView(model: kind == .hike ? hikeMap : runMap, history: history, activity: activity)
                    case .hikes:
                        PastHikesView(trails: trails, hikes: hikes, history: history, activity: activity)
                    case .trail(let id):
                        TrailView(id: id, model: trails, hikes: hikes, history: history, friends: friends) { record.open(.hike, along: $0) }
                    case .trailMap:
                        TrailMapView(model: trailMap, trails: trails)
                    case .draw(let start):
                        DrawView(start, trails: trails, history: history) { finishDrawing($0) }
                    case .friends:
                        FriendsView(friends: friends, trails: trails)
                    case .friend(let id, let group):
                        FriendOutingView(id: id, group: group, friends: friends, groups: groups, trails: trails, hikes: hikes, history: history)
                    case .group(let id, let activity):
                        GroupView(id: id, activity: activity, groups: groups, friends: friends, trails: trails) { await syncGroups() }
                    case .groupPeople(let id):
                        GroupPeopleView(id: id, groups: groups, friends: friends) { path = [] }
                    case .groupShare(let id):
                        GroupShareView(id: id, groups: groups) { await syncGroups() }
                    case .joinGroup(let link):
                        JoinGroupView(link: link, groups: groups, friends: friends) { path = [.group($0, tab == .hiking ? .hike : .run)] }
                    }
                }
        }
    }

    /// What makes the groups worth another look.
    private struct GroupWork: Equatable {
        let isActive: Bool, isListed: Bool, isReading: Bool, revision: Int, compared: Int
    }

    private var groupWork: GroupWork {
        GroupWork(
            isActive: scenePhase == .active && !record.isOpen, isListed: history.isComplete != nil, isReading: history.progress != nil,
            revision: history.history.revision, compared: hikes.comparedCount
        )
    }

    private func syncGroups() async {
        // Hikes are sent with their trails.
        await trails.load()
        let own = OwnOutings(friends: friends, groups: groups, history: history, hikes: hikes, trails: trails, source: activity.source)
        await groups.syncAll { await own.outings(for: $0) }
    }

    /// Opens the hike in the place of the drawing. Without one, it was deleted
    /// from its own page, which goes away too.
    private func finishDrawing(_ id: String?) {
        guard !path.isEmpty else { return }
        path.removeLast()
        if let id {
            if path.last != .trail(id) { path.append(.trail(id)) }
        } else if case .trail = path.last {
            path.removeLast()
        }
    }

    /// A hike to follow, or a run or hike that a friend did.
    private func open(_ file: URL) {
        if file.scheme?.lowercased() == "enzign-runner" {
            guard !record.isOpen, !isDrawing else { return }
            return path = [.joinGroup(file.absoluteString)]
        }
        guard file.isFileURL, !record.isOpen else { return }
        let isScoped = file.startAccessingSecurityScopedResource()
        defer { if isScoped { file.stopAccessingSecurityScopedResource() } }
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? .max
        let data = size <= max(HikeFile.largest, SharedOuting.largest) ? try? Data(contentsOf: file) : nil
        if file.pathExtension.lowercased() == SharedOuting.fileExtension {
            openOuting(data ?? Data())
        } else if let data, let id = try? trails.open(data) {
            // Someone who is drawing finds it under their favorites later.
            guard !isDrawing else { return isAdded = true }
            tab = .hiking
            path = [.trail(id)]
        } else {
            problem = "This isn't a hike"
        }
    }

    private var isDrawing: Bool { path.contains { if case .draw = $0 { true } else { false } } }

    private func openOuting(_ data: Data) {
        do throws(FriendsModel.Problem) {
            let id = try friends.open(data)
            // It waits under Friends.
            guard !isDrawing else { return }
            tab = friends.book.outing(id)?.activity == .hike ? .hiking : .running
            path = [.friend(id)]
        } catch {
            problem = error.text
        }
    }

    /// Only the open one exists. Apple sees which area a map shows, and VoiceOver
    /// can still reach a screen that is only hidden.
    @ViewBuilder private var tabs: some View {
        switch tab {
        case .running: RunningView(model: activity, history: history, friends: friends, period: $period)
        case .hiking: HikingView(trails: trails, hikes: hikes, history: history, activity: activity, friends: friends)
        }
    }
}

/// Stays below the first screen. Opened pages cover it.
private struct BottomBar: View {
    @Binding var tab: RootTab
    /// Nil when no runs are being read.
    let progress: RunHistory.Progress?
    let openRecord: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            if let progress { ReadingProgress(progress: progress) }
            HStack(spacing: 0) {
                button(.running, icon: Activity.run.icon, label: "Running")
                Button(action: openRecord) { MainCircle(icon: "play", size: 60) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tab == .hiking ? "Record hike" : "Record run")
                button(.hiking, icon: Activity.hike.icon, label: "Hiking")
            }
            // Larger icons would leave their buttons.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(Theme.paper)
        .overlay(alignment: .top) { Theme.line.frame(height: 1) }
    }

    private func button(_ choice: RootTab, icon: String, label: String) -> some View {
        let isOn = tab == choice
        return Button { tab = choice } label: {
            VStack(spacing: 4) {
                Icon(icon, size: 24).foregroundStyle(isOn ? Theme.route : Theme.muted)
                Text(label).font(.caption).lineLimit(1)
            }
            .foregroundStyle(isOn ? Theme.ink : Theme.muted)
            .frame(maxWidth: .infinity, minHeight: 60)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// How many runs are in the totals, records and map so far.
private struct ReadingProgress: View {
    let progress: RunHistory.Progress

    var body: some View {
        HStack(spacing: 12) {
            Meter(share: Double(progress.done) / Double(max(progress.total, 1)))
            Text(verbatim: "\(progress.done) / \(progress.total)")
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(Theme.muted)
        }
        .padding(.horizontal, 20)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Reading runs: \(progress.done) of \(progress.total)")
    }
}
