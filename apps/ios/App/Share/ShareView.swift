import RunnerCore
import SwiftUI

struct ShareView: View {
    enum Part: CaseIterable {
        case route, weather, hills

        var icon: String {
            switch self {
            case .route: "route"
            case .weather: "sun"
            case .hills: "mountain"
            }
        }

        var name: String {
            switch self {
            case .route: "Route"
            case .weather: "Weather"
            case .hills: "Hills"
            }
        }
    }

    let loaded: RunModel.Loaded
    let format: RunFormat
    /// The route with the start and finish hidden.
    @State private var route: RouteShape?
    @State private var isReady = false
    @State private var removed: Set<Part> = []
    @State private var picture: SharedPicture?

    private var available: [Part] {
        Part.allCases.filter { part in
            switch part {
            case .route: route != nil
            case .weather: loaded.recording.weather != nil
            case .hills: loaded.analysis.terrain.count > 1
            }
        }
    }

    private func shows(_ part: Part) -> Bool { available.contains(part) && !removed.contains(part) }

    private var card: ShareCard {
        ShareCard(
            run: loaded.analysis, startedAt: loaded.recording.startedAt,
            route: shows(.route) ? route : nil, weather: shows(.weather) ? loaded.recording.weather : nil,
            showsHills: shows(.hills), format: format
        )
    }

    var body: some View {
        ScrollView {
            if isReady { content }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.paper)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard !isReady else { return }
            route = await RouteShape.hiddenEnds(of: loaded.recording)
            isReady = true
            picture = SharedPicture(card)
        }
        .onChange(of: removed) { picture = SharedPicture(card) }
    }

    private var content: some View {
        VStack(spacing: 20) {
            card
                .clipShape(.rect(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).stroke(Theme.line) }
            HStack(spacing: 12) {
                ForEach(available, id: \.self) { part in
                    IconToggle(icon: part.icon, label: part.name, isOn: shows(part)) {
                        removed.formSymmetricDifference([part])
                    }
                }
            }
            // Moves the row as one when the card changes height.
            .geometryGroup()
            if let picture { SendButton(picture: picture, message: message) }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
    }

    private var message: String {
        ShareText.make(
            for: loaded.analysis, weather: shows(.weather) ? loaded.recording.weather : nil,
            hills: shows(.hills), format: format
        )
    }
}
