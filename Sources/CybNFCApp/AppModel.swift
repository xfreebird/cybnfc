import Foundation
import SwiftUI
import CybNFCKit

struct LogLine: Identifiable {
    let id = UUID()
    let text: String
    let kind: Kind
    enum Kind { case info, error }
}

@MainActor
final class AppModel: ObservableObject {
    let device: CybDevice
    let stickerReader: any StickerReader

    @Published var connected = false
    @Published private(set) var connecting = false
    @Published private(set) var connectionError: String?
    private var attemptedInitialConnection = false
    @Published var version: DeviceVersion?
    @Published var busy = false
    @Published private(set) var activityLabel: String?
    @Published var log: [LogLine] = []
    @Published var stickerTransfer = StickerTransfer()

    init(stickerReader: (any StickerReader)? = nil) {
        let device = CybDevice()
        self.device = device
        self.stickerReader = stickerReader ?? device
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
            self.append(.info, "Connected to \(v.family) (\(v.model))")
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
            self.stickerTransfer = StickerTransfer()
            self.append(.info, "Disconnected")
        }
    }

    func beep() { run("Beep") { try self.device.beep() } then: { _ in } }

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
                    onFailure?(error)
                }
            }
        }
    }
}
