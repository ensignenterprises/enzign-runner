#if DEBUG
import Foundation
import RunnerCore
import RunnerSeal

extension FriendsModel {
    /// With what two made-up friends sent, one of them a little faster than the
    /// owner.
    static func forSamples(hasAny: Bool) -> FriendsModel {
        let friends = FriendsModel(folder: .emptyForSamples("SampleFriends"))
        guard hasAny else { return friends }
        for file in SampleFriends.files() { _ = try? friends.open(file) }
        return friends
    }
}

/// The same outings as the owner's, at another pace.
enum SampleFriends {
    static func files() -> [Data] {
        // One is enough, because this holds up the start of the app.
        let trails = Array(SampleTrailSource.hiked().prefix(1))
        return [("Theo", 0.94, true), ("Maya", 1.05, false)].flatMap { name, pace, showsMap in
            let seal = SigningKey(), person = SharedOuting.Person(id: seal.person, name: name)
            return SampleRunSource(hikesAlong: trails, pace: pace).everything().compactMap { recording -> Data? in
                let run = RunAnalysis(recording), trail = run.activity == .hike ? trails.first { $0.bestTime(along: recording) != nil } : nil
                let choice = run.activity == .hike ? ShareChoice.usual(.hike) : ShareChoice(flyover: showsMap)
                return try? SharedOuting.make(
                    recording, run, choice: choice, by: person, id: UUID(), trail: trail, key: PrivacyKeyStore.load()
                )?.file(seal.seal)
            }
        }
    }
}

extension Trail {
    fileprivate func bestTime(along recording: RunRecording) -> Double? {
        RouteTrack(recording, RunAnalysis(recording)).flatMap { bestTime(along: $0.lines) }
    }
}
#endif
