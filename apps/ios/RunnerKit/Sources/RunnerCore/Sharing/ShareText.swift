/// The message that goes with a shared run. It works in any messaging app and
/// never says where the run was.
public enum ShareText {
    public static func make(for run: RunAnalysis, weather: Weather?, format: RunFormat) -> String {
        var blocks = [summary(of: run, weather: weather, format: format)]
        if run.terrain.count > 1 {
            blocks.append(run.terrain.map { part in
                line(name(of: part.terrain), format.distance(part.distance), format.pace(part.speed))
            })
        }
        let splits = run.splits(every: format.units.length)
        if splits.count > 1 {
            blocks.append(splits.map { split in
                let name = format.units == .miles ? "Mile" : "Km"
                return split.isFull
                    ? line("\(name) \(split.number)", format.duration(split.stretch.time))
                    : line("Last \(format.distance(split.stretch.distance))", format.duration(split.stretch.time))
            })
        }
        return blocks.map { $0.joined(separator: "\n") }.joined(separator: "\n\n")
    }

    private static func summary(of run: RunAnalysis, weather: Weather?, format: RunFormat) -> [String] {
        let total = run.total
        var lines = ["I ran \(format.distance(total.distance)) in \(format.duration(total.time))"]
        let energy = total.energy.map {
            (run.energySource == .estimated ? "about " : "") + format.energy($0)
        }
        let effort = [
            format.pace(total.speed),
            total.averageHeartRate.map(format.heartRate),
            energy,
            total.gain.map { "\(format.height($0)) climbed" },
        ].compactMap { $0 }
        if !effort.isEmpty { lines.append(effort.joined(separator: ", ")) }

        let sky = [
            weather?.temperature.map(format.temperature),
            weather?.condition?.rawValue,
            weather?.humidity.map { "\(format.percent($0)) humidity" },
        ].compactMap { $0 }
        if !sky.isEmpty { lines.append(sky.joined(separator: ", ")) }
        return lines
    }

    private static func name(of terrain: Terrain) -> String {
        switch terrain {
        case .uphill: "Uphill"
        case .downhill: "Downhill"
        case .flat: "Flat"
        }
    }

    private static func line(_ label: String, _ values: String?...) -> String {
        "\(label): \(values.compactMap { $0 }.joined(separator: ", "))"
    }
}
