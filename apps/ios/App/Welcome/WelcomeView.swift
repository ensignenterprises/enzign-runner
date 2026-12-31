import SwiftUI

/// Shows once before anything else, and again when the terms change.
struct WelcomeView: View {
    let onAgree: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text("Before you start").font(Theme.serif(.largeTitle)).accessibilityAddTraits(.isHeader)
                VStack(spacing: 16) {
                    NoteLine(icon: "mountain", text: "Running and hiking carry risk")
                    NoteLine(icon: "triangle-alert", text: "The app can be wrong, so don't rely on it alone")
                    NoteLine(icon: "smartphone", text: "It can't call for help")
                    NoteLine(icon: "users", text: "Under 18? A parent has to agree for you")
                    NoteLine(icon: "scale", text: "To go on, agree to the terms")
                }
                LegalLinks()
            }
            .padding(20)
            .padding(.top, 24)
        }
        .safeAreaInset(edge: .bottom) {
            Button(action: onAgree) {
                Text("I agree")
                    .fontWeight(.medium)
                    .foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, 32)
                    .frame(minHeight: 52)
                    .background(Theme.accent, in: .capsule)
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(Theme.paper)
        }
        .foregroundStyle(Theme.ink)
        .background(Theme.paper)
    }
}

/// Opens the pages in the browser.
struct LegalLinks: View {
    var body: some View {
        VStack(spacing: 0) {
            link("Terms", Legal.terms)
            link("Privacy policy", Legal.privacy)
        }
    }

    @ViewBuilder private func link(_ name: String, _ address: String) -> some View {
        if let page = URL(string: address) {
            Link(destination: page) {
                HStack(spacing: 12) {
                    Text(name)
                    Spacer(minLength: 8)
                    Icon("external-link", size: 16).foregroundStyle(Theme.muted)
                }
                .foregroundStyle(Theme.ink)
                .frame(minHeight: 48)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
    }
}
