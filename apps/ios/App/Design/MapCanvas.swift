import MapKit
import RunnerCore
import SwiftUI

/// An Apple map with the app's own lines and markers. It wraps MKMapView,
/// because a SwiftUI map can't move a marker smoothly or draw part of a line.
///
/// Loading a map tells Apple which area is on screen, but never the route.
struct MapCanvas: UIViewRepresentable {
    struct Line: Equatable {
        /// Many parts still draw as one, which keeps a long route fast.
        var parts: [[RouteTrack.Place]]
        var color: Color
        var width: CGFloat
        /// Draws only up to this distance from the start of the run, in meters.
        /// Works for a line of one part.
        var end: Double?

        init(places: [RouteTrack.Place], color: Color, width: CGFloat = 4.5, end: Double? = nil) {
            parts = [places]
            self.color = color
            self.width = width
            self.end = end
        }

        init(parts: [[RouteTrack.Place]], color: Color, width: CGFloat = 4.5) {
            self.parts = parts
            self.color = color
            self.width = width
        }
    }

    struct Marker: Equatable, Identifiable {
        enum Style: Equatable {
            /// A filled dot, for where someone is.
            case dot
            /// A ring, for the start or another run.
            case ring
            /// A small icon, such as a rest or the highest point.
            case icon(String)
        }

        var id: String
        var latitude: Double
        var longitude: Double
        var style: Style
        /// Short text beside the marker. Labels never cover each other.
        var label: String?
        /// Moves it to the right, off another marker at the same place.
        var isAside = false
    }

    enum Camera: Equatable {
        /// Every line, or only `focus`. Stays put when lines change afterwards.
        case fit
        case at(latitude: Double, longitude: Double, meters: Double, heading: Double = 0, pitch: Double = 0)
        /// Wherever the person moved it.
        case free
    }

    var lines: [Line] = []
    var markers: [Marker] = []
    var camera = Camera.fit
    /// `.fit` fits again when this changes.
    var fitKey = 0
    /// The places `.fit` shows. Empty for all lines.
    var focus: [RouteTrack.Place] = []
    var isSatellite = false
    /// A map that can't be moved lets the page around it scroll.
    var isInteractive = true
    /// What covers the edges. Apple's logo and Legal link must stay visible, so
    /// the map moves them inside.
    var insets = EdgeInsets()
    /// The person moved the map.
    var onMove: () -> Void = {}
    /// Where a map that opens as `.free` was left. Without it, it frames the lines.
    var opening: Camera?
    /// The map came to rest after that. Gets the place in the middle of what
    /// isn't covered, and how to look there again.
    var onSettle: ((_ latitude: Double, _ longitude: Double, _ camera: Camera) -> Void)?
    /// `reach` is how many meters from there a finger covers.
    var onTap: ((_ latitude: Double, _ longitude: Double, _ reach: Double) -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SizedMapView {
        let map = SizedMapView()
        map.delegate = context.coordinator
        map.showsCompass = false
        map.insetsLayoutMarginsFromSafeArea = false
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped))
        tap.delegate = context.coordinator
        // Apple's Legal link has to get its own taps.
        tap.cancelsTouchesInView = false
        map.addGestureRecognizer(tap)
        // MapKit zooms in on a double tap and out on a tap with two fingers.
        let doubleTap = UITapGestureRecognizer(), twoFingerTap = UITapGestureRecognizer()
        doubleTap.numberOfTapsRequired = 2
        twoFingerTap.numberOfTouchesRequired = 2
        let moves: [UIGestureRecognizer] = [
            UIPanGestureRecognizer(), UIPinchGestureRecognizer(), UIRotationGestureRecognizer(), doubleTap, twoFingerTap,
        ]
        for move in moves {
            move.addTarget(context.coordinator, action: #selector(Coordinator.moved))
            move.delegate = context.coordinator
            map.addGestureRecognizer(move)
        }
        return map
    }

    func updateUIView(_ map: SizedMapView, context: Context) {
        map.overrideUserInterfaceStyle = Theme.current.isLight ? .light : .dark
        context.coordinator.update(map, to: self)
    }

