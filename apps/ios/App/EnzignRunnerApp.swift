import RunnerCore
import RunnerHealth
import SwiftUI

@main
struct EnzignRunnerApp: App {
    @State private var activity: ActivityModel
    @State private var record: RecordModel

    init() {
        #if DEBUG
        let arguments = CommandLine.arguments
        if arguments.contains("-sample-runs") {
            let shelf = RecordingShelf.forSamples(keepsOld: arguments.contains("-keep-recordings"))
            _activity = State(initialValue: ActivityModel(source: AppRunSource(health: SampleRunSource(), shelf: shelf)))
            _record = State(initialValue: RecordModel(sensors: SampleSensors(), shelf: shelf, keeper: SampleKeeper()))
            return
        }
        #endif
        let shelf = RecordingShelf.onThisPhone()
        _activity = State(initialValue: ActivityModel(source: AppRunSource(health: HealthRunStore(), shelf: shelf)))
        _record = State(initialValue: RecordModel(sensors: PhoneSensors(), shelf: shelf, keeper: HealthRunWriter()))
    }

    var body: some Scene {
        WindowGroup {
            ActivityView(model: activity, record: record)
                .preferredColorScheme(.dark)
        }
    }
}
