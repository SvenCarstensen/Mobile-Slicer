import Flutter
import MetalKit
import Security
import WebKit
import XCTest
import simd
@testable import Mobile_Slicer

/// Native viewport tests exercise real Metal buffers and platform-channel
/// messages. Gesture phases are supplied directly, without synthetic OS input.
@MainActor
final class RunnerTests: XCTestCase {
  func testRetiredBambuSessionCleanupPreservesOtherKeychainEntries() throws {
    let service = "org.community.plateStudio.test." + UUID().uuidString
    func query(_ account: String) -> [String: Any] {
      [kSecClass as String: kSecClassGenericPassword,
       kSecAttrService as String: service, kSecAttrAccount as String: account]
    }
    defer {
      for account in ["signing", "pending-job", "session", "unrelated"] {
        SecItemDelete(query(account) as CFDictionary)
      }
    }
    for account in ["signing", "pending-job", "session", "unrelated"] {
      var item = query(account)
      item[kSecValueData as String] = Data("disposable-test-data".utf8)
      item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
      XCTAssertEqual(SecItemAdd(item as CFDictionary, nil), errSecSuccess)
    }
    // Cleanup is idempotent and removes only the retired feature's entries.
    MobileServices.removeRetiredAccountData(service: service)
    MobileServices.removeRetiredAccountData(service: service)
    for account in ["signing", "pending-job", "session", "unrelated"] {
      XCTAssertEqual(SecItemCopyMatching(query(account) as CFDictionary, nil),
                     account == "unrelated" ? errSecSuccess : errSecItemNotFound)
    }
  }

  private func scene() -> [String: Any] {
    let vertices: [Float] = [-10,-10,10, 10,-10,10, 10,10,10,
                            -10,-10,10, 10,10,10, -10,10,10]
    return ["vertices": FlutterStandardTypedData(float32: vertices.withUnsafeBytes { Data($0) }),
            "objects": [["id": "part", "name": "Deckel.stl", "start": 0, "count": 6,
                         "pivot": [0.0,0.0,10.0], "rotation": [0.0,0.0,0.0]]],
            "revision": 17, "movementEnabled": true, "scale": 1, "rotation": 0]
  }

  private func viewport(_ messenger: ViewportMessenger) throws -> (MetalViewport, PlateRenderer) {
    let viewport = MetalViewport(frame: CGRect(x: 0, y: 0, width: 1000, height: 1000),
                                 id: 1, args: scene(), messenger: messenger)
    let renderer = try XCTUnwrap((viewport.view() as? MTKView)?.delegate as? PlateRenderer)
    // Orthographic top view: 200 mm across, near Y=50 and far Y=-50.
    renderer.lastProjection = simd_float4x4(columns: (
      SIMD4(0.01,0,0,0), SIMD4(0,0,-0.01,0), SIMD4(0,-0.01,0,0), SIMD4(0,0,0.5,1)))
    return (viewport, renderer)
  }

  private func send(_ viewport: MetalViewport, _ press: ViewportPress,
                    _ phase: UIGestureRecognizer.State, _ point: CGPoint) {
    press.phase = phase; press.point = point
    viewport.perform(NSSelectorFromString("moveObject:"), with: press)
  }

  private func cut(_ renderer: PlateRenderer, tool: String = "move") throws -> GizmoLayout {
    renderer.cutPlane.configure(["id":"part","revision":17,"version":1,
      "origin":[0.0,0.0,10.0],"normal":[0.0,0.0,1.0],"radius":25.0,"tool":tool,"enabled":true])
    return try XCTUnwrap(renderer.cutPlaneLayout(size:CGSize(width:1000,height:1000))?.grips)
  }
  private func sendCut(_ viewport: MetalViewport, _ press: ViewportPress,
                       _ phase: UIGestureRecognizer.State, _ point: CGPoint) {
    press.phase = phase; press.point = point
    viewport.perform(NSSelectorFromString("adjustCutPlane:"),with:press)
  }
  private func connectors(_ renderer: PlateRenderer, kind: String = "dowel",
                          normal: [Double] = [0,0,1]) throws -> ConnectorDrawing {
    renderer.cutPlane.configure(["id":"part","revision":17,"version":3,
      "origin":[0.0,0.0,10.0],"normal":normal,"radius":25.0,"tool":"connector","enabled":true,
      "selectedConnector":0,"connectors":["connectorType":kind,"connectorPositions":[[-8.0,2.0],[9.0,-3.0]],
        "dovetailX":2.0,"dovetailY":-3.0,"dovetailDirection":0.0]])
    return try XCTUnwrap(renderer.cutPlaneLayout(size:CGSize(width:1000,height:1000))?.connectors)
  }
  func testDenseMeshPreservesTheLastFacetForPickingAndPainting() throws {
    let (viewport, renderer) = try viewport(ViewportMessenger())
    _ = viewport
    let triangleCount = 600_001
    let lastTriangle: [Float] = [-10,-10,10, 10,-10,10, 10,10,10]
    var payload = Data(count: triangleCount * 9 * MemoryLayout<Float>.stride)
    lastTriangle.withUnsafeBytes { triangle in
      payload.replaceSubrange((payload.count - triangle.count)..<payload.count, with: triangle)
    }
    renderer.update([
      "vertices": FlutterStandardTypedData(float32: payload),
      "objects": [
        ["id": "overflow", "start": 3, "count": Int.max - 1],
        ["id": "misaligned", "start": 1, "count": 3],
        ["id": "dense", "start": 0, "count": triangleCount * 3],
      ],
      "paintTool": "support",
    ], replaceMesh: true)
    XCTAssertEqual(PlateRenderer.maxMeshTriangles, 2_097_150)
    XCTAssertEqual(renderer.meshCount, triangleCount * 3)
    XCTAssertEqual(renderer.meshBuffer?.length, payload.count)
    let point = CGPoint(x: 520, y: 500), size = CGSize(width: 1000, height: 1000)
    let hit = try XCTUnwrap(renderer.pick(point, size: size))
    XCTAssertEqual(hit.id, "dense")
    XCTAssertEqual(hit.facet, triangleCount - 1)
    renderer.beginPaint(point, size: size)
    XCTAssertEqual(renderer.paintStroke?.faces, [triangleCount - 1])
  }

  func testNonFiniteMeshPayloadIsRejected() throws {
    let (viewport, renderer) = try viewport(ViewportMessenger())
    _ = viewport
    let triangle: [Float] = [0,0,0, 0,0,0, 0,0,.nan]
    renderer.update([
      "vertices": FlutterStandardTypedData(float32: triangle.withUnsafeBytes { Data($0) }),
    ], replaceMesh: true)
    XCTAssertEqual(renderer.meshCount, 0)
    XCTAssertNil(renderer.meshBuffer)
  }

  func testOrcaBedPolygonsClipRenderingAndHitTesting() throws {
    let (viewport, renderer) = try viewport(ViewportMessenger())
    _ = viewport
    func area() throws -> Float {
      let buffer = try XCTUnwrap(renderer.bedBuffer)
      let vertices = buffer.contents().bindMemory(to: SIMD4<Float>.self, capacity: renderer.bedCount * 3)
      var result: Float = 0
      for i in stride(from: 0, to: renderer.bedCount, by: 3) {
        let a = vertices[i*3], b = vertices[(i+1)*3], c = vertices[(i+2)*3]
        result += abs((b.x-a.x)*(c.z-a.z)-(c.x-a.x)*(b.z-a.z))/2
      }
      return result
    }
    renderer.update(["bed":200,"depth":200,"bedShape":[[100,0],[200,100],[100,200],[0,100]]], replaceMesh:false)
    XCTAssertEqual(try area(),20000,accuracy:0.1)
    let size = CGSize(width:1000,height:1000)
    XCTAssertTrue(renderer.isOnBed(CGPoint(x:500,y:500),size:size))
    XCTAssertFalse(renderer.isOnBed(CGPoint(x:50,y:50),size:size))
    let grid = try XCTUnwrap(renderer.gridBuffer).contents().bindMemory(to:SIMD4<Float>.self,capacity:renderer.gridCount * 3)
    for i in 0..<renderer.gridCount {
      XCTAssertLessThanOrEqual(abs(grid[i*3].x)+abs(grid[i*3].z),100.01)
    }
    renderer.update(["bed":100,"depth":100,"bedShape":[[0,0],[100,0],[100,100],[60,100],[60,40],[40,40],[40,100],[0,100]]],replaceMesh:false)
    XCTAssertEqual(try area(),8800,accuracy:0.1)
    XCTAssertFalse(renderer.isOnBed(CGPoint(x:500,y:500),size:size))
    XCTAssertTrue(renderer.isOnBed(CGPoint(x:350,y:500),size:size))
  }
  func testBedRendersOuterBorderWithoutInteriorGridAndPicksAdjacentPlates() throws {
    let (_, renderer) = try viewport(ViewportMessenger())
    XCTAssertEqual(renderer.gridCount, 8)
    renderer.lastProjection = simd_float4x4(columns:(
      SIMD4(0.002,0,0,0),SIMD4(0,0,-0.002,0),SIMD4(0,-0.002,0,0),SIMD4(0,0,0.5,1)))
    let stepX: Float = 200 * 1.24
    let p0x: Float = -stepX, p0z: Float = -stepX / 2
    let p1x: Float = 0, p1z: Float = -stepX / 2
    let vertices: [Float] = [
      p0x-10,-p0z-10,10, p0x+10,-p0z-10,10, p0x+10,-p0z+10,10,
      p0x-10,-p0z-10,10, p0x+10,-p0z+10,10, p0x-10,-p0z+10,10,
      p1x-10,-p1z-10,10, p1x+10,-p1z-10,10, p1x+10,-p1z+10,10,
      p1x-10,-p1z-10,10, p1x+10,-p1z+10,10, p1x-10,-p1z+10,10,
    ]
    let data = vertices.withUnsafeBufferPointer { FlutterStandardTypedData(float32: Data(buffer: $0)) }
    renderer.update([
      "bed":200,"depth":200,"plateCount":4,"activePlate":0,"vertices":data,
      "objects":[
        ["id":"p0","name":"A.stl","plate":0,"start":0,"count":6],
        ["id":"p1","name":"B.stl","plate":1,"start":6,"count":6],
      ],
    ], replaceMesh:true)
    XCTAssertEqual(renderer.gridCount, 8)
    let off0 = renderer.plateCenterOffset(0), off1 = renderer.plateCenterOffset(1)
    XCTAssertEqual(off0.x, p0x, accuracy:0.01)
    XCTAssertEqual(off0.y, p0z, accuracy:0.01)
    XCTAssertEqual(off1.x, p1x, accuracy:0.01)
    XCTAssertEqual(renderer.plateCenterOffset(3).y, stepX / 2, accuracy:0.01)
    renderer.activePlate = 1
    XCTAssertEqual(renderer.plateCenterOffset(0), off0)
    XCTAssertEqual(renderer.plateCenterOffset(1), off1)
    renderer.activePlate = 0
    let size = CGSize(width:1000,height:1000)
    let s0 = CGPoint(x:CGFloat(500 + p0x), y:CGFloat(500 + p0z))
    let s1 = CGPoint(x:CGFloat(500 + p1x), y:CGFloat(500 + p1z))
    let s3 = CGPoint(x:CGFloat(500 + p0x), y:CGFloat(500 + stepX / 2))
    XCTAssertEqual(renderer.pickPlate(s0,size:size), 0)
    XCTAssertEqual(renderer.pickPlate(s1,size:size), 1)
    XCTAssertEqual(renderer.pickPlate(s3,size:size), 3)
    let hit = try XCTUnwrap(renderer.pick(s1,size:size))
    XCTAssertEqual(hit.id, "p1")
    XCTAssertEqual(hit.plate, 1)
    XCTAssertNil(renderer.beginMove(s1,size:size))
    XCTAssertFalse(renderer.isSelectedObjectAt(s0,size:size))
    renderer.selected = "p0"
    XCTAssertTrue(renderer.isSelectedObjectAt(s0,size:size))
    XCTAssertEqual(renderer.beginMove(s0,size:size), "p0")
  }

