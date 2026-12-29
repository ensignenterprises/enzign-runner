import Observation
import os
import SwiftUI

/// The color themes to choose from in the settings.
enum AppTheme: String, CaseIterable, Identifiable, Sendable {
    case ember, pine, dusk, lake, daylight

    var id: String { rawValue }
    var name: String { rawValue.capitalized }
    var isLight: Bool { self == .daylight }

    /// Every color has one job, so that it means the same on every screen.
    struct Palette: Sendable {
        let paper, surface, ink, muted, line, lineStrong: UInt32
        /// Only for the one main action on a screen.
        let accent, onAccent: UInt32
        /// Lines on a map, and what is chosen or current.
        let route: UInt32
        /// Heights and climbs.
        let climb: UInt32
        let easy, moderate, hard: UInt32
        /// Only on the offline map. `light` and `shadow` are the sides of a hill.
        let land, woods, water, stream, waterName, light, shadow: UInt32

        /// The names in TrailMap.json.
        var ofMap: [String: String] {
            [
                "paper": paper, "ink": ink, "muted": muted, "lineStrong": lineStrong, "route": route, "land": land, "woods": woods,
                "water": water, "stream": stream, "waterName": waterName, "light": light, "shadow": shadow,
            ].mapValues { String(format: "#%06X", $0) }
        }
    }

    var palette: Palette {
        switch self {
        case .ember: Self.emberColors
        case .pine: Self.pineColors
        case .dusk: Self.duskColors
        case .lake: Self.lakeColors
        case .daylight: Self.daylightColors
        }
    }

    private static let emberColors = Palette(
        paper: 0x14100D, surface: 0x221A15, ink: 0xF5ECE0, muted: 0xB0A392, line: 0x372C24, lineStrong: 0x7A6B5A,
        accent: 0xE3A84C, onAccent: 0x1A1208, route: 0xEE8F62, climb: 0xDCC46C,
        easy: 0x58C77A, moderate: 0x5FA8F8, hard: 0xF7685B,
        land: 0x2E2923, woods: 0x1D2820, water: 0x17242F, stream: 0x5B7893, waterName: 0x9AAEC0, light: 0x6E6557, shadow: 0x000000
    )
    private static let pineColors = Palette(
        paper: 0x0D1611, surface: 0x17241C, ink: 0xEAF2EA, muted: 0x9DB0A2, line: 0x26382D, lineStrong: 0x5F7A69,
        accent: 0xC8DF6C, onAccent: 0x141A06, route: 0x86D6B4, climb: 0xE3B273,
        easy: 0x58C77A, moderate: 0x5FA8F8, hard: 0xF7685B,
        land: 0x2A352C, woods: 0x18291E, water: 0x142735, stream: 0x5B7F98, waterName: 0x9AB4C4, light: 0x5F7A69, shadow: 0x000000
    )
    private static let duskColors = Palette(
        paper: 0x18101B, surface: 0x261B2A, ink: 0xF6EBF2, muted: 0xB7A4B6, line: 0x3C2D41, lineStrong: 0x836D87,
        accent: 0xFF9466, onAccent: 0x240D03, route: 0xF3A0C4, climb: 0xF2C57E,
        easy: 0x58C77A, moderate: 0x5FA8F8, hard: 0xF7685B,
        land: 0x34293A, woods: 0x222B2A, water: 0x18233A, stream: 0x6C82AE, waterName: 0xA6B4D2, light: 0x836D87, shadow: 0x000000
    )
    private static let lakeColors = Palette(
        paper: 0x0C1622, surface: 0x162436, ink: 0xEAF1F8, muted: 0x9CAFC3, line: 0x26394F, lineStrong: 0x5F7893,
        accent: 0xF7CF52, onAccent: 0x1B1503, route: 0xA9D6F0, climb: 0xF4AD8C,
        easy: 0x58C77A, moderate: 0x5FA8F8, hard: 0xF7685B,
        land: 0x2A3644, woods: 0x1D2F31, water: 0x0F2C4C, stream: 0x5786B5, waterName: 0x9ABCDC, light: 0x5F7893, shadow: 0x000000
    )
    private static let daylightColors = Palette(
        paper: 0xFAF5EA, surface: 0xF0E7D6, ink: 0x2A241C, muted: 0x675D4E, line: 0xDDD2BD, lineStrong: 0x897C68,
        accent: 0xC94A20, onAccent: 0xFFFFFF, route: 0x2C6E4C, climb: 0x93590E,
        easy: 0x2A8446, moderate: 0x2466C2, hard: 0xC62F2B,
        land: 0xF0E8D8, woods: 0xD9E2C6, water: 0xB8D3E6, stream: 0x5088B4, waterName: 0x2A5C86, light: 0xFFFFFF, shadow: 0x6B5B45
    )
}

/// Which theme is on. Views that read a color from `Theme` are drawn again when
/// it changes. It has a lock, because colors are also read off the main thread.
final class ThemeStore: Observable, Sendable {
    static let shared = ThemeStore()
    private static let key = "theme"

    private let registrar = ObservationRegistrar()
    private let chosen = OSAllocatedUnfairLock(
        initialState: UserDefaults.standard.string(forKey: ThemeStore.key).flatMap(AppTheme.init) ?? .ember
    )

    private init() {}

    var theme: AppTheme {
        get {
            registrar.access(self, keyPath: \.theme)
            return chosen.withLock { $0 }
        }
        set {
            registrar.withMutation(of: self, keyPath: \.theme) { chosen.withLock { $0 = newValue } }
            UserDefaults.standard.set(newValue.rawValue, forKey: Self.key)
        }
    }
}
