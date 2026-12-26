import CoreTransferable
import RunnerCore
import SwiftUI

/// A card as a PNG, which opens on any phone.
struct SharedPicture: Transferable {
    let png: Data
    let image: Image

    @MainActor init?(_ card: some View) {
        let renderer = ImageRenderer(content: card.environment(\.colorScheme, .dark))
        renderer.scale = 3
        renderer.isOpaque = true
        guard let picture = renderer.uiImage, let png = picture.pngData() else { return nil }
        self.png = png
        image = Image(uiImage: picture)
    }

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { $0.png }
            .suggestedFileName("Enzign Runner.png")
    }
}

struct SendButton: View {
    let picture: SharedPicture
    /// Words to go with the picture.
    var message: String?
    var size: CGFloat = 52

    var body: some View {
        ShareLink(
            item: picture, message: message.map { Text($0) },
            preview: SharePreview("Enzign Runner", image: picture.image)
        ) {
            GoldCircle(icon: "send", size: size)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Send")
    }
}

extension RouteShape {
    /// The only outline that may be shared. Nil when too little of the route is
    /// left, or when this phone's privacy key can't be read.
    static func hiddenEnds(of recording: RunRecording) async -> RouteShape? {
        PrivacyKeyStore.load().flatMap { RouteShape(recording, key: $0) }
    }
}