  func testProjectedPlateControlsMatchTheHostArtwork() throws {
    let (_, renderer) = try viewport(ViewportMessenger())
    renderer.lastProjection = simd_float4x4(columns: (
      SIMD4(0.002,0,0,0), SIMD4(0,0,-0.002,0), SIMD4(0,-0.002,0,0), SIMD4(0,0,0.5,1)))
    renderer.update(["bed": 200, "depth": 200, "plateCount": 4, "activePlate": 0], replaceMesh: false)
    let size = CGSize(width: 1000, height: 1000)
    let controls = renderer.projectedPlateControls(size: size)
    let p0 = try XCTUnwrap(controls.first { $0.plate == 0 })
    let p1 = try XCTUnwrap(controls.first { $0.plate == 1 })
    XCTAssertTrue(p0.active); XCTAssertFalse(p1.active)
    XCTAssertEqual(p0.matrix.count, 16)
    XCTAssertEqual(p0.corners.count, 4); XCTAssertEqual(p1.corners.count, 4)
    XCTAssertGreaterThan(p0.minIconAxis, 10)
    XCTAssertEqual(p0.minIconAxis, 18, accuracy: 0.25)
    XCTAssertTrue(p0.corners.allSatisfy { $0.x > 352 && $0.x < 400 })
    XCTAssertLessThan(p0.corners[0].y, p0.corners[2].y)
    XCTAssertTrue(p1.corners.allSatisfy { $0.x > 600 })
    renderer.updatePlateStates([
      ["locked": false, "canRemove": true, "canOrient": true, "canArrange": true, "canLock": true, "canSettings": true],
      ["locked": true, "canRemove": true, "canOrient": false, "canArrange": false, "canLock": true, "canSettings": true],
    ])
    let ix0 = (p0.corners[0].x + p0.corners[1].x) / 2
    let ly0 = p0.corners[0].y + (3 * 52 + 20) / 248 * (p0.corners[2].y - p0.corners[0].y)
    let ix1 = (p1.corners[0].x + p1.corners[1].x) / 2
    let oy1 = p1.corners[0].y + (52 + 20) / 248 * (p1.corners[2].y - p1.corners[0].y)
    let lock = CGPoint(x: ix0, y: ly0)
    let disabledOrient = CGPoint(x: ix1, y: oy1)

    // RunnerTests has independent compilation conditions. Check the assets of
    // its actual host app to determine whether there should be native controls.
    let atlas = FlutterDartProject.lookupKey(forAsset: "assets/icons/plate/plate_icons_atlas.png")
    let atlasBundled = [Bundle.main, Bundle(for: PlateRenderer.self)].contains { bundle in
      bundle.url(forResource: atlas, withExtension: nil) != nil ||
        bundle.url(forResource: "plate_icons_atlas", withExtension: "png",
                   subdirectory: "Frameworks/App.framework/flutter_assets/assets/icons/plate") != nil
    }
    XCTAssertNil(renderer.pickPlateAction(disabledOrient, size: size))
    if atlasBundled {
      XCTAssertNotNil(renderer.iconTexture)
      XCTAssertEqual(renderer.pickPlateAction(lock, size: size), PlateActionHit(plate: 0, action: "lock"))
      XCTAssertEqual(renderer.pickPlateAction(disabledOrient, size: size, enabledOnly: false),
                     PlateActionHit(plate: 1, action: "orient"))
    } else {
      XCTAssertNil(renderer.iconTexture)
      XCTAssertNil(renderer.pickPlateAction(lock, size: size))
      XCTAssertNil(renderer.pickPlateAction(lock, size: size, enabledOnly: false))
      XCTAssertNil(renderer.pickPlateAction(disabledOrient, size: size, enabledOnly: false))
    }
  }
  func testPinDragOnTiltedPlaneSelectsOnlyThatPinAndCommitsOnce() throws {
    let messenger=ViewportMessenger(),press=ViewportPress()
    let (viewport,renderer)=try viewport(messenger)
    let d=try connectors(renderer,normal:[0.3,0.2,1])
    let h=try XCTUnwrap(d.handles.first {$0.kind == .center && $0.index == 1})
    XCTAssertEqual(d.hit(CGPoint(x:h.point.x+18,y:h.point.y))?.index,1)
    let buffer=renderer.meshBuffer,(u,v)=cutBasis(d.plane.normal)
    let end=try XCTUnwrap(d.projection.project(d.plane.origin+u*11+v*0))
    sendCut(viewport,press,.began,h.point);sendCut(viewport,press,.changed,end)
    let preview=try XCTUnwrap(renderer.cutPlaneLayout(size:CGSize(width:1000,height:1000))?.connectors)
    XCTAssertEqual(preview.positions[0],SIMD2(-8,2))
    XCTAssertEqual(preview.positions[1].x,11,accuracy:0.001)
    XCTAssertEqual(preview.positions[1].y,0,accuracy:0.001)
    XCTAssertEqual(preview.selected,1)
    XCTAssertTrue(renderer.meshBuffer === buffer)
    XCTAssertNil(renderer.move);XCTAssertNil(renderer.gizmo.drag);XCTAssertNil(renderer.cutPlane.grips.drag)
    XCTAssertTrue(messenger.calls.isEmpty)
    sendCut(viewport,press,.ended,end);sendCut(viewport,press,.ended,end)
    XCTAssertEqual(messenger.calls.count,1);XCTAssertEqual(messenger.calls.first?.method,"cutConnectorChanged")
    let args=try XCTUnwrap(messenger.calls.first?.arguments as? [String:Any])
    XCTAssertEqual(args["index"] as? Int,1);XCTAssertEqual(args["version"] as? Int,3);XCTAssertEqual(args["revision"] as? Int,17)
    let uv=try XCTUnwrap(args["position"] as? [Double])
    XCTAssertEqual(uv[0],11,accuracy:0.001);XCTAssertEqual(uv[1],0,accuracy:0.001)
  }
  func testDovetailRotationPreservesPositionAndUsesPlaneAngle() throws {
    let messenger=ViewportMessenger(),press=ViewportPress()
    let (viewport,renderer)=try viewport(messenger)
    let d=try connectors(renderer,kind:"dovetail")
    let h=try XCTUnwrap(d.handles.first {$0.kind == .rotation})
    XCTAssertEqual(d.hit(h.point)?.kind,.rotation)
    let (u,v)=cutBasis(d.plane.normal),a=Float.pi/6
    let center=d.plane.origin+u*2-v*3
    let end=try XCTUnwrap(d.projection.project(center+(u*cos(a)+v*sin(a))*h.worldLength))
    sendCut(viewport,press,.began,h.point);sendCut(viewport,press,.changed,end);sendCut(viewport,press,.ended,end)
    let args=try XCTUnwrap(messenger.calls.first?.arguments as? [String:Any])
    XCTAssertEqual(args["direction"] as? Double ?? 0,30,accuracy:0.001)
    let uv=try XCTUnwrap(args["position"] as? [Double])
    XCTAssertEqual(uv,[2,-3]);XCTAssertEqual(args["kind"] as? String,"dovetail")
  }
  func testEdgeOnConnectorAxisAndCancellationKeepDraftSafe() throws {
    let messenger=ViewportMessenger(),press=ViewportPress()
    let (viewport,renderer)=try viewport(messenger)
    let d=try connectors(renderer,normal:[1,0,0])
    let h=try XCTUnwrap(d.handles.first {$0.kind == .u})
    XCTAssertTrue(h.fallback)
    let end=CGPoint(x:h.point.x+(h.point.x-h.anchor.x)/2,y:h.point.y+(h.point.y-h.anchor.y)/2)
    sendCut(viewport,press,.began,h.point);sendCut(viewport,press,.changed,end)
    let drag=try XCTUnwrap(renderer.cutPlane.connectors.drag)
    XCTAssertEqual(drag.position.x,-8+h.worldLength/2,accuracy:0.001)
    XCTAssertEqual(drag.position.y,2,accuracy:0.001)
    NotificationCenter.default.post(name:UIApplication.willResignActiveNotification,object:nil)
    sendCut(viewport,press,.ended,end)
    XCTAssertNil(renderer.cutPlane.connectors.drag);XCTAssertTrue(messenger.calls.isEmpty)
    sendCut(viewport,press,.began,h.point);sendCut(viewport,press,.changed,end)
    messenger.deliver("setSelection",["selected":"other","selectedIds":["other"]])
    sendCut(viewport,press,.ended,end)
    XCTAssertNil(renderer.cutPlane.state);XCTAssertTrue(messenger.calls.isEmpty)
    let reset=try connectors(renderer),center=try XCTUnwrap(reset.handles.first {$0.kind == .center})
    messenger.acceptMove=false
    sendCut(viewport,press,.began,center.point)
    sendCut(viewport,press,.ended,CGPoint(x:center.point.x+25,y:center.point.y))
    XCTAssertNil(renderer.cutPlane.connectors.drag)
    XCTAssertEqual(renderer.cutPlane.connectors.positions[0],SIMD2(-8,2))
    renderer.update(scene(),replaceMesh:true);XCTAssertNil(renderer.cutPlane.state)
  }
  func testCutPlaneTranslationLeavesModelUntouchedAndCommitsOnlyOnce() throws {
    let messenger = ViewportMessenger(), press = ViewportPress()
    let (viewport, renderer) = try viewport(messenger)
    let layout = try cut(renderer), h = try XCTUnwrap(layout.handles.first { $0.axis == 0 })
    let buffer = renderer.meshBuffer
    XCTAssertEqual(layout.hit(CGPoint(x:h.tip.x+18,y:h.tip.y))?.axis,0)
    sendCut(viewport,press,.began,h.tip)
    let end = CGPoint(x:h.tip.x+50,y:h.tip.y)
    sendCut(viewport,press,.changed,end)
    XCTAssertEqual(renderer.cutPlane.preview!.origin.x,10,accuracy:0.001)
    XCTAssertTrue(renderer.meshBuffer === buffer)
    XCTAssertNil(renderer.gizmo.drag); XCTAssertNil(renderer.move)
    XCTAssertTrue(messenger.calls.isEmpty)
    sendCut(viewport,press,.ended,end);sendCut(viewport,press,.ended,end)
    let calls = messenger.calls.filter { $0.method == "cutPlaneChanged" }
    XCTAssertEqual(calls.count,1)
    let args = try XCTUnwrap(calls.first?.arguments as? [String:Any])
    XCTAssertEqual(args["version"] as? Int,1); XCTAssertEqual(args["revision"] as? Int,17)
    let origin = try XCTUnwrap(args["origin"] as? [Double])
    XCTAssertEqual(origin[0],10,accuracy:0.001); XCTAssertEqual(origin[2],10,accuracy:0.001)
    XCTAssertNil(renderer.gizmoLayout(size:CGSize(width:1000,height:1000)))
  }
  func testCutPlaneTiltAndCameraParallelTranslationStayUsable() throws {
    let messenger = ViewportMessenger(), press = ViewportPress()
    let (viewport, renderer) = try viewport(messenger)
    var layout = try cut(renderer)
    let z = try XCTUnwrap(layout.handles.first { $0.axis == 2 })
    XCTAssertTrue(z.fallback)
    sendCut(viewport,press,.began,z.tip)
    let direction = renderer.cutPlane.grips.drag!.screenAxis
    sendCut(viewport,press,.changed,CGPoint(x:z.tip.x+CGFloat(direction.x*48),y:z.tip.y+CGFloat(direction.y*48)))
    XCTAssertGreaterThan(renderer.cutPlane.preview!.origin.y,10.1)
    sendCut(viewport,press,.cancelled,z.tip)
    layout = try cut(renderer,tool:"rotate")
    XCTAssertEqual(layout.handles.map { $0.axis },[0,1])
    let h = try XCTUnwrap(layout.handles.first { $0.axis == 0 })
    sendCut(viewport,press,.began,h.tip)
    let d = try XCTUnwrap(renderer.cutPlane.grips.drag)
    XCTAssertNil(d.lastAngle) // Edge-on ring deliberately uses its tangent.
    let end = CGPoint(x:h.tip.x+CGFloat(d.tangent.x * 88 * .pi / 4),y:h.tip.y+CGFloat(d.tangent.y * 88 * .pi / 4))
    sendCut(viewport,press,.changed,end)
    let plane = try XCTUnwrap(renderer.cutPlane.preview)
    XCTAssertEqual(plane.origin.y,10.1,accuracy:0.001)
    XCTAssertEqual(plane.normal.y,sqrt(0.5),accuracy:0.001)
    XCTAssertEqual(plane.normal.z,sqrt(0.5),accuracy:0.001)
    sendCut(viewport,press,.ended,end)
    let args = try XCTUnwrap(messenger.calls.last?.arguments as? [String:Any])
    let normal = try XCTUnwrap(args["normal"] as? [Double])
    XCTAssertEqual(normal[1],-sqrt(0.5),accuracy:0.001)
    XCTAssertEqual(normal[2],sqrt(0.5),accuracy:0.001)
  }
  func testCutPlaneCancellationRejectsLateCommitsAndAcceptsPencil() throws {
    let messenger = ViewportMessenger(), press = ViewportPress()
    let (viewport, renderer) = try viewport(messenger)
    let recognizer = try XCTUnwrap(viewport.view().gestureRecognizers?.compactMap { $0 as? UILongPressGestureRecognizer }.first)
    XCTAssertEqual(recognizer.minimumPressDuration,0)
    XCTAssertTrue(recognizer.allowedTouchTypes.contains(NSNumber(value:UITouch.TouchType.direct.rawValue)))
    XCTAssertTrue(recognizer.allowedTouchTypes.contains(NSNumber(value:UITouch.TouchType.stylus.rawValue)))
    let layout = try cut(renderer), h = layout.handles[0], end = CGPoint(x:layout.handles[0].tip.x+40,y:layout.handles[0].tip.y)
    sendCut(viewport,press,.began,h.tip);sendCut(viewport,press,.changed,end)
    NotificationCenter.default.post(name:UIApplication.willResignActiveNotification,object:nil)
    sendCut(viewport,press,.ended,end)
    XCTAssertNil(renderer.cutPlane.grips.drag);XCTAssertTrue(messenger.calls.isEmpty)
    sendCut(viewport,press,.began,h.tip);sendCut(viewport,press,.changed,end)
    messenger.deliver("setSelection",["selected":"other","selectedIds":["other"]])
    sendCut(viewport,press,.ended,end)
    XCTAssertNil(renderer.cutPlane.state);XCTAssertTrue(messenger.calls.isEmpty)
    _ = try cut(renderer);messenger.acceptMove=false
    sendCut(viewport,press,.began,h.tip);sendCut(viewport,press,.ended,end)
    XCTAssertNil(renderer.cutPlane.grips.drag)
    XCTAssertEqual(renderer.cutPlane.preview!.origin.x,0,accuracy:0.001)
    renderer.update(scene(),replaceMesh:true); XCTAssertNil(renderer.cutPlane.state)
  }

