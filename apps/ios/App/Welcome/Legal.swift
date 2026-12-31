import Foundation

/// The pages about privacy and terms, and which terms count. Only here.
///
/// A Release build fails while an address ends in `.invalid`, see project.yml.
enum Legal {
    static let privacy = "https://privacy-page.invalid/"
    static let terms = "https://terms-page.invalid/"
    /// A higher one asks everybody again.
    static let termsVersion = 1
}
