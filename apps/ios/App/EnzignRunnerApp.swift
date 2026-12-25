import RunnerHealth
import SwiftUI

@main
struct EnzignRunnerApp: App {
    @State private var model = ActivityModel(source: Self.source)

    var body: some Scene {
        WindowGroup {
            ActivityView(model: model)
                .preferredColorScheme(.dark)
        }
    }

    private static var source: any RunSource {
        #if DEBUG
        if CommandLine.arguments.contains("-sample-runs") { return SampleRunSource() }
        #endif
        return HealthRunStore()
    }
}
