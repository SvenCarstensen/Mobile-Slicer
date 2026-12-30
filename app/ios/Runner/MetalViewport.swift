import Flutter
import UIKit
import UIKit.UIGestureRecognizerSubclass
import MetalKit
import simd

enum CameraNavigationEvent {
    case began(CGPoint?)
    case rebased(CGPoint?)
    case changed(from: CGPoint, to: CGPoint, scale: Float)
    case ended
}

/// Tracks both centroid and span from the same pair of fingers. Once active,
/// the camera owns the entire touch sequence, including a remaining finger.
struct CameraNavigationTracker<TouchID: Hashable> {
    private var previous: [TouchID: CGPoint] = [:]
    private(set) var active = false

    mutating func update(_ points: [TouchID: CGPoint]) -> CameraNavigationEvent? {
        defer { previous = points }
        let current = sample(points)
        if !active {
            guard points.count >= 2 else { return nil }
            active = true
            return .began(current?.center)
        }
        if points.isEmpty {
            active = false
            return .ended
        }
        let oldSample = sample(previous)
        guard let current, let old = oldSample,
              Set(points.keys) == Set(previous.keys) else {
            if current == nil && oldSample == nil { return nil }
            return .rebased(current?.center)
        }
        // Coincident or nearly coincident contacts have no useful zoom ratio.
        let scale = old.span >= 1 && current.span >= 1 ? Float(current.span / old.span) : 1
        return .changed(from: old.center, to: current.center, scale: scale)
    }

    private func sample(_ points: [TouchID: CGPoint]) -> (center: CGPoint, span: CGFloat)? {
        guard points.count == 2 else { return nil }
        let positions = Array(points.values)
        let a = positions[0], b = positions[1]
        return (CGPoint(x: (a.x+b.x)/2, y: (a.y+b.y)/2), hypot(a.x-b.x, a.y-b.y))
    }
}

private final class CameraNavigationGestureRecognizer: UIGestureRecognizer {
    private var tracked = Set<UITouch>()
    private var tracker = CameraNavigationTracker<UITouch>()
    private var pending: [CameraNavigationEvent] = []
    var ownsTouches: Bool { tracker.active }

    func takeEvents() -> [CameraNavigationEvent] {
        defer { pending.removeAll() }
        return pending
    }

