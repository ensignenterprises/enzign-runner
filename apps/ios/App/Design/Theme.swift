import RunnerCore
import SwiftUI

/// The colors of the chosen theme. The accent is only for the one main action
/// on a screen. `AppTheme.Palette` says what the others are for.
enum Theme {
    static var current: AppTheme { ThemeStore.shared.theme }
    private static var colors: AppTheme.Palette { current.palette }

    static var paper: Color { Color(hex: colors.paper) }
    static var surface: Color { Color(hex: colors.surface) }
    static var ink: Color { Color(hex: colors.ink) }
    static var muted: Color { Color(hex: colors.muted) }
    static var line: Color { Color(hex: colors.line) }
    static var lineStrong: Color { Color(hex: colors.lineStrong) }
    static var accent: Color { Color(hex: colors.accent) }
    static var onAccent: Color { Color(hex: colors.onAccent) }
    static var route: Color { Color(hex: colors.route) }
    static var climb: Color { Color(hex: colors.climb) }

    static func level(_ level: Trail.Level) -> Color {
        switch level {
        case .easy: Color(hex: colors.easy)
        case .moderate: Color(hex: colors.moderate)
        case .hard: Color(hex: colors.hard)
        }
    }

    /// What an icon beside a number is about.
    static func tint(ofIcon icon: String) -> Color {
        switch icon {
        case "route", "refresh-cw": route
        case "mountain", "trophy": climb
        default: muted
        }
    }

    /// Low to high, for the route on a map. Each stands out more than the one
    /// before, so nothing is lost without color vision.
    static var shades: [Color] {
        let colors = colors
        return [
            Color(hex: colors.lineStrong), Color(from: colors.lineStrong, to: colors.route, 0.5), Color(hex: colors.route),
            Color(from: colors.route, to: colors.ink, 0.5), Color(hex: colors.ink),
        ]
    }

    /// Seldom to often, for the map of every run.
    static var visits: [Color] {
        let colors = colors
        return [
            Color(hex: colors.lineStrong), Color(from: colors.lineStrong, to: colors.route, 0.6), Color(hex: colors.route),
            Color(hex: colors.ink),
        ]
    }

    static let date = Date.FormatStyle().weekday(.abbreviated).month(.abbreviated).day()
    /// For lists that go back years.
    static let fullDate = Date.FormatStyle().month(.abbreviated).day().year()
    fileprivate static let shortDate = Date.FormatStyle().month(.abbreviated).day()

    static func serif(_ style: Font.TextStyle) -> Font { .system(style, design: .serif, weight: .medium) }
}

extension Color {
    init(hex: UInt32) { self.init(from: hex, to: hex, 0) }

    /// Between two colors, from 0 to 1.
    fileprivate init(from start: UInt32, to end: UInt32, _ share: Double) {
        func part(_ shift: UInt32) -> Double {
            let from = Double(start >> shift & 0xFF), to = Double(end >> shift & 0xFF)
            return (from + (to - from) * share) / 255
        }
        self.init(red: part(16), green: part(8), blue: part(0))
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