    static func dismantleUIView(_ map: SizedMapView, coordinator: Coordinator) {
        coordinator.stop()
        map.onResize = nil
        map.delegate = nil
    }

    /// Reports its first size, because a map without one can't fit anything.
    final class SizedMapView: MKMapView {
        var onResize: (() -> Void)?
        private var lastSize = CGSize.zero

        override func layoutSubviews() {
            super.layoutSubviews()
            guard bounds.size != lastSize else { return }
            lastSize = bounds.size
            onResize?()
        }
    }

    @MainActor
    final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        private var shown: MapCanvas?
        private var overlays: [(line: Line, overlay: any MKOverlay)] = []
        private var pins: [String: MarkerPin] = [:]
        private var tags = TagLayout()
        private var hasAimed = false
        /// What the camera was last told to look at. Nil when it wasn't.
        private var aimed: (center: CLLocationCoordinate2D, heading: Double, pitch: Double)?
        /// Meters that the ground is higher than MapKit takes it to be.
        private var lift = 0.0
        private var lastChange = ContinuousClock.now
        /// How often it aimed again since then.
        private var corrections = 0
        private var resting: Task<Void, Never>?
        /// By the person, since the map last came to rest.
        private var wasMoved = false

        func update(_ map: SizedMapView, to canvas: MapCanvas) {
            let before = shown
            shown = canvas
            map.onResize = { [weak self, weak map] in
                guard let self, let map, let shown = self.shown else { return }
                self.aim(map, shown, animated: false)
            }
            if before?.isInteractive != canvas.isInteractive {
                map.isScrollEnabled = canvas.isInteractive
                map.isZoomEnabled = canvas.isInteractive
                map.isRotateEnabled = canvas.isInteractive
                map.isPitchEnabled = canvas.isInteractive
            }
            if before?.isSatellite != canvas.isSatellite {
                map.preferredConfiguration = Self.configuration(isSatellite: canvas.isSatellite)
            }
            if before?.insets != canvas.insets {
                map.layoutMargins = UIEdgeInsets(
                    top: canvas.insets.top, left: canvas.insets.leading,
                    bottom: canvas.insets.bottom, right: canvas.insets.trailing
                )
            }
            draw(canvas.lines, on: map)
            place(canvas.markers, on: map)
            if before?.camera != canvas.camera || before?.insets != canvas.insets || before?.fitKey != canvas.fitKey {
                aim(map, canvas, animated: before != nil && !canvas.camera.isMoving)
                (lastChange, corrections) = (.now, 0)
                waitForRest(map)
            }
            placeLabels(on: map)
        }

        // MARK: Lines

        private func draw(_ lines: [Line], on map: MKMapView) {
            // Lines that didn't change keep their overlay, so nothing flickers.
            var same = 0
            while same < min(lines.count, overlays.count), lines[same].isSameLine(as: overlays[same].line) { same += 1 }
            if same < overlays.count {
                map.removeOverlays(overlays[same...].map(\.overlay))
                overlays.removeSubrange(same...)
            }
            for line in lines[same...] {
                let overlay = Self.overlay(for: line)
                overlays.append((line, overlay))
                map.addOverlay(overlay, level: .aboveRoads)
            }
            for index in 0..<same where lines[index].end != overlays[index].line.end {
                overlays[index].line = lines[index]
                guard let overlay = overlays[index].overlay as? RouteLine else { continue }
                let share = overlay.share(upTo: lines[index].end)
                // Most parts are fully behind or ahead of the runner.
                guard share != overlay.share else { continue }
                overlay.share = share
                guard let renderer = map.renderer(for: overlay) as? MKPolylineRenderer else { continue }
                Self.draw(upTo: share, with: renderer)
                renderer.setNeedsDisplay()
            }
        }

        private static func draw(upTo share: CGFloat, with renderer: MKPolylineRenderer) {
            renderer.strokeEnd = share
            // Even none of a line still leaves its round end.
            renderer.alpha = share > 0 ? 1 : 0
        }

