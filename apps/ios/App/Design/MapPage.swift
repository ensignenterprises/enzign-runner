import SwiftUI

/// A page that scrolls, with a map on top that runs under the bars.
struct MapPage<Canvas: View, Content: View>: View {
    let height: CGFloat
    @ViewBuilder let map: Canvas
    @ViewBuilder let content: Content
    @State private var isPastMap = false

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                map.frame(height: height).background { scrollWatch }
                content
            }
        }
        .modifier(MapUnderBar(isPastMap: isPastMap))
    }

    /// Notices when the map has scrolled away and only text is under the bar.
    private var scrollWatch: some View {
        GeometryReader { area in
            Color.clear.onChange(of: area.frame(in: .global).maxY < 110) { _, isPast in isPastMap = isPast }
        }
    }
}

/// Lets the map run under the status bar and the navigation bar. Once the map
/// is gone the bar gets a background, so text doesn't show through it.
private struct MapUnderBar: ViewModifier {
    let isPastMap: Bool

    func body(content: Content) -> some View {
        let bar: Visibility = isPastMap ? .visible : .hidden
        let page = content
            .ignoresSafeArea(edges: .top)
            .toolbarBackground(Theme.paper, for: .navigationBar)
            .toolbarBackground(bar, for: .navigationBar)
        // iOS 26 blurs what is under the bar, which would cover the map.
        if #available(iOS 26, *) {
            page.scrollEdgeEffectHidden(true, for: .top)
        } else {
            page
        }
    }
}
