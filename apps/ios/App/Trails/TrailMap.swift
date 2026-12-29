@preconcurrency import MapLibre
import OSLog
import RunnerCore
import SwiftUI

/// The offline map of one saved trail. Everything it draws is on the phone, so
/// it works without a signal and tells nobody anything.
struct TrailMap: UIViewRepresentable {
    /// What someone draws. The saved trail isn't shown then.
    struct Drawing: Equatable {
        var line: [RouteTrack.Place] = []
        var stops: [RouteTrack.Place] = []
        /// The recording it comes from.
        var recorded: [[RouteTrack.Place]] = []
        /// Where parts of that are left out.
        var missing: [RouteTrack.Place] = []
    }

    let saved: SavedTrail
    /// Where the phone is.
    var fix: Fix?
    /// The way recorded so far. The trail is dimmer below it.
    var walked: [[RouteTrack.Place]]?
    var drawing: Drawing?
    /// What to frame instead of the trail. Of one place, it shows what is near.
    var framing: [RouteTrack.Place]?
    /// Stays on the phone's place instead of framing the trail.
    var isFollowing = false
    /// A map that can't be moved lets the page around it scroll.
    var isInteractive = true
    /// What covers the edges.
    var insets = EdgeInsets()
    /// The person moved the map.
    var onMove: () -> Void = {}
    /// The map came to rest. Gets the place in its middle.
    var onSettle: ((_ latitude: Double, _ longitude: Double) -> Void)?
    /// `reach` is how many meters from there a finger covers, and `point` is
    /// where on the map it was.
    var onTap: ((_ latitude: Double, _ longitude: Double, _ reach: Double, _ point: CGPoint) -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SizedMapView {
        let map = SizedMapView(frame: .zero, styleJSON: Self.style(for: saved, dimsTrail: walked != nil, hidesTrail: drawing != nil))
        map.delegate = context.coordinator
        map.backgroundColor = UIColor(Theme.paper)
        map.automaticallyAdjustsContentInset = false
        // The credit is beside the map, in the app's own style.
        map.logoView.isHidden = true
        map.attributionButton.isHidden = true
        map.compassView.compassVisibility = .hidden
        // Nothing is saved for further out or closer in.
        map.minimumZoomLevel = 9
        map.maximumZoomLevel = 17
        map.isPitchEnabled = false
        map.isZoomEnabled = isInteractive
        map.isScrollEnabled = isInteractive
        map.isRotateEnabled = isInteractive
        map.isUserInteractionEnabled = isInteractive
        if onTap != nil {
            let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped))
            // Two quick taps zoom in.
            for other in map.gestureRecognizers ?? [] where (other as? UITapGestureRecognizer)?.numberOfTapsRequired == 2 {
                tap.require(toFail: other)
            }
            map.addGestureRecognizer(tap)
        }
        return map
    }

    func updateUIView(_ map: SizedMapView, context: Context) { context.coordinator.update(map, to: self) }

    static func dismantleUIView(_ map: SizedMapView, coordinator: Coordinator) {
        map.onResize = nil
        map.delegate = nil
    }

    static func style(for saved: SavedTrail, dimsTrail: Bool, hidesTrail: Bool = false, theme: AppTheme = Theme.current) -> String {
        guard let file = Bundle.main.url(forResource: "TrailMap", withExtension: "json"), let template = try? Data(contentsOf: file),
              let letters = Bundle.main.url(forResource: "Letters", withExtension: nil),
              let style = try? TrailStyle.json(
                  template, for: saved, fonts: letters, colors: theme.palette.ofMap, dimsTrail: dimsTrail, hidesTrail: hidesTrail
              ) else {
            // Without a style MapLibre would load its own from the web.
            return #"{"version":8,"sources":{},"layers":[]}"#
        }
        return style
    }

    /// Reports its first size, because a map without one can't fit anything.
    final class SizedMapView: MLNMapView {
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
    final class Coordinator: NSObject, @preconcurrency MLNMapViewDelegate {
        private var shown: TrailMap?
        private var pin: MLNPointAnnotation?
        private var walkedSource: MLNShapeSource?
        private var walkedCount = 0
        private var drawn: [String: MLNShapeSource] = [:]
        private var leftOut: [MLNPointAnnotation] = []
        private var isPlaced = false
        /// Stays on the phone, and never includes a place.
        private let log = Logger(subsystem: "com.ensignenterprises.runner", category: "trails")

        func update(_ map: SizedMapView, to new: TrailMap) {
            let before = shown
            shown = new
            map.onResize = { [weak self, weak map] in
                guard let self, let map, let shown = self.shown else { return }
                self.isPlaced = false
                self.aim(map, shown)
            }
            // The style is there before the map has a delegate to tell.
            if let style = map.style { addLines(to: style) }
            showPhone(on: map, new.fix)
            showWalked(new.walked ?? [])
            if let drawing = new.drawing, drawing != before?.drawing {
                show(drawing)
                showMissing(drawing.missing, on: map)
            }
            if before?.isFollowing != new.isFollowing || before?.insets != new.insets || (new.isFollowing && before?.fix != new.fix) {
                aim(map, new)
            }
        }

        private func aim(_ map: MLNMapView, _ new: TrailMap) {
            guard map.bounds.width > 0, map.bounds.height > 0 else { return }
            let animated = isPlaced
            if new.isFollowing, let fix = new.fix {
                let place = CLLocationCoordinate2D(latitude: fix.latitude, longitude: fix.longitude)
                // Someone who zoomed in wants to stay there.
                if animated { map.setCenter(place, animated: true) } else { map.setCenter(place, zoomLevel: 14.5, animated: false) }
                isPlaced = true
            } else if !isPlaced {
                let places = new.framing ?? ([new.saved.trail.places] + new.saved.trail.sidePlaces).flatMap { $0 }
                if places.count == 1 {
                    let place = CLLocationCoordinate2D(latitude: places[0].latitude, longitude: places[0].longitude)
                    map.setCenter(place, zoomLevel: 14, animated: false)
                    isPlaced = true
                    return
                }
                guard let north = places.map(\.latitude).max(), let south = places.map(\.latitude).min(),
                      let east = places.map(\.longitude).max(), let west = places.map(\.longitude).min() else { return }
                let box = MLNCoordinateBounds(
                    sw: CLLocationCoordinate2D(latitude: south, longitude: west), ne: CLLocationCoordinate2D(latitude: north, longitude: east)
                )
                // Room for the width of the line.
                let edges = UIEdgeInsets(
                    top: new.insets.top + 16, left: new.insets.leading + 16,
                    bottom: new.insets.bottom + 16, right: new.insets.trailing + 16
                )
                map.setVisibleCoordinateBounds(box, edgePadding: edges, animated: false, completionHandler: nil)
                isPlaced = true
            }
        }

        private func showPhone(on map: MLNMapView, _ fix: Fix?) {
            guard let fix else { return }
            let place = CLLocationCoordinate2D(latitude: fix.latitude, longitude: fix.longitude)
            if let pin { return pin.coordinate = place }
            let pin = MLNPointAnnotation()
            pin.coordinate = place
            self.pin = pin
            map.addAnnotation(pin)
        }

        /// Every ten places, because each time the whole line is cut up again.
        private func showWalked(_ lines: [[RouteTrack.Place]]) {
            let count = lines.reduce(0) { $0 + $1.count }
            guard let walkedSource, count >= walkedCount + 10 || (walkedCount == 0 && count > 1) else { return }
            walkedCount = count
            walkedSource.shape = MLNMultiPolyline(polylines: lines.filter { $0.count > 1 }.map { line in
                let places = line.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
                return MLNPolyline(coordinates: places, count: UInt(places.count))
            })
        }

        // MARK: MapLibre

        func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) { addLines(to: style) }

        private func addLines(to style: MLNStyle) {
            addWalked(to: style)
            addDrawing(to: style)
        }

        /// The line of the way so far, once, on top of everything else.
        private func addWalked(to style: MLNStyle) {
            guard let walked = shown?.walked, style.source(withIdentifier: "walked") == nil else { return }
            let source = MLNShapeSource(identifier: "walked", shape: nil, options: nil)
            style.addSource(source)
            for (name, color, width) in [("walked-edge", Theme.paper, 9.0), ("walked", Theme.ink, 5.5)] {
                let layer = MLNLineStyleLayer(identifier: name, source: source)
                layer.lineColor = NSExpression(forConstantValue: UIColor(color))
                layer.lineWidth = NSExpression(forConstantValue: width)
                layer.lineCap = NSExpression(forConstantValue: "round")
                layer.lineJoin = NSExpression(forConstantValue: "round")
                style.addLayer(layer)
            }
            walkedSource = source
            walkedCount = 0
            showWalked(walked)
        }

        // MARK: Drawing

        /// The recording, the drawn line and its stops, once and in that order.
        private func addDrawing(to style: MLNStyle) {
            guard let drawing = shown?.drawing, style.source(withIdentifier: "drawn") == nil else { return }
            func source(_ name: String) -> MLNShapeSource {
                let source = MLNShapeSource(identifier: name, shape: nil, options: nil)
                style.addSource(source)
                drawn[name] = source
                return source
            }
            func addLine(_ name: String, _ source: MLNShapeSource, _ color: Color, _ width: Double, dots: Bool = false) {
                let layer = MLNLineStyleLayer(identifier: name, source: source)
                layer.lineColor = NSExpression(forConstantValue: UIColor(color))
                layer.lineWidth = NSExpression(forConstantValue: width)
                layer.lineCap = NSExpression(forConstantValue: "round")
                layer.lineJoin = NSExpression(forConstantValue: "round")
                if dots { layer.lineDashPattern = NSExpression(forConstantValue: [0.1, 2.5]) }
                style.addLayer(layer)
            }
            func addDots(_ name: String, _ source: MLNShapeSource, radius: Double, fill: Color, edge: Color, width: Double) {
                let layer = MLNCircleStyleLayer(identifier: name, source: source)
                layer.circleRadius = NSExpression(forConstantValue: radius)
                layer.circleColor = NSExpression(forConstantValue: UIColor(fill))
                layer.circleStrokeColor = NSExpression(forConstantValue: UIColor(edge))
                layer.circleStrokeWidth = NSExpression(forConstantValue: width)
                style.addLayer(layer)
            }
            let line = source("drawn")
            addLine("drawn-edge", line, Theme.paper, 8)
            addLine("drawn", line, Theme.route, 4.5)
            addLine("recorded", source("recorded"), Theme.muted, 2.5, dots: true)
            addDots("stops", source("stops"), radius: 5, fill: Theme.ink, edge: Theme.paper, width: 2.5)
            addDots("start", source("start"), radius: 6, fill: Theme.paper, edge: Theme.ink, width: 4)
            show(drawing)
        }

        private func show(_ drawing: Drawing) {
            func coordinates(_ places: [RouteTrack.Place]) -> [CLLocationCoordinate2D] {
                places.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
            }
            func lines(_ lines: [[RouteTrack.Place]]) -> MLNShape {
                MLNMultiPolyline(polylines: lines.filter { $0.count > 1 }.map(coordinates).map { MLNPolyline(coordinates: $0, count: UInt($0.count)) })
            }
            func dots(_ places: ArraySlice<RouteTrack.Place>) -> MLNShape? {
                places.isEmpty ? nil : MLNPointCollection(coordinates: coordinates(Array(places)), count: UInt(places.count))
            }
            drawn["drawn"]?.shape = lines([drawing.line])
            drawn["recorded"]?.shape = lines(drawing.recorded)
            drawn["stops"]?.shape = dots(drawing.stops.dropFirst())
            drawn["start"]?.shape = dots(drawing.stops.prefix(1))
        }

        private func showMissing(_ places: [RouteTrack.Place], on map: MLNMapView) {
            map.removeAnnotations(leftOut)
            leftOut = places.map { place in
                let pin = LeftOut()
                pin.coordinate = CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude)
                return pin
            }
            map.addAnnotations(leftOut)
        }

        @objc func tapped(_ tap: UITapGestureRecognizer) {
            guard let map = tap.view as? MLNMapView, let shown else { return }
            let point = tap.location(in: map), place = map.convert(point, toCoordinateFrom: map)
            shown.onTap?(place.latitude, place.longitude, 22 * map.metersPerPoint(atLatitude: place.latitude), point)
        }

        func mapView(_ mapView: MLNMapView, regionDidChangeWith reason: MLNCameraChangeReason, animated: Bool) {
            shown?.onSettle?(mapView.centerCoordinate.latitude, mapView.centerCoordinate.longitude)
        }

        func mapView(_ mapView: MLNMapView, viewFor annotation: any MLNAnnotation) -> MLNAnnotationView? {
            if annotation is LeftOut { return LeftOutMark(reuseIdentifier: "left out") }
            return annotation is MLNPointAnnotation ? PhoneDot(reuseIdentifier: "phone") : nil
        }

        func mapView(_ mapView: MLNMapView, regionWillChangeWith reason: MLNCameraChangeReason, animated: Bool) {
            let touches: MLNCameraChangeReason = [
                .gesturePan, .gesturePinch, .gestureRotate, .gestureZoomIn, .gestureZoomOut, .gestureOneFingerZoom,
            ]
            if !reason.isDisjoint(with: touches) { shown?.onMove() }
        }

        func mapViewDidFailLoadingMap(_ mapView: MLNMapView, withError error: any Error) {
            log.error("The offline map didn't load: \((error as NSError).code)")
        }
    }
}

