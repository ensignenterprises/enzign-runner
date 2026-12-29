import RunnerCore
import SwiftUI

/// Chooses what a friend sees of a run or hike, and shows exactly that.
struct SendToFriend: View {
    /// The run, and the same one from other devices.
    let copies: [HealthRun]
    let loaded: RunModel.Loaded
    /// Nil when a hike wasn't on a trail that others may see.
    let trail: Trail?
    let races: Set<Double>
    let wrong: Set<Double>
    let friends: FriendsModel
    let format: RunFormat
    @State private var choice: ShareChoice
    @State private var name: String
    /// What was made, and for which wish. It is only sent while it still is
    /// what the switches say.
    @State private var made: Made?
    @State private var problem: FriendsModel.Problem?
    @State private var sending: SendPackage?
    @FocusState private var isTyping: Bool

    private struct Made {
        let wish: FriendsModel.Wish
        /// What this is a part of.
        let original: SharedOuting
        let outing: SharedOuting
        let file: Data
    }

    init(
        copies: [HealthRun], loaded: RunModel.Loaded, trail: Trail?, races: Set<Double>, wrong: Set<Double>, friends: FriendsModel, format: RunFormat
    ) {
        (self.copies, self.loaded, self.trail, self.races, self.wrong) = (copies, loaded, trail, races, wrong)
        (self.friends, self.format) = (friends, format)
        _choice = State(initialValue: friends.book.choice(loaded.analysis.activity))
        _name = State(initialValue: friends.book.me.name)
    }

    private var isHike: Bool { loaded.analysis.activity == .hike }
    /// Whether there is anything a map could show.
    private var hasMap: Bool { isHike ? trail != nil : loaded.hiddenMap != nil }
    /// Somebody has the whole numbers, which would tell what a map leaves out.
    private var isMapLocked: Bool { friends.known(copies)?.hasMap == false }

    private var wish: FriendsModel.Wish {
        var shown = choice
        if !hasMap || isMapLocked { shown.setMap(false) }
        return FriendsModel.Wish(choice: shown, name: name, trail: trail, races: races, wrong: wrong, hadMap: friends.known(copies)?.hasMap)
    }

    /// Nil while something else is worked out.
    private var ready: Made? { made.flatMap { $0.wish == wish && !$0.outing.by.name.isEmpty ? $0 : nil } }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let made { ticket(made.outing) }
            TextField("Your name", text: $name)
                .focused($isTyping)
                .textContentType(.givenName)
                .submitLabel(.done)
                .font(.title3)
                .padding(.horizontal, 14)
                .frame(minHeight: 48)
                .background(Theme.surface, in: .rect(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).stroke(isTyping ? Theme.muted : Theme.lineStrong) }
            VStack(spacing: 0) {
                if hasMap, isMapLocked {
                    locked("map", isHike ? "Trail" : "Map", value: "Sent without", spoken: "Already sent without it")
                } else if hasMap {
                    ShareRow(icon: "map", name: isHike ? "Trail" : "Map", isOn: Binding { choice.map } set: { choice.setMap($0) })
                    ShareRow(icon: "play", name: "Flyover", isOn: Binding { choice.flyover } set: { choice.setFlyover($0) })
                }
                if loaded.analysis.total.averageHeartRate != nil { ShareRow(icon: "heart-pulse", name: "Heart rate", isOn: $choice.heartRate) }
                if let made { hidden(made.outing) }
            }
            if let problem { Figure(icon: "triangle-alert", label: "Problem", value: problem.text) }
            Button { send() } label: { MainCircle(icon: "send", size: 60).opacity(ready == nil ? 0.4 : 1) }
                .buttonStyle(.plain)
                .accessibilityLabel("Send to a friend")
                .frame(maxWidth: .infinity)
        }
        .foregroundStyle(Theme.ink)
        .frame(maxWidth: ShareCard.width)
        .task(id: wish) {
            let wish = wish
            // Not for every letter.
            if wish.name != friends.book.me.name { try? await Task.sleep(for: .milliseconds(300)) }
            guard !Task.isCancelled else { return }
            do throws(FriendsModel.Problem) {
                let new = try await friends.outing(of: copies, loaded, as: wish)
                guard !Task.isCancelled else { return }
                (made, problem) = (new.map { Made(wish: wish, original: $0.original, outing: $0.outing, file: $0.file) }, nil)
            } catch {
                guard !Task.isCancelled else { return }
                (made, problem) = (nil, error)
            }
        }
        .background { SendSheet(package: $sending) }
    }

    private func send() {
        // Nobody knows who it is from without a name.
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { return isTyping = true }
        guard let ready, sending == nil else { return }
        isTyping = false
        let outing = ready.outing
        guard let file = SendPackage.file(ready.file, named: "\(outing.by.name) \(outing.title(format)).\(SharedOuting.fileExtension)") else {
            return problem = .full
        }
        do throws(FriendsModel.Problem) {
            let promise = try friends.promise(copies, as: ready.original)
            sending = SendPackage(items: [file]) { isSent in
                if !isSent { friends.takeBack(promise) }
                SendPackage.remove(file)
            }
        } catch {
            SendPackage.remove(file)
            problem = error
        }
    }

    /// The numbers as a friend gets them.
    private func ticket(_ outing: SharedOuting) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if let outline = outing.outline { RouteView(shape: outline, lineWidth: 2.5).frame(height: 150) }
            if let trail = outing.trail { Text(trail.name).font(Theme.serif(.title2)) }
            HStack(alignment: .lastTextBaseline) {
                BigDistance(meters: outing.meters, format: format, size: 40)
                Spacer(minLength: 8)
                if let date = outing.date { Text(date, format: Theme.date).foregroundStyle(Theme.muted) }
            }
            OutingFigures(outing: outing, format: format)
        }
        .font(.subheadline)
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: .rect(cornerRadius: 16))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ticket")
    }

    /// How much of it stays out of the map and out of the numbers.
    @ViewBuilder private func hidden(_ outing: SharedOuting) -> some View {
        if let all = loaded.analysis.knownDistance, let shown = outing.meters, all - shown >= 50 {
            let away = format.distance(all - shown)
            locked("eye-off", isHike ? "Off the trail" : "Start and finish", value: away, spoken: "\(away), always hidden")
        }
    }

    private func locked(_ icon: String, _ name: String, value: String?, spoken: String) -> some View {
        HStack(spacing: 12) {
            Icon(icon)
            Text(name).font(.title3)
            Spacer(minLength: 8)
            if let value { Text(value).monospacedDigit() }
            Icon("lock", size: 16)
        }
        .foregroundStyle(Theme.muted)
        .frame(minHeight: 52)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(spoken)
        .accessibilityIdentifier("locked")
    }
}

/// How long it took, how high it went and how hard it was.
struct OutingFigures: View {
    let outing: SharedOuting
    let format: RunFormat

    var body: some View {
        HStack(spacing: 0) {
            Figure(icon: "clock", label: "Time", value: format.duration(outing.seconds))
            Spacer(minLength: 8)
            if let climb = outing.climb {
                Figure(icon: "mountain", label: "Climbed", value: format.height(climb))
                Spacer(minLength: 8)
            }
            if let rate = outing.heartRate {
                Figure(icon: "heart-pulse", label: "Heart rate", value: format.heartRate(rate))
            } else if outing.activity == .run, let meters = outing.meters, let pace = format.pace(meters / outing.seconds) {
                Figure(icon: "gauge", label: "Pace", value: pace)
            }
        }
    }
}
