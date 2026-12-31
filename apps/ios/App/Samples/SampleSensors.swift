#if DEBUG
import Foundation
import RunnerCore

/// A made-up run around a lawn in Central Park, or another place, 20 times as
/// fast as real life.
@MainActor
final class SampleSensors: RunSensors {
    let access = LocationAccess.allowed
    private(set) var now = Date.now
    var onAccess: (() -> Void)?
    var onFix: ((Fix) -> Void)?
    var onHeight: ((Double) -> Void)?
    private var ticking: Task<Void, Never>?
    private var ran = 0.0
    private let latitude: Double
    private let longitude: Double

    init(latitude: Double = 40.7812, longitude: Double = -73.9665) {
        (self.latitude, self.longitude) = (latitude, longitude)
    }

    func requestAccess() {}
    func keepRunning() {}

    func start() {
        ticking = Task {
            while !Task.isCancelled {
                for _ in 0..<2 { step() }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    func stop() { ticking?.cancel() }

    private func step() {
        now += 1
        ran += 3 + 0.3 * sin(ran / 200)
        let angle = ran / 130, height = 6 * sin(ran / 300)
        onFix?(Fix(
            date: now, latitude: latitude + 130 * sin(angle) / 111_195, longitude: longitude + 90 * cos(angle) / 84_200,
            altitude: 35 + height, accuracy: 5, altitudeAccuracy: 4
        ))
        onHeight?(height)
    }
}

/// UI tests keep runs in the app, because Apple's permission sheet changes too often to test.
struct SampleKeeper: RunKeeper {
    let isAllowed = false
    func requestAccess() async throws {}
    func save(_ recording: RunRecording, id: UUID) async throws {}
}

extension RecordingShelf {
    static func forSamples(keepsOld: Bool) -> RecordingShelf {
        RecordingShelf(folder: keepsOld ? .forSamples("SampleRuns") : .emptyForSamples("SampleRuns"))
    }
}

extension TermsModel {
    /// Only the test of the first screen has to agree.
    static func forSamples(asks: Bool) -> TermsModel {
        let model = TermsModel(folder: .emptyForSamples("SampleTerms"))
        if !asks { model.agree() }
        return model
    }
}

extension URL {
    fileprivate static func forSamples(_ name: String) -> URL {
        temporaryDirectory.appending(path: name, directoryHint: .isDirectory)
    }

    /// Sample runs get new ids at each launch, so nothing old fits them.
    static func emptyForSamples(_ name: String) -> URL {
        let folder = forSamples(name)
        try? FileManager.default.removeItem(at: folder)
        return folder
    }
}
#endif
