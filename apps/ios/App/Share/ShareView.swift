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

    /// The run, and the same one from other devices.
    let copies: [HealthRun]
    let loaded: RunModel.Loaded
    /// The trail of a hike, when others may see it.
    let trail: Trail?
    /// The distances that were a race.
    let races: Set<Double>
    /// The distances whose record the owner called wrong.
    let wrong: Set<Double>
    let friends: FriendsModel
    let format: RunFormat
    /// A friend gets a file for this app, and anyone else a picture.
    @State private var isForFriend = false
    /// The route with the start and finish hidden.
    @State private var route: SharedOutline?
    @State private var isReady = false
    @State private var removed: Set<Part> = []
    @State private var picture: SharedPicture?
    /// What everybody gets a part of. The card shows only its numbers once
    /// somebody has the run with a map: the whole distance next to that map would
    /// tell how far the door is from the end of its line.
    @State private var original: SharedOuting?
    @State private var problem: FriendsModel.Problem?
    @State private var sending: SendPackage?

    private var isReduced: Bool { original?.hasMap == true }

    private var available: [Part] {
        Part.allCases.filter { part in
            switch part {
            case .route: route != nil
            case .weather: loaded.recording.weather != nil
            case .hills: loaded.analysis.terrain.count > 1 && !isReduced
            }
        }
    }

    private func shows(_ part: Part) -> Bool { available.contains(part) && !removed.contains(part) }

    private var card: ShareCard {
        ShareCard(
            run: loaded.analysis, startedAt: loaded.recording.startedAt,
            route: shows(.route) ? route : nil, weather: shows(.weather) ? loaded.recording.weather : nil,
            showsHills: shows(.hills), format: format, numbers: isReduced ? original : nil
        )
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                HStack(spacing: 8) {
                    choice("share", "Anyone", isOn: !isForFriend) { isForFriend = false }
                    choice("users", "Friend", isOn: isForFriend) { isForFriend = true }
                }
                if isForFriend {
                    SendToFriend(copies: copies, loaded: loaded, trail: trail, races: races, wrong: wrong, friends: friends, format: format)
                } else if isReady {
                    if original != nil { content }
                    if let problem { Figure(icon: "triangle-alert", label: "Problem", value: problem.text) }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.paper)
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .background { SendSheet(package: $sending) }
        .task(id: friends.known(copies)?.hasMap) {
            isReady = false
            route = await SharedOutline.make(of: loaded.recording)
            do throws(FriendsModel.Problem) {
                // A picture has the whole distance, so this one has no map.
                let new = try await friends.original(of: copies, loaded, withMap: false, trail: trail, races: races)
                guard !Task.isCancelled else { return }
                (original, problem) = (new, nil)
            } catch {
                guard !Task.isCancelled else { return }
                (original, problem) = (nil, error)
            }
            picture = original == nil ? nil : SharedPicture(card)
            isReady = true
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
            if let picture {
                Button { send(picture) } label: { MainCircle(icon: "send") }.buttonStyle(.plain).accessibilityLabel("Send")
            }
        }
    }

    private func send(_ picture: SharedPicture) {
        guard sending == nil, let original else { return }
        guard let file = SendPackage.file(picture.png, named: "Enzign Runner.png") else { return problem = .full }
        do throws(FriendsModel.Problem) {
            let promise = try friends.promise(copies, as: original)
            sending = SendPackage(items: [file, message]) { isSent in
                if !isSent { friends.takeBack(promise) }
                SendPackage.remove(file)
            }
        } catch {
            SendPackage.remove(file)
            problem = error
        }
    }

    private func choice(_ icon: String, _ name: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { Chip(icon: icon, text: name, isOn: isOn) }
            .buttonStyle(.plain)
            .accessibilityLabel(name)
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var message: String {
        if isReduced, let original { return ShareText.make(for: original, weather: shows(.weather) ? loaded.recording.weather : nil, format: format) }
        return ShareText.make(
            for: loaded.analysis, weather: shows(.weather) ? loaded.recording.weather : nil,
            hills: shows(.hills), format: format
        )
    }
}
