import Foundation
import CybNFCKit

/// Owns the reader connection and runs every blocking device operation off the GTK main thread,
/// marshalling results back through `onMain`. The Linux counterpart of the macOS `AppModel`.
final class ReaderController {
    enum LogKind { case info, error, tx, rx }
    struct LogLine { let kind: LogKind; let text: String; let time = Date() }

    let device = CybDevice()
    private let queue = DispatchQueue(label: "io.github.xfreebird.cybnfc.ops")

    private(set) var connected = false
    private(set) var busy = false
    private(set) var version: DeviceVersion?
    private(set) var activity: String?
    private(set) var connectionError: String?
    private(set) var log: [LogLine] = []
    var traceWire = false

    /// Set by the sticker editor's "Clone this sticker"; adopted by the clone page when shown.
    var pendingCloneSource: Type2Sticker?

    /// Fired on the main thread whenever connection/activity state changes (the window refreshes).
    var onChange: (() -> Void)?
    /// Fired on the main thread when a line is appended to the activity log.
    var onLog: (() -> Void)?

    init() {
        device.onTrace = { [weak self] outbound, bytes in
            guard let self else { return }
            onMain {
                guard self.traceWire else { return }
                self.append(outbound ? .tx : .rx, hex(bytes))
            }
        }
    }

    func append(_ kind: LogKind, _ text: String) {
        log.append(LogLine(kind: kind, text: text))
        if log.count > 2000 { log.removeFirst(log.count - 2000) }
        onLog?()
    }

    // MARK: generic runner (device I/O off the main thread)

    /// Run `work` on the ops queue; deliver success to `then` or failure to `failure`, both on the
    /// main thread. No-op while another operation is in flight.
    func run<T>(_ label: String, _ work: @escaping () throws -> T,
                then: @escaping (T) -> Void,
                failure: ((Error) -> Void)? = nil) {
        guard !busy else { return }
        busy = true
        activity = label
        onChange?()
        queue.async {
            do {
                let result = try work()
                onMain {
                    self.activity = nil
                    self.busy = false
                    then(result)
                    self.onChange?()
                }
            } catch {
                onMain {
                    self.activity = nil
                    self.busy = false
                    self.append(.error, "\(label): \(Self.message(error))")
                    if let failure { failure(error) }
                    self.onChange?()
                }
            }
        }
    }

    // MARK: connection

    func connect() {
        guard !connected, !busy else { return }
        connectionError = nil
        run("Connect") {
            do {
                try self.device.connect()
                do {
                    return try self.device.version()
                } catch CybError.timeout {
                    // An already-powered reader can miss the first handshake after relaunch.
                    self.device.disconnect()
                    try self.device.connect()
                    return try self.device.version()
                }
            } catch {
                self.device.disconnect()
                throw error
            }
        } then: { version in
            self.connected = true
            self.version = version
            self.append(.info, "Connected: \(version.family) (\(version.model)), CPU-card=\(version.supportsCPUCard)")
        } failure: { error in
            self.connectionError = Self.message(error)
        }
    }

    func disconnect() {
        guard connected, !busy else { return }
        run("Disconnect") {
            self.device.disconnect()
        } then: { _ in
            self.connected = false
            self.version = nil
            self.connectionError = nil
            self.append(.info, "Disconnected")
        }
    }

    /// Try to connect once at launch if a reader is already attached, without surfacing an error.
    func connectOnLaunch() {
        guard CybDevice.isPresent() else {
            append(.info, "No reader attached. Connect the NFC-X reader and choose Connect.")
            onChange?()
            return
        }
        connect()
    }

    // MARK: guided clone verification (reused by the sticker/fob pages)

    /// Write `message` to `destination` through the Kit transport and confirm it by reading back.
    /// Mirrors the macOS app's `writeAndVerifySticker`.
    func writeAndVerifySticker(_ message: Data, to destination: Type2Sticker) throws -> Type2Sticker {
        do {
            try device.writeType2Sticker(message, to: destination)
        } catch StickerTransportError.destinationChanged {
            throw CloneError("The destination changed. Check it again to review its current content.")
        } catch {
            throw CloneError("The reader could not confirm the write. Check the destination before retrying. \(Self.message(error))")
        }
        let readBack: Type2Sticker
        do {
            readBack = try device.readType2Sticker()
        } catch {
            throw CloneError("The write was sent, but read-back failed. Keep the destination on the reader and check it again. \(Self.message(error))")
        }
        guard readBack.verifiesWrite(of: message, to: destination) else {
            throw CloneError("Verification failed. Check the destination again before retrying.")
        }
        return readBack
    }

    static func message(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? String(describing: error)
    }
}

/// A user-facing message carried out of a guided-clone step.
struct CloneError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}