  func testFacetPaintingCommitsStrokeAndCancellationDoesNotModifyModel() throws {
    let messenger = ViewportMessenger()
    let (viewport, renderer) = try viewport(messenger)
    messenger.deliver("setPainting",["paintTool":"support","paintValue":1,"brushRadius":2.0])
    let press = ViewportPress()
    func stroke(_ phase: UIGestureRecognizer.State, _ point: CGPoint) {
      press.phase=phase;press.point=point
      viewport.perform(NSSelectorFromString("paintModel:"),with:press)
    }
    let point=CGPoint(x:520,y:480)
    stroke(.began,point)
    XCTAssertEqual(renderer.paintStroke?.id,"part")
    XCTAssertFalse(try XCTUnwrap(renderer.paintStroke).faces.isEmpty)
    stroke(.changed,CGPoint(x:480,y:520))
    XCTAssertTrue(messenger.calls.filter{$0.method=="paintFaces"}.isEmpty)
    stroke(.ended,point)
    let args=try XCTUnwrap(messenger.calls.first{$0.method=="paintFaces"}?.arguments as? [String:Any])
    XCTAssertEqual(args["revision"] as? Int,17)
    XCTAssertEqual(args["tool"] as? String,"support")
    XCTAssertTrue(try XCTUnwrap(args["faces"] as? [Int]).allSatisfy{(0...1).contains($0)})
    renderer.update(scene(),replaceMesh:true)
    XCTAssertNil(renderer.paintStroke)
    stroke(.began,point);stroke(.cancelled,point)
    XCTAssertNil(renderer.paintStroke)
    XCTAssertEqual(messenger.calls.filter{$0.method=="paintFaces"}.count,1)
    stroke(.began,CGPoint(x:10,y:10));stroke(.ended,CGPoint(x:10,y:10))
    XCTAssertEqual(messenger.calls.filter{$0.method=="paintFaces"}.count,1)
    messenger.acceptMove=false
    stroke(.began,point);stroke(.ended,point)
    XCTAssertNil(renderer.paintStroke)
  }

  func testRegionPaintingCommitsOneFacetAndHonorsCancellation() throws {
    let messenger = ViewportMessenger()
    let (viewport, renderer) = try viewport(messenger)
    messenger.deliver("setPainting", [
      "paintTool": "seam", "paintValue": 2, "paintSelection": "smartFill", "paintConfiguration": 8
    ])
    let press = ViewportPress()
    let point = CGPoint(x: 520, y: 480)
    func stroke(_ phase: UIGestureRecognizer.State, _ location: CGPoint) {
      press.phase = phase; press.point = location
      viewport.perform(NSSelectorFromString("paintModel:"), with: press)
    }

    stroke(.began, point)
    let seed = try XCTUnwrap(renderer.paintStroke?.seed)
    stroke(.changed, CGPoint(x: 480, y: 520))
    XCTAssertEqual(renderer.paintStroke?.seed, seed)
    XCTAssertTrue(renderer.paintStroke?.faces.isEmpty == true)
    stroke(.cancelled, point)
    XCTAssertTrue(messenger.calls.isEmpty)

    stroke(.began, point)
    stroke(.ended, point)
    let args = try XCTUnwrap(messenger.calls.first { $0.method == "paintRegion" }?.arguments as? [String: Any])
    XCTAssertEqual(args["facet"] as? Int, seed)
    XCTAssertEqual(args["configuration"] as? Int, 8)
    XCTAssertEqual(args["revision"] as? Int, 17)
    XCTAssertEqual(args["value"] as? Int, 2)
    XCTAssertTrue(messenger.calls.allSatisfy { $0.method != "paintFaces" })
  }

  func testPaintingIgnoresModifiersAndSupportsDirectAndPencilInput() throws {
    let messenger = ViewportMessenger()
    let (viewport, renderer) = try viewport(messenger)
    messenger.deliver("setPainting",["paintTool":"seam","paintValue":2])
    let press=try XCTUnwrap(viewport.view().gestureRecognizers?.compactMap{$0 as? UILongPressGestureRecognizer}.first{$0.minimumPressDuration == 0})
    XCTAssertTrue(press.allowedTouchTypes.contains(NSNumber(value:UITouch.TouchType.direct.rawValue)))
    XCTAssertTrue(press.allowedTouchTypes.contains(NSNumber(value:UITouch.TouchType.stylus.rawValue)))
    var data=scene();var ranges=data["objects"] as! [[String:Any]]
    ranges[0]["volumeType"]="modifier";data["objects"]=ranges
    renderer.update(data,replaceMesh:true)
    XCTAssertNotNil(renderer.pick(CGPoint(x:500,y:500),size:CGSize(width:1000,height:1000)))
    XCTAssertNil(renderer.pick(CGPoint(x:500,y:500),size:CGSize(width:1000,height:1000),paintableOnly:true))
  }

  func testHoldSupportsFingerAndPencilAndCommitsOnlyOnce() throws {
    let messenger = ViewportMessenger()
    let (viewport, renderer) = try viewport(messenger)
    let recognizers = viewport.view().gestureRecognizers ?? []
    let hold = try XCTUnwrap(recognizers.compactMap { $0 as? UILongPressGestureRecognizer }.first { $0.minimumPressDuration > 0 })
    let pan = try XCTUnwrap(recognizers.compactMap { $0 as? UIPanGestureRecognizer }.first)
    XCTAssertEqual(hold.minimumPressDuration, 0.35)
    XCTAssertTrue(hold.allowedTouchTypes.contains(NSNumber(value: UITouch.TouchType.direct.rawValue)))
    XCTAssertTrue(hold.allowedTouchTypes.contains(NSNumber(value: UITouch.TouchType.stylus.rawValue)))
    XCTAssertTrue(viewport.gestureRecognizer(hold, shouldRecognizeSimultaneouslyWith: pan))
    let buffer = renderer.meshBuffer
    let press = ViewportPress()
    send(viewport, press, .began, CGPoint(x: 500, y: 500))
    XCTAssertEqual(renderer.move?.id, "part")
    send(viewport, press, .changed, CGPoint(x: 550, y: 525))
    send(viewport, press, .changed, CGPoint(x: 600, y: 550))
    XCTAssertEqual(renderer.move!.offset.x, 20, accuracy: 0.001)
    XCTAssertEqual(renderer.move!.offset.y, 0)
    XCTAssertEqual(renderer.move!.offset.z, 10, accuracy: 0.001)
    XCTAssertTrue(renderer.meshBuffer === buffer)
    XCTAssertTrue(messenger.calls.filter { $0.method == "moveObject" }.isEmpty)
    send(viewport, press, .ended, CGPoint(x: 600, y: 550))
    let moves = messenger.calls.filter { $0.method == "moveObject" }
    XCTAssertEqual(moves.count, 1)
    let args = try XCTUnwrap(moves.first?.arguments as? [String: Any])
    XCTAssertEqual(args["id"] as? String, "part")
    XCTAssertEqual(args["revision"] as? Int, 17)
    XCTAssertEqual(try XCTUnwrap(args["dx"] as? Double), 20, accuracy: 0.001)
    XCTAssertEqual(try XCTUnwrap(args["dy"] as? Double), -10, accuracy: 0.001)
    XCTAssertNotNil(renderer.move) // preview remains until the committed mesh arrives
    renderer.update(scene(), replaceMesh: true)
    XCTAssertNil(renderer.move)
  }