        private static func overlay(for line: Line) -> any MKOverlay {
            guard line.parts.count == 1 else {
                return MKMultiPolyline(line.parts.map { part in
                    let places = part.map(\.coordinate)
                    return MKPolyline(coordinates: places, count: places.count)
                })
            }
            return RouteLine.make(line.parts[0], upTo: line.end)
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer {
            guard let line = overlays.first(where: { $0.overlay === overlay })?.line else {
                return MKOverlayRenderer(overlay: overlay)
            }
            let renderer: MKOverlayPathRenderer
            if let one = overlay as? RouteLine {
                let part = MKPolylineRenderer(polyline: one)
                Self.draw(upTo: one.share, with: part)
                renderer = part
            } else if let many = overlay as? MKMultiPolyline {
                renderer = MKMultiPolylineRenderer(multiPolyline: many)
            } else {
                return MKOverlayRenderer(overlay: overlay)
            }
            renderer.strokeColor = UIColor(line.color)
            renderer.lineWidth = line.width
            renderer.lineCap = .round
            renderer.lineJoin = .round
            return renderer
        }

        // MARK: Markers

        private func place(_ markers: [Marker], on map: MKMapView) {
            let wanted = Set(markers.map(\.id))
            for (id, pin) in pins where !wanted.contains(id) {
                map.removeAnnotation(pin)
                pins[id] = nil
            }
            for marker in markers {
                let coordinate = CLLocationCoordinate2D(latitude: marker.latitude, longitude: marker.longitude)
                if let pin = pins[marker.id] {
                    pin.coordinate = coordinate
                    guard pin.marker?.style != marker.style || pin.marker?.label != marker.label
                        || pin.marker?.isAside != marker.isAside else { continue }
                    pin.show(marker, labelSize: MarkerView.size(ofLabel: marker.label))
                    (map.view(for: pin) as? MarkerView)?.show(pin)
                } else {
                    let pin = MarkerPin()
                    pin.coordinate = coordinate
                    pin.show(marker, labelSize: MarkerView.size(ofLabel: marker.label))
                    pins[marker.id] = pin
                    map.addAnnotation(pin)
                }
            }
        }

        /// Moves labels off each other. Where they are on the screen changes with
        /// the map as well as with the markers.
        private func placeLabels(on map: MKMapView) {
            let labelled = (shown?.markers ?? []).filter { $0.label != nil }
            // The first gets the best place: whoever is running today.
            let ordered = labelled.filter { $0.style == .dot } + labelled.filter { $0.style != .dot }
            let pins = ordered.compactMap { self.pins[$0.id] }
            guard !pins.isEmpty else { return }
            let offsets = tags.offsets(for: pins.map { pin in
                let dot = map.convert(pin.coordinate, toPointTo: map)
                return TagLayout.Tag(
                    x: Double(dot.x), y: Double(dot.y), width: Double(pin.labelSize.width), height: Double(pin.labelSize.height)
                )
            })
            for (pin, offset) in zip(pins, offsets) {
                let new = CGPoint(x: offset.x, y: offset.y)
                guard new != pin.labelOffset else { continue }
                pin.labelOffset = new
                (map.view(for: pin) as? MarkerView)?.placeLabel(of: pin)
            }
        }

        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            guard wasMoved, let shown else { return }
            wasMoved = false
            // What is covered by buttons and text isn't part of the middle.
            let area = mapView.bounds.inset(by: mapView.layoutMargins)
            let middle = mapView.convert(CGPoint(x: area.midX, y: area.midY), toCoordinateFrom: mapView)
            let camera = mapView.camera
            shown.onSettle?(middle.latitude, middle.longitude, .at(
                latitude: camera.centerCoordinate.latitude, longitude: camera.centerCoordinate.longitude,
                meters: camera.centerCoordinateDistance, heading: camera.heading, pitch: camera.pitch
            ))
        }

        // MARK: The height of the ground

        /// Points a camera at a place on the ground.
        ///
        /// A tilted camera of MapKit keeps to the height of the ground where the map
        /// opened. Once the way climbs, it looks past everything by twice as much. It
        /// also measures its distance from there, so a camera that looks straight
        /// down comes too close.
        private func look(at center: CLLocationCoordinate2D, from meters: Double, heading: Double, pitch: Double, on map: MKMapView, animated: Bool) {
            let tilt = pitch * .pi / 180
            map.setCamera(MKMapCamera(
                lookingAtCenter: center.moved(lift * tan(tilt), towards: heading), fromDistance: max(100, meters + lift / cos(tilt)),
                pitch: pitch, heading: heading
            ), animated: animated)
            aimed = (center, heading, pitch)
        }

