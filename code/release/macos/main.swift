import AppKit
import WebKit

final class Desktop: NSObject, NSApplicationDelegate, WKNavigationDelegate, WKUIDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                  backing: .buffered, defer: false)
    private let web = WKWebView(frame: .zero)
    private let message = NSTextField(wrappingLabelWithString: "Starting Spellcast3D…")
    private let process = Process()
    private var output: FileHandle?
    private var logURL: URL?
    private var timer: Timer?
    private var buffer = ""
    private var hub: URL?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        NSApp.mainMenu = menu
        let appMenu = NSMenu()
        menu.addItem(withTitle: "Spellcast3D", action: nil, keyEquivalent: "").submenu = appMenu
        appMenu.addItem(withTitle: "Quit Spellcast3D", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = NSMenu(title: "Edit")
        menu.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = edit
        for (name, action, key) in [("Undo", "undo:", "z"), ("Cut", "cut:", "x"), ("Copy", "copy:", "c"),
                                    ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a")] {
            edit.addItem(withTitle: name, action: NSSelectorFromString(action), keyEquivalent: key)
        }

        window.title = "Spellcast3D"
        window.minSize = NSSize(width: 640, height: 480)
        window.isReleasedWhenClosed = false
        window.setFrameAutosaveName("Spellcast3DWindow")
        let content = window.contentView!
        message.translatesAutoresizingMaskIntoConstraints = false
        message.alignment = .center
        message.isSelectable = true
        content.addSubview(message)
        NSLayoutConstraint.activate([message.centerXAnchor.constraint(equalTo: content.centerXAnchor),
                                     message.centerYAnchor.constraint(equalTo: content.centerYAnchor),
                                     message.widthAnchor.constraint(lessThanOrEqualTo: content.widthAnchor, multiplier: 0.85)])
        web.navigationDelegate = self
        web.uiDelegate = self
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        do { try launch() } catch { message.stringValue = error.localizedDescription }
    }

    private func launch() throws {
        let fm = FileManager.default
        let support = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                 appropriateFor: nil, create: true).appendingPathComponent("Spellcast3D")
        try fm.createDirectory(at: support, withIntermediateDirectories: true)
        let log = support.appendingPathComponent("desktop.log")
        logURL = log
        try Data().write(to: log, options: .atomic)
        let writer = try FileHandle(forWritingTo: log)
        output = try FileHandle(forReadingFrom: log)
        let resources = Bundle.main.resourceURL!
        var installation = support.appendingPathComponent("Installation")
        var mode = "managed"
        // Reuse an explicitly selected installation, including its projects and downloaded models.
        if let path = UserDefaults.standard.string(forKey: "existingInstallation"),
           fm.fileExists(atPath: path + "/tools/environment.sh") {
            installation = URL(fileURLWithPath: path)
            mode = "existing"
        }
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [resources.appendingPathComponent("start.sh").path, installation.path, resources.path, mode]
        process.standardOutput = writer
        process.standardError = writer
        process.environment = ProcessInfo.processInfo.environment.merging(
            ["PYTHONUNBUFFERED": "1", "SPELLCAST_NO_BROWSER": "1"]) { _, new in new }
        try process.run()
        try writer.close()
        timer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { [weak self] _ in self?.checkOutput() }
    }

    private func checkOutput() {
        if let data = output?.readDataToEndOfFile(), !data.isEmpty {
            buffer += String(decoding: data, as: UTF8.self)
            if let range = buffer.range(of: #"Spellcast3D (?:[\w.\-]+ is running at:\s+|is already running at )http://127\.0\.0\.1:\d+"#,
                                        options: .regularExpression),
               let address = buffer[range].components(separatedBy: "http://").last,
               let url = URL(string: "http://" + address), hub == nil {
                hub = url
                window.contentView = web
                web.load(URLRequest(url: url))
            } else if hub == nil, let line = buffer.split(whereSeparator: \.isNewline).last {
                message.stringValue = "Starting Spellcast3D…\n\n" + String(line.prefix(400))
            }
            buffer = String(buffer.suffix(4000))
        }
        if !process.isRunning {
            timer?.invalidate()
            if hub == nil || process.terminationStatus != 0 {
                window.contentView = message
                message.stringValue = "Spellcast3D stopped.\n\n" + String(buffer.suffix(800)) +
                    "\n\n" + (logURL?.path ?? "")
            }
        } else if hub != nil {
            // Keep monitoring process exit, but the detailed tool logs belong to the hub.
            buffer = ""
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { decisionHandler(.cancel); return }
        if action.targetFrame?.isMainFrame == false { decisionHandler(.allow); return }
        if url.scheme == "http", url.host == hub?.host, url.port == hub?.port {
            if action.targetFrame == nil { webView.load(action.request); decisionHandler(.cancel) }
            else { decisionHandler(.allow) }
        } else {
            if action.navigationType == .linkActivated, ["https", "http"].contains(url.scheme ?? "") {
                NSWorkspace.shared.open(url)
            }
            decisionHandler(.cancel)
        }
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.beginSheetModal(for: window) { response in completionHandler(response == .OK ? panel.urls : nil) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
        if process.isRunning {
            let pid = process.processIdentifier
            if getpgid(pid) == pid { kill(-pid, SIGTERM) } else { process.terminate() }
        }
    }
}

let app = NSApplication.shared
let desktop = Desktop()
app.setActivationPolicy(.regular)
app.delegate = desktop
app.run()