/// Where a part of a recording isn't in the hike.
private final class LeftOut: MLNPointAnnotation {}

private final class LeftOutMark: MLNAnnotationView {
    override init(reuseIdentifier: String?) {
        super.init(reuseIdentifier: reuseIdentifier)
        frame = CGRect(x: 0, y: 0, width: 28, height: 28)
        backgroundColor = UIColor(Theme.paper)
        layer.cornerRadius = 8
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        let icon = UIImageView(image: UIImage(named: "Icons/eye-off"))
        icon.tintColor = UIColor(Theme.muted)
        icon.frame = bounds.insetBy(dx: 6, dy: 6)
        addSubview(icon)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Not used") }
}

/// The same dot as on the other maps.
private final class PhoneDot: MLNAnnotationView {
    override init(reuseIdentifier: String?) {
        super.init(reuseIdentifier: reuseIdentifier)
        frame = CGRect(x: 0, y: 0, width: 18, height: 18)
        backgroundColor = UIColor(Theme.ink)
        layer.cornerRadius = 9
        layer.borderColor = UIColor(Theme.paper).cgColor
        layer.borderWidth = 3
        isUserInteractionEnabled = false
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Not used") }
}

/// OpenStreetMap's license asks for this wherever its data shows.
struct MapCredit: View {
    var body: some View {
        Text(verbatim: "© OpenStreetMap contributors")
            .font(.caption2)
            .foregroundStyle(Theme.muted)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Theme.paper.opacity(0.8), in: .rect(cornerRadius: 6))
    }
}