  func testCancellationEmptySpaceAndUnmovedHoldDoNotCommit() throws {
    let messenger = ViewportMessenger()
    let (viewport, renderer) = try viewport(messenger)
    let press = ViewportPress()
    send(viewport, press, .began, CGPoint(x: 100, y: 100))
    XCTAssertNil(renderer.move)
    send(viewport, press, .ended, CGPoint(x: 200, y: 200))
    send(viewport, press, .began, CGPoint(x: 500, y: 500))
    send(viewport, press, .ended, CGPoint(x: 500, y: 500))
    XCTAssertNil(renderer.move)
    send(viewport, press, .began, CGPoint(x: 500, y: 500))
    send(viewport, press, .changed, CGPoint(x: 600, y: 550))
    send(viewport, press, .cancelled, CGPoint(x: 600, y: 550))
    XCTAssertNil(renderer.move)
    XCTAssertTrue(messenger.calls.filter { $0.method == "moveObject" }.isEmpty)
    XCTAssertEqual(renderer.pick(CGPoint(x: 500, y: 500), size: CGSize(width: 1000, height: 1000))?.id, "part")
  }

  func testSceneChangesAndRejectedCommitsCancelPreview() throws {
    let messenger = ViewportMessenger()
    messenger.acceptMove = false
    let (viewport, renderer) = try viewport(messenger)
    let press = ViewportPress()
    send(viewport, press, .began, CGPoint(x: 500, y: 500))
    send(viewport, press, .ended, CGPoint(x: 600, y: 550))
    XCTAssertNil(renderer.move)
    send(viewport, press, .began, CGPoint(x: 500, y: 500))
    renderer.update(scene(), replaceMesh: true)
    send(viewport, press, .ended, CGPoint(x: 600, y: 550))
    XCTAssertEqual(messenger.calls.filter { $0.method == "moveObject" }.count, 1)
    messenger.deliver("setMovementEnabled", false)
    let hold = try XCTUnwrap(viewport.view().gestureRecognizers?.compactMap { $0 as? UILongPressGestureRecognizer }.first { $0.minimumPressDuration > 0 })
    XCTAssertFalse(viewport.gestureRecognizerShouldBegin(hold))
    send(viewport, press, .began, CGPoint(x: 500, y: 500))
    XCTAssertNil(renderer.move)
  }

  func testEmptyBedOpensContextMenuButObjectAndBackgroundDoNot() throws {
    let messenger = ViewportMessenger()
    let (viewport, renderer) = try viewport(messenger)
    let press = ViewportPress()
    send(viewport, press, .began, CGPoint(x: -500, y: 500))
    send(viewport, press, .ended, CGPoint(x: -500, y: 500))
    XCTAssertTrue(messenger.calls.isEmpty)
    send(viewport, press, .began, CGPoint(x: 700, y: 650))
    XCTAssertNil(renderer.move)
    let menus = messenger.calls.filter { $0.method == "plateContextMenu" }
    XCTAssertEqual(menus.count, 1)
    let point = try XCTUnwrap(menus.first?.arguments as? [String: Double])
    XCTAssertEqual(point["x"], 700)
    XCTAssertEqual(point["y"], 650)
    send(viewport, press, .ended, CGPoint(x: 700, y: 650))
    send(viewport, press, .began, CGPoint(x: 500, y: 500))
    XCTAssertNotNil(renderer.move)
    XCTAssertEqual(messenger.calls.filter { $0.method == "plateContextMenu" }.count, 1)
    XCTAssertEqual(messenger.calls.filter { $0.method == "moveStarted" }.count, 1)
    send(viewport, press, .cancelled, CGPoint(x: 500, y: 500))
  }

  func testLabelsFollowModelsAndDoNotInterceptGestures() throws {
    let messenger = ViewportMessenger()
    let (viewport, renderer) = try viewport(messenger)
    let size = CGSize(width: 1000, height: 1000)
    XCTAssertTrue(renderer.projectedLabels(size: size).isEmpty)
    messenger.deliver("setShowLabels", true)
    renderer.selectedIds = ["part"]
    let projected = try XCTUnwrap(renderer.projectedLabels(size: size).first)
    XCTAssertEqual(projected.name, "Deckel.stl")
    XCTAssertEqual(projected.point.x, 500, accuracy: 0.01)
    XCTAssertEqual(projected.point.y, 500, accuracy: 0.01)
    XCTAssertTrue(projected.selected)
    renderer.onLabels?([projected])
    let label = try XCTUnwrap(viewport.view().subviews.compactMap { $0 as? UILabel }.first)
    XCTAssertEqual(label.text, "Deckel.stl")
    XCTAssertFalse(label.isUserInteractionEnabled)
    XCTAssertEqual(label.layer.borderWidth, 2)
    let press = ViewportPress()
    send(viewport, press, .began, CGPoint(x: 500, y: 500))
    send(viewport, press, .changed, CGPoint(x: 600, y: 550))
    let moved = try XCTUnwrap(renderer.projectedLabels(size: size).first)
    XCTAssertEqual(moved.point.x, 600, accuracy: 0.01)
    XCTAssertEqual(moved.point.y, 550, accuracy: 0.01)
    send(viewport, press, .cancelled, CGPoint(x: 600, y: 550))
    renderer.lastProjection.columns.3.x = 3 // outside viewport
    XCTAssertTrue(renderer.projectedLabels(size: size).isEmpty)
    renderer.onLabels?(renderer.projectedLabels(size: size))
    XCTAssertTrue(viewport.view().subviews.compactMap { $0 as? UILabel }.isEmpty)
    messenger.deliver("setShowLabels", false)
    XCTAssertTrue(renderer.projectedLabels(size: size).isEmpty)
    renderer.update(["vertices": FlutterStandardTypedData(float32: Data())], replaceMesh: true)
    renderer.showLabels = true
    XCTAssertTrue(renderer.projectedLabels(size: size).isEmpty)
  }

