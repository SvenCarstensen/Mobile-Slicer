import Flutter
import UIKit
import AVFoundation

final class CameraViewportFactory: NSObject, FlutterPlatformViewFactory {
    let messenger: FlutterBinaryMessenger
    init(messenger: FlutterBinaryMessenger) { self.messenger = messenger }
    func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol { FlutterStandardMessageCodec.sharedInstance() }
    func create(withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?) -> FlutterPlatformView {
        CameraViewport(frame: frame, arguments: args, messenger: messenger, id: viewId)
    }
}
final class CameraSurface: UIView {
    let video = AVSampleBufferDisplayLayer()
    let picture = UIImageView()
    let status = UILabel()
    private let language: AppLanguage
    var sps: Data?, pps: Data?, format: CMVideoFormatDescription?
    var acceptedFrames = 0
    init(frame: CGRect, language: AppLanguage = .english) {
        self.language = language
        super.init(frame: frame); backgroundColor = .black
        video.videoGravity = .resizeAspect; layer.addSublayer(video)
        picture.contentMode = .scaleAspectFit; addSubview(picture)
        status.textColor = .white; status.textAlignment = .center; status.numberOfLines = 0; status.text = language.text("camera_connecting"); addSubview(status)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layoutSubviews() { super.layoutSubviews(); video.frame = bounds; picture.frame = bounds; status.frame = bounds.insetBy(dx: 20, dy: 20) }
    func showStatus(_ key: String) {
        status.text = language.text(key)
    }
    func accept(_ data: Data, jpeg: Bool) {
        if jpeg {
            guard let image = UIImage(data: data) else { return }
            picture.image = image; status.text = nil; acceptedFrames += 1; return
        }
        let bytes = [UInt8](data)
        var starts: [(Int, Int)] = [], i = 0
        while i + 3 <= bytes.count {
            if bytes[i] == 0 && bytes[i+1] == 0 {
                if bytes[i+2] == 1 { starts.append((i,3)); i += 3; continue }
                if i + 4 <= bytes.count && bytes[i+2] == 0 && bytes[i+3] == 1 { starts.append((i,4)); i += 4; continue }
            }; i += 1
        }
        var frame = Data()
        for (index,start) in starts.enumerated() {
            let end = index+1 < starts.count ? starts[index+1].0 : bytes.count
            let begin = start.0+start.1
            guard begin < end else { continue }
            let nal = Data(bytes[begin..<end]), type = bytes[begin] & 31
            if type == 7 { if sps != nal { sps = nal; format = nil }; continue }
            if type == 8 { if pps != nal { pps = nal; format = nil }; continue }
            var size = UInt32(nal.count).bigEndian
            withUnsafeBytes(of: &size) { frame.append(contentsOf: $0) }; frame.append(nal)
        }
        if format == nil, let sps, let pps {
            sps.withUnsafeBytes { a in pps.withUnsafeBytes { b in
                let pointers = [a.baseAddress!.assumingMemoryBound(to: UInt8.self), b.baseAddress!.assumingMemoryBound(to: UInt8.self)]
                let sizes = [sps.count, pps.count]
                CMVideoFormatDescriptionCreateFromH264ParameterSets(allocator: kCFAllocatorDefault, parameterSetCount: 2, parameterSetPointers: pointers, parameterSetSizes: sizes, nalUnitHeaderLength: 4, formatDescriptionOut: &format)
            }}
        }
        guard let format, !frame.isEmpty else { return }
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: frame.count, blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0, dataLength: frame.count, flags: 0, blockBufferOut: &block) == noErr, let block else { return }
        frame.withUnsafeBytes { p in _ = CMBlockBufferReplaceDataBytes(with: p.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: frame.count) }
        var sample: CMSampleBuffer?, size = frame.count
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
        guard CMSampleBufferCreateReady(allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format, sampleCount: 1, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample) == noErr, let sample else { return }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) as? [NSMutableDictionary] { attachments.first?[kCMSampleAttachmentKey_DisplayImmediately] = true }
        if video.status == .failed { video.flush() }
        video.enqueue(sample); acceptedFrames += 1
        status.text = video.status == .failed ? language.text("camera_decode_failed") : nil
    }
}
final class CameraWorker {
    let lock = NSLock()
    var stopped = false
    var handle: UnsafeMutableRawPointer?
    func stop() { lock.lock(); stopped = true; if let handle { bs_camera_cancel(handle) }; lock.unlock() }
    func active() -> Bool { lock.lock(); defer { lock.unlock() }; return !stopped }
    func start(url: String, ca: String, frame: @escaping (Data, Bool) -> Void, failed: @escaping (String) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            guard self.active() else { return }
            guard let handle = bs_camera_open(url, ca) else {
                if self.active() {
                    let error = String(cString: bs_camera_error())
                    failed(error == "Could not read the camera format." ? "camera_format_unavailable" : "camera_open_failed")
                }
                return
            }
            self.lock.lock(); self.handle = handle; self.lock.unlock()
            defer { self.lock.lock(); self.handle = nil; self.lock.unlock(); bs_camera_close(handle) }
            while self.active() {
                var bytes: UnsafePointer<UInt8>?, length: Int32 = 0, format: Int32 = 0
                let result = bs_camera_read(handle, &bytes, &length, &format)
                if result == 0, let bytes { frame(Data(bytes: bytes, count: Int(length)), format == 1) }
                else if result != 2 { if self.active() { failed("camera_interrupted") }; break }
                if result == 2 { Thread.sleep(forTimeInterval: 0.015) }
            }
        }
    }
}
final class CameraViewport: NSObject, FlutterPlatformView {
    let surface: CameraSurface, worker = CameraWorker()
    let channel: FlutterMethodChannel
    init(frame: CGRect, arguments: Any?, messenger: FlutterBinaryMessenger, id: Int64) {
        let args = arguments as? [String: Any] ?? [:]
        surface = CameraSurface(frame: frame, language: AppLanguage(code: args["language"] as? String))
        channel = FlutterMethodChannel(name: "plate_studio/camera/\(id)", binaryMessenger: messenger)
        super.init()
        channel.setMethodCallHandler { [weak self] call, result in
            switch call.method {
            case "stop": self?.worker.stop(); result(nil)
            case "diagnostics":
                guard let surface = self?.surface else { result(nil); return }
                let size = surface.picture.image?.size
                let dimensions = surface.format.map { CMVideoFormatDescriptionGetDimensions($0) }
                result(["framesAccepted":surface.acceptedFrames,"width":size.map { Int($0.width) } ?? Int(dimensions?.width ?? 0),"height":size.map { Int($0.height) } ?? Int(dimensions?.height ?? 0),"rendering":surface.picture.image != nil || surface.video.status == .rendering])
            default: result(FlutterMethodNotImplemented)
            }
        }
        if let url = args["url"] as? String, let ca = args["ca"] as? String {
            worker.start(url: url, ca: ca, frame: { [weak self] data, jpeg in
                let done = DispatchSemaphore(value: 0)
                DispatchQueue.main.async { [weak self] in if self?.worker.active() == true { self?.surface.accept(data, jpeg: jpeg) }; done.signal() }
                _ = done.wait(timeout: .now()+0.5)
            }, failed: { [weak self] error in DispatchQueue.main.async { self?.surface.showStatus(error) } })
        }
    }
    func view() -> UIView { surface }
    deinit { worker.stop(); channel.setMethodCallHandler(nil) }
}
