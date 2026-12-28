import RunnerCore
import SwiftUI

/// What is above a part of a page: an icon and one word.
struct SectionWord: View {
    let icon: String
    let word: String
    var isOn = true

    var body: some View {
        HStack(spacing: 8) {
            Icon(icon, size: 18)
            Text(word).font(Theme.serif(.title3)).lineLimit(1).minimumScaleFactor(0.7)
        }
        .foregroundStyle(isOn ? Theme.ink : Theme.muted)
        .frame(minHeight: 44)
        .contentShape(.rect)
    }
}

/// A large muted icon with a word or two, where a list would be.
struct NothingHere: View {
    let icon: String
    let text: String

    var body: some View {
        VStack(spacing: 12) {
            Icon(icon, size: 40)
            Text(text)
        }
        .foregroundStyle(Theme.muted)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
    }
}

/// A hike or a trail in a row that scrolls sideways.
struct HikeCard<Picture: View>: View {
    let title: String
    let left: String
    let right: String
    @ViewBuilder let picture: Picture
    @ScaledMetric(relativeTo: .headline) private var width: CGFloat = 168

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            picture.frame(width: width, height: width * 4 / 7)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(Theme.serif(.headline)).lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
                HStack(spacing: 8) {
                    Text(left)
                    Spacer(minLength: 0)
                    Text(right)
                }
                .font(.footnote)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(Theme.muted)
            }
            .padding(12)
        }
        .foregroundStyle(Theme.ink)
        .frame(width: width)
        .background(Theme.surface)
        .clipShape(.rect(cornerRadius: 14))
        .contentShape(.rect)
    }
}

/// The picture of a past hike: the map of its trail, or else its own shape.
struct HikePicture: View {
    let trail: Trail?
    let saved: SavedTrail?
    /// Nil until it is loaded, and for a hike without a route.
    let outline: RouteShape?
    let shape: TrailPictures.Shape

    var body: some View {
        if let trail {
            TrailPicture(trail: trail, saved: saved, shape: shape)
        } else {
            Theme.surface.overlay {
                if let outline {
                    RouteView(shape: outline).foregroundStyle(Theme.muted).padding(10)
                } else {
                    Icon(Activity.hike.icon, size: 24).foregroundStyle(Theme.muted)
                }
            }
            .accessibilityHidden(true)
        }
    }
}

/// One past hike. Without a trail, its distance is its name.
struct HikeRow: View {
    let hike: HealthRun
    let trail: Trail?
    let saved: SavedTrail?
    let outline: RouteShape?
    let format: RunFormat

    var body: some View {
        HStack(spacing: 12) {
            HikePicture(trail: trail, saved: saved, outline: outline, shape: .square)
                .frame(width: 60, height: 60)
                .clipShape(.rect(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                Text(hike.title(trail, format)).font(Theme.serif(.title3)).lineLimit(2)
                Text(hike.startedAt.label).foregroundStyle(Theme.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 2) {
                if trail != nil { Text(hike.distance.map(format.distance) ?? "–") }
                Text(format.duration(hike.time)).foregroundStyle(trail == nil ? Theme.ink : Theme.muted)
            }
            .fixedSize()
        }
        .font(.subheadline)
        .monospacedDigit()
        .foregroundStyle(Theme.ink)
        .padding(.vertical, 8)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Hike, \(hike.title(trail, format)), \(hike.startedAt, format: Theme.fullDate)")
        .accessibilityValue(spoken)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("hike")
    }

    private var spoken: String {
        [trail == nil ? nil : hike.distance.map(format.distance), format.spokenDuration(hike.time)].compactMap { $0 }.joined(separator: ", ")
    }
}

extension HealthRun {
    /// The name of its trail, or else how far it went.
    func title(_ trail: Trail?, _ format: RunFormat) -> String {
        trail?.name ?? distance.map(format.distance) ?? "Hike"
    }

    /// A known trail has a page with all hikes on it. Anywhere else, only the
    /// hike itself does.
    func page(_ trail: Trail?) -> Page { trail.map { Page.trail($0.id) } ?? .run(self) }
}