        /// Compares where the last camera really looks with where it should, and takes
        /// over a share of the difference. Returns how many meters it was off.
        private func learnHeight(from map: MKMapView, share: Double) -> Double {
            guard let aimed, aimed.pitch > 1, !wasMoved else { return 0 }
            let area = map.bounds.inset(by: map.layoutMargins), heading = aimed.heading * .pi / 180
            // This way around, MapKit knows the ground. From a place to the screen it
            // doesn't.
            let seen = MKMapPoint(map.convert(CGPoint(x: area.midX, y: area.midY), toCoordinateFrom: map)), place = MKMapPoint(aimed.center)
            let ahead = ((place.x - seen.x) * sin(heading) - (place.y - seen.y) * cos(heading)) * MKMetersPerMapPointAtLatitude(aimed.center.latitude)
            guard ahead.isFinite, abs(ahead) < 20_000 else { return 0 }
            lift = min(max(lift + share * ahead / tan(aimed.pitch * .pi / 180), -3000), 9000)
            return abs(ahead)
        }

        /// The ground may only be loaded now.
        func mapViewDidFinishRenderingMap(_ mapView: MKMapView, fullyRendered: Bool) { waitForRest(mapView) }

        /// Aims exactly once the camera rests. One task waits for that, because a
        /// replay moves it with every frame.
        private func waitForRest(_ map: MKMapView) {
            guard resting == nil else { return }
            resting = Task { [weak self, weak map] in
                while true {
                    try? await Task.sleep(for: .milliseconds(250))
                    guard !Task.isCancelled, let self, let map else { return }
                    if ContinuousClock.now - lastChange < .milliseconds(400) { continue }
                    guard let canvas = shown, case .at(let latitude, let longitude, let meters, let heading, let pitch) = canvas.camera,
                          corrections < 5, learnHeight(from: map, share: 1) > 8 else { break }
                    corrections += 1
                    look(at: CLLocationCoordinate2D(latitude: latitude, longitude: longitude), from: meters, heading: heading, pitch: pitch, on: map, animated: false)
                }
                self?.resting = nil
            }
        }

        func stop() { resting?.cancel() }

