import CoreVideo
import Flutter
import Metal
import UIKit

/// Renders toolpaths into IOSurface-backed textures consumed directly by Flutter.
final class ToolpathGPUPlugin: NSObject, FlutterPlugin {
    private static let maximumMeshBytes = 256 * 1024 * 1024
    private static let maximumSurfaces = 4

    private weak var registry: FlutterTextureRegistry?
    private let worker = DispatchQueue(label: "plate_studio.toolpath_gpu", qos: .userInitiated)
    private var surfaces: [Int64: ToolpathGPUSurface] = [:]
    private var creating = 0
    private var detached = false
    private var renderingSuspended = false
    // Only the worker accesses the lazily initialized Metal context.
    private var context: ToolpathGPUContext?

    init(registry: FlutterTextureRegistry) {
        self.registry = registry
        super.init()
        renderingSuspended = UIApplication.shared.applicationState != .active
        NotificationCenter.default.addObserver(self, selector: #selector(suspendRendering(_:)),
                                               name: UIApplication.willResignActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(resumeRendering(_:)),
                                               name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    @objc private func suspendRendering(_ notification: Notification) {
        renderingSuspended = true
        for surface in surfaces.values { surface.setRenderingSuspended(true) }
    }

    @objc private func resumeRendering(_ notification: Notification) {
        renderingSuspended = false
        for surface in surfaces.values { surface.setRenderingSuspended(false) }
    }

    static func register(with registrar: FlutterPluginRegistrar) {
        let plugin = ToolpathGPUPlugin(registry: registrar.textures())
        let channel = FlutterMethodChannel(name: "plate_studio/toolpath_gpu", binaryMessenger: registrar.messenger())
        registrar.publish(plugin)
        registrar.addMethodCallDelegate(plugin, channel: channel)
    }

    func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let arguments = call.arguments as? [String: Any] ?? [:]
        switch call.method {
        case "create":
            guard !detached, let size = ToolpathGPUSize(arguments: arguments),
                  surfaces.count + creating < Self.maximumSurfaces else {
                result(nil)
                return
            }
            create(size: size, result: result)
        case "upload":
            let travels = arguments["travels"] as? FlutterStandardTypedData
            let travelData = travels?.data ?? Data()
            guard let surface = surface(for: arguments),
                  arguments["travels"] == nil || travels?.type == .float32,
                  let vertices = arguments["vertices"] as? FlutterStandardTypedData, vertices.type == .uInt8,
                  let indices = arguments["indices"] as? FlutterStandardTypedData, indices.type == .int32,
                  vertices.data.count <= Self.maximumMeshBytes,
                  indices.data.count <= Self.maximumMeshBytes - vertices.data.count,
                  travelData.count <= Self.maximumMeshBytes - vertices.data.count - indices.data.count,
                  vertices.data.count % 16 == 0, indices.data.count % 12 == 0,
                  travelData.count % 28 == 0 else {
                result(false)
                return
            }
            surface.upload(vertices: vertices.data, indices: indices.data, travels: travelData, result: result)
        case "render":
            let size = ToolpathGPUSize(arguments: arguments)
            guard (arguments["width"] == nil && arguments["height"] == nil) || size != nil,
                  let surface = surface(for: arguments),
                  let transform = arguments["transform"] as? FlutterStandardTypedData, transform.type == .float32,
                  transform.data.count == 64,
                  let first = arguments["first"] as? Int, let count = arguments["count"] as? Int,
                  let travel = ToolpathGPUTravelRange(arguments: arguments) else {
                result(false)
                return
            }
            surface.render(transform: transform.data, first: first, count: count, travel: travel, size: size, result: result)
        case "dispose":
            if let id = arguments["id"] as? Int64, let surface = surfaces.removeValue(forKey: id) {
                surface.close()
                registry?.unregisterTexture(id)
            }
            result(nil)
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    func detachFromEngine(for registrar: FlutterPluginRegistrar) {
        detached = true
        NotificationCenter.default.removeObserver(self)
        for (id, surface) in surfaces {
            surface.close()
            registry?.unregisterTexture(id)
        }
        surfaces.removeAll()
        registry = nil
    }

    private func surface(for arguments: [String: Any]) -> ToolpathGPUSurface? {
        guard let id = arguments["id"] as? Int64 else { return nil }
        return surfaces[id]
    }

    private func create(size: ToolpathGPUSize, result: @escaping FlutterResult) {
        creating += 1
        worker.async { [weak self] in
            guard let self else {
                DispatchQueue.main.async { result(nil) }
                return
            }
            if self.context == nil { self.context = ToolpathGPUContext() }
            let surface = self.context.flatMap {
                ToolpathGPUSurface(context: $0, worker: self.worker, size: size)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { result(nil); return }
                self.creating -= 1
                guard !self.detached, let surface, let registry = self.registry else {
                    result(nil)
                    return
                }
                surface.setRenderingSuspended(self.renderingSuspended)
                let id = registry.register(surface)
                // Flutter can assign zero to the first texture in an engine.
                guard id >= 0 else { result(nil); return }
                surface.frameAvailable = { [weak self] in self?.registry?.textureFrameAvailable(id) }
                self.surfaces[id] = surface
                result(id)
            }
        }
    }
}

private struct ToolpathGPUSize: Equatable {
    private static let maximumDimension = 4096
    private static let maximumPixels = 8 * 1024 * 1024
    let width: Int
    let height: Int

    init?(arguments: [String: Any]) {
        guard let width = Self.dimension(arguments["width"]),
              let height = Self.dimension(arguments["height"]),
              width * height <= Self.maximumPixels else { return nil }
        self.width = width
        self.height = height
    }

    private static func dimension(_ value: Any?) -> Int? {
        // Flutter encodes integer dimensions as NSNumber. Exclude booleans and floating-point values.
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              !["f", "d"].contains(String(cString: number.objCType)),
              let dimension = number as? Int, dimension > 0, dimension <= maximumDimension else { return nil }
        return dimension
    }
}

private struct ToolpathGPUTravelRange {
    let first: Int
    let count: Int
    let scale: Float
    let minWidth: Float

    init?(arguments: [String: Any]) {
        guard let first = arguments["travelFirst", default: 0] as? Int, first >= 0,
              let count = arguments["travelCount", default: 0] as? Int, count >= 0,
              let scale = arguments["travelScale", default: 0.0] as? Double, scale >= 0,
              let minWidth = arguments["travelMinWidth", default: 0.0] as? Double, minWidth >= 0,
              Float(scale).isFinite, Float(minWidth).isFinite,
              count == 0 || (arguments["travelScale"] != nil && arguments["travelMinWidth"] != nil) else { return nil }
        self.first = first
        self.count = count
        self.scale = Float(scale)
        self.minWidth = Float(minWidth)
    }
}

private final class ToolpathGPUContext {
    let device: MTLDevice
    let queue: MTLCommandQueue
    let pipeline: MTLRenderPipelineState
    let depthState: MTLDepthStencilState
    let travelPipeline: MTLRenderPipelineState
    let travelDepthState: MTLDepthStencilState

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let library = try? device.makeLibrary(source: Self.shaderSource, options: nil),
              let vertexFunction = library.makeFunction(name: "toolpathVertex"),
              let fragmentFunction = library.makeFunction(name: "toolpathFragment"),
              let travelVertex = library.makeFunction(name: "travelVertex"),
              let travelFragment = library.makeFunction(name: "travelFragment") else { return nil }
        let vertices = MTLVertexDescriptor()
        vertices.attributes[0].format = .float3
        vertices.attributes[0].offset = 0
        vertices.attributes[0].bufferIndex = 0
        vertices.attributes[1].format = .uchar4Normalized
        vertices.attributes[1].offset = 12
        vertices.attributes[1].bufferIndex = 0
        vertices.layouts[0].stride = 16
        vertices.layouts[0].stepFunction = .perVertex
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = vertexFunction
        descriptor.fragmentFunction = fragmentFunction
        descriptor.vertexDescriptor = vertices
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        descriptor.depthAttachmentPixelFormat = .depth32Float
        let depth = MTLDepthStencilDescriptor()
        depth.depthCompareFunction = .lessEqual
        depth.isDepthWriteEnabled = true
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor),
              let depthState = device.makeDepthStencilState(descriptor: depth) else { return nil }
        let travelDescriptor = MTLRenderPipelineDescriptor()
        travelDescriptor.vertexFunction = travelVertex
        travelDescriptor.fragmentFunction = travelFragment
        travelDescriptor.depthAttachmentPixelFormat = .depth32Float
        let attachment = travelDescriptor.colorAttachments[0]!
        attachment.pixelFormat = .bgra8Unorm
        // The texture is transparent outside toolpaths, so blend premultiplied color and alpha.
        attachment.isBlendingEnabled = true
        attachment.sourceRGBBlendFactor = .one
        attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
        attachment.sourceAlphaBlendFactor = .one
        attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        let travelDepth = MTLDepthStencilDescriptor()
        travelDepth.depthCompareFunction = .always
        travelDepth.isDepthWriteEnabled = false
        guard let travelPipeline = try? device.makeRenderPipelineState(descriptor: travelDescriptor),
              let travelDepthState = device.makeDepthStencilState(descriptor: travelDepth) else { return nil }
        self.device = device
        self.queue = queue
        self.pipeline = pipeline
        self.depthState = depthState
        self.travelPipeline = travelPipeline
        self.travelDepthState = travelDepthState
    }

    private static let shaderSource = """
        #include <metal_stdlib>
        using namespace metal;
        struct ToolpathVertex {
            float3 position [[attribute(0)]];
            float4 color [[attribute(1)]];
        };
        struct ToolpathRaster {
            float4 position [[position]];
            half3 color;
        };
        vertex ToolpathRaster toolpathVertex(ToolpathVertex input [[stage_in]],
                                             constant float4x4& transform [[buffer(1)]]) {
            ToolpathRaster out;
            out.position = transform * float4(input.position, 1.0);
            out.color = half3(input.color.rgb);
            return out;
        }
        fragment half4 toolpathFragment(ToolpathRaster in [[stage_in]]) {
            return half4(in.color, 1.0h);
        }
        struct TravelInstance {
            packed_float3 start;
            packed_float3 end;
            float width;
        };
        struct TravelRaster {
            float4 position [[position]];
            float2 local;
            float2 capsule [[flat]];
        };
        vertex TravelRaster travelVertex(const device TravelInstance* segments [[buffer(0)]],
                                          constant float4x4& transform [[buffer(1)]],
                                          constant float4& parameters [[buffer(2)]],
                                          uint vertexID [[vertex_id]], uint instanceID [[instance_id]]) {
            TravelInstance segment = segments[instanceID];
            // Construct a capsule in texture pixels, independently of camera rotation and depth.
            float2 halfExtent = parameters.xy;
            float4 a = transform * float4(float3(segment.start), 1.0);
            float4 b = transform * float4(float3(segment.end), 1.0);
            float2 start = a.xy / a.w * halfExtent;
            float2 end = b.xy / b.w * halfExtent;
            float2 delta = end - start;
            float segmentLength = length(delta);
            float2 direction = segmentLength > 0.0 ? delta / segmentLength : float2(1.0, 0.0);
            float2 normal = float2(-direction.y, direction.x);
            float radius = 0.5 * max(parameters.w, segment.width * parameters.z);
            float extent = radius + 0.5;
            bool atEnd = (vertexID & 2) != 0;
            float along = atEnd ? extent : -extent;
            float across = (vertexID & 1) != 0 ? extent : -extent;
            float2 pixel = (atEnd ? end : start) + direction * along + normal * across;
            TravelRaster out;
            out.position = float4(pixel / halfExtent, 0.5, 1.0);
            out.local = float2(atEnd ? segmentLength + extent : -extent, across);
            out.capsule = float2(segmentLength, radius);
            return out;
        }
        fragment half4 travelFragment(TravelRaster in [[stage_in]]) {
            float2 offset = float2(in.local.x - clamp(in.local.x, 0.0, in.capsule.x), in.local.y);
            float distance = length(offset) - in.capsule.y;
            half alpha = half(1.0 - smoothstep(-0.5, 0.5, distance));
            return half4(half3(96.0h, 101.0h, 109.0h) * (alpha / 255.0h), alpha);
        }
        """
}

private struct ToolpathGPUMesh {
    let vertices: MTLBuffer?
    let indices: MTLBuffer?
    let indexCount: Int
    let travels: MTLBuffer?
    let travelCount: Int

