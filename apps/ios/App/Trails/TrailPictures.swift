@preconcurrency import MapLibre
import Observation
import RunnerCore
import SwiftUI

/// Small pictures of the offline maps, for lists. The phone draws each of them
/// once from its own files, so unlike Apple's maps nobody sees which it shows.
@MainActor @Observable
final class TrailPictures {
    enum Shape: String {
        case wide, square

        /// Larger than on the screen, or the map would show too little.
        fileprivate var size: CGSize { CGSize(width: self == .wide ? 420 : 240, height: 240) }
    }

    private var images: [URL: UIImage] = [:]
    /// Drawing two at a time would take twice the memory.
    @ObservationIgnored private var last: Task<Void, Never>?

    func image(of saved: SavedTrail, _ shape: Shape) -> UIImage? { images[Self.file(saved, shape, Theme.current)] }

    /// Reads a picture, or makes it. Without one, `image` stays nil.
    func load(_ saved: SavedTrail, _ shape: Shape) async {
        let theme = Theme.current, file = Self.file(saved, shape, theme)
        guard images[file] == nil else { return }
        if let data = await Self.read(file), let image = UIImage(data: data) {
            images[file] = image
            return
        }
        let before = last
        let task = Task {
            await before?.value
            guard images[file] == nil, let image = await Self.draw(saved, shape, theme) else { return }
            images[file] = image
            // It goes away with the map it shows.
            try? image.jpegData(compressionQuality: 0.85)?.write(to: file)
        }
        last = task
        await task.value
    }

    private static func file(_ saved: SavedTrail, _ shape: Shape, _ theme: AppTheme) -> URL {
        saved.folder.appending(path: "picture-\(shape.rawValue)-\(theme.rawValue).jpg", directoryHint: .notDirectory)
    }

    private nonisolated static func read(_ file: URL) async -> Data? { try? Data(contentsOf: file) }

    /// Answers once, whatever happens first.
    @MainActor private final class Answer {
        private var waiting: CheckedContinuation<UIImage?, Never>?

        init(_ waiting: CheckedContinuation<UIImage?, Never>) { self.waiting = waiting }

        func give(_ image: UIImage?) {
            waiting?.resume(returning: image)
            waiting = nil
        }
    }

    private static func draw(_ saved: SavedTrail, _ shape: Shape, _ theme: AppTheme) async -> UIImage? {
        let places = saved.trail.places
        guard let north = places.map(\.latitude).max(), let south = places.map(\.latitude).min(),
              let east = places.map(\.longitude).max(), let west = places.map(\.longitude).min() else { return nil }
        // MapLibre takes the style of a picture only from a file.
        let style = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).json", directoryHint: .notDirectory)
        guard (try? Data(TrailMap.style(for: saved, dimsTrail: false, theme: theme).utf8).write(to: style)) != nil else { return nil }
        defer { try? FileManager.default.removeItem(at: style) }
        let options = MLNMapSnapshotOptions(styleURL: style, camera: MLNMapCamera(), size: shape.size)
        let up = max((north - south) * 0.15, 0.001), across = max((east - west) * 0.15, 0.001)
        options.coordinateBounds = MLNCoordinateBounds(
            sw: CLLocationCoordinate2D(latitude: south - up, longitude: west - across),
            ne: CLLocationCoordinate2D(latitude: north + up, longitude: east + across)
        )
        options.scale = 2
        // The credit is on the screen, in the app's own style.
        options.showsLogo = false
        options.showsAttribution = false
        let snapshotter = MLNMapSnapshotter(options: options)
        let image = await withCheckedContinuation { waiting in
            let answer = Answer(waiting)
            snapshotter.start(completionHandler: { snapshot, _ in
                let image = snapshot?.image
                // MapLibre answers on the main thread.
                MainActor.assumeIsolated { answer.give(image) }
            })
            Task { [weak snapshotter] in
                // The ones after it must not wait forever.
                try? await Task.sleep(for: .seconds(20))
                snapshotter?.cancel()
                answer.give(nil)
            }
        }
        // It stops when nothing holds it.
        withExtendedLifetime(snapshotter) {}
        return image
    }
}

/// A trail in a list: a picture of its map when that is on the phone, and
/// otherwise only its shape.
struct TrailPicture: View {
    let trail: Trail
    let saved: SavedTrail?
    let shape: TrailPictures.Shape
    @Environment(TrailPictures.self) private var pictures

    var body: some View {
        Theme.surface
            .overlay {
                if let saved, let image = pictures.image(of: saved, shape) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else if let outline = trail.outline {
                    RouteView(shape: outline).foregroundStyle(Theme.route).padding(10)
                }
            }
            .clipped()
            .task(id: saved.map { "\($0.folder) \(Theme.current.rawValue)" }) { if let saved { await pictures.load(saved, shape) } }
            .accessibilityHidden(true)
    }
}