        func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) { placeLabels(on: mapView) }

        func mapView(_ mapView: MKMapView, viewFor annotation: any MKAnnotation) -> MKAnnotationView? {
            guard let pin = annotation as? MarkerPin else { return nil }
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: "marker") as? MarkerView
                ?? MarkerView(annotation: pin, reuseIdentifier: "marker")
            view.annotation = pin
            view.show(pin)
            return view
        }

        // MARK: Camera

        private func aim(_ map: MKMapView, _ canvas: MapCanvas, animated: Bool) {
            guard map.bounds.width > 0, map.bounds.height > 0 else { return }
            var camera = canvas.camera
            // A new map knows nothing about where the last one was.
            if camera == .free, !hasAimed { camera = canvas.opening ?? .fit }
            switch camera {
            case .free:
                aimed = nil
            case .at(let latitude, let longitude, let meters, let heading, let pitch):
                // Little by little, so nothing jumps while a replay climbs a hill.
                _ = learnHeight(from: map, share: 0.2)
                look(at: CLLocationCoordinate2D(latitude: latitude, longitude: longitude), from: meters, heading: heading, pitch: pitch, on: map, animated: animated)
                hasAimed = true
            case .fit:
                aimed = nil
                let focus = canvas.focus.map(\.coordinate)
                let area = focus.isEmpty
                    ? overlays.reduce(MKMapRect.null) { $0.union($1.overlay.boundingMapRect) }
                    : MKPolyline(coordinates: focus, count: focus.count).boundingMapRect
                guard !area.isNull else { return }
                hasAimed = true
                fit(area, inside: canvas.insets, on: map, animated: animated)
            }
        }

        private func fit(_ area: MKMapRect, inside insets: EdgeInsets, on map: MKMapView, animated: Bool) {
            let before = map.camera.copy() as? MKMapCamera
            // Fitting works on a flat map that faces north.
            let flat = MKMapCamera(
                lookingAtCenter: map.centerCoordinate, fromDistance: map.camera.centerCoordinateDistance,
                pitch: 0, heading: 0
            )
            map.setCamera(flat, animated: false)
            // Room for the width of the line and a marker at its end.
            let edge = 12.0
            map.setVisibleMapRect(
                area, edgePadding: UIEdgeInsets(top: edge, left: edge, bottom: edge, right: edge), animated: false
            )
            // MapKit isn't documented to keep inside the layout margins. When it
            // didn't, add them, because adding them twice would shrink the route.
            let first = map.convert(MKMapPoint(x: area.minX, y: area.minY).coordinate, toPointTo: map)
            let last = map.convert(MKMapPoint(x: area.maxX, y: area.maxY).coordinate, toPointTo: map)
            if first.y < insets.top || last.y > map.bounds.height - insets.bottom
                || first.x < insets.leading || last.x > map.bounds.width - insets.trailing {
                map.setVisibleMapRect(
                    area,
                    edgePadding: UIEdgeInsets(
                        top: insets.top + edge, left: insets.leading + edge,
                        bottom: insets.bottom + edge, right: insets.trailing + edge
                    ),
                    animated: false
                )
            }
            guard animated, let before, let after = map.camera.copy() as? MKMapCamera else { return }
            map.setCamera(before, animated: false)
            map.setCamera(after, animated: true)
        }

        // MARK: Touches

        @objc func tapped(_ tap: UITapGestureRecognizer) {
            guard let onTap = shown?.onTap, let map = tap.view as? MKMapView else { return }
            let point = tap.location(in: map)
            // Apple's logo and Legal link sit just above the bottom margin.
            guard point.y < map.bounds.height - map.layoutMargins.bottom - 32 else { return }
            let place = map.convert(point, toCoordinateFrom: map)
            let edge = map.convert(CGPoint(x: point.x + 22, y: point.y), toCoordinateFrom: map)
            onTap(place.latitude, place.longitude, MKMapPoint(place).distance(to: MKMapPoint(edge)))
        }

        @objc func moved(_ gesture: UIGestureRecognizer) {
            // A tap has no beginning. It only reports that it happened.
            guard gesture.state == .began || gesture is UITapGestureRecognizer else { return }
            guard shown?.isInteractive == true else { return }
            wasMoved = true
            shown?.onMove()
        }

        func gestureRecognizer(
            _ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool { true }

        private static func configuration(isSatellite: Bool) -> MKMapConfiguration {
            guard !isSatellite else {
                let hybrid = MKHybridMapConfiguration(elevationStyle: .realistic)
                hybrid.pointOfInterestFilter = .excludingAll
                return hybrid
            }
            let standard = MKStandardMapConfiguration(elevationStyle: .realistic, emphasisStyle: .muted)
            standard.pointOfInterestFilter = .excludingAll
            return standard
        }
    }
}

extension AppStorage where Value == Bool {
    /// Whether maps of runs or hikes show the ground from above. The phone
    /// remembers it. Hikes start with it, because Apple's plain map has few trails.
    init(satelliteFor activity: Activity) { self.init(wrappedValue: activity == .hike, "satellite-\(activity.rawValue)") }
}

extension MapCanvas.Camera {
    /// It changes many times a second, so the map shouldn't animate to it.
    fileprivate var isMoving: Bool {
        if case .at = self { return true }
        return false
    }
}

extension MapCanvas.Line {
    fileprivate func isSameLine(as other: Self) -> Bool {
        color == other.color && width == other.width && parts == other.parts
    }
}

extension RouteTrack.Place {
    fileprivate var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

extension CLLocationCoordinate2D {
    /// Some meters away in a direction, in degrees clockwise from north. For short
    /// ways.
    fileprivate func moved(_ meters: Double, towards heading: Double) -> CLLocationCoordinate2D {
        let angle = heading * .pi / 180, degrees = meters / 111_195
        return CLLocationCoordinate2D(
            latitude: min(max(latitude + degrees * cos(angle), -90), 90), longitude: longitude + degrees * sin(angle) / max(0.01, cos(latitude * .pi / 180))
        )
    }
}

/// A line that knows how far along the run each of its points is.
private final class RouteLine: MKPolyline {
    /// The part to draw, from 0 to 1.
    fileprivate var share: CGFloat = 1
    private var distances: [Double] = []