    init?(device: MTLDevice, vertices: Data, indices: Data, travels: Data) {
        let vertexCount = vertices.count / 16
        let indexCount = indices.count / 4
        guard indices.withUnsafeBytes({ bytes in
            for offset in stride(from: 0, to: bytes.count, by: 4) {
                // Reject negative indices as well as indices beyond the vertex buffer.
                if bytes.loadUnaligned(fromByteOffset: offset, as: UInt32.self) >= vertexCount { return false }
            }
            return true
        }), vertices.withUnsafeBytes({ bytes in
            for offset in stride(from: 0, to: bytes.count, by: 16) {
                if !bytes.loadUnaligned(fromByteOffset: offset, as: Float.self).isFinite ||
                    !bytes.loadUnaligned(fromByteOffset: offset + 4, as: Float.self).isFinite ||
                    !bytes.loadUnaligned(fromByteOffset: offset + 8, as: Float.self).isFinite { return false }
            }
            return true
        }), travels.withUnsafeBytes({ bytes in
            for offset in stride(from: 0, to: bytes.count, by: 28) {
                for component in 0..<7 {
                    let value = bytes.loadUnaligned(fromByteOffset: offset + component * 4, as: Float.self)
                    if !value.isFinite || (component == 6 && value < 0) { return false }
                }
            }
            return true
        }) else { return nil }
        self.indexCount = indexCount
        self.travelCount = travels.count / 28
        if travels.isEmpty {
            self.travels = nil
        } else {
            guard let buffer = travels.withUnsafeBytes({ bytes in
                bytes.baseAddress.flatMap { device.makeBuffer(bytes: $0, length: bytes.count, options: .storageModeShared) }
            }) else { return nil }
            self.travels = buffer
        }
        if indexCount == 0 {
            self.vertices = nil
            self.indices = nil
        } else {
            guard let vertexBuffer = vertices.withUnsafeBytes({ bytes in
                bytes.baseAddress.flatMap { device.makeBuffer(bytes: $0, length: bytes.count, options: .storageModeShared) }
            }), let indexBuffer = indices.withUnsafeBytes({ bytes in
                bytes.baseAddress.flatMap { device.makeBuffer(bytes: $0, length: bytes.count, options: .storageModeShared) }
            }) else { return nil }
            self.vertices = vertexBuffer
            self.indices = indexBuffer
        }
    }
}

/// Size-dependent resources owned exclusively by the render worker.
private struct ToolpathGPURenderTarget {
    let size: ToolpathGPUSize
    let pool: CVPixelBufferPool
    let cache: CVMetalTextureCache
    let depth: MTLTexture

