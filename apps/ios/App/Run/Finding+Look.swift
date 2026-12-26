import RunnerCore

extension Finding {
    /// Nil for a record, which is a part of the run itself.
    var place: PlaceID? {
        switch self {
        case .record: nil
        case .route(let id, _, _), .calmerHeart(let id, _): .route(id)
        case .hill(let id, _, _): .hill(id)
        }
    }

    var icon: String {
        switch self {
        case .record(_, let isRace): isRace ? "medal" : "timer"
        case .route: "trophy"
        case .hill: "mountain"
        case .calmerHeart: "heart-pulse"
        }
    }

    var name: String {
        switch self {
        case .record: "Record"
        case .route: "Rank on this route"
        case .hill: "Rank on this hill"
        case .calmerHeart: "Lower heart rate than usual"
        }
    }

    func text(_ format: RunFormat) -> String {
        switch self {
        case .record(let record, _): format.recordDistance(record.effort.distance)
        case .route(_, let rank, let count), .hill(_, let rank, let count): "\(rank)/\(count)"
        case .calmerHeart(_, let lower): "−\(format.heartRate(lower))"
        }
    }

    /// The text without signs that VoiceOver reads wrong.
    func spoken(_ format: RunFormat) -> String {
        switch self {
        case .record: text(format)
        case .route(_, let rank, let count), .hill(_, let rank, let count): "\(rank) of \(count)"
        case .calmerHeart(_, let lower): format.heartRate(lower)
        }
    }
}