    static func make(_ part: [RouteTrack.Place], upTo end: Double?) -> RouteLine {
        let places = part.map(\.coordinate)
        let overlay = RouteLine(coordinates: places, count: places.count)
        overlay.distances = part.map(\.distance)
        overlay.share = overlay.share(upTo: end)
        return overlay
    }

    func share(upTo end: Double?) -> CGFloat {
        guard let end, let last = distances.last, end < last else { return 1 }
        guard let next = distances.firstIndex(where: { $0 > end }), next > 0 else { return 0 }
        let from = location(atPointIndex: next - 1), to = location(atPointIndex: next)
        let part = (end - distances[next - 1]) / (distances[next] - distances[next - 1])
        return from + (to - from) * part
    }
}

private final class MarkerPin: MKPointAnnotation {
    private(set) var marker: MapCanvas.Marker?
    private(set) var labelSize = CGSize.zero
    /// From the middle of the marker to the middle of its label.
    var labelOffset = CGPoint.zero

    func show(_ marker: MapCanvas.Marker, labelSize: CGSize) {
        self.marker = marker
        self.labelSize = labelSize
    }
}

private final class MarkerView: MKAnnotationView {
    private let dot = UIView()
    private let icon = UIImageView()
    private let label = UILabel()
    private let badge = UIView()

    override init(annotation: (any MKAnnotation)?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        // The page describes the run; a dot on the map adds nothing for VoiceOver.
        isAccessibilityElement = false
        isUserInteractionEnabled = false
        displayPriority = .required
        collisionMode = .none
        label.font = Self.font
        label.textAlignment = .center
        badge.layer.cornerRadius = 6
        badge.addSubview(label)
        [dot, icon, badge].forEach(addSubview)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Not used") }

    private static let font = UIFont.systemFont(ofSize: 12, weight: .medium)

    /// With the space around the text.
    static func size(ofLabel text: String?) -> CGSize {
        guard let text else { return .zero }
        let size = (text as NSString).size(withAttributes: [.font: font])
        return CGSize(width: size.width.rounded(.up) + 12, height: size.height.rounded(.up) + 4)
    }

    func placeLabel(of pin: MarkerPin) {
        badge.center = CGPoint(x: bounds.midX + pin.labelOffset.x, y: bounds.midY + pin.labelOffset.y)
    }

    func show(_ pin: MarkerPin) {
        guard let marker = pin.marker else { return }
        let ink = UIColor(Theme.ink), paper = UIColor(Theme.paper)
        let isIcon: Bool
        if case .icon(let name) = marker.style {
            isIcon = true
            icon.image = UIImage(named: "Icons/\(name)")
        } else {
            isIcon = false
        }
        let size: CGFloat = isIcon ? 24 : marker.style == .dot ? 18 : 14
        bounds = CGRect(x: 0, y: 0, width: size, height: size)
        centerOffset = CGPoint(x: marker.isAside ? size + 2 : 0, y: 0)
        dot.frame = bounds
        dot.layer.cornerRadius = size / 2
        dot.backgroundColor = marker.style == .dot ? ink : paper
        dot.layer.borderColor = (marker.style == .dot ? paper : ink).cgColor
        dot.layer.borderWidth = isIcon ? 0 : 3
        icon.isHidden = !isIcon
        icon.tintColor = ink
        icon.frame = bounds.insetBy(dx: 5, dy: 5)

        badge.isHidden = marker.label == nil
        label.text = marker.label
        label.textColor = marker.style == .dot ? paper : ink
        badge.backgroundColor = marker.style == .dot ? ink : paper
        badge.bounds = CGRect(origin: .zero, size: pin.labelSize)
        label.frame = badge.bounds
        placeLabel(of: pin)
        // Whoever is running today stays on top.
        zPriority = marker.style == .dot ? .max : .defaultUnselected
    }
}
