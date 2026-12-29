import SwiftUI

/// Something for Apple's share sheet.
struct SendPackage {
    let items: [Any]
    /// False when the sheet closed and nothing went out.
    let onDone: (_ isSent: Bool) -> Void

    /// A file with a name of its own in a folder of its own. Nil when it can't
    /// be written.
    static func file(_ data: Data, named name: String) -> URL? {
        let plain = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let folder = FileManager.default.temporaryDirectory.appending(path: "Send-\(UUID().uuidString)", directoryHint: .isDirectory)
        let file = folder.appending(path: plain)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: file, options: .completeFileProtection)
            return file
        } catch {
            return nil
        }
    }

    static func remove(_ file: URL) { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
}

/// Opens Apple's share sheet, which unlike `ShareLink` says whether something
/// was sent. Put it in the background of a page.
struct SendSheet: UIViewControllerRepresentable {
    @Binding var package: SendPackage?

    /// Ends each package once, however often iOS calls back.
    @MainActor
    final class Coordinator {
        private var open: SendPackage?
        private var close: () -> Void = {}

        func present(_ package: SendPackage, on page: UIViewController, close: @escaping () -> Void) {
            guard open == nil, page.presentedViewController == nil else { return }
            (open, self.close) = (package, close)
            let sheet = UIActivityViewController(activityItems: package.items, applicationActivities: nil)
            sheet.completionWithItemsHandler = { [weak self, weak page] activity, isSent, _, _ in
                // Without an activity, the sheet was closed.
                if isSent || activity == nil {
                    self?.finish(isSent: isSent)
                } else {
                    self?.finishIfGone(page)
                }
            }
            // Not in the middle of an update.
            Task { page.present(sheet, animated: true) }
        }

        /// Someone who only left Messages is back in the sheet. When it is gone
        /// instead, nobody knows what the other app did with it.
        private func finishIfGone(_ page: UIViewController?) {
            Task {
                try? await Task.sleep(for: .seconds(1))
                if page?.presentedViewController == nil { finish(isSent: true) }
            }
        }

        private func finish(isSent: Bool) {
            guard let package = open else { return }
            open = nil
            package.onDone(isSent)
            close()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIViewController(context: Context) -> UIViewController { UIViewController() }

    func updateUIViewController(_ page: UIViewController, context: Context) {
        if let package { context.coordinator.present(package, on: page) { self.package = nil } }
    }
}
