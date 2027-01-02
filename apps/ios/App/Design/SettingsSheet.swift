import RunnerCore
import SwiftUI

/// Opens the settings.
struct SettingsButton: View {
    @State private var isOpen = false

    var body: some View {
        IconToggle(icon: "settings", label: "Settings", isOn: false) { isOpen = true }
            .sheet(isPresented: $isOpen) { SettingsSheet() }
    }
}

struct SettingsSheet: View {
    @Environment(FriendsModel.self) private var friends
    @State private var isRenaming = false
    @State private var isFull = false

    @Environment(GroupsModel.self) private var groups

    var body: some View {
        let current = GroupState.commonName(in: groups.groups, fallback: friends.book.me.name)
        let name = current ?? "Varies by group"
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                SectionWord(icon: "users", word: "Groups")
                Button { isRenaming = true } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Your name").font(Theme.serif(.title3))
                            if !name.isEmpty { Text(name).foregroundStyle(Theme.muted) }
                        }
                        Spacer(minLength: 0)
                        Icon("pencil")
                    }
                    .foregroundStyle(Theme.ink)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 64)
                    .overlay { RoundedRectangle(cornerRadius: 12).stroke(Theme.lineStrong) }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Change your name")
                .accessibilityValue(Text(name))
                .modifier(YourNameEditor(current: current ?? "", isPresented: $isRenaming, isFull: $isFull))
                if isFull { Figure(icon: "triangle-alert", label: "Problem", value: "Storage full") }
                SectionWord(icon: "palette", word: "Theme").padding(.top, 12)
                ForEach(AppTheme.allCases) { theme in
                    Button { ThemeStore.shared.theme = theme } label: { ThemeRow(theme: theme, isOn: Theme.current == theme) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(theme.name)
                        .accessibilityAddTraits(Theme.current == theme ? .isSelected : [])
                        .accessibilityIdentifier("theme")
                }
            }
            .padding(20)
        }
        .presentationBackground(Theme.paper)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        // A sheet doesn't always follow a change of the window behind it.
        .preferredColorScheme(Theme.current.isLight ? .light : .dark)
    }
}

/// A theme in its own colors: a route, a climb, the levels and the main button.
private struct ThemeRow: View {
    let theme: AppTheme
    let isOn: Bool

    var body: some View {
        let colors = theme.palette
        HStack(spacing: 12) {
            Text(theme.name).font(Theme.serif(.title3)).foregroundStyle(Color(hex: colors.ink))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, alignment: .leading)
            Group {
                Icon("route").foregroundStyle(Color(hex: colors.route))
                Icon("mountain").foregroundStyle(Color(hex: colors.climb))
                HStack(spacing: 4) {
                    Icon(Trail.Level.easy.icon, size: 14).foregroundStyle(Color(hex: colors.easy))
                    Icon(Trail.Level.moderate.icon, size: 14).foregroundStyle(Color(hex: colors.moderate))
                    Icon(Trail.Level.hard.icon, size: 14).foregroundStyle(Color(hex: colors.hard))
                }
                Circle().fill(Color(hex: colors.accent)).frame(width: 28, height: 28)
                    // The chosen one is also marked without color.
                    .overlay { if isOn { Icon("check", size: 18).foregroundStyle(Color(hex: colors.onAccent)) } }
            }
            // Larger icons would leave no room for the name.
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 64)
        .background(Color(hex: colors.paper), in: .rect(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).stroke(isOn ? Theme.ink : Theme.lineStrong, lineWidth: isOn ? 2 : 1) }
        .contentShape(.rect)
    }
}
