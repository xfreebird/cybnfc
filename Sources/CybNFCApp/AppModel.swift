import Foundation
import SwiftUI
import CybNFCKit

struct LogLine: Identifiable {
    let id = UUID()
    let time = Date()
    let text: String
    let kind: Kind
    enum Kind { case tx, rx, info, error }
}

@MainActor
final class AppModel: ObservableObject {
    let device: CybDevice
    let stickerReader: any StickerReader
    let fobReader: any FobReader

    @Published var connected = false
    @Published private(set) var connecting = false
    @Published private(set) var connectionError: String?
    private var attemptedInitialConnection = false
    @Published var version: DeviceVersion?
    @Published var busy = false
    @Published private(set) var activityLabel: String?
    @Published var statusText = "Not connected"
    @Published var log: [LogLine] = []
    @Published var traceWire = false
    @Published var stickerTransfer = StickerTransfer()
    @Published var fobTransfer = FobTransfer()

    // MIFARE working state
    @Published var cardInfo: MifareCardInfo?
    @Published var dump = MifareDump()
    @Published var progress: Double = 0

    init(stickerReader: (any StickerReader)? = nil, fobReader: (any FobReader)? = nil) {
        let device = CybDevice()
        self.device = device
        self.stickerReader = stickerReader ?? device
        self.fobReader = fobReader ?? device
        device.onTrace = { [weak self] out, bytes in
            guard let self else { return }
            Task { @MainActor in
                if self.traceWire { self.append(out ? .tx : .rx, hex(bytes)) }
            }
        }
    }

    func append(_ kind: LogLine.Kind, _ text: String) {
        log.append(LogLine(text: text, kind: kind))
        if log.count > 2000 { log.removeFirst(log.count - 2000) }
    }

    func connectOnLaunch() {
        guard !attemptedInitialConnection else { return }
        attemptedInitialConnection = true
        connect()
    }

    func connect() {
        guard !connected, !busy else { return }
        connecting = true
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
        } then: { v in
            self.connecting = false
            self.connected = true
            self.version = v
            self.statusText = "\(v.family) · \(v.model)"
            self.append(.info, "Connected: \(v.family) (\(v.model)), CPU-card=\(v.supportsCPUCard)")
        } onFailure: { error in
            self.connecting = false
            self.connectionError = String(describing: error)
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
            self.statusText = "Not connected"
            self.stickerTransfer = StickerTransfer()
            self.fobTransfer = FobTransfer()
            self.append(.info, "Disconnected")
        }
    }

    func beep() { run("Beep") { try self.device.beep() } then: { _ in } }

    func identify() {
        run("Identify") { try self.device.mifareIdentify() } then: { info in
            self.cardInfo = info
            self.append(.info, "Card UID \(hex(info.uid)) · \(info.kind) · SAK \(String(format:"%02X",info.sak))")
        }
    }

    func readCard() {
        guard let info = cardInfo else { append(.error, "Identify a card first"); return }
        progress = 0
        runProgress("Read card") {
            try self.device.mifareReadCard(info: info) { done, total in
                Task { @MainActor in self.progress = Double(done)/Double(total) }
            }
        } then: { d in
            self.dump = d
            let read = d.blocks.filter { !$0.data.isEmpty }.count
            self.append(.info, "Read \(read)/\(d.blocks.count) blocks")
        }
    }

    // MARK: generic runners (device I/O off the main actor)

    func run<T>(_ label: String, _ work: @escaping () throws -> T,
                then: @escaping @MainActor (T) -> Void,
                onFailure: (@MainActor (Error) -> Void)? = nil) {
        guard !busy else { return }
        busy = true
        activityLabel = label
        Task.detached {
            do {
                let result = try work()
                await MainActor.run {
                    self.activityLabel = nil
                    self.busy = false
                    then(result)
                }
            } catch {
                await MainActor.run {
                    self.activityLabel = nil
                    self.busy = false
                    self.append(.error, "\(label): \(error)")
                    if let onFailure { onFailure(error) }
                    else { self.statusText = "\(error)" }
                }
            }
        }
    }

    func runProgress<T>(_ label: String, _ work: @escaping () throws -> T,
                        then: @escaping @MainActor (T) -> Void) {
        run(label, work, then: then)
    }

    /// Raw console request.
    func sendRaw(cmdHex: String, dataHex: String, timeout: Double, completion: @escaping @MainActor (String) -> Void) {
        let cmd: UInt16
        if let v = UInt16(cmdHex.replacingOccurrences(of: "0x", with: ""), radix: 16) { cmd = v }
        else { completion("bad command hex"); return }
        let data = Data(bytesFromHex(dataHex))
        run("Raw 0x\(String(cmd, radix:16))") {
            try self.device.request(cmd, data, timeout: timeout)
        } then: { r in
            completion(hex(r))
            self.append(.info, String(format: "raw 0x%04X → %d B: %@", cmd, r.count, hex(r)))
        }
    }
}