  private func sendTransform(_ viewport: MetalViewport, _ press: ViewportPress,
                             _ phase: UIGestureRecognizer.State, _ point: CGPoint) {
    press.phase = phase; press.point = point
    viewport.perform(NSSelectorFromString("transformObject:"),with:press)
  }
  private func gizmo(_ renderer: PlateRenderer, _ tool: GizmoTool) throws -> GizmoLayout {
    renderer.selected = "part"; renderer.selectedIds = ["part"]; renderer.gizmo.tool = tool
    return try XCTUnwrap(renderer.gizmoLayout(size:CGSize(width:1000,height:1000)))
  }
  func testAxisHandlesPreviewOnGPUAndCommitOneWorldSpaceMove() throws {
    let messenger = ViewportMessenger(), press = ViewportPress()
    let (viewport, renderer) = try viewport(messenger)
    let layout = try gizmo(renderer,.move), x = try XCTUnwrap(layout.handles.first { $0.axis == 0 })
    let recognizer = try XCTUnwrap(viewport.view().gestureRecognizers?.compactMap { $0 as? UILongPressGestureRecognizer }.first { $0.minimumPressDuration == 0 })
    XCTAssertTrue(recognizer.allowedTouchTypes.contains(NSNumber(value:UITouch.TouchType.direct.rawValue)))
    XCTAssertTrue(recognizer.allowedTouchTypes.contains(NSNumber(value:UITouch.TouchType.stylus.rawValue)))
    XCTAssertEqual(layout.hit(CGPoint(x:x.tip.x+18,y:x.tip.y))?.axis,0)
    XCTAssertNil(layout.hit(CGPoint(x:20,y:20)))
    let buffer = renderer.meshBuffer
    sendTransform(viewport,press,.began,x.tip)
    let end = CGPoint(x:x.tip.x+50,y:x.tip.y)
    sendTransform(viewport,press,.changed,end)
    XCTAssertTrue(renderer.meshBuffer === buffer)
    XCTAssertEqual(renderer.gizmo.drag!.delta[0],10,accuracy:0.001)
    XCTAssertTrue(messenger.calls.isEmpty)
    renderer.showLabels = true
    XCTAssertEqual(renderer.projectedLabels(size:CGSize(width:1000,height:1000)).first!.point.x,550,accuracy:0.01)
    sendTransform(viewport,press,.ended,end)
    sendTransform(viewport,press,.ended,end)
    let calls = messenger.calls.filter { $0.method == "transformObject" }
    XCTAssertEqual(calls.count,1)
    let args = try XCTUnwrap(calls.first?.arguments as? [String:Any])
    XCTAssertEqual(args["id"] as? String,"part"); XCTAssertEqual(args["revision"] as? Int,17)
    XCTAssertEqual(args["tool"] as? String,"move")
    XCTAssertEqual((args["delta"] as! [Double])[0],10,accuracy:0.001)
    renderer.update(scene(),replaceMesh:true); XCTAssertNil(renderer.gizmo.drag)
  }
  func testRotationRingsTrackAnglesAndPreviewAroundThePivot() throws {
    let messenger = ViewportMessenger(), press = ViewportPress()
    let (viewport, renderer) = try viewport(messenger)
    let layout = try gizmo(renderer,.rotate)
    let ring = try XCTUnwrap(layout.handles.first { $0.axis == 2 })
    let a = ring.points[12], b = ring.points[36] // +90 degrees, away from crossings
    XCTAssertEqual(layout.hit(a)?.axis,2)
    sendTransform(viewport,press,.began,a); sendTransform(viewport,press,.changed,b)
    let drag = try XCTUnwrap(renderer.gizmo.drag)
    XCTAssertEqual(drag.delta[2],90,accuracy:0.01)
    let pivot = drag.target.pivot, transformed = drag.preview * SIMD4(pivot+gizmoAxes[0]*10,1)
    XCTAssertEqual(transformed.x,pivot.x,accuracy:0.001)
    XCTAssertEqual(transformed.z,pivot.z-10,accuracy:0.001)
    sendTransform(viewport,press,.ended,b)
    XCTAssertEqual(messenger.calls.filter { $0.method == "transformObject" }.count,1)
  }
  func testScalingUsesLocalAxesAndUniformHandleAndClampsBeforeZero() throws {
    let messenger = ViewportMessenger(), press = ViewportPress()
    let (viewport, renderer) = try viewport(messenger)
    renderer.ranges[0]["rotation"] = [0.0,0.0,90.0]
    var layout = try gizmo(renderer,.scale)
    let x = try XCTUnwrap(layout.handles.first { $0.axis == 0 })
    XCTAssertEqual(layout.hit(x.tip)?.axis,0) // camera-facing Z must not obscure X
    let z = try XCTUnwrap(layout.handles.first { $0.axis == 2 })
    XCTAssertTrue(z.fallback); XCTAssertGreaterThan(hypot(z.tip.x-x.tip.x,z.tip.y-x.tip.y),44)
    sendTransform(viewport,press,.began,x.tip)
    sendTransform(viewport,press,.changed,CGPoint(x:x.tip.x,y:x.tip.y-CGFloat(log(2.0)*100)))
    let drag = try XCTUnwrap(renderer.gizmo.drag)
    XCTAssertEqual(drag.delta[0],2,accuracy:0.001)
    XCTAssertEqual(drag.delta[1],1); XCTAssertEqual(drag.delta[2],1)
    let point = drag.preview * SIMD4(drag.target.pivot+gizmoAxes[1]*10,1)
    XCTAssertEqual(point.z,drag.target.pivot.z-20,accuracy:0.001)
    sendTransform(viewport,press,.cancelled,x.tip)
    layout = try gizmo(renderer,.scale)
    sendTransform(viewport,press,.began,layout.origin)
    sendTransform(viewport,press,.changed,CGPoint(x:layout.origin.x+CGFloat(log(2.0)*100*sqrt(2.0)),y:layout.origin.y))
    for v in renderer.gizmo.drag!.delta { XCTAssertEqual(v,2,accuracy:0.001) }
    sendTransform(viewport,press,.changed,CGPoint(x:layout.origin.x-10000,y:layout.origin.y))
    for v in renderer.gizmo.drag!.delta { XCTAssertEqual(v,0.01,accuracy:0.00001) }
  }
  func testGroupGizmosUseCombinedBoundsPreviewOnlySelectionAndCommitAllIDs() throws {
    let size = CGSize(width:1000,height:1000)
    for tool in [GizmoTool.move, .rotate, .scale] {
      let messenger = ViewportMessenger(), press = ViewportPress()
      let (viewport, renderer) = try viewport(messenger)
      var args = scene(), vertices = [Float](), ranges = [[String:Any]]()
      for (index, x) in [Float(-30),30,70].enumerated() {
        let half: Float = index == 1 ? 20 : 10
        let points: [Float] = [x-half,-10,10, x+half,-10,10, x+half,10,10,
                               x-half,-10,10, x+half,10,10, x-half,10,10]
        ranges.append(["id":"part\(index)","name":"Teil \(index)","start":vertices.count/3,"count":6,
                       "pivot":[x,0,10],"rotation":[20,35,Float(index)*40],
                       "bounds":[x-half,-10,10,x+half,10,10]])
        vertices += points
      }
      args["vertices"] = FlutterStandardTypedData(float32:vertices.withUnsafeBytes { Data($0) })
      args["objects"] = ranges; args["selected"] = "part1"; args["selectedIds"] = ["part0","part1"]
      renderer.update(args,replaceMesh:true); renderer.gizmo.tool = tool; renderer.showLabels = true
      let layout = try XCTUnwrap(renderer.gizmoLayout(size:size)), buffer = renderer.meshBuffer
      XCTAssertEqual(layout.target.ids,["part0","part1"])
      XCTAssertEqual(layout.target.pivot.x,5,accuracy:0.001) // centre of bounds [-40,50]
      XCTAssertEqual(layout.target.orientation,matrix_identity_float3x3)
      let start: CGPoint, end: CGPoint
      if tool == .rotate {
        let ring = try XCTUnwrap(layout.handles.first { $0.axis == 2 })
        start = ring.points[12]; end = ring.points[36]
      } else {
        let x = try XCTUnwrap(layout.handles.first { $0.axis == 0 })
        start = x.tip
        end = CGPoint(x:start.x+(tool == .move ? 50 : CGFloat(log(2.0)*100)),y:start.y)
      }
      sendTransform(viewport,press,.began,start); sendTransform(viewport,press,.changed,end)
      let drag = try XCTUnwrap(renderer.gizmo.drag)
      let labels = renderer.projectedLabels(size:size).sorted { $0.id < $1.id }
      XCTAssertEqual(labels.count,3); XCTAssertTrue(renderer.meshBuffer === buffer)
      for index in 0..<3 {
        let x = [Float(-30),30,70][index]
        let original = SIMD4<Float>(x,10.1,0,1)
        let world = index < 2 ? drag.preview * original : original
        let projected = try XCTUnwrap(layout.projection.project(SIMD3(world.x,world.y,world.z)))
        XCTAssertEqual(labels[index].point.x,projected.x,accuracy:0.01)
        XCTAssertEqual(labels[index].point.y,projected.y,accuracy:0.01)
      }
      if tool == .move { XCTAssertEqual(labels[0].point.x,400,accuracy:0.01) }
      if tool == .rotate { XCTAssertEqual(labels[0].point.x,525,accuracy:0.01); XCTAssertEqual(labels[0].point.y,675,accuracy:0.01) }
      if tool == .scale { XCTAssertEqual(labels[0].point.x,175,accuracy:0.01); XCTAssertEqual(labels[1].point.x,775,accuracy:0.01) }
      XCTAssertEqual(labels[2].point.x,850,accuracy:0.01)
      sendTransform(viewport,press,.ended,end); sendTransform(viewport,press,.ended,end)
      XCTAssertEqual(messenger.calls.count,1)
      let commit = try XCTUnwrap(messenger.calls.first?.arguments as? [String:Any])
      XCTAssertEqual(commit["ids"] as? [String],["part0","part1"])
      XCTAssertEqual(commit["revision"] as? Int,17)
      renderer.gizmo.cancel()
      sendTransform(viewport,press,.began,start)
      messenger.deliver("setSelection",["selected":"part0","selectedIds":["part0"]])
      sendTransform(viewport,press,.ended,end)
      XCTAssertNil(renderer.gizmo.drag); XCTAssertEqual(messenger.calls.count,1)
    }
  }

  func testGizmoCancellationBusySelectionAndRejectedCommitsLeaveNoPreview() throws {
    let messenger = ViewportMessenger(), press = ViewportPress()
    let (viewport, renderer) = try viewport(messenger)
    let x = try XCTUnwrap(try gizmo(renderer,.move).handles.first { $0.axis == 0 })
    let end = CGPoint(x:x.tip.x+50,y:x.tip.y)
    sendTransform(viewport,press,.began,x.tip); sendTransform(viewport,press,.changed,end)
    sendTransform(viewport,press,.cancelled,end)
    XCTAssertNil(renderer.gizmo.drag); XCTAssertTrue(messenger.calls.isEmpty)
    sendTransform(viewport,press,.began,x.tip); sendTransform(viewport,press,.ended,x.tip)
    XCTAssertNil(renderer.gizmo.drag); XCTAssertTrue(messenger.calls.isEmpty)
    sendTransform(viewport,press,.began,x.tip)
    messenger.deliver("setMovementEnabled",false)
    XCTAssertNil(renderer.gizmo.drag); XCTAssertNil(renderer.gizmoLayout(size:CGSize(width:1000,height:1000)))
    sendTransform(viewport,press,.ended,end); XCTAssertTrue(messenger.calls.isEmpty)
    messenger.deliver("setMovementEnabled",true)
    sendTransform(viewport,press,.began,x.tip)
    messenger.deliver("setSelection",["selected":"part","selectedIds":["part","other"]])
    XCTAssertNil(renderer.gizmo.drag); XCTAssertNil(renderer.gizmoLayout(size:CGSize(width:1000,height:1000)))
    messenger.deliver("setSelection",["selected":"part","selectedIds":["part"]])
    messenger.acceptMove = false
    sendTransform(viewport,press,.began,x.tip); sendTransform(viewport,press,.ended,end)
    XCTAssertNil(renderer.gizmo.drag)
    sendTransform(viewport,press,.began,x.tip)
    NotificationCenter.default.post(name:UIApplication.willResignActiveNotification,object:nil)
    XCTAssertNil(renderer.gizmo.drag)
    sendTransform(viewport,press,.began,x.tip)
    messenger.deliver("setGizmoTool","rotate"); XCTAssertNil(renderer.gizmo.drag)
  }
}

private final class ViewportPress: UILongPressGestureRecognizer {
  var phase: UIGestureRecognizer.State = .possible
  var point = CGPoint.zero
  override var state: UIGestureRecognizer.State { get { phase } set { phase = newValue } }
  override func location(in view: UIView?) -> CGPoint { point }
}

private final class ViewportPan: UIPanGestureRecognizer {
  var phase: UIGestureRecognizer.State = .possible
  var point = CGPoint.zero
  var delta = CGPoint.zero
  override var state: UIGestureRecognizer.State { get { phase } set { phase = newValue } }
  override var numberOfTouches: Int { 1 }
  override func location(in view: UIView?) -> CGPoint { point }
  override func translation(in view: UIView?) -> CGPoint { delta }
  override func setTranslation(_ translation: CGPoint, in view: UIView?) { delta = translation }
}

private final class ViewportMessenger: NSObject, FlutterBinaryMessenger {
  let codec = FlutterStandardMethodCodec.sharedInstance()
  var calls: [FlutterMethodCall] = []
  var handler: FlutterBinaryMessageHandler?
  var acceptMove = true
  func send(onChannel channel: String, message: Data?) {
    send(onChannel: channel, message: message, binaryReply: nil)
  }
  func send(onChannel channel: String, message: Data?, binaryReply callback: FlutterBinaryReply?) {
    if let message { calls.append(codec.decodeMethodCall(message)) }
    callback?(codec.encodeSuccessEnvelope(acceptMove))
  }
  func setMessageHandlerOnChannel(_ channel: String, binaryMessageHandler handler: FlutterBinaryMessageHandler?) -> FlutterBinaryMessengerConnection {
    self.handler = handler; return 1
  }
  func cleanUpConnection(_ connection: FlutterBinaryMessengerConnection) { handler = nil }
  func deliver(_ method: String, _ arguments: Any) {
    handler?(codec.encode(FlutterMethodCall(methodName: method, arguments: arguments)), { _ in })
  }
}

extension RunnerTests {
  func testCameraNavigationTracksTwoTouchesAcrossFingerChanges() throws {
    var tracking = CameraNavigationTracker<Int>()
    let a = CGPoint(x: 100, y: 120), b = CGPoint(x: 200, y: 120)
    XCTAssertNil(tracking.update([1: a]))
    guard case .began(let origin)? = tracking.update([1: a, 2: b]) else { return XCTFail("Expected navigation start") }
    XCTAssertEqual(origin, CGPoint(x: 150, y: 120))
    let moved = [1: CGPoint(x: 130, y: 160), 2: CGPoint(x: 230, y: 160)]
    guard case .changed(let from, let to, let scale)? = tracking.update(moved) else { return XCTFail("Expected translation") }
    XCTAssertEqual(from, origin); XCTAssertEqual(to, CGPoint(x: 180, y: 160)); XCTAssertEqual(scale, 1)
    let spread = [1: CGPoint(x: 110, y: 180), 2: CGPoint(x: 310, y: 180)]
    guard case .changed(let old, let next, let zoom)? = tracking.update(spread) else { return XCTFail("Expected combined pan and zoom") }
    XCTAssertEqual(old, to); XCTAssertEqual(next, CGPoint(x: 210, y: 180)); XCTAssertEqual(zoom, 2)

    let third = CGPoint(x: 800, y: 700)
    guard case .rebased(nil)? = tracking.update([1: spread[1]!, 2: spread[2]!, 3: third]) else { return XCTFail("Expected pause with three touches") }
    guard case .rebased(let replacement)? = tracking.update([1: spread[1]!, 3: third]) else { return XCTFail("Expected new pair baseline") }
    XCTAssertEqual(replacement, CGPoint(x: 455, y: 440))
    guard case .rebased(nil)? = tracking.update([3: third]) else { return XCTFail("Expected pause after lift") }
    XCTAssertTrue(tracking.active)
    let single = CGPoint(x: 700, y: 600)
    XCTAssertNil(tracking.update([3: single]), "Remaining finger must not navigate alone")
    guard case .rebased(let restarted)? = tracking.update([3: single, 4: CGPoint(x: 900, y: 600)]) else { return XCTFail("Expected resumed pair baseline") }
    XCTAssertEqual(restarted, CGPoint(x: 800, y: 600))
    guard case .changed(let rebasedFrom, let rebasedTo, let rebasedScale)? = tracking.update([
      3: CGPoint(x: 710, y: 590), 4: CGPoint(x: 910, y: 590)]) else { return XCTFail("Expected small translation") }
    XCTAssertEqual(rebasedFrom, restarted); XCTAssertEqual(rebasedTo, CGPoint(x: 810, y: 590)); XCTAssertEqual(rebasedScale, 1)
    guard case .ended? = tracking.update([:]) else { return XCTFail("Expected release") }
    XCTAssertFalse(tracking.active)
    XCTAssertNil(tracking.update([5: a]))
    guard case .began? = tracking.update([5: a, 6: CGPoint(x: a.x+0.1, y: a.y)]) else { return XCTFail("Expected new pair") }
    guard case .changed(_, _, let nearZeroScale)? = tracking.update([5: a, 6: b]) else { return XCTFail("Expected safe translation from tiny span") }
    XCTAssertEqual(nearZeroScale, 1)
    guard case .rebased(let switched)? = tracking.update([5: a, 7: third]) else { return XCTFail("Expected baseline for replacement touch") }
    XCTAssertEqual(switched, CGPoint(x: 450, y: 410))
  }

