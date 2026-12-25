extension RunAnalysis {
    /// `bodyMass`, in kilograms, is used only to estimate calories when the
    /// recording has none.
    public init(_ recording: RunRecording, bodyMass: Double? = nil) {
        let tracks = Tracks(recording, bodyMass: bodyMass)
        self.tracks = tracks
        activity = recording.activity
        isIndoor = recording.isIndoor
        let length = tracks.distance.last
        total = tracks.stretch(from: 0, to: length)
        energySource = tracks.energySource

        let sections = tracks.elevation.map { elevation in
            SectionFinder(for: recording.activity).pieces(in: elevation).map {
                Section(terrain: $0.terrain, stretch: tracks.stretch(from: $0.start, to: $0.end))
            }
        } ?? []
        self.sections = sections
        terrain = Terrain.allCases.compactMap { kind in
            TerrainTotal(kind, adding: sections.filter { $0.terrain == kind }.map(\.stretch))
        }

        points = length > 0 && tracks.canPlaceDistance
            ? Array(stride(from: 0, to: length, by: Elevation.step)).map(tracks.chartPoint) + [tracks.chartPoint(at: length)]
            : []
    }

    /// Even splits, such as every mile. A last piece under 1% of a split is
    /// counted with the one before it. Empty when only the total distance is known.
    public func splits(every length: Double) -> [Split] {
        guard length > 0, total.distance > 0, tracks.canPlaceDistance else { return [] }
        var splits: [Split] = []
        var start = 0.0
        while start < total.end {
            var end = start + length
            let isFull = end <= total.end + 0.01
            if total.end - end < length * 0.01 { end = total.end }
            splits.append(Split(number: splits.count + 1, isFull: isFull, stretch: tracks.stretch(from: start, to: end)))
            start = end
        }
        return splits
    }
}

extension TerrainTotal {
    init?(_ terrain: Terrain, adding stretches: [Stretch]) {
        guard !stretches.isEmpty else { return nil }
        self.terrain = terrain
        distance = stretches.reduce(0) { $0 + $1.distance }
        time = stretches.reduce(0) { $0 + $1.time }
        movingTime = stretches.reduce(0) { $0 + $1.movingTime }
        let energies = stretches.compactMap(\.energy)
        energy = energies.count < stretches.count ? nil : energies.reduce(0, +)
        // Longer sections count for more.
        let timed = stretches.filter { $0.averageHeartRate != nil && $0.time > 0 }
        let seconds = timed.reduce(0) { $0 + $1.time }
        averageHeartRate = seconds > 0 && seconds >= time / 2
            ? timed.reduce(0) { $0 + ($1.averageHeartRate ?? 0) * $1.time } / seconds
            : nil
    }
}
