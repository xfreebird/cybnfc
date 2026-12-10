import CAdwaita
import Foundation

/// AdwApplication `io.github.xfreebird.cybnfc`: owns the window and the reader controller.
final class CybNFCApplication {
    static let id = "io.github.xfreebird.cybnfc"

    let app: UnsafeMutablePointer<AdwApplication>
    let controller = ReaderController()
    private var mainWindow: MainWindow?

    init() {
        g_set_application_name("CybNFC")
        app = adw_application_new(Self.id, GApplicationFlags(rawValue: 0))!
        onSignal(app, "activate") { [unowned self] in activate() }
    }

    private func activate() {
        if mainWindow == nil {
            installCSS(appCSS)   // a display exists by the time `activate` fires
            let window = MainWindow(app: app, controller: controller)
            mainWindow = window
            controller.connectOnLaunch()
        }
        if let window = mainWindow {
            gtk_window_present(window.window.cast())
        }
    }

    func run(_ arguments: [String]) -> Int32 {
        let copies = arguments.map { strdup($0) }
        defer { copies.forEach { free($0) } }
        var argv: [UnsafeMutablePointer<CChar>?] = copies + [nil]
        return argv.withUnsafeMutableBufferPointer { buffer in
            g_application_run(app.cast(), Int32(arguments.count), buffer.baseAddress)
        }
    }
}

/// App CSS on top of libadwaita's style classes (`.card`, `.heading`, `.success`, `.dim-label`…).
let appCSS = """
.cyb-card { padding: 16px; }
.step-active { border: 1px solid alpha(@accent_color, 0.55); }
.status-dot { color: alpha(currentColor, 0.35); }
.status-dot.success { color: @success_color; }
.mono { font-family: monospace; }
"""