  func testCameraNavigationMovesProjectsAndPicksAcrossPlates() throws {
    let (_, renderer) = try viewport(ViewportMessenger())
    let size = CGSize(width: 1000, height: 1000), center = CGPoint(x: 500, y: 500)
    renderer.update(["bed": 200, "depth": 200, "plateCount": 6], replaceMesh: false)
    let off = renderer.plateCenterOffset(5), x = off.x, y = -off.y
    let vertices: [Float] = [x-10,y-10,10, x+10,y-10,10, x+10,y+10,10,
                            x-10,y-10,10, x+10,y+10,10, x-10,y+10,10]
    var args = scene()
    args["vertices"] = FlutterStandardTypedData(float32: vertices.withUnsafeBytes { Data($0) })
    args["plateCount"] = 6; args["activePlate"] = 5; args["bed"] = 200; args["depth"] = 200
    args["objects"] = [["id": "part", "plate": 5, "name": "Part", "start": 0, "count": 6,
                         "pivot": [x,y,10], "rotation": [0,0,0], "bounds": [x-10,y-10,10,x+10,y+10,10]]]
    args["selected"] = "part"; args["selectedIds"] = ["part"]
    renderer.update(args, replaceMesh: true)
    renderer.showLabels = true
    renderer.setCamera("top")
    renderer.distance = 200
    renderer.computeProjectionView(aspect: 1)
    let hitWorld = SIMD3<Float>(x,10.1,off.y)
    func project(_ world: SIMD3<Float>) throws -> CGPoint {
      try XCTUnwrap(GizmoProjection(matrix: renderer.lastProjection, size: size).project(world))
    }
    let original = try project(hitWorld), buffer = renderer.meshBuffer
    XCTAssertGreaterThan(original.x, size.width)
    XCTAssertTrue(renderer.projectedLabels(size: size).isEmpty)
    renderer.navigate(from: original, to: center, size: size, factor: 1, anchor: hitWorld)
    XCTAssertEqual(try project(hitWorld).x, center.x, accuracy: 0.02)
    XCTAssertEqual(try project(hitWorld).y, center.y, accuracy: 0.02)
    XCTAssertEqual(renderer.pick(center, size: size)?.id, "part")
    XCTAssertEqual(renderer.pickPlate(center, size: size), 5)
    XCTAssertEqual(renderer.pick(center, size: size, paintableOnly: true)?.plate, 5)
    let label = try XCTUnwrap(renderer.projectedLabels(size: size).first)
    XCTAssertEqual(label.point.x, center.x, accuracy: 0.02)
    XCTAssertEqual(label.point.y, center.y, accuracy: 0.02)
    let anchor = try XCTUnwrap(renderer.panAnchor(center, size: size))
    XCTAssertEqual(anchor.x, hitWorld.x, accuracy: 0.02); XCTAssertEqual(anchor.z, hitWorld.z, accuracy: 0.02)
    renderer.gizmo.tool = .move
    let layout = try XCTUnwrap(renderer.gizmoLayout(size: size))
    XCTAssertEqual(layout.origin.x, center.x, accuracy: 0.05)
    XCTAssertEqual(layout.origin.y, center.y, accuracy: 0.05)
    XCTAssertTrue(renderer.meshBuffer === buffer)
    XCTAssertEqual(renderer.activePlate, 5)
    XCTAssertEqual(renderer.distance, 200)
    XCTAssertEqual(renderer.yaw, 0); XCTAssertEqual(renderer.pitch, 1.569)

    let iconWorld: Float = 18, icon = SIMD3<Float>(x+100+4+iconWorld/2, 0.06, off.y-100+4+iconWorld/2)
    renderer.navigate(from: try project(icon), to: center, size: size, factor: 1, anchor: icon)
    XCTAssertEqual(try project(icon).x, center.x, accuracy: 0.02)
    let controls = try XCTUnwrap(renderer.projectedPlateControls(size: size).first { $0.plate == 5 })
    XCTAssertLessThan(controls.corners[0].x, center.x)
    XCTAssertGreaterThan(controls.corners[1].x, center.x)
    if renderer.iconTexture != nil {
      XCTAssertEqual(renderer.pickPlateAction(center, size: size), PlateActionHit(plate: 5, action: "remove"))
    }
  }

  func testCameraNavigationCombinesZoomAndTranslationAtGestureFocus() throws {
    let (_, renderer) = try viewport(ViewportMessenger())
    let size = CGSize(width: 800, height: 600)
    renderer.setCamera("iso"); renderer.distance = 500
    renderer.computeProjectionView(aspect: Float(size.width/size.height))
    let anchor = SIMD3<Float>(40, 10, -20)
    func projected() throws -> CGPoint {
      try XCTUnwrap(GizmoProjection(matrix: renderer.lastProjection, size: size).project(anchor))
    }
    let from = try projected(), to = CGPoint(x: from.x+90, y: from.y-50)
    let yaw = renderer.yaw, pitch = renderer.pitch
    renderer.navigate(from: from, to: to, size: size, factor: 1.5, anchor: anchor)
    XCTAssertEqual(try projected().x, to.x, accuracy: 0.02)
    XCTAssertEqual(try projected().y, to.y, accuracy: 0.02)
    XCTAssertEqual(renderer.distance, 500/1.5, accuracy: 0.001)
    renderer.navigate(from: to, to: to, size: size, factor: 0.75, anchor: anchor)
    XCTAssertEqual(try projected().x, to.x, accuracy: 0.02)
    XCTAssertEqual(try projected().y, to.y, accuracy: 0.02)
    XCTAssertEqual(renderer.yaw, yaw); XCTAssertEqual(renderer.pitch, pitch)
  }

  func testCameraNavigationCancelsInteractiveEditsAndRestoresSingleTouch() throws {
    let messenger = ViewportMessenger(), press = ViewportPress(), pan = ViewportPan()
    let (viewport, renderer) = try viewport(messenger)
    let recognizers = try XCTUnwrap(viewport.view().gestureRecognizers)
    let touches = recognizers.filter { $0 is UIPanGestureRecognizer || $0 is UILongPressGestureRecognizer || $0 is UITapGestureRecognizer }
    let center = CGPoint(x: 500, y: 500)
    renderer.selected = "part"; renderer.selectedIds = ["part"]
    pan.phase = .began; pan.point = center
    viewport.perform(NSSelectorFromString("pan:"), with: pan)
    XCTAssertNotNil(renderer.move)
    pan.phase = .changed; pan.point = CGPoint(x: 530, y: 510)
    viewport.perform(NSSelectorFromString("pan:"), with: pan)
    XCTAssertNotEqual(renderer.move?.offset, .zero)
    viewport.applyCameraNavigation(.began(center))
    XCTAssertNil(renderer.move)
    XCTAssertTrue(touches.allSatisfy { !$0.isEnabled })
    viewport.applyCameraNavigation(.rebased(nil))
    pan.phase = .ended
    viewport.perform(NSSelectorFromString("pan:"), with: pan)
    send(viewport, press, .ended, pan.point)
    XCTAssertTrue(messenger.calls.allSatisfy { $0.method == "moveStarted" })
    viewport.applyCameraNavigation(.changed(from: center, to: CGPoint(x: 560, y: 525), scale: 1))
    XCTAssertNotEqual(renderer.cameraOffset, .zero)
    viewport.applyCameraNavigation(.ended)
    XCTAssertTrue(touches.allSatisfy { $0.isEnabled })
    let yaw = renderer.yaw
    pan.phase = .began; pan.point = CGPoint(x: 10, y: 10); pan.delta = CGPoint(x: 10, y: 0)
    viewport.perform(NSSelectorFromString("pan:"), with: pan)
    XCTAssertEqual(renderer.yaw, yaw-0.08, accuracy: 0.001)
  }

  func testCameraNavigationPreservesPaintOrbitAndCancelsStroke() throws {
    let messenger = ViewportMessenger(), press = ViewportPress()
    let (viewport, renderer) = try viewport(messenger)
    messenger.deliver("setPainting", ["paintTool": "support", "paintValue": 1])
    press.phase = .began; press.point = CGPoint(x: 520, y: 480)
    viewport.perform(NSSelectorFromString("paintModel:"), with: press)
    XCTAssertNotNil(renderer.paintStroke)
    let yaw = renderer.yaw, pitch = renderer.pitch, distance = renderer.distance
    viewport.applyCameraNavigation(.began(press.point))
    XCTAssertNil(renderer.paintStroke)
    viewport.applyCameraNavigation(.changed(from: press.point, to: CGPoint(x: 550, y: 420), scale: 1.2))
    XCTAssertEqual(renderer.yaw, yaw-30*0.008, accuracy: 0.001)
    XCTAssertEqual(renderer.pitch, max(0.10,pitch-60*0.008), accuracy: 0.001)
    XCTAssertEqual(renderer.distance, distance/1.2, accuracy: 0.01)
    XCTAssertEqual(renderer.cameraOffset, .zero)
    press.phase = .ended
    viewport.perform(NSSelectorFromString("paintModel:"), with: press)
    XCTAssertTrue(messenger.calls.isEmpty)
    viewport.applyCameraNavigation(.ended)
  }

