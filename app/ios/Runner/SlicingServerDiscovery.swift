import AVFoundation
import Darwin
import Flutter
import UIKit
import VisionKit

final class SlicingServerDiscovery: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
    private let browser = NetServiceBrowser()
    private var completions: [FlutterResult] = []
    private var resolving = Set<NetService>()
    private var timeout: Timer?

    func browse(_ completion: @escaping FlutterResult) {
        completions.append(completion)
        guard completions.count == 1 else { return }
        browser.delegate = self
        timeout = Timer.scheduledTimer(withTimeInterval: 4, repeats: false) { [weak self] _ in
            self?.finish()
        }
        browser.searchForServices(ofType: "_mobileslicer._tcp.", inDomain: "local.")
    }

    private func finish() {
        guard !completions.isEmpty else { return }
        let callbacks = completions
        completions.removeAll()
        timeout?.invalidate()
        timeout = nil
        let services = resolving
        resolving.removeAll()
        let found = services.compactMap(Self.record).sorted {
            let firstName = $0["name"] as? String ?? ""
            let secondName = $1["name"] as? String ?? ""
            return firstName.localizedStandardCompare(secondName) == .orderedAscending
        }
        browser.stop()
        for service in services { service.stop() }
        for callback in callbacks { callback(found) }
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) {
        finish()
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        guard !completions.isEmpty, resolving.count < 64,
              resolving.insert(service).inserted else { return }
        service.delegate = self
        service.resolve(withTimeout: 3)
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
        resolving.remove(service)?.stop()
    }

    func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        resolving.remove(sender)
    }

    private static func record(_ service: NetService) -> [String: Any]? {
        guard (1...65535).contains(service.port),
              let txtData = service.txtRecordData() else { return nil }
        let txt = NetService.dictionary(fromTXTRecord: txtData)
        guard txt["v"] == Data("1".utf8),
              let digest = txt["fp"], digest.count == 64,
              digest.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
        var hosts: [String] = []
        var seen = Set<String>()
        for data in (service.addresses ?? []).prefix(64) {
            if let host = Self.ipv4(data), seen.insert(host).inserted {
                hosts.append(host)
                if hosts.count == 4 { break }
            }
        }
        guard !hosts.isEmpty else { return nil }
        return [
            "name": service.name,
            "hosts": hosts,
            "port": service.port,
            "fingerprint": String(decoding: digest, as: UTF8.self),
        ]
    }

    private static func ipv4(_ data: Data) -> String? {
        guard data.count == MemoryLayout<sockaddr_in>.size else { return nil }
        let address = data.withUnsafeBytes { $0.loadUnaligned(as: sockaddr_in.self) }
        guard address.sin_family == sa_family_t(AF_INET) else { return nil }
        let bytes = withUnsafeBytes(of: address.sin_addr.s_addr) { Array($0) }
        guard bytes[0] == 10 ||
              (bytes[0] == 172 && (16...31).contains(bytes[1])) ||
              (bytes[0] == 192 && bytes[1] == 168) else { return nil }
        return bytes.map(String.init).joined(separator: ".")
    }
}

@MainActor
final class SlicingServerScanner: NSObject, DataScannerViewControllerDelegate {
    private lazy var scanner = DataScannerViewController(
        recognizedDataTypes: [.barcode(symbologies: [.qr])],
        qualityLevel: .balanced,
        recognizesMultipleItems: false,
        isHighlightingEnabled: true
    )
    private let cancel = UIButton(type: .system)
    private var completion: FlutterResult?
    private static let unavailable = FlutterError(
        code: "slicingServerScannerUnavailable", message: nil, details: nil
    )

    func scan(cancelLabel: String, result: @escaping FlutterResult) async {
        guard completion == nil, DataScannerViewController.isSupported else {
            result(Self.unavailable)
            return
        }
        completion = result
        if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
            _ = await AVCaptureDevice.requestAccess(for: .video)
        }
        guard DataScannerViewController.isAvailable, var presenter = UIApplication.shared
            .connectedScenes.compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive || $0.activationState == .foregroundInactive })?
            .keyWindow?.rootViewController else {
            completion = nil
            result(Self.unavailable)
            return
        }
        while let presented = presenter.presentedViewController { presenter = presented }
        scanner.delegate = self
        scanner.modalPresentationStyle = .fullScreen
        cancel.setTitle(cancelLabel, for: .normal)
        let overlay = scanner.overlayContainerView
        if cancel.superview == nil {
            cancel.configuration = .filled()
            cancel.addTarget(self, action: #selector(cancelScan), for: .touchUpInside)
            cancel.translatesAutoresizingMaskIntoConstraints = false
            overlay.addSubview(cancel)
            NSLayoutConstraint.activate([
                cancel.trailingAnchor.constraint(equalTo: overlay.safeAreaLayoutGuide.trailingAnchor, constant: -20),
                cancel.topAnchor.constraint(equalTo: overlay.safeAreaLayoutGuide.topAnchor, constant: 12),
                cancel.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            ])
        }
        presenter.present(scanner, animated: true) { [weak self] in
            guard let self else { return }
            do { try scanner.startScanning() }
            catch { finish(Self.unavailable) }
        }
    }

    func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem],
                     allItems: [RecognizedItem]) {
        for item in addedItems {
            if case let .barcode(barcode) = item, let payload = barcode.payloadStringValue {
                finish(payload)
                return
            }
        }
    }

    func dataScanner(_ dataScanner: DataScannerViewController,
                     becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
        finish(Self.unavailable)
    }

    @objc private func cancelScan() {
        finish(nil)
    }

    private func finish(_ value: Any?) {
        guard let completion else { return }
        self.completion = nil
        scanner.stopScanning()
        if scanner.presentingViewController == nil {
            completion(value)
        } else {
            scanner.dismiss(animated: true) { completion(value) }
        }
    }
}
