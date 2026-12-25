import MapKit
import RunnerCore
import SwiftUI

/// An Apple map with the app's own lines and markers. It wraps MKMapView,
/// because a SwiftUI map can't move a marker smoothly or draw part of a line.
///
/// Loading a map tells Apple which area is on screen, but never the route.
struct MapCanvas: UIViewRepresentable {
    struct Line: Equatable {
        var places: [RouteTrack.Place]
        var color: Color
        var width: CGFloat = 4.5
        /// Draws only up to this distance from the start of the run, in meters.
        var end: Double?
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
        /// Short text beside the marker.
        var label: String?
    }

    enum Camera: Equatable {
        /// Everything that is drawn. Stays put when lines change afterwards.
        case fit
        case at(latitude: Double, longitude: Double, meters: Double, heading: Double = 0, pitch: Double = 0)
        /// Where the phone is.
        case phone
        /// Wherever the person moved it.
        case free
    }

    var lines: [Line] = []
    var markers: [Marker] = []
    var camera = Camera.fit
    var isSatellite = false
    /// A map that can't be moved lets the page around it scroll.
    var isInteractive = true
    /// What covers the edges. Apple's logo and Legal link must stay visible, so
    /// the map moves them inside.
    var insets = EdgeInsets()
    /// The person moved the map.
    var onMove: () -> Void = {}
    var onTap: ((_ latitude: Double, _ longitude: Double) -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SizedMapView {
        let map = SizedMapView()
        map.delegate = context.coordinator
        map.overrideUserInterfaceStyle = .dark
        map.showsCompass = false
        map.insetsLayoutMarginsFromSafeArea = false
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped))
        tap.delegate = context.coordinator
        map.addGestureRecognizer(tap)
        for move in [UIPanGestureRecognizer(), UIPinchGestureRecognizer(), UIRotationGestureRecognizer()] {
            move.addTarget(context.coordinator, action: #selector(Coordinator.moved))
            move.delegate = context.coordinator
            map.addGestureRecognizer(move)
        }
        return map
    }

    func updateUIView(_ map: SizedMapView, context: Context) {
        context.coordinator.update(map, to: self)
    }

