import Flutter
import UIKit
import AVFoundation
import ImageIO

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
    func accept(_ data: Data, jpeg: Bool) -> Bool {
        guard !data.isEmpty, data.count <= 8 * 1024 * 1024 else { return false }
        if jpeg {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int,
                  let height = properties[kCGImagePropertyPixelHeight] as? Int,
                  width > 0, height > 0, width <= 4096, height <= 4096,
                  let image = UIImage(data: data) else { return false }
            picture.image = image
            status.text = nil
            acceptedFrames += 1
            return true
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
        var keyFrame = false
        for (index,start) in starts.enumerated() {
            let end = index+1 < starts.count ? starts[index+1].0 : bytes.count
            let begin = start.0+start.1
            guard begin < end else { continue }
            let nal = Data(bytes[begin..<end]), type = bytes[begin] & 31
            if type == 7 { if sps != nal { sps = nal; format = nil }; continue }
            if type == 8 { if pps != nal { pps = nal; format = nil }; continue }
            if type == 5 { keyFrame = true }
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
        guard let format, !frame.isEmpty else { return false }
        let dimensions = CMVideoFormatDescriptionGetDimensions(format)
        guard dimensions.width > 0, dimensions.width <= 4096,
              dimensions.height > 0, dimensions.height <= 4096 else { return false }
        if video.status == .failed {
            video.flush()
            if !keyFrame { return false }
        }
        guard video.isReadyForMoreMediaData else { return false }
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: frame.count, blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0, dataLength: frame.count, flags: 0, blockBufferOut: &block) == noErr, let block else { return false }
        frame.withUnsafeBytes { p in _ = CMBlockBufferReplaceDataBytes(with: p.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: frame.count) }
        var sample: CMSampleBuffer?, size = frame.count
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
        guard CMSampleBufferCreateReady(allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format, sampleCount: 1, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample) == noErr, let sample else { return false }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) as? [NSMutableDictionary] { attachments.first?[kCMSampleAttachmentKey_DisplayImmediately] = true }
        video.enqueue(sample)
        if video.status == .failed {
            showStatus("camera_decode_failed")
            return false
        }
        acceptedFrames += 1
        status.text = nil
        return true
    }
}
final class CameraViewport: NSObject, FlutterPlatformView {
    let surface: CameraSurface
    let channel: FlutterMethodChannel
    private let jpeg: Bool
    private var stopped = false

    init(frame: CGRect, arguments: Any?, messenger: FlutterBinaryMessenger, id: Int64) {
        let args = arguments as? [String: Any] ?? [:]
        jpeg = args["mode"] as? String == "jpeg"
        surface = CameraSurface(frame: frame, language: AppLanguage(code: args["language"] as? String))
        channel = FlutterMethodChannel(name: "plate_studio/camera/\(id)", binaryMessenger: messenger)
        super.init()
        channel.setMethodCallHandler { [weak self] call, result in
            guard let self else { result(nil); return }
            switch call.method {
            case "frame":
                guard !self.stopped, let data = call.arguments as? FlutterStandardTypedData else {
                    result(false)
                    return
                }
                result(self.surface.accept(data.data, jpeg: self.jpeg))
            case "status":
                let key = call.arguments as? String ?? ""
                if !self.stopped, ["camera_open_failed", "camera_format_unavailable", "camera_interrupted", "camera_decode_failed"].contains(key) {
                    self.surface.showStatus(key)
                }
                result(nil)
            case "stop":
                self.stopped = true
                self.surface.video.flushAndRemoveImage()
                self.surface.picture.image = nil
                result(nil)
            case "diagnostics":
                let size = self.surface.picture.image?.size
                let dimensions = self.surface.format.map { CMVideoFormatDescriptionGetDimensions($0) }
                result([
                    "framesAccepted": self.surface.acceptedFrames,
                    "width": size.map { Int($0.width) } ?? Int(dimensions?.width ?? 0),
                    "height": size.map { Int($0.height) } ?? Int(dimensions?.height ?? 0),
                    "rendering": self.surface.picture.image != nil || self.surface.video.status == .rendering,
                ])
            default:
                result(FlutterMethodNotImplemented)
            }
        }
    }

    func view() -> UIView { surface }
    deinit { channel.setMethodCallHandler(nil) }
}
