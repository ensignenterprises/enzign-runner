import RunnerCore
import RunnerHealth
import SwiftUI

@main
struct EnzignRunnerApp: App {
    @State private var activity: ActivityModel
    @State private var history: HistoryModel
    @State private var record: RecordModel
    @State private var trails: TrailsModel
    @State private var forecasts: ForecastModel
    @State private var friends: FriendsModel
    @State private var groups: GroupsModel

    init() {
        #if DEBUG
        let arguments = CommandLine.arguments, hasMany = arguments.contains("-many-sample-runs")
        if hasMany || arguments.contains("-sample-runs") {
            let shelf = RecordingShelf.forSamples(keepsOld: arguments.contains("-keep-recordings"))
            // The hikes go along the made-up region's trails.
            let isHiking = arguments.contains("-sample-trails")
            let runs = SampleRunSource(hasMany: hasMany, hikesAlong: isHiking ? SampleTrailSource.hiked() : [])
            let source = AppRunSource(health: runs, shelf: shelf)
            _activity = State(initialValue: ActivityModel(source: source))
            _history = State(initialValue: HistoryModel(source: source, folder: .emptyForSamples("SampleHistory")))
            let trails = isHiking ? TrailsModel.forSamples() : TrailsModel.onThisPhone()
            let sensors = isHiking ? SampleSensors(latitude: 44.2512, longitude: -71.2513) : SampleSensors()
            _trails = State(initialValue: trails)
            _forecasts = State(initialValue: .forSamples())
            _friends = State(initialValue: .forSamples(hasAny: arguments.contains("-sample-friends")))
            _groups = State(initialValue: .forSamples())
            let recorder = RecordModel(sensors: sensors, shelf: shelf, keeper: SampleKeeper(), savedTrails: { trails.saved })
            if arguments.contains("-sample-watch") {
                sensors.onWatch = { [weak recorder] in recorder?.receive($0) }
            }
            _record = State(initialValue: recorder)
            return
        }
        #endif
        let shelf = RecordingShelf.onThisPhone()
        let source = AppRunSource(health: HealthRunStore(), shelf: shelf)
        _activity = State(initialValue: ActivityModel(source: source))
        _history = State(initialValue: HistoryModel(source: source, folder: .privateFolder("History")))
        let trails = TrailsModel.onThisPhone()
        _trails = State(initialValue: trails)
        _forecasts = State(initialValue: .onThisPhone())
        _friends = State(initialValue: .onThisPhone())
        _groups = State(initialValue: .onThisPhone())
        _record = State(initialValue: RecordModel(
            sensors: PhoneSensors(), shelf: shelf, keeper: HealthRunWriter(), watch: WatchMirror(), savedTrails: { trails.saved }
        ))
    }

    var body: some Scene {
        WindowGroup {
            RootView(activity: activity, history: history, record: record, trails: trails, friends: friends, groups: groups)
                .environment(forecasts)
        }
    }
}
