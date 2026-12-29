import Foundation
import RunnerCore
import Tunnel

/// The way to groups. UI tests have a made-up one.
protocol GroupDoor: Sendable {
    /// A secret for one group, and its public part.
    func newKey() throws -> (secret: String, open: String)
    func link(to address: String, with secret: String) throws -> any GroupLink
}

/// Through the tunnel in server/phone, which gomobile makes into a library.
struct TunnelDoor: GroupDoor {
    func newKey() throws -> (secret: String, open: String) {
        var error: NSError?
        let secret = PhoneNewKey(&error)
        if let error { throw error }
        let open = PhonePublicKey(secret, &error)
        if let error { throw error }
        return (secret, open)
    }

    func link(to address: String, with secret: String) throws -> any GroupLink {
        var error: NSError?
        guard let link = PhoneOpen(address, secret, &error) else { throw error ?? URLError(.badURL) }
        return TunnelLink(link)
    }
}

/// Go's side is safe to call from several threads.
private final class TunnelLink: GroupLink, @unchecked Sendable {
    private let link: PhoneLink
    /// It waits for answers, which must not hold up Swift's own threads.
    private let queue = DispatchQueue(label: "group-tunnel", qos: .userInitiated, attributes: .concurrent)

    init(_ link: PhoneLink) { self.link = link }
    deinit { link.close() }

    func send(_ method: String, _ path: String, _ body: Data, seconds: Int) async throws -> (status: Int, body: Data) {
        try await withCheckedThrowingContinuation { done in
            // All of it, so the link isn't closed before the answer is here.
            queue.async { [self] in
                done.resume(with: Result {
                    let answer = try link.send(method, path: path, body: body, seconds: seconds)
                    return (answer.status, answer.body ?? Data())
                })
            }
        }
    }
}
