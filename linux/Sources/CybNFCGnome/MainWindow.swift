import CAdwaita
import CybNFCKit
import Foundation

/// One workflow panel. Each builds its own widget tree and refreshes its enabled state when the
/// connection changes.
protocol Page: AnyObject {
    var title: String { get }
    var icon: String { get }
    var root: Widget { get }
    func refresh()
}

/// AdwApplicationWindow: an AdwNavigationSplitView with the panel list and connection bar in the
/// sidebar pane and a GtkStack of the panels in the content pane (one header bar per pane).
/// The Linux counterpart of the macOS `ContentView`. Built from the pointer idioms proven in the
/// sibling smartcard/linux app (derivable types via `.cast()`, opaque/final types via `.opaque`).
final class MainWindow {
    let controller: ReaderController
    let window: Widget

    private let stack: Widget           // GtkStack (opaque)
    private let sidebarList: Widget     // GtkListBox (opaque)
    private let toast: Widget           // AdwToastOverlay (opaque)
    private let split: Widget           // AdwNavigationSplitView (opaque)
    private var contentPage: UnsafeMutablePointer<AdwNavigationPage>?

    private let statusDot: Widget
    private let statusLabel: Widget
    private let versionLabel: Widget
    private let activityBox: Widget
    private let activityLabel: Widget
    private let connectButton: Widget

    private var pages: [Page] = []

    init(app: UnsafeMutablePointer<AdwApplication>, controller: ReaderController) {
        self.controller = controller

        window = adw_application_window_new(app.cast())!
        gtk_window_set_title(window.cast(), "CybNFC")
        gtk_window_set_default_size(window.cast(), 1000, 700)
        gtk_widget_set_size_request(window, 360, 420)   // floor for the narrow (collapsed) layout

        stack = gtk_stack_new()!
        gtk_widget_set_hexpand(stack, 1)
        gtk_widget_set_vexpand(stack, 1)

        sidebarList = gtk_list_box_new()!
        gtk_list_box_set_selection_mode(sidebarList.opaque, GTK_SELECTION_SINGLE)
        addClasses(sidebarList, ["navigation-sidebar"])

        statusDot = image("media-record-symbolic", size: 12, classes: ["status-dot"])
        statusLabel = label("Reader offline", classes: ["heading"])
        versionLabel = label("", classes: ["caption", "dim-label"], wrap: true, selectable: true)
        activityLabel = label("", classes: ["caption", "dim-label"], wrap: true)
        activityBox = hbox(spacing: 8, [image("content-loading-symbolic", size: 14), activityLabel])
        connectButton = gtk_button_new_with_label("Connect reader")!
        toast = adw_toast_overlay_new()!
        split = adw_navigation_split_view_new()!

        // Every stored property is set: closures may capture `self` from here on.
        onSignal(connectButton, "clicked") { [weak self] in self?.toggleConnection() }

        buildPages()
        buildLayout()

        controller.onChange = { [weak self] in self?.refresh() }
        refresh()

        // Select and show the first panel.
        if let firstRow = gtk_list_box_get_row_at_index(sidebarList.opaque, 0) {
            gtk_list_box_select_row(sidebarList.opaque, firstRow)
        }
        showPage(0)
    }

    // MARK: construction

    private func buildPages() {
        let show: (String) -> Void = { [weak self] text in self?.showToast(text) }
        let navigate: (Int) -> Void = { [weak self] index in self?.navigate(to: index) }
        pages = [
            TagDetectionPage(controller: controller, toast: show, navigate: navigate),
            DoorFobPage(controller: controller, toast: show),
            StickerClonePage(controller: controller, toast: show),
            StickerWritePage(controller: controller, toast: show, navigate: navigate),
            DevicePage(controller: controller, toast: show),
            MifarePage(controller: controller, toast: show),
            LFPage(controller: controller, toast: show),
            KeyRecoveryPage(controller: controller, toast: show),
            RawConsolePage(controller: controller, toast: show),
        ]
        for (index, page) in pages.enumerated() {
            gtk_stack_add_named(stack.opaque, page.root, "panel\(index)")
        }
    }

