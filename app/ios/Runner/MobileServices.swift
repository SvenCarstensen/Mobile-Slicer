import Flutter
import Foundation
import Security
import CryptoKit

final class MobileServices: NSObject {
    private var channel: FlutterMethodChannel
    private let discovery = SlicingServerDiscovery()
    @MainActor private lazy var scanner = SlicingServerScanner()

    init(messenger: FlutterBinaryMessenger) {
        channel = FlutterMethodChannel(name: "plate_studio/mobile", binaryMessenger: messenger)
        super.init()
        Self.removeRetiredAccountData()
        if let marker = try? SecureFiles.location("cloud-logout") {
            try? FileManager.default.removeItem(at: marker)
        }
        channel.setMethodCallHandler { [weak self] call, result in
            switch call.method {
            case "slicingServerDiscover":
                guard let self else { return result([]) }
                discovery.browse(result)
            case "slicingServerScan":
                guard let self, let cancelLabel = call.arguments as? String else { return result(nil) }
                Task { @MainActor in
                    await self.scanner.scan(cancelLabel: cancelLabel, result: result)
                }
            case "printerConnectionsRead", "printerConnectionsWrite":
                do {
                    if call.method == "printerConnectionsRead" {
                        result(try PrinterConnectionVault.read())
                    } else {
                        guard let value = call.arguments as? String else { throw SecureStorageError.invalidData }
                        try PrinterConnectionVault.write(value)
                        result(nil)
                    }
                } catch {
                    result(FlutterError(code: "printerStorage", message: "Could not access protected printer settings", details: nil))
                }
            case "slicingServerRead", "slicingServerWrite", "slicingServerDelete":
                do {
                    try Self.handleSlicingServerSettings(call, result: result)
                } catch {
                    result(FlutterError(code: "slicingServerStorage", message: "Could not access protected slicing server settings", details: nil))
                }
            default: result(FlutterMethodNotImplemented)
            }
        }
    }
    private static func handleSlicingServerSettings(_ call: FlutterMethodCall, result: FlutterResult) throws {
        let settings = DeviceKeychain(service: "org.community.plateStudio.slicing-server", account: "settings")
        switch call.method {
        case "slicingServerRead":
            result(try settings.read().map { try SecureFiles.decode($0) })
        case "slicingServerWrite":
            guard let text = call.arguments as? String, text.utf8.count <= 2048 else {
                throw SecureStorageError.invalidData
            }
            try settings.write(Data(text.utf8))
            result(nil)
        default:
            try settings.delete()
            result(nil)
        }
    }

    // Discard the retired Bambu session and obsolete print credentials on upgrade.
    // Keep retrying if Keychain is temporarily unavailable; never expose or reuse them.
    static func removeRetiredAccountData(service: String = "org.community.plateStudio.cloud") {
        for account in ["session", "signing", "pending-job"] {
            let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service, kSecAttrAccount as String: account]
            SecItemDelete(query as CFDictionary)
        }
    }
}

private enum SecureStorageError: Error {
    case keychain(OSStatus), invalidData
}

private struct DeviceKeychain {
    let service: String
    let account: String

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    func read() throws -> Data? {
        var request = query
        request[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw SecureStorageError.keychain(status) }
        guard let data = item as? Data else { throw SecureStorageError.invalidData }
        return data
    }

    func write(_ data: Data) throws {
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            let item = query.merging(attributes) { _, value in value }
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw SecureStorageError.keychain(status) }
    }

    func delete() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw SecureStorageError.keychain(status)
        }
    }
}

private enum SecureFiles {
    static func location(_ name: String) throws -> URL {
        let manager = FileManager.default
        var directory = try manager.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                        appropriateFor: nil, create: true)
            .appendingPathComponent("LocalCredentials", isDirectory: true)
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        var resources = URLResourceValues()
        resources.isExcludedFromBackup = true
        try directory.setResourceValues(resources)
        return directory.appendingPathComponent(name)
    }

    static func decode(_ data: Data) throws -> String {
        guard let text = String(data: data, encoding: .utf8) else { throw SecureStorageError.invalidData }
        return text
    }
}

private enum PrinterConnectionVault {
    static let key = DeviceKeychain(service: "org.community.plateStudio.printers", account: "vault-key")
    static let maximumBytes = 2 * 1024 * 1024

    static func read() throws -> String? {
        let file = try SecureFiles.location("printer-connections.enc")
        guard let size = try fileSize(file) else { return nil }
        guard size <= maximumBytes + 28,
              let data = try key.read() else { throw SecureStorageError.invalidData }
        let encrypted = try AES.GCM.SealedBox(combined: Data(contentsOf: file))
        return try SecureFiles.decode(AES.GCM.open(encrypted, using: SymmetricKey(data: data)))
    }

    static func write(_ value: String) throws {
        let data = Data(value.utf8)
        guard data.count <= maximumBytes else { throw SecureStorageError.invalidData }
        let file = try SecureFiles.location("printer-connections.enc")
        let secret: SymmetricKey
        if let bytes = try key.read() {
            secret = SymmetricKey(data: bytes)
        } else {
            guard try fileSize(file) == nil else { throw SecureStorageError.invalidData }
            secret = SymmetricKey(size: .bits256)
            try key.write(secret.withUnsafeBytes { Data($0) })
        }
        guard let encrypted = try AES.GCM.seal(data, using: secret).combined else {
            throw SecureStorageError.invalidData
        }
        try encrypted.write(to: file, options: [.atomic, .completeFileProtection])
    }

    private static func fileSize(_ file: URL) throws -> Int? {
        do {
            let resources = try file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard resources.isRegularFile == true, let size = resources.fileSize else {
                throw SecureStorageError.invalidData
            }
            return size
        } catch let error as CocoaError where error.code == .fileNoSuchFile ||
                                              error.code == .fileReadNoSuchFile {
            return nil
        }
    }
}