    init?(device: MTLDevice, size: ToolpathGPUSize) {
        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: size.width,
            kCVPixelBufferHeightKey as String: size.height,
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
        ]
        var pool: CVPixelBufferPool?
        var cache: CVMetalTextureCache?
        let depthDescriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float,
                                                                         width: size.width, height: size.height, mipmapped: false)
        depthDescriptor.usage = .renderTarget
        #if targetEnvironment(simulator)
        depthDescriptor.storageMode = .private
        #else
        depthDescriptor.storageMode = .memoryless
        #endif
        guard CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool) == kCVReturnSuccess,
              CVMetalTextureCacheCreate(nil, nil, device, nil, &cache) == kCVReturnSuccess,
              let pool, let cache, let depth = device.makeTexture(descriptor: depthDescriptor) else { return nil }
        self.size = size
        self.pool = pool
        self.cache = cache
        self.depth = depth
    }
}

private final class ToolpathGPUSurface: NSObject, FlutterTexture {
    private struct Frame {
        let transform: Data
        let first: Int
        let count: Int
        let travel: ToolpathGPUTravelRange
        let size: ToolpathGPUSize
        let generation: Int
        let result: FlutterResult?
    }

    private let context: ToolpathGPUContext
    private let worker: DispatchQueue
    // Only the worker accesses the current target. In-flight and published buffers retain their IOSurfaces.
    private var target: ToolpathGPURenderTarget?
    // The raster thread may retain the last completed pixel buffer at any time.
    private let pixelLock = NSLock()
    private var publishedPixelBuffer: CVPixelBuffer?
    // Synchronize lifecycle transitions with command submission on the worker.
    private let submissionLock = NSLock()
    private var renderingSuspended = false
    private var closed = false
    // All remaining mutable state is confined to the platform (main) thread.
    var frameAvailable: (() -> Void)?
    private var requestedSize: ToolpathGPUSize
    private var mesh: ToolpathGPUMesh?
    private var uploadResult: FlutterResult?
    private var generation = 0
    private var hasPublishedFrame = false
    private var firstFrameResult: FlutterResult?
    private var active: Frame?
    private var pending: Frame?
    private var suspensionGeneration = 0
    private var activeSuspensionGeneration = 0