    private func buildLayout() {
        // Sidebar list rows.
        for page in pages {
            let row = gtk_list_box_row_new()!
            let content = hbox(spacing: 12, [image(page.icon, size: 16), label(page.title)])
            gtk_widget_set_margin_top(content, 7)
            gtk_widget_set_margin_bottom(content, 7)
            gtk_widget_set_margin_start(content, 12)
            gtk_widget_set_margin_end(content, 12)
            gtk_list_box_row_set_child(row.cast(), content)
            gtk_list_box_append(sidebarList.opaque, row)
        }
        onSignal(sidebarList, "row-activated") { [weak self] rowPtr in
            guard let self, let rowPtr else { return }
            let row = rowPtr.assumingMemoryBound(to: GtkListBoxRow.self)
            let index = Int(gtk_list_box_row_get_index(row))
            guard index >= 0 else { return }
            self.showPage(index)
            // In the narrow layout only one pane is visible: move on to the chosen panel.
            adw_navigation_split_view_set_show_content(self.split.opaque, 1)
        }

        // Sidebar pane: its own header bar, the scrollable panel list, then the connection bar.
        let listScroll = gtk_scrolled_window_new()!
        gtk_scrolled_window_set_policy(listScroll.opaque, GTK_POLICY_NEVER, GTK_POLICY_AUTOMATIC)
        gtk_scrolled_window_set_child(listScroll.opaque, sidebarList)
        gtk_widget_set_vexpand(listScroll, 1)

        let connectionBar = vbox(spacing: 8, [
            hbox(spacing: 8, [statusDot, statusLabel]),
            versionLabel,
            activityBox,
            connectButton,
        ])
        margins(connectionBar, 12)

        let sidebarBody = vbox(spacing: 0, [
            listScroll,
            gtk_separator_new(GTK_ORIENTATION_HORIZONTAL),
            connectionBar,
        ])
        let sidebarToolbar = adw_toolbar_view_new()!
        adw_toolbar_view_add_top_bar(sidebarToolbar.opaque, adw_header_bar_new())
        adw_toolbar_view_set_content(sidebarToolbar.opaque, sidebarBody)
        let sidebarPage = adw_navigation_page_new(sidebarToolbar, "CybNFC")!

        // Content pane: a header bar titled after the current panel, above the panel stack.
        let contentToolbar = adw_toolbar_view_new()!
        adw_toolbar_view_add_top_bar(contentToolbar.opaque, adw_header_bar_new())
        adw_toolbar_view_set_content(contentToolbar.opaque, stack)
        let content = adw_navigation_page_new(contentToolbar, pages.first?.title ?? "CybNFC")!
        contentPage = content

        adw_navigation_split_view_set_sidebar(split.opaque, sidebarPage)
        adw_navigation_split_view_set_content(split.opaque, content)
        adw_navigation_split_view_set_min_sidebar_width(split.opaque, 230)
        adw_navigation_split_view_set_max_sidebar_width(split.opaque, 280)

        // Below 720sp the two panes no longer fit side by side: show one at a time.
        let breakpoint = adw_breakpoint_new(adw_breakpoint_condition_parse("max-width: 720sp"))
        withBoolValue(true) { adw_breakpoint_add_setter(breakpoint, split.object, "collapsed", $0) }
        adw_application_window_add_breakpoint(window.cast(), breakpoint)

        adw_toast_overlay_set_child(toast.opaque, split)
        adw_application_window_set_content(window.cast(), toast)
    }

    // MARK: behaviour

    private func showPage(_ index: Int) {
        guard pages.indices.contains(index) else { return }
        gtk_stack_set_visible_child_name(stack.opaque, "panel\(index)")
        if let contentPage { adw_navigation_page_set_title(contentPage, pages[index].title) }
        pages[index].refresh()
    }

    /// Programmatic navigation (e.g. the Tag detection quick actions): also move the sidebar selection.
    private func navigate(to index: Int) {
        if let row = gtk_list_box_get_row_at_index(sidebarList.opaque, Int32(index)) {
            gtk_list_box_select_row(sidebarList.opaque, row)
        }
        showPage(index)
    }

    private func toggleConnection() {
        if controller.connected { controller.disconnect() } else { controller.connect() }
    }

    func showToast(_ text: String) {
        adw_toast_overlay_add_toast(toast.opaque, adw_toast_new(text))
    }

    func refresh() {
        setLabel(statusLabel, controller.connected ? "Reader connected"
            : (controller.busy && !controller.connected ? "Connecting…" : "Reader offline"))
        setClass(statusDot, "success", controller.connected)

        if let version = controller.version {
            setLabel(versionLabel, "\(version.family) · \(version.model)")
            setVisible(versionLabel, true)
        } else if let error = controller.connectionError {
            setLabel(versionLabel, error)
            setVisible(versionLabel, true)
        } else {
            setVisible(versionLabel, false)
        }

        if let activity = controller.activity {
            setLabel(activityLabel, activity)
            setVisible(activityBox, true)
        } else {
            setVisible(activityBox, false)
        }

        gtk_button_set_label(connectButton.cast(), controller.connected ? "Disconnect" : "Connect reader")
        setSensitive(connectButton, !controller.busy)

        for page in pages { page.refresh() }
    }
}