  func testCameraNavigationCancelsCutAndTransformDrags() throws {
    let messenger = ViewportMessenger(), press = ViewportPress()
    let (viewport, renderer) = try viewport(messenger)
    let center = CGPoint(x: 500, y: 500), to = CGPoint(x: 550, y: 530)
    let initialProjection = renderer.lastProjection
    let cutLayout = try cut(renderer)
    let cutHandle = try XCTUnwrap(cutLayout.handles.first { $0.axis == 0 })
    sendCut(viewport, press, .began, cutHandle.tip)
    XCTAssertNotNil(renderer.cutPlane.grips.drag)
    let yaw = renderer.yaw, pitch = renderer.pitch
    viewport.applyCameraNavigation(.began(center))
    XCTAssertNil(renderer.cutPlane.grips.drag)
    XCTAssertNotNil(renderer.cutPlane.state)
    viewport.applyCameraNavigation(.changed(from: center, to: to, scale: 1))
    XCTAssertEqual(renderer.yaw, yaw); XCTAssertEqual(renderer.pitch, pitch)
    XCTAssertNotEqual(renderer.cameraOffset, .zero)
    sendCut(viewport, press, .ended, to)
    viewport.applyCameraNavigation(.ended)
    XCTAssertTrue(messenger.calls.isEmpty)

    renderer.cutPlane.configure(nil)
    renderer.lastProjection = initialProjection
    let transform = try gizmo(renderer, .move)
    let handle = try XCTUnwrap(transform.handles.first { $0.axis == 0 })
    sendTransform(viewport, press, .began, handle.tip)
    XCTAssertNotNil(renderer.gizmo.drag)
    viewport.applyCameraNavigation(.began(center))
    XCTAssertNil(renderer.gizmo.drag)
    sendTransform(viewport, press, .ended, to)
    viewport.applyCameraNavigation(.ended)
    XCTAssertTrue(messenger.calls.isEmpty)
  }

  func testCameraNavigationPreservesZoomBoundsAndReset() throws {
    let (_, renderer) = try viewport(ViewportMessenger())
    let size = CGSize(width: 1000, height: 1000), center = CGPoint(x: 500, y: 500)
    renderer.viewportAspect = 1
    renderer.resetCamera()
    let initialDistance = renderer.distance, initialProjection = renderer.computeProjectionView(aspect: 1)
    renderer.navigate(from: center, to: CGPoint(x: 600, y: 600), size: size, factor: 1000, anchor: nil)
    XCTAssertEqual(renderer.distance, 35)
    renderer.navigate(from: center, to: center, size: size, factor: 0.00001, anchor: nil)
    XCTAssertEqual(renderer.distance, 2800)
    renderer.navigate(from: center, to: CGPoint(x: 400, y: 500), size: size, factor: 1, anchor: nil)
    XCTAssertEqual(renderer.distance, 2800)
    XCTAssertNotEqual(renderer.cameraOffset, .zero)
    renderer.resetCamera()
    XCTAssertEqual(renderer.distance, initialDistance)
    XCTAssertEqual(renderer.cameraOffset, .zero)
    XCTAssertEqual(renderer.computeProjectionView(aspect: 1), initialProjection)
    renderer.viewportAspect = 0.25; renderer.plateCount = 6; renderer.resetCamera()
    let narrowFit = renderer.distance
    XCTAssertGreaterThan(narrowFit, 2800)
    renderer.navigate(from: center, to: CGPoint(x: 550, y: 550), size: size, factor: 1, anchor: nil)
    XCTAssertEqual(renderer.distance, narrowFit)
    renderer.navigate(from: center, to: center, size: size, factor: 1.5, anchor: nil)
    XCTAssertEqual(renderer.distance, narrowFit/1.5, accuracy: 0.001)
    renderer.navigate(from: center, to: center, size: size, factor: 1/1.5, anchor: nil)
    XCTAssertEqual(renderer.distance, narrowFit, accuracy: 0.001)
    renderer.navigate(from: center, to: center, size: size, factor: 0.1, anchor: nil)
    XCTAssertEqual(renderer.distance, narrowFit, accuracy: 0.001)
  }

  func testIdentityProjectionRoundTrip() {
    let projection = GizmoProjection(matrix: matrix_identity_float4x4, size: CGSize(width: 100, height: 100))
    let center = projection.project(SIMD3<Float>(0, 0, 0.5))
    XCTAssertEqual(center?.x ?? -1, 50, accuracy: 1e-6)
    XCTAssertEqual(center?.y ?? -1, 50, accuracy: 1e-6)
    XCTAssertNil(projection.project(SIMD3<Float>(0, 0, -0.1)), "before near plane")
    XCTAssertNil(projection.project(SIMD3<Float>(0, 0, 1.1)), "beyond far plane")
    XCTAssertNil(projection.project(SIMD3<Float>(Float.nan, 0, 0.5)))
    let world = projection.unproject(CGPoint(x: 75, y: 25), depth: 0.5)
    XCTAssertEqual(world.x, 0.5, accuracy: 1e-5)
    XCTAssertEqual(world.y, 0.5, accuracy: 1e-5)
    XCTAssertEqual(world.z, 0.5, accuracy: 1e-5)
    let screen = projection.project(world)
    XCTAssertEqual(screen?.x ?? -1, 75, accuracy: 1e-4)
    XCTAssertEqual(screen?.y ?? -1, 25, accuracy: 1e-4)
  }

  func testProjectionAngleAxisMappingAndParallelRay() throws {
    let projection = GizmoProjection(matrix: matrix_identity_float4x4, size: CGSize(width: 100, height: 100))
    let pivot = SIMD3<Float>(0, 0, 0.5)
    // In the printer frame the Y axis points along -Z in render space.
    let angle = try XCTUnwrap(projection.angle(CGPoint(x: 75, y: 50), pivot: pivot, axis: 1))
    XCTAssertEqual(angle, Float.pi / 2, accuracy: 1e-4)
    XCTAssertNil(projection.angle(CGPoint(x: 75, y: 50), pivot: pivot, axis: 2))
    XCTAssertNil(projection.angle(CGPoint(x: 50, y: 75), pivot: pivot, axis: 0))
  }

  private var validPlane: [String: Any] {
    ["id": "p1", "revision": 4, "version": 2, "origin": [1.0, -2.0, 0.25],
     "normal": [3.0, 4.0, 0.0], "radius": 2.0]
  }

  func testPlaneCoordinatesAndNormalSurviveFlutterRoundTrip() throws {
    let gizmo = CutPlaneGizmo()
    gizmo.configure(validPlane)
    let preview = try XCTUnwrap(gizmo.preview)
    XCTAssertEqual(preview.origin.x, 1)
    XCTAssertEqual(preview.origin.y, 0.35, accuracy: 1e-5)
    XCTAssertEqual(preview.origin.z, 2)
    XCTAssertEqual(preview.normal.z, -0.8, accuracy: 1e-5)
    let message = try XCTUnwrap(gizmo.message())
    XCTAssertEqual(message["id"] as? String, "p1")
    XCTAssertEqual(message["revision"] as? Int, 4)
    XCTAssertEqual(message["version"] as? Int, 2)
    let origin = try XCTUnwrap(message["origin"] as? [Double])
    let normal = try XCTUnwrap(message["normal"] as? [Double])
    XCTAssertEqual(origin.count, 3)
    XCTAssertEqual(normal.count, 3)
    for (value, expected) in zip(origin, [1.0, -2.0, 0.25]) {
      XCTAssertEqual(value, expected, accuracy: 1e-5)
    }
    for (value, expected) in zip(normal, [0.6, 0.8, 0.0]) {
      XCTAssertEqual(value, expected, accuracy: 1e-5)
    }
  }

  func testInvalidPlaneReplacesPreviouslyValidPreview() {
    let gizmo = CutPlaneGizmo()
    let malformed: [(String, Any?)] = [
      ("id", 7), ("version", "2"), ("revision", nil),
      ("origin", [0.0, 1.0]), ("origin", [0.0, 0.0, Double.nan]),
      ("normal", [0.0, 0.0, 0.0]), ("normal", [Double.infinity, 0.0, 0.0]),
      ("radius", 0), ("radius", 100001)
    ]
    for (key, value) in malformed {
      gizmo.configure(validPlane)
      XCTAssertNotNil(gizmo.preview)
      var args = validPlane
      args[key] = value
      gizmo.configure(args)
      XCTAssertNil(gizmo.preview, key)
      XCTAssertNil(gizmo.message(), key)
    }
  }

  func testRotationAndEnabledStateResetWhenSwitchingPlanes() {
    let gizmo = CutPlaneGizmo()
    var args = validPlane
    args["enabled"] = true
    args["tool"] = "rotate"
    gizmo.configure(args)
    XCTAssertTrue(gizmo.grips.enabled)
    XCTAssertEqual(gizmo.grips.tool, .rotate)
    gizmo.configure(validPlane)
    XCTAssertFalse(gizmo.grips.enabled)
    XCTAssertEqual(gizmo.grips.tool, .move)
  }
}