    private func update() {
        let points = Dictionary(uniqueKeysWithValues: tracked.map { ($0, $0.location(in: view)) })
        guard let event = tracker.update(points) else {
            if tracked.isEmpty { state = .failed }
            return
        }
        pending.append(event)
        switch event {
        case .began: state = .began
        case .rebased, .changed: state = .changed
        case .ended: state = .ended
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        tracked.formUnion(touches)
        update()
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        update()
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        tracked.subtract(touches)
        update()
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        tracked.subtract(touches)
        if tracked.isEmpty { state = tracker.active ? .cancelled : .failed }
        else { update() }
    }
    override func reset() {
        super.reset()
        tracked.removeAll()
        tracker = CameraNavigationTracker<UITouch>()
        pending.removeAll()
    }
}

final class MetalViewportFactory: NSObject, FlutterPlatformViewFactory {
    let messenger: FlutterBinaryMessenger
    init(messenger: FlutterBinaryMessenger) { self.messenger = messenger }
    func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol { FlutterStandardMessageCodec.sharedInstance() }
    func create(withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?) -> FlutterPlatformView {
        MetalViewport(frame: frame, id: viewId, args: args, messenger: messenger)
    }
}

final class MetalViewport: NSObject, FlutterPlatformView, UIGestureRecognizerDelegate {
    private let metalView: MTKView
    private var language: AppLanguage
    private var renderer: PlateRenderer?
    private let channel: FlutterMethodChannel
    private let orbitPan = UIPanGestureRecognizer()
    private let movePress = UILongPressGestureRecognizer()
    private let cutPress = UILongPressGestureRecognizer()
    private let gizmoPress = UILongPressGestureRecognizer()
    private let cameraNavigation = CameraNavigationGestureRecognizer()
    private var cameraNavigationActive = false
    private var cameraAnchor: SIMD3<Float>?
    private let gizmoView = TransformGizmoView(frame:.zero)
    private var activityObserver: NSObjectProtocol?
    private var movementEnabled = true
    private let paintPress = UILongPressGestureRecognizer()
    private let resetTap = UITapGestureRecognizer()
    private let selectTap = UITapGestureRecognizer()
    private var showingPlateMenu = false
    private var panMoving = false
    private var objectLabels: [String: UILabel] = [:]
    init(frame: CGRect, id: Int64, args: Any?, messenger: FlutterBinaryMessenger) {
        language = AppLanguage(code: (args as? [String: Any])?["language"] as? String)
        metalView = MTKView(frame: frame, device: MTLCreateSystemDefaultDevice())
        channel = FlutterMethodChannel(name: "plate_studio/viewport/\(id)", binaryMessenger: messenger)
        super.init()
        metalView.isOpaque = true
        metalView.clipsToBounds = true
        metalView.isMultipleTouchEnabled = true
        metalView.clearColor = MTLClearColor(red: 0.28, green: 0.29, blue: 0.31, alpha: 1)
        metalView.depthStencilPixelFormat = .depth32Float
        metalView.colorPixelFormat = .bgra8Unorm
        metalView.preferredFramesPerSecond = 30
        metalView.isPaused = true
        metalView.enableSetNeedsDisplay = true
        updateAccessibilityLabel()
        movementEnabled = (args as? [String: Any])?["movementEnabled"] as? Bool ?? false
        do {
            renderer = try PlateRenderer(view: metalView)
            renderer?.update(args as? [String: Any] ?? [:], replaceMesh: true)
            renderer?.onLabels = { [weak self] labels in self?.updateLabels(labels) }
            renderer?.gizmo.enabled = movementEnabled
            renderer?.onGizmo = { [weak self] drawing in
                guard let self else { return }
                self.gizmoView.frame = self.metalView.bounds
                self.gizmoView.drawing = drawing
                self.metalView.bringSubviewToFront(self.gizmoView)
            }
            renderer?.onCutPlane = { [weak self] drawing in
                guard let self else { return }
                self.gizmoView.plane = drawing?.points ?? []
                self.gizmoView.connectors = drawing?.connectors
                if let drawing { self.gizmoView.drawing = drawing.grips }
            }
            metalView.delegate = renderer
        } catch { NSLog("Metal viewport: %@", error.localizedDescription) }
        cameraNavigation.addTarget(self, action: #selector(navigateCamera(_:)))
        cameraNavigation.delegate = self
        metalView.addGestureRecognizer(cameraNavigation)
        cutPress.addTarget(self,action:#selector(adjustCutPlane(_:)))
        cutPress.minimumPressDuration = 0
        cutPress.allowedTouchTypes = [UITouch.TouchType.direct,.stylus].map { NSNumber(value:$0.rawValue) }
        cutPress.delegate = self
        metalView.addGestureRecognizer(cutPress)
        paintPress.addTarget(self,action:#selector(paintModel(_:)))
        paintPress.minimumPressDuration = 0
        paintPress.allowedTouchTypes = [UITouch.TouchType.direct,.stylus].map { NSNumber(value:$0.rawValue) }
        paintPress.delegate = self
        metalView.addGestureRecognizer(paintPress)
        metalView.addSubview(gizmoView)
        gizmoPress.addTarget(self,action:#selector(transformObject(_:)))
        gizmoPress.minimumPressDuration = 0
        gizmoPress.allowedTouchTypes = [UITouch.TouchType.direct, .stylus].map { NSNumber(value:$0.rawValue) }
        gizmoPress.delegate = self
        metalView.addGestureRecognizer(gizmoPress)
        orbitPan.minimumNumberOfTouches = 1
        // Keep the recognizer alive when a second finger joins. Otherwise an
        // in-progress object move could end before navigation cancels it.
        orbitPan.maximumNumberOfTouches = .max
        orbitPan.addTarget(self, action: #selector(pan(_:)))
        orbitPan.delegate = self
        metalView.addGestureRecognizer(orbitPan)
        movePress.addTarget(self, action: #selector(moveObject(_:)))
        movePress.minimumPressDuration = 0.35
        movePress.allowedTouchTypes = [UITouch.TouchType.direct, .stylus].map { NSNumber(value: $0.rawValue) }
        movePress.delegate = self
        metalView.addGestureRecognizer(movePress)
        resetTap.addTarget(self, action: #selector(resetCamera))
        resetTap.numberOfTapsRequired = 2
        resetTap.delegate = self
        metalView.addGestureRecognizer(resetTap)
        selectTap.addTarget(self, action: #selector(selectObject(_:)))
        selectTap.delegate = self
        metalView.addGestureRecognizer(selectTap)
        activityObserver = NotificationCenter.default.addObserver(forName:UIApplication.willResignActiveNotification,object:nil,queue:.main) { [weak self] _ in
            self?.panMoving = false
            self?.cameraNavigation.isEnabled = false
            self?.finishCameraNavigation()
            self?.cameraNavigation.isEnabled = true
            self?.renderer?.cancelPaint(); self?.renderer?.cancelMove(); self?.renderer?.gizmo.cancel(); self?.renderer?.cutPlane.cancel(); self?.metalView.setNeedsDisplay()
        }
        channel.setMethodCallHandler { [weak self] call, result in
            guard let self else { result(nil); return }
            if call.method == "setLanguage" {
                self.language = AppLanguage(code: call.arguments as? String)
                self.updateAccessibilityLabel()
                result(nil)
                return
            }
            guard let renderer = self.renderer else {
                result(FlutterError(code: "metal_unavailable", message: self.language.text("viewport_unavailable"), details: nil))
                return
            }
            switch call.method {
            case "setMesh": renderer.update(call.arguments as? [String: Any] ?? [:], replaceMesh: true)
            case "setPaintAnnotations": renderer.updatePaintAnnotations(call.arguments as? [String: Any] ?? [:])
            case "setTransform": renderer.update(call.arguments as? [String: Any] ?? [:], replaceMesh: false)
            case "setSelection":
                let selection = call.arguments as? [String: Any]
                renderer.gizmo.cancel();renderer.cancelPaint();renderer.cutPlane.configure(nil)
                if let active = (selection?["activePlate"] as? NSNumber)?.intValue {
                    renderer.activePlate = min(max(0, active), max(0, renderer.plateCount - 1))
                }
                renderer.selected = selection?["selected"] as? String
                renderer.selectedIds = Set(selection?["selectedIds"] as? [String] ?? [])
            case "setPlateStates": renderer.updatePlateStates(call.arguments)
            case "setFilamentColors": renderer.updateFilamentColors(call.arguments)
            case "setCutPlane": renderer.cutPlane.configure(call.arguments);renderer.cancelMove();renderer.gizmo.cancel()
            case "setPainting": renderer.configurePainting(call.arguments as? [String:Any] ?? [:])
            case "setShowLabels": renderer.showLabels = call.arguments as? Bool ?? false
            case "setGizmoTool": renderer.gizmo.tool = GizmoTool(rawValue:call.arguments as? String ?? "none") ?? .none
            case "setMovementEnabled":
                self.movementEnabled = call.arguments as? Bool ?? false
                renderer.gizmo.enabled = self.movementEnabled
                if !self.movementEnabled { renderer.cancelMove();renderer.cancelPaint() }
            case "resetCamera": renderer.cancelPaint();renderer.cancelMove(); renderer.gizmo.cancel(); renderer.cutPlane.cancel(); renderer.resetCamera()
            case "setCamera": renderer.cancelPaint();renderer.cancelMove(); renderer.gizmo.cancel(); renderer.cutPlane.cancel(); renderer.setCamera(call.arguments as? String ?? "iso")
            case "redraw": break
            default: result(FlutterMethodNotImplemented); return
            }
            self.metalView.setNeedsDisplay(); result(nil)
        }
    }
    private func updateAccessibilityLabel() {
        metalView.accessibilityLabel = language.text("viewport_accessibility")
        metalView.accessibilityLanguage = language.rawValue
    }

    func view() -> UIView { metalView }
    private func updateLabels(_ projections: [ObjectLabelProjection]) {
        let visible = Set(projections.map { $0.id })
        for id in Array(objectLabels.keys) where !visible.contains(id) {
            objectLabels.removeValue(forKey: id)?.removeFromSuperview()
        }
        for projection in projections {
            let label: UILabel
            if let existing = objectLabels[projection.id] { label = existing }
            else {
                label = UILabel()
                label.font = UIFont.preferredFont(forTextStyle: .caption1)
                label.adjustsFontForContentSizeCategory = true
                label.textColor = .white
                label.backgroundColor = UIColor.black.withAlphaComponent(0.6)
                label.textAlignment = .center
                label.numberOfLines = 1
                label.lineBreakMode = .byTruncatingMiddle
                label.layer.cornerRadius = 4
                label.clipsToBounds = true
                label.isUserInteractionEnabled = false
                label.accessibilityIdentifier = "plate-object-label-\(projection.id)"
                objectLabels[projection.id] = label
                metalView.addSubview(label)
            }
            label.text = projection.name
            label.layer.borderWidth = projection.selected ? 2 : 0
            label.layer.borderColor = UIColor(red: 0, green: 0.68, blue: 0.26, alpha: 1).cgColor
            let textSize = label.sizeThatFits(CGSize(width: min(224, metalView.bounds.width-16), height: 100))
            let size = CGSize(width: min(metalView.bounds.width, textSize.width+16), height: max(28, textSize.height+8))
            let origin = CGPoint(x: min(max(0, projection.point.x-size.width/2), metalView.bounds.width-size.width),
                                 y: min(max(0, projection.point.y-size.height/2), metalView.bounds.height-size.height))
            label.frame = CGRect(origin: origin, size: size)
            metalView.bringSubviewToFront(label)
        }
    }
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === cameraNavigation { return true }
        if cameraOwnsTouches || gestureRecognizer.numberOfTouches > 1 { return false }
        if gestureRecognizer === orbitPan && renderer?.paintTool != "none" { return false }
        if gestureRecognizer === resetTap {
            guard renderer?.cutPlane.state == nil, renderer?.paintTool == "none" else { return false }
            let loc = gestureRecognizer.location(in: metalView)
            if renderer?.pickPlateAction(loc, size: metalView.bounds.size, enabledOnly: false) != nil { return false }
            return renderer?.pick(loc, size: metalView.bounds.size) == nil
        }
        if gestureRecognizer === cutPress {
            return renderer?.cutPlane.grips.enabled == true && renderer?.cutPlaneLayout(size:metalView.bounds.size)?.hit(gestureRecognizer.location(in:metalView)) == true
        }
        if renderer?.cutPlane.state != nil && gestureRecognizer !== orbitPan { return false }
        if gestureRecognizer === paintPress { return movementEnabled && renderer?.paintTool != "none" }
        if renderer?.paintTool != "none", gestureRecognizer === movePress || gestureRecognizer === gizmoPress { return false }
        if gestureRecognizer === gizmoPress {
            return movementEnabled && renderer?.gizmoLayout(size:metalView.bounds.size)?.hit(gestureRecognizer.location(in:metalView)) != nil
        }
        return gestureRecognizer !== movePress || movementEnabled
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if gestureRecognizer === cameraNavigation { return true }
        if cameraOwnsTouches { return false }
        if renderer?.cutPlane.state != nil {
            let hit = renderer?.cutPlaneLayout(size:metalView.bounds.size)?.hit(touch.location(in:metalView)) == true
            if gestureRecognizer === cutPress { return renderer?.cutPlane.grips.enabled == true && hit }
            return gestureRecognizer === orbitPan && !hit
        }
        if gestureRecognizer === cutPress { return false }
        if gestureRecognizer === paintPress { return movementEnabled && renderer?.paintTool != "none" }
        if renderer?.paintTool != "none" { return false }
        let hit = renderer?.gizmoLayout(size:metalView.bounds.size)?.hit(touch.location(in:metalView)) != nil
        return gestureRecognizer === gizmoPress ? movementEnabled && hit : !hit
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        // The second finger must be able to claim the gesture even if a
        // single-finger edit or orbit has already begun.
        if gestureRecognizer === cameraNavigation {
            return singleTouchRecognizers.contains { $0 === other }
        }
        if other === cameraNavigation {
            return singleTouchRecognizers.contains { $0 === gestureRecognizer }
        }
        // A normal pan orbits immediately. Once the hold has begun, its movement
        // belongs to the object instead; the pan handler then ignores it.
        return (gestureRecognizer === movePress && other === orbitPan) ||
        (gestureRecognizer === orbitPan && other === movePress)
    }
    @objc private func pan(_ g: UIPanGestureRecognizer) {
        guard let renderer, !cameraOwnsTouches, g.numberOfTouches <= 1, renderer.paintTool == "none" else { return }
        let point = g.location(in: metalView), size = metalView.bounds.size
        switch g.state {
        case .began:
            panMoving = false
            if movementEnabled, renderer.cutPlane.state == nil, renderer.paintTool == "none",
               renderer.move == nil, renderer.gizmo.drag == nil, !showingPlateMenu,
               renderer.isSelectedObjectAt(point, size: size),
               let id = renderer.beginMove(point, size: size) {
                panMoving = true
                channel.invokeMethod("moveStarted", arguments: id)
            } else if renderer.move == nil && renderer.gizmo.drag == nil && renderer.cutPlane.grips.drag == nil && renderer.cutPlane.connectors.drag == nil && !showingPlateMenu {
                let delta = g.translation(in: metalView)
                renderer.orbit(dx: Float(delta.x), dy: Float(delta.y))
            }
            g.setTranslation(.zero, in: metalView)
        case .changed:
            if panMoving {
                renderer.updateMove(point, size: size)
            } else if renderer.move == nil && renderer.gizmo.drag == nil && renderer.cutPlane.grips.drag == nil && renderer.cutPlane.connectors.drag == nil && !showingPlateMenu {
                let delta = g.translation(in: metalView)
                renderer.orbit(dx: Float(delta.x), dy: Float(delta.y))
            }
            g.setTranslation(.zero, in: metalView)
        case .ended:
            if panMoving {
                panMoving = false
                commitMove(at: point, size: size)
            }
        case .cancelled, .failed:
            if panMoving {
                panMoving = false
                renderer.cancelMove()
            }
        default: break
        }
        metalView.setNeedsDisplay()
    }
    private func commitMove(at point: CGPoint, size: CGSize) {
        guard let renderer else { return }
        renderer.updateMove(point, size: size)
        if let move = renderer.move, simd_length_squared(move.offset) > 0.00000001 {
            // Keep the GPU preview until Dart replaces the mesh. No vertex
            // buffers or undo snapshots are rebuilt during the gesture.
            channel.invokeMethod("moveObject", arguments: [
                "id": move.id, "dx": Double(move.offset.x),
                "dy": Double(-move.offset.z), "revision": move.revision
            ]) { [weak self] accepted in
                guard let self, self.renderer?.move?.token == move.token else { return }
                if accepted as? Bool != true {
                    self.renderer?.cancelMove(); self.metalView.setNeedsDisplay()
                }
            }
        } else { renderer.cancelMove() }
    }
    private var singleTouchRecognizers: [UIGestureRecognizer] {
        [orbitPan, movePress, cutPress, gizmoPress, paintPress, resetTap, selectTap]
    }
    private var cameraOwnsTouches: Bool { cameraNavigationActive || cameraNavigation.ownsTouches }
    @objc private func navigateCamera(_ gesture: CameraNavigationGestureRecognizer) {
        for event in gesture.takeEvents() { applyCameraNavigation(event) }
        if gesture.state == .cancelled || gesture.state == .failed { finishCameraNavigation() }
    }
    func applyCameraNavigation(_ event: CameraNavigationEvent) {
        guard let renderer else { return }
        let size = metalView.bounds.size
        switch event {
        case .began(let point):
            cameraNavigationActive = true
            panMoving = false
            showingPlateMenu = false
            renderer.cancelPaint(); renderer.cancelMove(); renderer.gizmo.cancel(); renderer.cutPlane.cancel()
            // Until the last finger is lifted, a camera gesture cannot become
            // a new single-finger edit, tap, or orbit.
            for recognizer in singleTouchRecognizers { recognizer.isEnabled = false }
            cameraAnchor = renderer.paintTool == "none" ? point.flatMap { renderer.panAnchor($0, size: size) } : nil
        case .rebased(let point):
            guard cameraNavigationActive else { return }
            cameraAnchor = renderer.paintTool == "none" ? point.flatMap { renderer.panAnchor($0, size: size) } : nil
        case .changed(let from, let to, let scale):
            guard cameraNavigationActive else { return }
            if renderer.paintTool == "none" {
                renderer.navigate(from: from, to: to, size: size, factor: scale, anchor: cameraAnchor)
            } else {
                // In Paint, one finger paints and two fingers orbit to reveal
                // the other sides of the object, as before.
                if from != to { renderer.orbit(dx: Float(to.x-from.x), dy: Float(to.y-from.y)) }
                renderer.zoom(scale)
                renderer.computeProjectionView(aspect: Float(size.width/size.height))
            }
        case .ended:
            finishCameraNavigation()
        }
        metalView.setNeedsDisplay()
    }
    private func finishCameraNavigation() {
        guard cameraNavigationActive else { return }
        cameraNavigationActive = false
        cameraAnchor = nil
        for recognizer in singleTouchRecognizers { recognizer.isEnabled = true }
    }
    @objc private func selectObject(_ gesture: UITapGestureRecognizer) {
        guard !cameraOwnsTouches, let renderer, renderer.cutPlane.state == nil, renderer.paintTool == "none" else { return }
        let point = gesture.location(in: metalView), size = metalView.bounds.size
        if let actionHit = renderer.pickPlateAction(point, size: size, enabledOnly: true) {
            channel.invokeMethod("plateAction", arguments: ["plate": actionHit.plate, "action": actionHit.action])
            return
        }
        if let hit = renderer.pick(point, size: size) {
            let prevPlate = renderer.activePlate
            renderer.activePlate = hit.plate
            renderer.selected = hit.id
            if !renderer.selectedIds.contains(hit.id) { renderer.selectedIds = [hit.id] }
            metalView.setNeedsDisplay()
            if hit.plate != prevPlate {
                channel.invokeMethod("selectPlate", arguments: ["plate": hit.plate, "objectId": hit.id])
            } else {
                channel.invokeMethod("selected", arguments: hit.id)
            }
        } else if let plate = renderer.pickPlate(point, size: size), plate != renderer.activePlate {
            renderer.activePlate = plate
            renderer.selected = nil
            renderer.selectedIds = []
            metalView.setNeedsDisplay()
            channel.invokeMethod("selectPlate", arguments: ["plate": plate])
        }
    }
    @objc private func paintModel(_ gesture: UILongPressGestureRecognizer) {
        guard !cameraOwnsTouches, gesture.numberOfTouches <= 1, let renderer else { return }
        let point=gesture.location(in:metalView), size=metalView.bounds.size
        switch gesture.state {
        case .began: renderer.beginPaint(point,size:size)
        case .changed: renderer.continuePaint(point,size:size)
        case .ended:
            renderer.continuePaint(point,size:size)
            if let stroke=renderer.paintStroke {
                let method: String
                var args: [String: Any] = [
                    "id": stroke.id, "tool": stroke.tool, "value": stroke.value, "revision": stroke.revision
                ]
                if let seed = stroke.seed {
                    method = "paintRegion"
                    args["facet"] = seed
                    args["configuration"] = stroke.configuration
                } else {
                    method = "paintFaces"
                    args["faces"] = stroke.faces.sorted()
                }
                channel.invokeMethod(method,arguments:args) { [weak self] accepted in
                    if accepted as? Bool != true, self?.renderer?.paintStroke?.token == stroke.token {self?.renderer?.cancelPaint();self?.metalView.setNeedsDisplay()}
                }
            }
        case .cancelled,.failed: renderer.cancelPaint()
        default: break
        }
        metalView.setNeedsDisplay()
    }
    @objc private func adjustCutPlane(_ gesture: UILongPressGestureRecognizer) {
        guard !cameraOwnsTouches, gesture.numberOfTouches <= 1, let renderer else { return }
        let point = gesture.location(in:metalView), cut = renderer.cutPlane
        if cut.connectors.interactive {
            switch gesture.state {
            case .began:
                if let drawing=renderer.cutPlaneLayout(size:metalView.bounds.size)?.connectors,
                   cut.connectors.begin(point,drawing:drawing) { UISelectionFeedbackGenerator().selectionChanged() }
            case .changed: cut.connectors.update(point)
            case .ended:
                cut.connectors.update(point)
                if let (token,args)=cut.connectors.finish() {
                    channel.invokeMethod("cutConnectorChanged",arguments:args) { [weak self] accepted in
                        guard let self, self.renderer?.cutPlane.connectors.drag?.token == token else { return }
                        if accepted as? Bool != true {self.renderer?.cutPlane.cancel();self.metalView.setNeedsDisplay()}
                    }
                }
            case .cancelled,.failed: cut.cancel()
            default: break
            }
            metalView.setNeedsDisplay();return
        }
        switch gesture.state {
        case .began:
            if let layout = renderer.cutPlaneLayout(size:metalView.bounds.size)?.grips,
               cut.grips.begin(point,layout:layout) { UISelectionFeedbackGenerator().selectionChanged() }
        case .changed: cut.grips.update(point)
        case .ended:
            cut.grips.update(point)
            if let drag = cut.grips.finish(), let args = cut.message() {
                channel.invokeMethod("cutPlaneChanged",arguments:args) { [weak self] accepted in
                    guard let self, self.renderer?.cutPlane.grips.drag?.token == drag.token else { return }
                    if accepted as? Bool != true { self.renderer?.cutPlane.cancel(); self.metalView.setNeedsDisplay() }
                }
            }
        case .cancelled, .failed: cut.cancel()
        default: break
        }
        metalView.setNeedsDisplay()
    }
    @objc private func transformObject(_ gesture: UILongPressGestureRecognizer) {
        guard !cameraOwnsTouches, gesture.numberOfTouches <= 1, let renderer else { return }
        let point = gesture.location(in:metalView)
        switch gesture.state {
        case .began:
            if movementEnabled, let drawing = renderer.gizmoLayout(size:metalView.bounds.size), renderer.gizmo.begin(point,layout:drawing) {
                renderer.cancelMove(); UISelectionFeedbackGenerator().selectionChanged()
            }
        case .changed: renderer.gizmo.update(point)
        case .ended:
            renderer.gizmo.update(point)
            if let drag = renderer.gizmo.finish() {
                channel.invokeMethod("transformObject",arguments:["id":drag.target.id,"ids":drag.target.ids.sorted(),"revision":drag.target.revision,"tool":drag.tool.rawValue,"delta":drag.delta]) { [weak self] accepted in
                    guard let self, self.renderer?.gizmo.drag?.token == drag.token else { return }
                    if accepted as? Bool != true { self.renderer?.gizmo.cancel(); self.metalView.setNeedsDisplay() }
                }
            }
        case .cancelled, .failed: renderer.gizmo.cancel()
        default: break
        }
        metalView.setNeedsDisplay()
    }
    @objc private func moveObject(_ gesture: UILongPressGestureRecognizer) {
        guard !cameraOwnsTouches, gesture.numberOfTouches <= 1, let renderer else { return }
        let point = gesture.location(in: metalView), size = metalView.bounds.size
        switch gesture.state {
        case .began:
            showingPlateMenu = false
            if movementEnabled, let id = renderer.beginMove(point, size: size) {
                channel.invokeMethod("moveStarted", arguments: id)
                UISelectionFeedbackGenerator().selectionChanged()
            } else if movementEnabled, renderer.move == nil, renderer.isOnBed(point, size: size) {
                showingPlateMenu = true
                channel.invokeMethod("plateContextMenu", arguments: ["x": Double(point.x), "y": Double(point.y)])
            }
        case .changed:
            renderer.updateMove(point, size: size)
        case .ended:
            if showingPlateMenu { showingPlateMenu = false; break }
            commitMove(at: point, size: size)
        case .cancelled, .failed:
            showingPlateMenu = false
            renderer.cancelMove()
        default: break
        }
        metalView.setNeedsDisplay()
    }
    @objc private func resetCamera() {
        guard !cameraOwnsTouches else { return }
        renderer?.cancelMove(); renderer?.gizmo.cancel(); renderer?.cutPlane.cancel(); renderer?.resetCamera(); metalView.setNeedsDisplay()
    }
    deinit {
        if let activityObserver { NotificationCenter.default.removeObserver(activityObserver) }
        channel.setMethodCallHandler(nil)
    }
}

private struct MeshVertex { var position: SIMD4<Float>; var normal: SIMD4<Float>; var tint = SIMD4<Float>(repeating:0) }
private struct IconVertex { var position: SIMD4<Float>; var uvAlpha: SIMD4<Float> }
private struct SceneUniforms { var projectionView: simd_float4x4; var model: simd_float4x4; var color: SIMD4<Float>; var cutPlane = SIMD4<Float>(repeating:0); var cutOptions = SIMD4<Float>(repeating:0) }
struct PlateIconState: Equatable {
    var locked = false
    var canRemove = false
    var canOrient = false
    var canArrange = false
    var canLock = true
    var canSettings = true
}
struct PlateActionHit: Equatable { let plate: Int; let action: String }
private enum RendererError: Error { case unavailable }
struct MeshHit { let id: String; let point: SIMD3<Float>; var facet: Int = 0; var plate: Int = 0 }
struct PaintStroke {
    let token = UUID()
    let id: String
    let revision: Int
    let tool: String
    let value: Int
    let configuration: Int
    let seed: Int?
    var faces: Set<Int> = []
}
struct ObjectMove {
    let token = UUID()
    let id: String
    let ids: Set<String>
    let revision: Int
    let anchor: SIMD3<Float>
    var offset = SIMD3<Float>.zero
}
struct ObjectLabelProjection {
    let id: String
    let name: String
    let point: CGPoint
    let depth: Float
    let selected: Bool
}
struct PlateControlProjection {
    let plate: Int
    let active: Bool
    let matrix: [Float]
    let corners: [CGPoint]
    let anchor: CGPoint
    let minIconAxis: Float
}
private struct ObjectLabelAnchor {
    let id: String
    let name: String
    let plate: Int
    let point: SIMD3<Float>
}

final class PlateRenderer: NSObject, MTKViewDelegate {
    let device: MTLDevice
    let queue: MTLCommandQueue
    // A binary STL uses an 84-byte header and 50 bytes per triangle.
    static let maxMeshTriangles = (100 * 1024 * 1024 - 84) / 50
    private static let meshTriangleBytes = 9 * MemoryLayout<Float>.stride

    let pipeline: MTLRenderPipelineState
    let meshPipeline: MTLRenderPipelineState
    let iconPipeline: MTLRenderPipelineState
    let depth: MTLDepthStencilState
    let iconDepth: MTLDepthStencilState
    let iconSampler: MTLSamplerState?
    let iconTexture: MTLTexture?
    var bedShape = [SIMD2<Float>]()
    var bedCount = 0
    var meshBuffer: MTLBuffer?, bedBuffer: MTLBuffer?, gridBuffer: MTLBuffer?
    var meshCount = 0, gridCount = 0
    private var meshTintBuffer: MTLBuffer?
    private var tintedMeshFaces = IndexSet()
    private var lastTintDraw: MTLCommandBuffer?
    var ranges: [[String:Any]] = []
    var selected: String?
    var selectedIds: Set<String> = []
    var showLabels = false
    var onLabels: (([ObjectLabelProjection]) -> Void)?
    let cutPlane = CutPlaneGizmo()
    var onCutPlane: ((CutPlaneDrawing?) -> Void)?
    let gizmo = TransformGizmo()
    var onGizmo: ((GizmoLayout?) -> Void)?
    private var labelAnchors: [ObjectLabelAnchor] = []
    var move: ObjectMove?
    var revision = 0
    var lastProjection = matrix_identity_float4x4
    var scale: Float = 1, rotation: Float = 0, bed: Float = 256, bedDepth: Float = 256
    var plateCount = 1, activePlate = 0
    var plateStates: [PlateIconState] = []
    var yaw: Float = 0.65, pitch: Float = 0.75, distance: Float = 450
    private var cameraInitialized = false
    private(set) var cameraOffset = SIMD3<Float>.zero
    private let projectionYScale: Float = 1/tan(0.65/2)
    var modelHeight: Float = 0

    init(view: MTKView) throws {
        guard let device = view.device, let queue = device.makeCommandQueue() else { throw RendererError.unavailable }
        self.device = device; self.queue = queue
        let source = """
        #include <metal_stdlib>
        using namespace metal;
        struct V { float4 position; float4 normal; float4 tint; };
        struct IV { float4 position; float4 uvAlpha; };
        struct U { float4x4 projectionView; float4x4 model; float4 color; float4 cutPlane; float4 cutOptions; };
        struct Out { float4 position [[position]]; float3 normal; float4 color; float cutDistance; float cutEnabled; };
        struct IconOut { float4 position [[position]]; float2 uv; float alpha; };
        Out sceneVertex(float4 position, float3 normal, float4 tint, constant U& u) {
            Out o; float4 world = u.model * position; o.position = u.projectionView * world; o.cutDistance = dot(u.cutPlane,world); o.cutEnabled = u.cutOptions.x;
            float3x3 normals = float3x3(cross(u.model[1].xyz,u.model[2].xyz), cross(u.model[2].xyz,u.model[0].xyz), cross(u.model[0].xyz,u.model[1].xyz));
            o.normal = normals * normal; o.color = tint.a > 0 ? tint : u.color; return o;
        }
        vertex Out vertexMain(uint id [[vertex_id]], const device V* vertices [[buffer(0)]], constant U& u [[buffer(1)]]) {
            return sceneVertex(vertices[id].position, vertices[id].normal.xyz, vertices[id].tint, u);
        }
        vertex Out meshVertex(uint id [[vertex_id]], const device packed_float3* positions [[buffer(0)]],
                              constant U& u [[buffer(1)]], const device float4* tints [[buffer(2)]]) {
            uint face = id / 3, start = face * 3;
            float3 a = float3(positions[start]), b = float3(positions[start+1]), c = float3(positions[start+2]);
            float3 n = cross(b-a, c-a);
            float lengthSquared = dot(n,n);
            float3 normal = lengthSquared > 1e-12 && isfinite(lengthSquared) ? n * rsqrt(lengthSquared) : float3(0,0,1);
            float3 position = float3(positions[id]);
            float4 tint = u.cutOptions.y > 0.5 ? tints[face] : float4(0);
            return sceneVertex(float4(position.x,position.z,-position.y,1), float3(normal.x,normal.z,-normal.y), tint, u);
        }
        fragment float4 fragmentMain(Out in [[stage_in]], bool front [[front_facing]]) {
            float3 n = normalize(in.normal); if(!front) n = -n;
            float light = 0.40 + 0.60 * max(dot(n, normalize(float3(-0.4,0.9,0.5))), 0.0);
            float3 color = in.color.rgb;
            if(in.cutEnabled > 0.5) {
                color = in.cutDistance >= 0 ? float3(0.25,0.6,1) : float3(1,0.55,0.2);
                float width = max(fwidth(in.cutDistance)*1.3,0.06);
                color = mix(float3(1,0.9,0.2),color,smoothstep(width,width*1.6,abs(in.cutDistance)));
            }
            return float4(color * light, in.color.a);
        }
        vertex IconOut iconVertex(uint id [[vertex_id]], const device IV* vertices [[buffer(0)]], constant float4x4& pv [[buffer(1)]]) {
            IconOut o;
            o.position = pv * vertices[id].position;
            o.uv = vertices[id].uvAlpha.xy;
            o.alpha = vertices[id].uvAlpha.z;
            return o;
        }
        fragment float4 iconFragment(IconOut in [[stage_in]], texture2d<float> tex [[texture(0)]], sampler samp [[sampler(0)]]) {
            float4 c = tex.sample(samp, in.uv);
            if (c.a < 0.01) discard_fragment();
            return float4(c.rgb, c.a * in.alpha);
        }
        """
        let library = try device.makeLibrary(source: source, options: nil)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "vertexMain")
        descriptor.fragmentFunction = library.makeFunction(name: "fragmentMain")
        descriptor.colorAttachments[0].pixelFormat = view.colorPixelFormat
        descriptor.depthAttachmentPixelFormat = view.depthStencilPixelFormat
        pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        descriptor.vertexFunction = library.makeFunction(name: "meshVertex")
        meshPipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        let iconDesc = MTLRenderPipelineDescriptor()
        iconDesc.vertexFunction = library.makeFunction(name: "iconVertex")
        iconDesc.fragmentFunction = library.makeFunction(name: "iconFragment")
        iconDesc.colorAttachments[0].pixelFormat = view.colorPixelFormat
        iconDesc.colorAttachments[0].isBlendingEnabled = true
        iconDesc.colorAttachments[0].rgbBlendOperation = .add
        iconDesc.colorAttachments[0].alphaBlendOperation = .add
        iconDesc.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
        iconDesc.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        iconDesc.colorAttachments[0].sourceAlphaBlendFactor = .one
        iconDesc.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        iconDesc.depthAttachmentPixelFormat = view.depthStencilPixelFormat
        iconPipeline = try device.makeRenderPipelineState(descriptor: iconDesc)
        let depthDescriptor = MTLDepthStencilDescriptor(); depthDescriptor.depthCompareFunction = .lessEqual; depthDescriptor.isDepthWriteEnabled = true
        guard let depth = device.makeDepthStencilState(descriptor: depthDescriptor) else { throw RendererError.unavailable }
        self.depth = depth
        let iconDepthDesc = MTLDepthStencilDescriptor(); iconDepthDesc.depthCompareFunction = .lessEqual; iconDepthDesc.isDepthWriteEnabled = false
        guard let iconDepth = device.makeDepthStencilState(descriptor: iconDepthDesc) else { throw RendererError.unavailable }
        self.iconDepth = iconDepth
        let sampDesc = MTLSamplerDescriptor()
        sampDesc.minFilter = .linear; sampDesc.magFilter = .linear; sampDesc.mipFilter = .linear
        sampDesc.maxAnisotropy = 8; sampDesc.sAddressMode = .clampToEdge; sampDesc.tAddressMode = .clampToEdge
        iconSampler = device.makeSamplerState(descriptor: sampDesc)
        #if STORE_CLIENT
        iconTexture = nil
        #else
        iconTexture = PlateRenderer.loadIconAtlasTexture(device: device)
        #endif
        super.init(); rebuildBed()
    }
    #if !STORE_CLIENT
    private static func loadIconAtlasTexture(device: MTLDevice) -> MTLTexture? {
        let key = FlutterDartProject.lookupKey(forAsset: "assets/icons/plate/plate_icons_atlas.png")
        let bundles = [Bundle.main, Bundle(for: PlateRenderer.self)]
        var url: URL?
        for bundle in bundles {
            if let found = bundle.url(forResource: key, withExtension: nil) { url = found; break }
            if let found = bundle.url(forResource: "plate_icons_atlas", withExtension: "png", subdirectory: "Frameworks/App.framework/flutter_assets/assets/icons/plate") { url = found; break }
        }
        guard let assetUrl = url else { return nil }
        return try? MTKTextureLoader(device: device).newTexture(URL: assetUrl, options: [
            .SRGB: false,
            .generateMipmaps: true,
            .origin: MTKTextureLoader.Origin.topLeft,
        ])
    }
    #endif
    func update(_ args: [String: Any], replaceMesh: Bool) {
        if replaceMesh {
            meshBuffer = nil
            meshTintBuffer = nil
            lastTintDraw = nil
            tintedMeshFaces.removeAll()
            meshCount = 0
            modelHeight = 0
            labelAnchors.removeAll()
        }
        configurePainting(args)
        cancelMove()
        gizmo.cancel()
        if args.keys.contains("cutPlane") { cutPlane.configure(args["cutPlane"]) } else if replaceMesh { cutPlane.configure(nil) }
        if let name = args["gizmoTool"] as? String { gizmo.tool = GizmoTool(rawValue:name) ?? .none }
        scale = (args["scale"] as? NSNumber)?.floatValue ?? scale
        rotation = ((args["rotation"] as? NSNumber)?.floatValue ?? 0) * .pi / 180
        let newBed = (args["bed"] as? NSNumber)?.floatValue ?? bed
        let newDepth = (args["depth"] as? NSNumber)?.floatValue ?? newBed
        let shape = (args["bedShape"] as? [[NSNumber]] ?? []).compactMap { p -> SIMD2<Float>? in
            guard p.count == 2, p[0].floatValue.isFinite, p[1].floatValue.isFinite else { return nil }
            return SIMD2(p[0].floatValue-newBed/2,newDepth/2-p[1].floatValue)
        }
        let bedSizeChanged = newBed != bed || newDepth != bedDepth
        if bedSizeChanged || shape != bedShape { bed = newBed; bedDepth = newDepth; bedShape = shape; rebuildBed() }
        let prevPlateCount = plateCount
        if let count = (args["plateCount"] as? NSNumber)?.intValue { plateCount = max(1, count) }
        if let active = (args["activePlate"] as? NSNumber)?.intValue { activePlate = min(max(0, active), max(0, plateCount - 1)) }
        if args.keys.contains("plateStates") { updatePlateStates(args["plateStates"]) }
        if args.keys.contains("filamentColors") { updateFilamentColors(args["filamentColors"]) }
        ranges = args["objects"] as? [[String:Any]] ?? ranges
        selected = args["selected"] as? String
        if let ids = args["selectedIds"] as? [String] { selectedIds = Set(ids) }
        if let show = args["showLabels"] as? Bool { showLabels = show }
        guard replaceMesh else { return }
        revision = args["revision"] as? Int ?? revision
        if let data = (args["vertices"] as? FlutterStandardTypedData)?.data,
           let (buffer, height) = makeMeshBuffer(data) {
            meshBuffer = buffer
            meshCount = data.count / (3 * MemoryLayout<Float>.stride)
            modelHeight = height
            updatePaintColors()

            let positions = buffer.contents().bindMemory(to: Float.self, capacity: meshCount * 3)
            for range in ranges {
                let plate = (range["plate"] as? NSNumber)?.intValue ?? activePlate
                guard let id = range["id"] as? String, let name = range["name"] as? String,
                      let vertices = meshRange(range) else { continue }
                var minimum = SIMD3<Float>(repeating: .infinity), maximum = SIMD3<Float>(repeating: -.infinity)
                for index in vertices {
                    let point = meshPosition(positions, index)
                    minimum = simd_min(minimum, point); maximum = simd_max(maximum, point)
                }
                labelAnchors.append(ObjectLabelAnchor(id: id, name: name, plate: plate, point: (minimum+maximum)/2))
            }
        }
        if !cameraInitialized || prevPlateCount != plateCount || bedSizeChanged { resetCamera() }
    }

    private func makeMeshBuffer(_ data: Data) -> (MTLBuffer, Float)? {
        let triangleBytes = Self.meshTriangleBytes
        guard !data.isEmpty, data.count % triangleBytes == 0,
              data.count / triangleBytes <= Self.maxMeshTriangles,
              data.count <= device.maxBufferLength else { return nil }

        return data.withUnsafeBytes { bytes in
            var height: Float = 0
            for offset in stride(from: 0, to: bytes.count, by: 12) {
                let x = bytes.loadUnaligned(fromByteOffset: offset, as: Float.self)
                let y = bytes.loadUnaligned(fromByteOffset: offset+4, as: Float.self)
                let z = bytes.loadUnaligned(fromByteOffset: offset+8, as: Float.self)
                guard x.isFinite, y.isFinite, z.isFinite else { return nil }
                height = max(height, z)
            }
            guard let base = bytes.baseAddress,
                  let buffer = device.makeBuffer(bytes: base, length: bytes.count, options: .storageModeShared) else { return nil }
            return (buffer, height)
        }
    }

    private func meshRange(_ metadata: [String: Any]) -> Range<Int>? {
        guard let start = metadata["start"] as? Int, let count = metadata["count"] as? Int,
              start >= 0, start <= meshCount, start % 3 == 0,
              count > 0, count <= meshCount - start, count % 3 == 0 else { return nil }
        return start..<(start+count)
    }

    private func meshPosition(_ positions: UnsafePointer<Float>, _ vertex: Int) -> SIMD3<Float> {
        let offset = vertex * 3
        return SIMD3(positions[offset], positions[offset+2], -positions[offset+1])
    }
    var viewportAspect: Float = 1
    func plateCenterOffset(_ plateIndex: Int) -> SIMD2<Float> {
        guard plateCount > 1 else { return .zero }
        let cols = min(3, max(1, plateCount))
        let rows = (plateCount + cols - 1) / cols
        let col = plateIndex % cols, row = plateIndex / cols
        let centerCol = Float(cols - 1) / 2, centerRow = Float(rows - 1) / 2
        return SIMD2((Float(col) - centerCol) * bed * 1.24, (Float(row) - centerRow) * bedDepth * 1.24)
    }
    func resetCamera() {
        cameraInitialized = true
        yaw = 0.65; pitch = 0.75
        cameraOffset = .zero
        distance = fitDistance()
    }
    private func fitDistance() -> Float {
        let factor: Float = plateCount <= 1 ? 2.55 : (plateCount == 2 ? 3.05 : 3.65)
        return max(bed,bedDepth)*factor / min(1,max(0.25,viewportAspect))
    }
    func setCamera(_ name: String) {
        switch name {
        case "top": yaw = 0; pitch = 1.569
        case "front": yaw = 0; pitch = 0.05
        case "rear": yaw = .pi; pitch = 0.05
        case "left": yaw = -.pi/2; pitch = 0.05
        case "right": yaw = .pi/2; pitch = 0.05
        default: resetCamera()
        }
    }
    func orbit(dx: Float, dy: Float) { yaw -= dx*0.008; pitch = min(1.48,max(0.10,pitch+dy*0.008)) }
    private func zoomDistance(_ factor: Float) -> Float {
        guard factor.isFinite, factor > 0, factor != 1 else { return distance }
        // A narrow viewport's initial fit may be outside the usual zoom range.
        return min(max(2800, fitDistance(), distance), max(35, distance/factor))
    }
    func zoom(_ factor: Float) { distance = zoomDistance(factor) }
    private var cameraTarget: SIMD3<Float> {
        SIMD3<Float>(0,min(modelHeight*scale/2,80),0) + cameraOffset
    }
    private var cameraBack: SIMD3<Float> {
        SIMD3(sin(yaw)*cos(pitch),sin(pitch),cos(yaw)*cos(pitch))
    }
    func panAnchor(_ point: CGPoint, size: CGSize) -> SIMD3<Float>? {
        guard size.width > 0, size.height > 0 else { return nil }
        computeProjectionView(aspect: Float(size.width/size.height))
        if let hit = pick(point, size: size) { return hit.point }
        guard let (origin, direction) = ray(point, size: size), abs(direction.y) > 0.0001 else { return nil }
        let t = -origin.y / direction.y
        guard t > 0, t.isFinite else { return nil }
        let position = origin + direction*t
        for plate in 0..<plateCount {
            let off = plateCenterOffset(plate)
            if plateContains(SIMD2(position.x-off.x, position.z-off.y)) { return position }
        }
        return nil
    }
    /// Keep a point at the grab depth under the moving gesture centroid, using
    /// the actual, clamped zoom distance. The camera target and eye translate
    /// together in world space, independently of object and plate positions.
    func navigate(from: CGPoint, to: CGPoint, size: CGSize, factor: Float, anchor: SIMD3<Float>?) {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0,
              from.x.isFinite, from.y.isFinite, to.x.isFinite, to.y.isFinite else { return }
        let nextDistance = zoomDistance(factor)
        let distanceChange = nextDistance-distance
        if from == to && distanceChange == 0 { return }
        let grabDepth = anchor.map { distance + simd_dot(cameraTarget-$0, cameraBack) } ?? distance
        let depth = grabDepth > 1 && grabDepth < 4000 && grabDepth+distanceChange > 1 ? grabDepth : distance
        let right = SIMD3<Float>(cos(yaw),0,-sin(yaw)), up = simd_cross(cameraBack,right)
        func offset(_ point: CGPoint, depth: Float) -> SIMD3<Float> {
            let worldPerPoint = 2*depth/(Float(size.height)*projectionYScale)
            let x = Float(point.x-size.width/2), y = Float(point.y-size.height/2)
            return (right*x-up*y)*worldPerPoint
        }
        let nextOffset = cameraOffset + offset(from, depth: depth) - offset(to, depth: depth+distanceChange)
        guard (0..<3).allSatisfy({ nextOffset[$0].isFinite }) else { return }
        cameraOffset = nextOffset
        distance = nextDistance
        computeProjectionView(aspect: Float(size.width/size.height))
    }
    @discardableResult
    func computeProjectionView(aspect: Float) -> simd_float4x4 {
        let target = cameraTarget
        let eye = target + cameraBack*distance
        let safeAspect = aspect.isFinite && aspect > 0 ? aspect : 1
        lastProjection = perspective(aspect: safeAspect) * lookAt(eye: eye, target: target)
        return lastProjection
    }
    private func buffer(_ vertices: [MeshVertex]) -> MTLBuffer? {
        vertices.withUnsafeBytes { b in guard let p = b.baseAddress else { return nil }; return device.makeBuffer(bytes: p, length: b.count, options: .storageModeShared) }
    }
    private var platePolygon: [SIMD2<Float>] {
        bedShape.count >= 3 ? bedShape : [SIMD2(-bed/2,-bedDepth/2),SIMD2(bed/2,-bedDepth/2),SIMD2(bed/2,bedDepth/2),SIMD2(-bed/2,bedDepth/2)]
    }
    private func plateContains(_ p: SIMD2<Float>) -> Bool {
        let polygon = platePolygon
        var inside = false
        for i in polygon.indices {
            let a = polygon[i], b = polygon[(i+1)%polygon.count]
            if (a.y > p.y) != (b.y > p.y), p.x < (b.x-a.x)*(p.y-a.y)/(b.y-a.y)+a.x { inside.toggle() }
        }
        return inside
    }
    private func rebuildBed() {
        let polygon = platePolygon
        // Scanline trapezoids handle both round and concave desktop bed polygons.
        func crossings(_ y: Float, swapped: Bool = false) -> [(SIMD2<Float>,SIMD2<Float>)] {
            var edges = [(SIMD2<Float>,SIMD2<Float>)]()
            for i in polygon.indices {
                let a = swapped ? SIMD2(polygon[i].y,polygon[i].x) : polygon[i]
                let n = polygon[(i+1)%polygon.count]
                let b = swapped ? SIMD2(n.y,n.x) : n
                if (a.y > y) != (b.y > y) { edges.append((a,b)) }
            }
            return edges.sorted { xAt($0,y) < xAt($1,y) }
        }
        func xAt(_ edge: (SIMD2<Float>,SIMD2<Float>), _ y: Float) -> Float {
            edge.0.x+(edge.1.x-edge.0.x)*(y-edge.0.y)/(edge.1.y-edge.0.y)
        }
        func vertex(_ x: Float, _ y: Float, _ h: Float) -> MeshVertex {
            MeshVertex(position: SIMD4(x,h,y,1), normal: SIMD4(0,1,0,0))
        }
        var triangles = [MeshVertex](), grid = [MeshVertex]()
        let levels = Array(Set(polygon.map { $0.y })).sorted()
        for band in 0..<max(0,levels.count-1) {
            let lo = levels[band], hi = levels[band+1], edges = crossings((lo+hi)/2)
            for i in stride(from: 0, to: edges.count-1, by: 2) {
                let a=vertex(xAt(edges[i],lo),lo,-0.05), b=vertex(xAt(edges[i+1],lo),lo,-0.05)
                let c=vertex(xAt(edges[i+1],hi),hi,-0.05), d=vertex(xAt(edges[i],hi),hi,-0.05)
                triangles += [a,c,b,a,d,c]
            }
        }
        // Render only the outer build-plate border (no interior grid lines).
        for i in polygon.indices {
            for p in [polygon[i],polygon[(i+1)%polygon.count]] { grid.append(vertex(p.x,p.y,0.05)) }
        }
        bedCount=triangles.count; bedBuffer=buffer(triangles)
        gridCount=grid.count; gridBuffer=buffer(grid)
    }
    private var modelMatrix: simd_float4x4 {
        let c = cos(rotation)*scale, s = sin(rotation)*scale
        return simd_float4x4(columns:(SIMD4(c,0,-s,0), SIMD4(0,scale,0,0), SIMD4(s,0,c,0), SIMD4(0,0.1,0,1)))
    }
    private func ray(_ point: CGPoint, size: CGSize) -> (origin: SIMD3<Float>, direction: SIMD3<Float>)? {
        guard size.width > 0 && size.height > 0 else { return nil }
        let inverse=simd_inverse(lastProjection)
        let x=Float(point.x/size.width)*2-1, y=1-Float(point.y/size.height)*2
        let near=inverse*SIMD4<Float>(x,y,0,1), far=inverse*SIMD4<Float>(x,y,1,1)
        let origin=SIMD3(near.x,near.y,near.z)/near.w
        let direction=simd_normalize(SIMD3(far.x,far.y,far.z)/far.w-origin)
        guard (0..<3).allSatisfy({ origin[$0].isFinite && direction[$0].isFinite }) else { return nil }
        return (origin, direction)
    }
    func pick(_ point: CGPoint, size: CGSize, paintableOnly:Bool=false, activePlateOnly:Bool=false) -> MeshHit? {
        guard let buffer=meshBuffer, let (origin,direction)=ray(point,size:size) else {return nil}
        let positions=buffer.contents().bindMemory(to:Float.self,capacity:meshCount*3)
        var closest=Float.infinity, hit:MeshHit?
        for range in ranges {
            guard let id=range["id"] as? String else {continue}
            let plate = (range["plate"] as? NSNumber)?.intValue ?? activePlate
            if activePlateOnly && plate != activePlate {continue}
            if paintableOnly && ((range["volumeType"] as? String ?? "part") != "part" || plate != activePlate) {continue}
            guard let vertices = meshRange(range) else { continue }
            let model=modelMatrix(for:id)
            for i in stride(from:vertices.lowerBound,to:vertices.upperBound,by:3) {
                func vertex(_ index:Int)->SIMD3<Float> {let p=model*SIMD4(meshPosition(positions,index),1);return SIMD3(p.x,p.y,p.z)}
                let a=vertex(i),b=vertex(i+1),c=vertex(i+2),e1=b-a,e2=c-a
                let h=simd_cross(direction,e2),det=simd_dot(e1,h)
                if abs(det)<0.000001 {continue}
                let s=origin-a,u=simd_dot(s,h)/det
                if u<0 || u>1 {continue}
                let q=simd_cross(s,e1),v=simd_dot(direction,q)/det
                if v<0 || u+v>1 {continue}
                let t=simd_dot(e2,q)/det
                if t>0 && t<closest {closest=t;hit=MeshHit(id:id,point:origin+direction*t,facet:(i-vertices.lowerBound)/3,plate:plate)}
            }
        }
        return hit
    }
    var paintTool="none", paintValue=1, brushRadius:Float=4
    private var paintSelection = "brush", paintConfiguration = 0
    var paintStroke:PaintStroke?
    func configurePainting(_ args:[String:Any]) {
        if let tool=args["paintTool"] as? String {paintTool=tool}
        if let value=args["paintValue"] as? Int {paintValue=value}
        if let radius=args["brushRadius"] as? NSNumber {brushRadius=max(0.5,min(30,radius.floatValue))}
        if let selection = args["paintSelection"] as? String { paintSelection = selection }
        if let config = args["paintConfiguration"] as? Int { paintConfiguration = config }
        cancelPaint()
    }
    func updatePaintAnnotations(_ args: [String: Any]) {
        guard let revision = args["revision"] as? Int,
              let changes = args["objects"] as? [[String: Any]] else { return }
        for change in changes {
            guard let id = change["id"] as? String,
                  let index = ranges.firstIndex(where: { $0["id"] as? String == id }) else { continue }
            ranges[index]["paint"] = change["paint"]
        }
        self.revision = revision
        cancelPaint()
    }
    func cancelPaint() {paintStroke=nil;updatePaintColors()}
    func beginPaint(_ point:CGPoint,size:CGSize) {
        guard paintTool != "none", let hit=pick(point,size:size,paintableOnly:true) else {
            cancelPaint()
            return
        }
        let seed: Int? = paintSelection == "brush" ? nil : hit.facet
        paintStroke = PaintStroke(
            id: hit.id, revision: revision, tool: paintTool, value: paintValue,
            configuration: paintConfiguration, seed: seed
        )
        if seed == nil { paintHit(hit, point: point, size: size) }
    }
    func continuePaint(_ point:CGPoint,size:CGSize) {
        guard let stroke = paintStroke, stroke.seed == nil,
              let hit=pick(point,size:size,paintableOnly:true) else {return}
        paintHit(hit, point: point, size: size)
    }
    private func paintHit(_ hit: MeshHit, point: CGPoint, size: CGSize) {
        guard let stroke=paintStroke, hit.id==stroke.id,
              let range=ranges.first(where:{$0["id"] as? String == hit.id && meshRange($0) != nil}),
              let buffer=meshBuffer, let vertices=meshRange(range),
              let ray=ray(point,size:size) else {return}
        let positions=buffer.contents().bindMemory(to:Float.self,capacity:meshCount*3),model=modelMatrix(for:hit.id)
        paintStroke?.faces.insert(hit.facet)
        for i in stride(from:vertices.lowerBound,to:vertices.upperBound,by:3) {
            func vertex(_ index:Int)->SIMD3<Float> {let p=model*SIMD4(meshPosition(positions,index),1);return SIMD3(p.x,p.y,p.z)}
            let a=vertex(i),b=vertex(i+1),c=vertex(i+2),centre=(a+b+c)/3
            if simd_dot(simd_cross(b-a,c-a),ray.direction)>=0 {continue}
            if simd_distance_squared(centre,hit.point)<=brushRadius*brushRadius {paintStroke?.faces.insert((i-vertices.lowerBound)/3)}
        }
        updatePaintColors()
    }
    private var filamentColors: [SIMD4<Float>] = [
        SIMD4(0.25, 0.75, 0.42, 1),
        SIMD4(0.23, 0.51, 0.96, 1),
        SIMD4(0.96, 0.62, 0.04, 1),
        SIMD4(0.75, 0.31, 0.85, 1),
    ]
    func updateFilamentColors(_ raw: Any?) {
        guard let list = raw as? [[NSNumber]] else { return }
        var parsed: [SIMD4<Float>] = []
        for c in list where c.count >= 3 {
            let r = c[0].floatValue, g = c[1].floatValue, b = c[2].floatValue
            let a = c.count >= 4 ? c[3].floatValue : 1
            if r.isFinite && g.isFinite && b.isFinite && a.isFinite {
                parsed.append(SIMD4(min(max(r, 0), 1), min(max(g, 0), 1), min(max(b, 0), 1), min(max(a, 0), 1)))
            }
        }
        if !parsed.isEmpty {
            filamentColors = parsed
            updatePaintColors()
        }
    }
    func updatePaintColors() {
        guard meshCount > 0 else { return }
        let tool = paintTool == "none" ? "material" : paintTool
        let faceCount = meshCount / 3

        // Painting changes at most one tint per triangle. Keep the position buffer untouched.
        lastTintDraw?.waitUntilCompleted()
        lastTintDraw = nil
        var tints = meshTintBuffer?.contents().bindMemory(to: SIMD4<Float>.self, capacity: faceCount)
        if let tints {
            for face in tintedMeshFaces { tints[face] = .zero }
        }
        tintedMeshFaces.removeAll()

        for range in ranges {
            guard let vertices = meshRange(range) else { continue }
            let startFace = vertices.lowerBound / 3
            let count = vertices.count / 3
            func tintFace(_ face: Int, _ state: Int) {
                guard face >= 0, face < count else { return }
                if tints == nil {
                    guard state != 0, let buffer = device.makeBuffer(
                        length: faceCount * MemoryLayout<SIMD4<Float>>.stride, options: .storageModeShared
                    ) else { return }
                    meshTintBuffer = buffer
                    let contents = buffer.contents().bindMemory(to: SIMD4<Float>.self, capacity: faceCount)
                    contents.initialize(repeating: .zero, count: faceCount)
                    tints = contents
                }

                let color: SIMD4<Float>
                if state == 0 { color = .zero }
                else if tool == "material" { color = filamentColors[(max(1,state)-1) % filamentColors.count] }
                else if state == 1 { color = SIMD4(0.15,0.9,0.45,1) }
                else { color = SIMD4(1,0.2,0.2,1) }
                tints?[startFace + face] = color
                if state == 0 { tintedMeshFaces.remove(startFace + face) }
                else { tintedMeshFaces.insert(startFace + face) }
            }
            if let data = range["paint"] as? [String: Any],
               let words = data[tool] as? FlutterStandardTypedData {
                words.data.withUnsafeBytes { bytes in
                    for packed in bytes.bindMemory(to: Int32.self) {
                        tintFace(Int(packed >> 5), Int(packed & 31))
                    }
                }
            }
            if let stroke = paintStroke, stroke.id == range["id"] as? String {
                for face in stroke.faces { tintFace(face, stroke.value) }
            }
        }
    }
    func isSelectedObjectAt(_ point: CGPoint, size: CGSize) -> Bool {
        guard let hit = pick(point, size: size, activePlateOnly: true) else { return false }
        return hit.id == selected || selectedIds.contains(hit.id)
    }
    func beginMove(_ point: CGPoint, size: CGSize) -> String? {
        guard move == nil, let hit = pick(point, size: size, activePlateOnly: true) else { return nil }
        selected = hit.id
        move = ObjectMove(id: hit.id, ids: selectedIds.contains(hit.id) ? selectedIds : [hit.id], revision: revision, anchor: hit.point)
        return hit.id
    }
    func updateMove(_ point: CGPoint, size: CGSize) {
        guard let move, let (origin, direction) = ray(point, size: size), abs(direction.y) > 0.0001 else { return }
        // Metal uses Y up; the slicer uses Z up. Follow the grab point in a
        // horizontal plane so the object retains its original height.
        let t = (move.anchor.y-origin.y)/direction.y
        guard t > 0 && t.isFinite else { return }
        let position = origin + direction*t
        self.move?.offset = SIMD3(position.x-move.anchor.x, 0, position.z-move.anchor.z)
    }
    func cancelMove() { move = nil }
    func isOnBed(_ point: CGPoint, size: CGSize) -> Bool {
        guard let (origin, direction) = ray(point, size: size), abs(direction.y) > 0.0001 else { return false }
        let t = -origin.y / direction.y
        let p = origin + direction*t
        let off = plateCenterOffset(activePlate)
        return t > 0 && plateContains(SIMD2(p.x - off.x, p.z - off.y))
    }
    func pickPlate(_ point: CGPoint, size: CGSize) -> Int? {
        guard let (origin, direction) = ray(point, size: size), abs(direction.y) > 0.0001 else { return nil }
        let t = -origin.y / direction.y
        guard t > 0 && t.isFinite else { return nil }
        let p = origin + direction*t
        for i in 0..<plateCount {
            let off = plateCenterOffset(i)
            if plateContains(SIMD2(p.x - off.x, p.z - off.y)) { return i }
        }
        return nil
    }
    func updatePlateStates(_ raw: Any?) {
        guard let list = raw as? [[String: Any]] else { return }
        plateStates = list.map { m in
            PlateIconState(
                locked: m["locked"] as? Bool ?? false,
                canRemove: m["canRemove"] as? Bool ?? false,
                canOrient: m["canOrient"] as? Bool ?? false,
                canArrange: m["canArrange"] as? Bool ?? false,
                canLock: m["canLock"] as? Bool ?? true,
                canSettings: m["canSettings"] as? Bool ?? true
            )
        }
    }
    private func plateBounds() -> (minX: Float, maxX: Float, minZ: Float, maxZ: Float)? {
        let polygon = platePolygon
        guard !polygon.isEmpty else { return nil }
        var minX: Float = .infinity, maxX: Float = -.infinity
        var minZ: Float = .infinity, maxZ: Float = -.infinity
        for p in polygon {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minZ = min(minZ, p.y); maxZ = max(maxZ, p.y)
        }
        return (minX, maxX, minZ, maxZ)
    }
    private func buildPlateIconVertices() -> [IconVertex] {
        guard let b = plateBounds(), plateCount > 0 else { return [] }
        let width = max(1, b.maxX - b.minX), depth = max(1, b.maxZ - b.minZ)
        let iconWorld = min(depth / 8.0, width * 0.12) * 0.75
        let iconGap = iconWorld * (12.0 / 40.0)
        let gapLeft = width * 0.02, gapTop = depth * 0.02
        let y: Float = 0.06
        let padU: Float = (6.0 / 256.0) / 6.0, padV: Float = 6.0 / 256.0
        var verts: [IconVertex] = []
        verts.reserveCapacity(plateCount * 5 * 6)
        for plate in 0..<plateCount {
            let st = plate < plateStates.count ? plateStates[plate] : PlateIconState(canRemove: plateCount > 1)
            let off = plateCenterOffset(plate)
            let x0 = off.x + b.maxX + gapLeft, x1 = x0 + iconWorld
            let plateAlpha: Float = plate == activePlate ? 1.0 : 0.78
            for slot in 0..<5 {
                let z0 = off.y + b.minZ + gapTop + Float(slot) * (iconWorld + iconGap), z1 = z0 + iconWorld
                let tile: Int = switch slot { case 0: 0; case 1: 1; case 2: 2; case 3: st.locked ? 3 : 4; default: 5 }
                let enabled: Bool = switch slot { case 0: st.canRemove; case 1: st.canOrient; case 2: st.canArrange; case 3: st.canLock; default: st.canSettings }
                let alpha = (enabled ? 1.0 : 0.45) * plateAlpha
                let u0 = Float(tile) / 6.0 + padU, u1 = Float(tile + 1) / 6.0 - padU
                let v0 = padV, v1: Float = 1.0 - padV
                let tl = IconVertex(position: SIMD4(x0, y, z0, 1), uvAlpha: SIMD4(u0, v0, alpha, 0))
                let tr = IconVertex(position: SIMD4(x1, y, z0, 1), uvAlpha: SIMD4(u1, v0, alpha, 0))
                let br = IconVertex(position: SIMD4(x1, y, z1, 1), uvAlpha: SIMD4(u1, v1, alpha, 0))
                let bl = IconVertex(position: SIMD4(x0, y, z1, 1), uvAlpha: SIMD4(u0, v1, alpha, 0))
                verts.append(contentsOf: [tl, tr, br, tl, br, bl])
            }
        }
        return verts
    }
    func pickPlateAction(_ point: CGPoint, size: CGSize, enabledOnly: Bool = true) -> PlateActionHit? {
        #if STORE_CLIENT
        return nil
        #else
        guard let b = plateBounds(), plateCount > 0, let (origin, dir) = ray(point, size: size), abs(dir.y) > 1e-6 else { return nil }
        let t = (0.06 - origin.y) / dir.y
        guard t > 0 && t.isFinite else { return nil }
        let hx = origin.x + dir.x * t, hz = origin.z + dir.z * t
        let width = max(1, b.maxX - b.minX), depth = max(1, b.maxZ - b.minZ)
        let iconWorld = min(depth / 8.0, width * 0.12) * 0.75
        let iconGap = iconWorld * (12.0 / 40.0)
        let gapLeft = width * 0.02, gapTop = depth * 0.02
        let hitPad = iconGap * 0.45
        let actions = ["remove", "orient", "arrange", "lock", "settings"]
        for plate in 0..<plateCount {
            let st = plate < plateStates.count ? plateStates[plate] : PlateIconState(canRemove: plateCount > 1)
            let off = plateCenterOffset(plate)
            let x0 = off.x + b.maxX + gapLeft, x1 = x0 + iconWorld
            if hx < x0 - hitPad || hx > x1 + hitPad { continue }
            for slot in 0..<5 {
                let z0 = off.y + b.minZ + gapTop + Float(slot) * (iconWorld + iconGap), z1 = z0 + iconWorld
                if hz >= z0 - hitPad && hz <= z1 + hitPad {
                    let enabled: Bool = switch slot { case 0: st.canRemove; case 1: st.canOrient; case 2: st.canArrange; case 3: st.canLock; default: st.canSettings }
                    return (!enabledOnly || enabled) ? PlateActionHit(plate: plate, action: actions[slot]) : nil
                }
            }
        }
        return nil
        #endif
    }
    private func modelMatrix(for id: String?) -> simd_float4x4 {
        var matrix = modelMatrix
        if let move, let id, move.ids.contains(id) { matrix.columns.3 += SIMD4(move.offset, 0) }
        if let drag = gizmo.drag, let id, drag.target.ids.contains(id) { matrix = drag.preview * matrix }
        return matrix
    }
    func cutPlaneLayout(size: CGSize) -> CutPlaneDrawing? {
        cutPlane.layout(projection:GizmoProjection(matrix:lastProjection,size:size))
    }
    func gizmoLayout(size: CGSize) -> GizmoLayout? {
        guard cutPlane.state == nil else { return nil }
        let ids = selectedIds.isEmpty ? Set(selected.map { [$0] } ?? []) : selectedIds
        guard let id = ids.sorted().first else { return nil }
        let selectedRanges = ranges.filter { ($0["id"] as? String).map { ids.contains($0) } ?? false }
        guard selectedRanges.count == ids.count else { return nil }
        let pivot: SIMD3<Float>
        var orientation = matrix_identity_float3x3
        if ids.count == 1 {
            let range = selectedRanges[0]
            guard let p = range["pivot"] as? [NSNumber], p.count == 3,
                  let a = range["rotation"] as? [NSNumber], a.count == 3,
                  p.allSatisfy({ $0.floatValue.isFinite }), a.allSatisfy({ $0.floatValue.isFinite }) else { return nil }
            pivot = SIMD3(p[0].floatValue,p[2].floatValue,-p[1].floatValue)
            orientation = simd_float3x3(
                simd_quatf(angle:a[2].floatValue * .pi/180,axis:gizmoAxes[2]) *
                simd_quatf(angle:a[1].floatValue * .pi/180,axis:gizmoAxes[1]) *
                simd_quatf(angle:a[0].floatValue * .pi/180,axis:gizmoAxes[0]))
        } else {
            var low = SIMD3<Float>(repeating:.infinity), high = SIMD3<Float>(repeating:-.infinity)
            for range in selectedRanges {
                guard let b = range["bounds"] as? [NSNumber], b.count == 6,
                      b.allSatisfy({ $0.floatValue.isFinite }),
                      (0..<3).allSatisfy({ b[$0].floatValue <= b[$0+3].floatValue }) else { return nil }
                low = simd_min(low,SIMD3(b[0].floatValue,b[2].floatValue,-b[4].floatValue))
                high = simd_max(high,SIMD3(b[3].floatValue,b[5].floatValue,-b[1].floatValue))
            }
            pivot = (low+high)/2
        }
        var p = modelMatrix * SIMD4(pivot,1)
        if let move, ids.isSubset(of:move.ids) { p += SIMD4(move.offset,0) }
        let target = GizmoTarget(id:id,ids:ids,revision:revision,pivot:SIMD3(p.x,p.y,p.z),orientation:orientation)
        return gizmo.layout(target:target,projection:GizmoProjection(matrix:lastProjection,size:size))
    }
    func projectedLabels(size: CGSize) -> [ObjectLabelProjection] {
        guard showLabels, size.width > 0, size.height > 0 else { return [] }
        return labelAnchors.compactMap { anchor in
            guard anchor.plate == activePlate else { return nil }
            let clip = lastProjection * modelMatrix(for: anchor.id) * SIMD4(anchor.point, 1)
            guard clip.w > 0 else { return nil }
            let ndc = SIMD3(clip.x,clip.y,clip.z)/clip.w
            guard ndc.x.isFinite, ndc.y.isFinite, ndc.z.isFinite,
                  abs(ndc.x) <= 1, abs(ndc.y) <= 1, ndc.z >= 0, ndc.z <= 1 else { return nil }
            return ObjectLabelProjection(id: anchor.id, name: anchor.name,
                point: CGPoint(x: CGFloat((ndc.x+1)/2)*size.width, y: CGFloat((1-ndc.y)/2)*size.height),
                depth: ndc.z, selected: selectedIds.contains(anchor.id) || selected == anchor.id)
        }.sorted { a, b in a.selected == b.selected ? a.depth > b.depth : !a.selected }
    }
    func projectedPlateControls(size: CGSize) -> [PlateControlProjection] {
        guard size.width > 0, size.height > 0, plateCount > 0 else { return [] }
        let polygon = platePolygon
        guard !polygon.isEmpty else { return [] }
        var minX: Float = .infinity, maxX: Float = -.infinity
        var minZ: Float = .infinity, maxZ: Float = -.infinity
        for p in polygon {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minZ = min(minZ, p.y); maxZ = max(maxZ, p.y)
        }
        let width = max(1, maxX - minX), depth = max(1, maxZ - minZ)
        let localIcon: Float = 40, localStripH: Float = 248
        let iconWorld = min(depth / 8.0, width * 0.12) * 0.75
        let mmPerUnit = iconWorld / localIcon
        let gapLeft = width * 0.02
        let gapTop = depth * 0.02
        let midZ = (minZ + maxZ) / 2

        let halfW = Float(size.width) / 2, halfH = Float(size.height) / 2
        let viewport = simd_float4x4(columns: (
            SIMD4(halfW, 0, 0, 0),
            SIMD4(0, -halfH, 0, 0),
            SIMD4(0, 0, 1, 0),
            SIMD4(halfW, halfH, 0, 1)
        ))
        let vp = viewport * lastProjection

        func projectWorld(_ w: SIMD3<Float>) -> CGPoint? {
            let clip = lastProjection * SIMD4(w, 1)
            guard clip.w > 0.1 else { return nil }
            let ndc = SIMD3(clip.x, clip.y, clip.z) / clip.w
            guard ndc.x.isFinite, ndc.y.isFinite, ndc.z.isFinite, ndc.z >= 0, ndc.z <= 1 else { return nil }
            return CGPoint(x: CGFloat((ndc.x + 1) / 2) * size.width, y: CGFloat((1 - ndc.y) / 2) * size.height)
        }
        func dist(_ a: CGPoint, _ b: CGPoint) -> Float { Float(hypot(a.x - b.x, a.y - b.y)) }

        var results: [PlateControlProjection] = []
        for plate in 0..<plateCount {
            let off = plateCenterOffset(plate)
            let ox = off.x + maxX + gapLeft
            let oz = off.y + minZ + gapTop
            let planeToWorld = simd_float4x4(columns: (
                SIMD4(mmPerUnit, 0, 0, 0),
                SIMD4(0, 0, mmPerUnit, 0),
                SIMD4(0, 1, 0, 0),
                SIMD4(ox, 0.05, oz, 1)
            ))
            let m = vp * planeToWorld
            func projectLocal(_ u: Float, _ v: Float) -> CGPoint? {
                let p = m * SIMD4(u, v, 0, 1)
                guard p.w.isFinite, p.w > 0.1 else { return nil }
                let x = p.x / p.w, y = p.y / p.w
                guard x.isFinite, y.isFinite else { return nil }
                return CGPoint(x: CGFloat(x), y: CGFloat(y))
            }
            guard let tl = projectLocal(0, 0),
                  let tr = projectLocal(localIcon, 0),
                  let br = projectLocal(localIcon, localStripH),
                  let bl = projectLocal(0, localStripH),
                  let iconBl = projectLocal(0, localIcon) else { continue }
            let corners = [tl, tr, br, bl]
            let isActive = plate == activePlate
            let margin: CGFloat = 48
            let anyVisible = corners.contains { $0.x >= -margin && $0.x <= size.width + margin && $0.y >= -margin && $0.y <= size.height + margin }
            if !isActive && !anyVisible { continue }

            let wScale = m.columns.3.w
            guard wScale.isFinite, abs(wScale) >= 1e-6 else { continue }
            var h: [Float] = [
                m.columns.0.x, m.columns.0.y, m.columns.0.z, m.columns.0.w,
                m.columns.1.x, m.columns.1.y, m.columns.1.z, m.columns.1.w,
                m.columns.2.x, m.columns.2.y, m.columns.2.z, m.columns.2.w,
                m.columns.3.x, m.columns.3.y, m.columns.3.z, m.columns.3.w,
            ].map { $0 / wScale }
            h[2] = 0; h[6] = 0; h[14] = 0
            h[8] = 0; h[9] = 0; h[11] = 0
            h[10] = 1

            let minIconAxis = min(dist(tl, tr), dist(tl, iconBl))
            let anchor = projectWorld(SIMD3(ox + iconWorld / 2, 0.05, off.y + midZ))
                ?? CGPoint(x: (tl.x + br.x) / 2, y: (tl.y + br.y) / 2)
            results.append(PlateControlProjection(plate: plate, active: isActive, matrix: h, corners: corners, anchor: anchor, minIconAxis: minIconAxis))
        }
        return results.sorted { !$0.active && $1.active }
    }
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        cancelMove()
        gizmo.cancel(); cutPlane.cancel()
        if size.height > 0 { viewportAspect = Float(size.width/size.height); resetCamera() }
        // Flutter finishes updating platform-view bounds after Metal's resize
        // callback. Redraw once that layout settles so the mesh and touch grips
        // use the same final viewport size, including after device rotation.
        DispatchQueue.main.async { [weak view] in view?.setNeedsDisplay() }
    }
    func draw(in view: MTKView) {
        guard view.drawableSize.height > 0, let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let command = queue.makeCommandBuffer(), let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return }
        let projectionView = computeProjectionView(aspect: Float(view.drawableSize.width/view.drawableSize.height))
        onLabels?(projectedLabels(size: view.bounds.size))
        onGizmo?(gizmoLayout(size:view.bounds.size))
        onCutPlane?(cutPlaneLayout(size:view.bounds.size))
        encoder.setRenderPipelineState(pipeline); encoder.setDepthStencilState(depth); encoder.setCullMode(.none)
        func draw(_ b: MTLBuffer?, count: Int, type: MTLPrimitiveType, model: simd_float4x4, color: SIMD4<Float>, start: Int = 0, cut: Bool = false, tinted: Bool = false) {
            guard let b, count > 0 else { return }
            var u = SceneUniforms(projectionView: projectionView, model: model, color: color)
            if cut, let plane = cutPlane.preview {
                u.cutPlane = SIMD4(plane.normal,-simd_dot(plane.normal,plane.origin)); u.cutOptions.x = 1
            }
            u.cutOptions.y = tinted ? 1 : 0
            encoder.setVertexBuffer(b, offset: 0, index: 0); encoder.setVertexBytes(&u, length: MemoryLayout<SceneUniforms>.stride, index: 1)
            encoder.drawPrimitives(type: type, vertexStart: start, vertexCount: count)
        }
        for i in 0..<plateCount {
            let off = plateCenterOffset(i)
            var plateModel = matrix_identity_float4x4
            plateModel.columns.3 = SIMD4(off.x, 0, off.y, 1)
            let isActive = i == activePlate
            let bedColor = isActive ? SIMD4<Float>(0.36,0.37,0.40,1) : SIMD4<Float>(0.28,0.29,0.32,1)
            let borderColor = isActive
                ? (plateCount > 1 ? SIMD4<Float>(0.0,0.65,0.58,1) : SIMD4<Float>(0.52,0.54,0.58,1))
                : SIMD4<Float>(0.42,0.43,0.46,1)
            draw(bedBuffer,count:bedCount,type:.triangle,model:plateModel,color:bedColor)
            draw(gridBuffer,count:gridCount,type:.line,model:plateModel,color:borderColor)
        }
        encoder.setRenderPipelineState(meshPipeline)
        let hasTints = !tintedMeshFaces.isEmpty
        if let meshTintBuffer, hasTints {
            encoder.setVertexBuffer(meshTintBuffer, offset: 0, index: 2)
            lastTintDraw = command
        } else {
            // The shader does not read tints without marks. Bind a placeholder for Metal validation.
            var unusedTint = SIMD4<Float>.zero
            encoder.setVertexBytes(&unusedTint, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
        }
        let model = modelMatrix
        let colors = filamentColors
        if ranges.isEmpty { draw(meshBuffer,count:meshCount,type:.triangle,model:model,color:colors[0]) }
        else { for range in ranges {
            guard let vertices = meshRange(range) else { continue }
            let onActive = ((range["plate"] as? NSNumber)?.intValue ?? activePlate) == activePlate
            var color=colors[(max(1,range["filament"] as? Int ?? 1)-1)%colors.count]
            if onActive, let id = range["id"] as? String, selectedIds.contains(id) || id == selected { color = simd_min(color*1.35,SIMD4<Float>(repeating:1));color.w=1 }
            else if !onActive { color *= 0.72; color.w = 1 }
            let modifier=(range["volumeType"] as? String ?? "part") != "part"
            if modifier {color = onActive ? SIMD4(1,0.65,0.15,1) : SIMD4(0.7,0.45,0.12,1);encoder.setTriangleFillMode(.lines)}
            draw(meshBuffer,count:vertices.count,type:.triangle,model:modelMatrix(for:range["id"] as? String),color:color,start:vertices.lowerBound,cut:onActive && (range["id"] as? String) == cutPlane.state?.id,tinted:hasTints)
            if modifier {encoder.setTriangleFillMode(.fill)}
        }}
        if let iconTexture, let iconSampler {
            let iconVerts = buildPlateIconVertices()
            let byteLen = iconVerts.count * MemoryLayout<IconVertex>.stride
            if !iconVerts.isEmpty, let iconBuf = device.makeBuffer(bytes: iconVerts, length: byteLen, options: .storageModeShared) {
                var pv = projectionView
                encoder.setRenderPipelineState(iconPipeline)
                encoder.setDepthStencilState(iconDepth)
                encoder.setVertexBuffer(iconBuf, offset: 0, index: 0)
                encoder.setVertexBytes(&pv, length: MemoryLayout<simd_float4x4>.stride, index: 1)
                encoder.setFragmentTexture(iconTexture, index: 0)
                encoder.setFragmentSamplerState(iconSampler, index: 0)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: iconVerts.count)
            }
        }
        encoder.endEncoding(); command.present(drawable); command.commit()
    }
    private func lookAt(eye: SIMD3<Float>, target: SIMD3<Float>) -> simd_float4x4 {
        let z = simd_normalize(eye-target), x = simd_normalize(simd_cross(SIMD3<Float>(0,1,0),z)), y = simd_cross(z,x)
        return simd_float4x4(columns:(SIMD4(x.x,y.x,z.x,0),SIMD4(x.y,y.y,z.y,0),SIMD4(x.z,y.z,z.z,0),SIMD4(-simd_dot(x,eye),-simd_dot(y,eye),-simd_dot(z,eye),1)))
    }
    private func perspective(aspect: Float) -> simd_float4x4 {
        let y = projectionYScale, z: Float = 4000/(1-4000)
        return simd_float4x4(columns:(SIMD4(y/aspect,0,0,0),SIMD4(0,y,0,0),SIMD4(0,0,z,-1),SIMD4(0,0,z,0)))
    }
}
