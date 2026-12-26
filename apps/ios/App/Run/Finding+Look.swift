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

    private var plain: RecapPicture.Best { RecapPicture.Best(self) }

    var icon: String { plain.icon }
    var name: String { plain.name }

    /// The run is next to it, so a record needs no time.
    func text(_ format: RunFormat) -> String {
        if case .record = self { plain.title(format) } else { plain.value(format) }
    }

    /// The text without signs that VoiceOver reads wrong.
    func spoken(_ format: RunFormat) -> String {
        if case .record = self { plain.title(format) } else { plain.spoken(format) }
    }
}

extension RecapPicture.Best {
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

    /// What the value is of.
    func title(_ format: RunFormat) -> String {
        switch self {
        case .record(let effort, _): format.recordDistance(effort.distance)
        case .route: "Route"
        case .hill: "Hill"
        case .calmerHeart: "Heart rate"
        }
    }

    func value(_ format: RunFormat) -> String {
        switch self {
        case .record(let effort, let isRace): format.recordTime(effort, isRace: isRace)
        case .route(let rank, let count), .hill(let rank, let count): "\(rank)/\(count)"
        case .calmerHeart(let lower): "−\(format.heartRate(lower))"
        }
    }

    /// The value without signs that VoiceOver reads wrong.
    func spoken(_ format: RunFormat) -> String {
        switch self {
        case .record(let effort, let isRace): format.spokenRecordTime(effort, isRace: isRace)
        case .route(let rank, let count), .hill(let rank, let count): "\(rank) of \(count)"
        case .calmerHeart(let lower): format.heartRate(lower)
        }
    }
}
