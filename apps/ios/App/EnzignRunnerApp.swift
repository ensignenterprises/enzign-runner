import RunnerCore
import RunnerHealth
import SwiftUI

@main
struct EnzignRunnerApp: App {
    @State private var activity: ActivityModel
    @State private var history: HistoryModel
    @State private var record: RecordModel

    init() {
        #if DEBUG
        let arguments = CommandLine.arguments, hasMany = arguments.contains("-many-sample-runs")
        if hasMany || arguments.contains("-sample-runs") {
            let shelf = RecordingShelf.forSamples(keepsOld: arguments.contains("-keep-recordings"))
            let source = AppRunSource(health: SampleRunSource(hasMany: hasMany), shelf: shelf)
            _activity = State(initialValue: ActivityModel(source: source))
            _history = State(initialValue: HistoryModel(source: source, folder: .emptyForSamples("SampleHistory")))
            _record = State(initialValue: RecordModel(sensors: SampleSensors(), shelf: shelf, keeper: SampleKeeper()))
            return
        }
        #endif
        let shelf = RecordingShelf.onThisPhone()
        let source = AppRunSource(health: HealthRunStore(), shelf: shelf)
        _activity = State(initialValue: ActivityModel(source: source))
        _history = State(initialValue: HistoryModel(source: source, folder: .privateFolder("History")))
        _record = State(initialValue: RecordModel(sensors: PhoneSensors(), shelf: shelf, keeper: HealthRunWriter()))
    }

    var body: some Scene {
        WindowGroup {
            RootView(activity: activity, history: history, record: record)
                .preferredColorScheme(.dark)
        }
    }
}