    init?(context: ToolpathGPUContext, worker: DispatchQueue, size: ToolpathGPUSize) {
        guard let target = ToolpathGPURenderTarget(device: context.device, size: size) else { return nil }
        self.context = context
        self.worker = worker
        self.target = target
        self.requestedSize = size
        super.init()
    }

    func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
        pixelLock.lock()
        defer { pixelLock.unlock() }
        return publishedPixelBuffer.map { Unmanaged.passRetained($0) }
    }

    private func publish(_ pixelBuffer: CVPixelBuffer?) {
        pixelLock.lock()
        publishedPixelBuffer = pixelBuffer
        pixelLock.unlock()
    }

    func upload(vertices: Data, indices: Data, travels: Data, result: @escaping FlutterResult) {
        guard !closed, uploadResult == nil else { result(false); return }
        uploadResult = result
        // A replacement upload invalidates the previous geometry. Release its
        // buffers before allocating the next mesh. Active commands keep their
        // own references until completion.
        generation += 1
        mesh = nil
        hasPublishedFrame = false
        let first = firstFrameResult
        let waiting = pending?.result
        firstFrameResult = nil
        pending = nil
        first?(false)
        waiting?(false)
        worker.async { [weak self] in
            guard let self else { return }
            self.submissionLock.lock()
            let closed = self.closed
            self.submissionLock.unlock()
            guard !closed else { return }
            let uploaded = ToolpathGPUMesh(device: self.context.device, vertices: vertices, indices: indices, travels: travels)
            DispatchQueue.main.async { [weak self] in
                guard let self, let result = self.uploadResult else { return }
                self.uploadResult = nil
                self.mesh = uploaded
                result(uploaded != nil)
                self.startNextFrame()
            }
        }
    }

    func render(transform: Data, first: Int, count: Int, travel: ToolpathGPUTravelRange,
                size: ToolpathGPUSize?, result: @escaping FlutterResult) {
        guard !closed, uploadResult == nil, let mesh,
              first >= 0, first <= mesh.indexCount, count >= 0, count <= mesh.indexCount - first,
              first % 3 == 0, count % 3 == 0,
              travel.first <= mesh.travelCount, travel.count <= mesh.travelCount - travel.first,
              transform.withUnsafeBytes({ bytes in
                  (0..<16).allSatisfy { bytes.loadUnaligned(fromByteOffset: $0 * 4, as: Float.self).isFinite }
              }) else { result(false); return }
        requestedSize = size ?? requestedSize
        var frameResult: FlutterResult? = result
        if !hasPublishedFrame && firstFrameResult == nil {
            // The first caller must see a completed frame, even when later requests coalesce.
            firstFrameResult = result
            frameResult = nil
        }
        let previousResult = pending?.result
        pending = Frame(transform: transform, first: first, count: count, travel: travel,
                        size: requestedSize, generation: generation, result: frameResult)
        previousResult?(true)
        startNextFrame()
    }

    private func startNextFrame() {
        guard !closed, !renderingSuspended, uploadResult == nil, active == nil,
              let frame = pending, let mesh else { return }
        pending = nil
        active = frame
        activeSuspensionGeneration = suspensionGeneration
        worker.async { [weak self] in
            guard let self else { return }
            self.encodeFrame(mesh: mesh, frame: frame) { [weak self] pixelBuffer in
                DispatchQueue.main.async { [weak self] in self?.finishFrame(pixelBuffer) }
            }
        }
    }

    private func finishFrame(_ pixelBuffer: CVPixelBuffer?) {
        guard let frame = active else { return }
        active = nil
        if !closed && frame.generation == generation {
            if pixelBuffer == nil && activeSuspensionGeneration != suspensionGeneration {
                // Metal may reject work across a background transition. Retain the newest request
                // and retry after activation instead of abandoning the resident mesh.
                if pending == nil {
                    pending = frame
                } else {
                    frame.result?(true)
                }
                startNextFrame()
                return
            }
            let firstFrameResult = self.firstFrameResult
            self.firstFrameResult = nil
            if let pixelBuffer {
                publish(pixelBuffer)
                hasPublishedFrame = true
                frameAvailable?()
            }
            firstFrameResult?(pixelBuffer != nil)
            frame.result?(pixelBuffer != nil)
        } else {
            frame.result?(false)
        }
        startNextFrame()
    }

    func setRenderingSuspended(_ suspended: Bool) {
        submissionLock.lock()
        let changed = renderingSuspended != suspended
        renderingSuspended = suspended
        submissionLock.unlock()
        if changed && suspended { suspensionGeneration += 1 }
        if !suspended { startNextFrame() }
    }

    func close() {
        submissionLock.lock()
        closed = true
        submissionLock.unlock()
        frameAvailable = nil
        let callbacks = [uploadResult, firstFrameResult, active?.result, pending?.result]
        uploadResult = nil
        firstFrameResult = nil
        active = nil
        pending = nil
        mesh = nil
        publish(nil)
        worker.async { self.target = nil }
        for callback in callbacks { callback?(false) }
    }

    private func canSubmit() -> Bool {
        submissionLock.lock()
        defer { submissionLock.unlock() }
        return !closed && !renderingSuspended
    }

    private func encodeFrame(mesh: ToolpathGPUMesh, frame: Frame,
                             retries: Int = 4, completion: @escaping (CVPixelBuffer?) -> Void) {
        guard canSubmit() else { completion(nil); return }
        if target?.size != frame.size {
            guard let resized = ToolpathGPURenderTarget(device: context.device, size: frame.size) else {
                completion(nil)
                return
            }
            target = resized
        }
        guard let target else { completion(nil); return }
        let width = target.size.width, height = target.size.height
        // Never overwrite a buffer held by Flutter. The pool bounds the number of IOSurfaces.
        let attributes = [kCVPixelBufferPoolAllocationThresholdKey as String: 4] as CFDictionary
        var pixelBuffer: CVPixelBuffer?
        let allocation = CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(nil, target.pool, attributes, &pixelBuffer)
        if allocation == kCVReturnWouldExceedAllocationThreshold && retries > 0 {
            CVMetalTextureCacheFlush(target.cache, 0)
            worker.asyncAfter(deadline: .now() + .milliseconds(8)) {
                self.encodeFrame(mesh: mesh, frame: frame, retries: retries - 1, completion: completion)
            }
            return
        }
        guard allocation == kCVReturnSuccess, let pixelBuffer else { completion(nil); return }
        var metalTexture: CVMetalTexture?
        guard CVMetalTextureCacheCreateTextureFromImage(nil, target.cache, pixelBuffer, nil,
                                                        .bgra8Unorm, width, height, 0, &metalTexture) == kCVReturnSuccess,
              let metalTexture, let color = CVMetalTextureGetTexture(metalTexture),
              let command = context.queue.makeCommandBuffer() else { completion(nil); return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = color
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.depthAttachment.texture = target.depth
        pass.depthAttachment.loadAction = frame.count > 0 ? .clear : .dontCare
        pass.depthAttachment.storeAction = .dontCare
        pass.depthAttachment.clearDepth = 1
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { completion(nil); return }
        if frame.count > 0 || frame.travel.count > 0 {
            frame.transform.withUnsafeBytes { bytes in
                encoder.setVertexBytes(bytes.baseAddress!, length: bytes.count, index: 1)
            }
        }
        if frame.count > 0, let vertices = mesh.vertices, let indices = mesh.indices {
            encoder.setRenderPipelineState(context.pipeline)
            encoder.setDepthStencilState(context.depthState)
            encoder.setVertexBuffer(vertices, offset: 0, index: 0)
            // Metal's positive clip-space Y maps to the top of the BGRA pixel buffer.
            encoder.drawIndexedPrimitives(type: .triangle, indexCount: frame.count, indexType: .uint32,
                                          indexBuffer: indices, indexBufferOffset: frame.first * 4)
        }
        if frame.travel.count > 0, let travels = mesh.travels {
            encoder.setRenderPipelineState(context.travelPipeline)
            encoder.setDepthStencilState(context.travelDepthState)
            encoder.setVertexBuffer(travels, offset: frame.travel.first * 28, index: 0)
            var parameters = SIMD4<Float>(Float(width) * 0.5, Float(height) * 0.5,
                                          frame.travel.scale, frame.travel.minWidth)
            encoder.setVertexBytes(&parameters, length: MemoryLayout<SIMD4<Float>>.size, index: 2)
            // Keep the travel overlay in the extrusion pass for a single texture publication.
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4,
                                   instanceCount: frame.travel.count)
        }
        encoder.endEncoding()
        submissionLock.lock()
        guard !closed && !renderingSuspended else {
            submissionLock.unlock()
            completion(nil)
            return
        }
        command.addCompletedHandler { command in
            // Keep the target and CoreVideo wrapper alive until Metal finishes writing.
            withExtendedLifetime((target, metalTexture)) {
                completion(command.status == .completed ? pixelBuffer : nil)
            }
        }
        command.commit()
        submissionLock.unlock()
    }
}