extension RunnerTests {
  private func makeJPEG() -> Data {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let renderer = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4), format: format)
    return renderer.jpegData(withCompressionQuality: 0.9) { ctx in
      UIColor.green.setFill()
      ctx.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
      UIColor.red.setFill()
      ctx.fill(CGRect(x: 2, y: 0, width: 2, height: 2))
      UIColor.blue.setFill()
      ctx.fill(CGRect(x: 0, y: 2, width: 4, height: 2))
    }
  }

  func testAcceptJpegUpdatesPictureAndLayout() throws {
    let surface = CameraSurface(frame: CGRect(x: 0, y: 0, width: 320, height: 240))
    surface.setNeedsLayout()
    surface.layoutIfNeeded()
    XCTAssertEqual(surface.picture.frame, surface.bounds)
    XCTAssertEqual(surface.video.frame, surface.bounds)
    XCTAssertEqual(surface.status.frame, surface.bounds.insetBy(dx: 20, dy: 20))
    XCTAssertEqual(surface.status.text, "Connecting camera …")
    let jpeg = makeJPEG()
    XCTAssertTrue(surface.accept(jpeg, jpeg: true))
    let image = try XCTUnwrap(surface.picture.image)
    XCTAssertEqual(image.size.width, 4, accuracy: 0.5)
    XCTAssertEqual(surface.acceptedFrames, 1)
    XCTAssertNil(surface.status.text)
  }

  func testInvalidJpegKeepsLastGoodPicture() throws {
    let surface = CameraSurface(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
    let jpeg = makeJPEG()
    XCTAssertTrue(surface.accept(jpeg, jpeg: true))
    let good = try XCTUnwrap(surface.picture.image)
    XCTAssertFalse(surface.accept(Data([0xFF, 0xD8, 0xFF, 0xE0]), jpeg: true))
    XCTAssertFalse(surface.accept(Data("not an image".utf8), jpeg: true))
    XCTAssertEqual(surface.acceptedFrames, 1, "invalid JPEG must not count")
    XCTAssertTrue(surface.picture.image === good, "last good picture must stay")
  }

  func testH264SamplesStoreExactParameterSetsOnly() {
    let surface = CameraSurface(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
    XCTAssertFalse(surface.accept(Data([0x00, 0x00, 0x00, 0x01, 0x67, 0x42, 0x00]), jpeg: false))
    XCTAssertFalse(surface.accept(Data([0xFF]), jpeg: false))
    XCTAssertEqual(surface.sps, Data([0x67, 0x42, 0x00]))
    XCTAssertNil(surface.pps)
    XCTAssertNil(surface.format)
    XCTAssertEqual(surface.acceptedFrames, 0)

    let other = CameraSurface(frame: .zero)
    XCTAssertFalse(other.accept(Data([0x00, 0x00, 0x01, 0x68, 0xCE]), jpeg: false))
    XCTAssertEqual(other.pps, Data([0x68, 0xCE]))
    XCTAssertNil(other.sps)
    XCTAssertNil(other.format)
    XCTAssertEqual(other.acceptedFrames, 0)
  }

  func testCameraChannelAcceptsFramesAndReleasesThePictureOnStop() throws {
    let messenger = ViewportMessenger()
    let factory = CameraViewportFactory(messenger: messenger)
    let view = try XCTUnwrap(factory.create(
      withFrame: CGRect(x: 0, y: 0, width: 240, height: 160),
      viewIdentifier: 10, arguments: ["mode": "jpeg"]
    ) as? CameraViewport)
    let surface = try XCTUnwrap(view.view() as? CameraSurface)
    let handler = try XCTUnwrap(messenger.handler)
    func invoke(_ method: String, _ arguments: Any? = nil) throws -> Any? {
      var response: Data?
      let request = FlutterMethodCall(methodName: method, arguments: arguments)
      handler(messenger.codec.encode(request)) { response = $0 }
      return messenger.codec.decodeEnvelope(try XCTUnwrap(response))
    }

    let jpeg = FlutterStandardTypedData(bytes: makeJPEG())
    XCTAssertEqual(try invoke("frame", jpeg) as? Bool, true)
    let info = try XCTUnwrap(invoke("diagnostics") as? [String: Any])
    XCTAssertEqual(info["framesAccepted"] as? Int, 1)
    XCTAssertEqual(info["width"] as? Int, 4)
    XCTAssertEqual(info["height"] as? Int, 4)
    XCTAssertEqual(info["rendering"] as? Bool, true)

    _ = try invoke("stop")
    _ = try invoke("stop")
    XCTAssertEqual(try invoke("frame", jpeg) as? Bool, false)
    XCTAssertEqual(surface.acceptedFrames, 1)
    XCTAssertNil(surface.picture.image)
  }
}

extension RunnerTests {
  func testPrinterWebViewForwardsNavigationAndBothFailurePhases() throws {
    let messenger = ViewportMessenger()
    let factory = DeviceWebViewFactory(messenger: messenger)
    let view = try XCTUnwrap(factory.create(
      withFrame: CGRect(x: 0, y: 0, width: 720, height: 480),
      viewIdentifier: 8, arguments: nil
    ) as? DeviceWebView)
    let web = try XCTUnwrap(view.view() as? WKWebView)
    XCTAssertTrue(web.navigationDelegate === view)
    XCTAssertTrue(web.configuration.allowsInlineMediaPlayback)
    view.webView(web, didStartProvisionalNavigation: nil)
    view.webView(web, didFinish: nil)
    let error = URLError(.notConnectedToInternet)
    view.webView(web, didFailProvisionalNavigation: nil, withError: error)
    view.webView(web, didFail: nil, withError: error)
    let calls = messenger.calls.filter { $0.method != "onProgress" }
    XCTAssertEqual(calls.map { $0.method }, ["onPageStarted", "onPageFinished", "onError", "onError"])
    let page = try XCTUnwrap(calls.first?.arguments as? [String: Any])
    XCTAssertEqual(page["canGoBack"] as? Bool, false)
    XCTAssertEqual(page["canGoForward"] as? Bool, false)
    for call in calls.suffix(2) {
      let args = try XCTUnwrap(call.arguments as? [String: Any])
      XCTAssertEqual(args["message"] as? String, error.localizedDescription)
    }
  }

  func testPrinterWebViewIgnoresMissingURLAndEmptyHistory() throws {
    let messenger = ViewportMessenger()
    let view = DeviceWebView(frame: .zero, arguments: nil, messenger: messenger, id: 9)
    let web = try XCTUnwrap(view.view() as? WKWebView)
    XCTAssertNotNil(messenger.handler)
    for command in ["goBack", "goForward", "loadUrl"] {
      messenger.deliver(command, [:] as [String: Any])
      XCTAssertNil(web.url)
      XCTAssertFalse(web.isLoading)
    }
  }
}

private final class ToolpathTextureRegistry: NSObject, FlutterTextureRegistry {
  var texture: FlutterTexture?
  var registrations = 0
  var publications = 0
  var unregistered: [Int64] = []

  func register(_ texture: FlutterTexture) -> Int64 {
    registrations += 1
    self.texture = texture
    return 0
  }

  func textureFrameAvailable(_ textureId: Int64) {
    XCTAssertEqual(textureId, 0)
    publications += 1
  }

  func unregisterTexture(_ textureId: Int64) {
    unregistered.append(textureId)
    texture = nil
  }
}

extension RunnerTests {
  func testToolpathGPUChangesPhysicalPixelSizeWithoutReplacingTheTextureOrMesh() throws {
    try XCTSkipUnless(MTLCreateSystemDefaultDevice() != nil, "Metal is required for texture readback")
    let registry = ToolpathTextureRegistry()
    let plugin = ToolpathGPUPlugin(registry: registry)
    // Drive lifecycle phases directly so the test is independent of its host window state.
    plugin.perform(NSSelectorFromString("resumeRendering:"), with: Notification(name: UIApplication.didBecomeActiveNotification))
    func invoke(_ method: String, _ arguments: [String: Any]) -> Any? {
      let completed = expectation(description: method)
      var response: Any?
      plugin.handle(FlutterMethodCall(methodName: method, arguments: arguments)) {
        response = $0
        completed.fulfill()
      }
      wait(for: [completed], timeout: 10)
      return response
    }
    let id = try XCTUnwrap(invoke("create", ["width": 320, "height": 240]) as? Int64)
    defer { _ = invoke("dispose", ["id": id]) }
    let texture = try XCTUnwrap(registry.texture)
    var vertices = Data()
    let positions: [[Float]] = [[-0.75, -0.75, 0.5], [0.75, -0.75, 0.5], [0, 0.75, 0.5]]
    for position in positions {
      vertices.append(position.withUnsafeBytes { Data($0) })
      vertices.append(contentsOf: [240, 16, 8, 255])
    }
    let indices: [Int32] = [0, 1, 2]
    let travels: [Float] = [-0.75, 0.5, 0.5, 0.75, 0.5, 0.5, 0]
    XCTAssertEqual(invoke("upload", [
      "id": id, "vertices": FlutterStandardTypedData(bytes: vertices),
      "indices": FlutterStandardTypedData(int32: indices.withUnsafeBytes { Data($0) }),
      "travels": FlutterStandardTypedData(float32: travels.withUnsafeBytes { Data($0) }),
    ]) as? Bool, true)
    let transform: [Float] = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]
    let legacy: [String: Any] = [
      "id": id, "transform": FlutterStandardTypedData(float32: transform.withUnsafeBytes { Data($0) }),
      "first": 0, "count": 3, "travelFirst": 0, "travelCount": 1,
      "travelScale": 1.0, "travelMinWidth": 8.0,
    ]
    func frame(width: Int, height: Int, travelWidth: Double) -> [String: Any] {
      legacy.merging(["width": width, "height": height, "travelMinWidth": travelWidth]) { _, new in new }
    }
    func readback(_ width: Int, _ height: Int) throws -> CVPixelBuffer {
      let buffer = try XCTUnwrap(texture.copyPixelBuffer()?.takeRetainedValue())
      XCTAssertEqual(CVPixelBufferGetWidth(buffer), width)
      XCTAssertEqual(CVPixelBufferGetHeight(buffer), height)
      return buffer
    }
    func pixel(_ buffer: CVPixelBuffer, x: Int, y: Int) throws -> [UInt8] {
      guard x >= 0, x < CVPixelBufferGetWidth(buffer), y >= 0, y < CVPixelBufferGetHeight(buffer) else {
        XCTFail("Readback pixel is outside the actual render target")
        return []
      }
      XCTAssertEqual(CVPixelBufferLockBaseAddress(buffer, .readOnly), kCVReturnSuccess)
      defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
      let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer))
      let address = base.advanced(by: y * CVPixelBufferGetBytesPerRow(buffer) + x * 4)
      return Array(UnsafeRawBufferPointer(start: address, count: 4))
    }

    XCTAssertEqual(invoke("render", legacy) as? Bool, true)
    let full = try readback(320, 240)
    XCTAssertEqual(try pixel(full, x: 160, y: 120), [8, 16, 240, 255])
    XCTAssertEqual(try pixel(full, x: 250, y: 62), [109, 101, 96, 255])
    XCTAssertEqual(try pixel(full, x: 250, y: 66), [0, 0, 0, 0])

    // The existing IOSurface must remain valid while Flutter is holding it across a resize.
    XCTAssertEqual(invoke("render", frame(width: 160, height: 120, travelWidth: 4)) as? Bool, true)
    let reduced = try readback(160, 120)
    XCTAssertEqual(try pixel(reduced, x: 80, y: 60), [8, 16, 240, 255])
    XCTAssertEqual(try pixel(reduced, x: 125, y: 30), [109, 101, 96, 255])
    XCTAssertEqual(try pixel(reduced, x: 125, y: 33), [0, 0, 0, 0])
    XCTAssertEqual(try pixel(full, x: 160, y: 120), [8, 16, 240, 255])

    XCTAssertEqual(invoke("render", frame(width: 240, height: 320, travelWidth: 8)) as? Bool, true)
    _ = try readback(240, 320)
    XCTAssertEqual(invoke("render", legacy) as? Bool, true)
    _ = try readback(240, 320)
    let invalidSizes: [[String: Any]] = [
      ["width": 120], ["height": 120], ["width": 0, "height": 120],
      ["width": 4097, "height": 120], ["width": 4096, "height": 4096],
      ["width": true, "height": 120], ["width": 1.25, "height": 120],
    ]
    let beforeInvalid = registry.publications
    for size in invalidSizes {
      XCTAssertEqual(invoke("render", legacy.merging(size) { _, new in new }) as? Bool, false)
    }
    XCTAssertEqual(registry.publications, beforeInvalid)
    _ = try readback(240, 320)

    plugin.perform(NSSelectorFromString("suspendRendering:"), with: Notification(name: UIApplication.willResignActiveNotification))
    var coalesced: Bool?
    var newest: Bool?
    let completed = expectation(description: "latest render after activation")
    plugin.handle(FlutterMethodCall(methodName: "render", arguments: frame(width: 160, height: 120, travelWidth: 4))) {
      coalesced = $0 as? Bool
    }
    plugin.handle(FlutterMethodCall(methodName: "render", arguments: frame(width: 320, height: 240, travelWidth: 8))) {
      newest = $0 as? Bool
      completed.fulfill()
    }
    XCTAssertEqual(coalesced, true)
    XCTAssertNil(newest)
    _ = try readback(240, 320)
    plugin.perform(NSSelectorFromString("resumeRendering:"), with: Notification(name: UIApplication.didBecomeActiveNotification))
    wait(for: [completed], timeout: 10)
    XCTAssertEqual(newest, true)
    _ = try readback(320, 240)

    plugin.perform(NSSelectorFromString("suspendRendering:"), with: Notification(name: UIApplication.willResignActiveNotification))
    var disposed: Bool?
    plugin.handle(FlutterMethodCall(methodName: "render", arguments: frame(width: 160, height: 120, travelWidth: 4))) {
      disposed = $0 as? Bool
    }
    _ = invoke("dispose", ["id": id])
    XCTAssertEqual(disposed, false)
    XCTAssertNil(texture.copyPixelBuffer()?.takeRetainedValue())
    plugin.perform(NSSelectorFromString("resumeRendering:"), with: Notification(name: UIApplication.didBecomeActiveNotification))
    XCTAssertEqual(registry.registrations, 1)
    XCTAssertEqual(registry.unregistered, [id])
  }
}
