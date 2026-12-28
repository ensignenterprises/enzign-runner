import RunnerCore
import SwiftUI

/// The Warm style. Gold is only for the one main action on a screen.
enum Theme {
    static let paper = color(0x12100D)
    static let surface = color(0x1C1915)
    static let ink = color(0xF1EBE1)
    static let muted = color(0xA59C8D)
    static let line = color(0x2E2923)
    static let lineStrong = color(0x6E6557)
    static let gold = color(0xD9A35B)
    static let onGold = color(0x1A1208)

    /// Low to high, for the route on a map. Brightness alone tells them apart,
    /// so nothing is lost without color vision.
    static let shades: [Color] = [0x6E6557, 0x8F867A, 0xB0A89C, 0xD0C9BF, 0xF1EBE1].map(color)

    /// Seldom to often, for the map of every run.
    static let visits: [Color] = [0x6E6557, 0x958D80, 0xC3BCB1, 0xF1EBE1].map(color)

    static let date = Date.FormatStyle().weekday(.abbreviated).month(.abbreviated).day()
    /// For lists that go back years.
    static let fullDate = Date.FormatStyle().month(.abbreviated).day().year()
    fileprivate static let shortDate = Date.FormatStyle().month(.abbreviated).day()

    static func serif(_ style: Font.TextStyle) -> Font { .system(style, design: .serif, weight: .medium) }

    private static func color(_ hex: UInt32) -> Color {
        Color(
            red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255
        )
    }
}

extension RunFormat {
    /// Miles where road signs use them.
    static var current: RunFormat {
        RunFormat(units: Locale.current.measurementSystem == .metric ? .kilometers : .miles)
    }
}

extension Date {
    /// Short enough for a label, with the year only when it isn't this one.
    var label: String {
        let isThisYear = Calendar.current.isDate(self, equalTo: .now, toGranularity: .year)
        return formatted(isThisYear ? Theme.shortDate : Theme.fullDate)
    }
}

extension Activity {
    var icon: String { self == .hike ? "footprints" : "route" }
}

extension Terrain {
    var icon: String {
        switch self {
        case .uphill: "trending-up"
        case .downhill: "trending-down"
        case .flat: "move-right"
        }
    }

    var name: String { rawValue.capitalized }
}

extension Weather {
    /// A thermometer when only the temperature is known, not a guess at the sky.
    var icon: String { condition?.icon ?? "thermometer" }
}

extension Weather.Condition {
    var icon: String {
        switch self {
        case .clear: "sun"
        case .cloudy: "cloud"
        case .fog: "cloud-fog"
        case .rain: "cloud-rain"
        case .snow: "snowflake"
        case .storm: "cloud-lightning"
        case .wind: "wind"
        }
    }
}