    static func dismantleUIView(_ map: SizedMapView, coordinator: Coordinator) {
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
        private var overlays: [(line: Line, overlay: RouteLine)] = []
        private var pins: [String: MarkerPin] = [:]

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
            let showsPhone = canvas.camera == .phone
            if map.showsUserLocation != showsPhone { map.showsUserLocation = showsPhone }
            if before?.camera != canvas.camera || before?.insets != canvas.insets {
                aim(map, canvas, animated: before != nil && !canvas.camera.isMoving)
            }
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
                let overlay = RouteLine.make(line)
                overlays.append((line, overlay))
                map.addOverlay(overlay, level: .aboveRoads)
            }
            for index in 0..<same where lines[index].end != overlays[index].line.end {
                overlays[index].line = lines[index]
                let overlay = overlays[index].overlay
                overlay.share = overlay.share(upTo: lines[index].end)
                guard let renderer = map.renderer(for: overlay) as? MKPolylineRenderer else { continue }
                renderer.strokeEnd = overlay.share
                renderer.setNeedsDisplay()
            }
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer {
            guard let line = overlay as? RouteLine else { return MKOverlayRenderer(overlay: overlay) }
            let renderer = MKPolylineRenderer(polyline: line)
            renderer.strokeColor = line.color
            renderer.lineWidth = line.width
            renderer.lineCap = .round
            renderer.lineJoin = .round
            renderer.strokeEnd = line.share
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
                    guard pin.marker?.style != marker.style || pin.marker?.label != marker.label else { continue }
                    pin.marker = marker
                    (map.view(for: pin) as? MarkerView)?.show(marker)
                } else {
                    let pin = MarkerPin()
                    pin.coordinate = coordinate
                    pin.marker = marker
                    pins[marker.id] = pin
                    map.addAnnotation(pin)
                }
            }
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: any MKAnnotation) -> MKAnnotationView? {
            guard let pin = annotation as? MarkerPin, let marker = pin.marker else { return nil }
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: "marker") as? MarkerView
                ?? MarkerView(annotation: pin, reuseIdentifier: "marker")
            view.annotation = pin
            view.show(marker)
            return view
        }

        // MARK: Camera

        private func aim(_ map: MKMapView, _ canvas: MapCanvas, animated: Bool) {
            guard map.bounds.width > 0, map.bounds.height > 0 else { return }
            if canvas.camera != .phone, map.userTrackingMode != .none { map.setUserTrackingMode(.none, animated: false) }
            switch canvas.camera {
            case .free:
                break
            case .phone:
                map.setUserTrackingMode(.follow, animated: animated)
            case .at(let latitude, let longitude, let meters, let heading, let pitch):
                let center = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
                let camera = MKMapCamera(
                    lookingAtCenter: center, fromDistance: meters, pitch: pitch, heading: heading
                )
                map.setCamera(camera, animated: animated)
            case .fit:
                let area = overlays.map(\.overlay.boundingMapRect).reduce(MKMapRect.null) { $0.union($1) }
                guard !area.isNull else { return }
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
            let edge = 24.0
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
            let place = map.convert(tap.location(in: map), toCoordinateFrom: map)
            onTap(place.latitude, place.longitude)
        }

        @objc func moved(_ gesture: UIGestureRecognizer) {
            if gesture.state == .began, shown?.isInteractive == true { shown?.onMove() }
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

extension MapCanvas.Camera {
    /// It changes many times a second, so the map shouldn't animate to it.
    fileprivate var isMoving: Bool {
        if case .at = self { return true }
        return false
    }
}

extension MapCanvas.Line {
    fileprivate func isSameLine(as other: Self) -> Bool {
        color == other.color && width == other.width && places == other.places
    }
}

/// A line that knows how far along the run each of its points is.
private final class RouteLine: MKPolyline {
    fileprivate var color = UIColor.white
    fileprivate var width: CGFloat = 1
    /// The part to draw, from 0 to 1.
    fileprivate var share: CGFloat = 1
    private var distances: [Double] = []

    static func make(_ line: MapCanvas.Line) -> RouteLine {
        let places = line.places.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
        let overlay = RouteLine(coordinates: places, count: places.count)
        overlay.color = UIColor(line.color)
        overlay.width = line.width
        overlay.distances = line.places.map(\.distance)
        overlay.share = overlay.share(upTo: line.end)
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
    var marker: MapCanvas.Marker?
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
        icon.tintColor = UIColor(Theme.ink)
        label.font = .systemFont(ofSize: 12, weight: .medium)
        badge.layer.cornerRadius = 6
        badge.addSubview(label)
        [dot, icon, badge].forEach(addSubview)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Not used") }

    func show(_ marker: MapCanvas.Marker) {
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
        dot.frame = bounds
        dot.layer.cornerRadius = size / 2
        dot.backgroundColor = marker.style == .dot ? ink : paper
        dot.layer.borderColor = (marker.style == .dot ? paper : ink).cgColor
        dot.layer.borderWidth = isIcon ? 0 : 3
        icon.isHidden = !isIcon
        icon.frame = bounds.insetBy(dx: 5, dy: 5)

        badge.isHidden = marker.label == nil
        label.text = marker.label
        label.textColor = marker.style == .dot ? paper : ink
        badge.backgroundColor = marker.style == .dot ? ink : paper
        label.sizeToFit()
        label.frame.origin = CGPoint(x: 6, y: 2)
        let width = label.frame.width + 12, height = label.frame.height + 4
        badge.frame = CGRect(x: (size - width) / 2, y: -height - 6, width: width, height: height)
        // Whoever is running today stays on top.
        zPriority = marker.style == .dot ? .max : .defaultUnselected
    }
}
