import AppKit
import Foundation
import WebKit
import Darwin

// MARK: - Loopback Asset & Dynamic Wardrobe Catalog Server (127.0.0.1 only)

struct DiscoveredModel: Codable {
    let slug: String
    let title: String
    let url: String
    let ext: String
}

final class LocalAssetServer {
    private let webRoot: URL
    let wardrobeRoot: URL
    private var serverFD: Int32 = -1
    private(set) var port: UInt16 = 0
    private let queue = DispatchQueue(label: "com.opensource.companion.http", qos: .userInteractive, attributes: .concurrent)
    private let cacheLock = NSLock()
    private var fileCache: [String: Data] = [:]

    init(webRoot: URL, wardrobeRoot: URL) {
        self.webRoot = webRoot
        self.wardrobeRoot = wardrobeRoot
    }

    func scanModels() -> [DiscoveredModel] {
        var out: [DiscoveredModel] = []
        guard let enumerator = FileManager.default.enumerator(
            at: wardrobeRoot,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return out }

        let rootPath = wardrobeRoot.standardizedFileURL.path
        for case let fileURL as URL in enumerator {
            let ext = fileURL.pathExtension.lowercased()
            guard ext == "pmx" || ext == "vrm" else { continue }
            let fullPath = fileURL.standardizedFileURL.path
            guard fullPath.hasPrefix(rootPath + "/") else { continue }
            let rel = String(fullPath.dropFirst(rootPath.count + 1))
            if rel.hasPrefix("outfits/") { continue } // Donor outfit bodies are referenced via wardrobe.json
            let folderName = fileURL.deletingLastPathComponent().lastPathComponent
            let baseName = fileURL.deletingPathExtension().lastPathComponent
            let display = (folderName != wardrobeRoot.lastPathComponent && folderName != baseName)
                ? "\(folderName) · \(baseName)"
                : baseName
            let encoded = rel.split(separator: "/").map {
                String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0)
            }.joined(separator: "/")
            let slug = "model_" + String(rel.hashValue.magnitude)
            out.append(DiscoveredModel(slug: slug, title: display, url: "./wardrobe/\(encoded)", ext: ext))
        }
        return out.sorted { $0.title < $1.title }
    }

    func start() -> Bool {
        serverFD = socket(AF_INET, SOCK_STREAM, 0)
        guard serverFD >= 0 else { return false }

        var yes: Int32 = 1
        setsockopt(serverFD, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")

        let bindRes = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(serverFD, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindRes == 0, listen(serverFD, 128) == 0 else {
            close(serverFD)
            serverFD = -1
            return false
        }

        var boundAddr = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &boundAddr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(serverFD, $0, &len)
            }
        }
        self.port = UInt16(bigEndian: boundAddr.sin_port)

        let fd = serverFD
        DispatchQueue.global(qos: .userInteractive).async { [weak self] in
            while true {
                let client = accept(fd, nil, nil)
                if client < 0 { break }
                self?.queue.async { self?.handleClient(client) }
            }
        }
        return port > 0
    }

    private func buildCatalogJSON() -> Data {
        let models = scanModels()
        var rootObj: [String: Any] = [
            "models": models.map { ["slug": $0.slug, "title": $0.title, "url": $0.url, "ext": $0.ext] }
        ]
        let cfgURL = wardrobeRoot.appendingPathComponent("wardrobe.json")
        if let cfgData = try? Data(contentsOf: cfgURL),
           let cfgJson = try? JSONSerialization.jsonObject(with: cfgData) as? [String: Any] {
            rootObj["wardrobeConfig"] = cfgJson
        }
        return (try? JSONSerialization.data(withJSONObject: rootObj)) ?? Data("{}".utf8)
    }

    private func loadCached(_ subPath: String) -> Data? {
        if subPath == "api/catalog.json" {
            return buildCatalogJSON()
        }
        if subPath.hasPrefix("wardrobe/") {
            let rel = String(subPath.dropFirst("wardrobe/".count))
            return try? Data(contentsOf: wardrobeRoot.appendingPathComponent(rel))
        }

        cacheLock.lock()
        if let d = fileCache[subPath] {
            cacheLock.unlock()
            return d
        }
        cacheLock.unlock()

        guard let d = try? Data(contentsOf: webRoot.appendingPathComponent(subPath)) else { return nil }
        cacheLock.lock()
        fileCache[subPath] = d
        cacheLock.unlock()
        return d
    }

    private func handleClient(_ fd: Int32) {
        defer { close(fd) }
        var noSigPipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        var reqData = Data()
        var buf = [UInt8](repeating: 0, count: 4096)
        let crlfcrlf = Data([13, 10, 13, 10])
        while reqData.count < 32768 {
            let n = recv(fd, &buf, buf.count, 0)
            if n <= 0 { break }
            reqData.append(buf, count: n)
            if reqData.range(of: crlfcrlf) != nil { break }
        }
        guard !reqData.isEmpty, let req = String(data: reqData, encoding: .utf8) else { return }

        let firstLine = req.components(separatedBy: "\r\n").first ?? ""
        let parts = firstLine.split(separator: " ")
        guard parts.count >= 2 else { return }

        var rawPath = String(parts[1]).components(separatedBy: "?").first ?? "/"
        rawPath = (rawPath.removingPercentEncoding ?? rawPath).replacingOccurrences(of: "\\", with: "/")
        if rawPath == "/" { rawPath = "/index.html" }
        guard !rawPath.contains("..") else { return }

        let sub = String(rawPath.dropFirst(rawPath.hasPrefix("/") ? 1 : 0))
        guard let data = loadCached(sub) else {
            let resp = "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            _ = resp.withCString { send(fd, $0, strlen($0), 0) }
            return
        }

        let ext = (sub as NSString).pathExtension.lowercased()
        let mime: String
        switch ext {
        case "html": mime = "text/html; charset=utf-8"
        case "js", "mjs": mime = "text/javascript; charset=utf-8"
        case "json": mime = "application/json; charset=utf-8"
        case "vrma", "vrm", "glb": mime = "model/gltf-binary"
        case "png": mime = "image/png"
        case "bmp": mime = "image/bmp"
        case "jpg", "jpeg": mime = "image/jpeg"
        case "wav": mime = "audio/wav"
        case "mp3": mime = "audio/mpeg"
        default: mime = "application/octet-stream"
        }

        let cacheHeader = sub.hasPrefix("api/") ? "no-cache" : "max-age=3600"
        let header = "HTTP/1.1 200 OK\r\nContent-Type: \(mime)\r\nContent-Length: \(data.count)\r\nCache-Control: \(cacheHeader)\r\nAccess-Control-Allow-Origin: *\r\nConnection: close\r\n\r\n"
        header.withCString { _ = send(fd, $0, strlen($0), 0) }
        data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            var sent = 0
            while sent < data.count {
                let w = send(fd, base.advanced(by: sent), data.count - sent, 0)
                if w <= 0 { break }
                sent += w
            }
        }
        shutdown(fd, SHUT_WR)
    }
}

// MARK: - Non-Activating Transparent Floating Panel & Click-Through WKWebView

final class CompanionPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

struct NormRect {
    var minX: CGFloat; var maxX: CGFloat; var minY: CGFloat; var maxY: CGFloat
    func contains(nx: CGFloat, nyTopDown: CGFloat) -> Bool {
        nx >= minX && nx <= maxX && nyTopDown >= minY && nyTopDown <= maxY
    }
}

final class PassthroughWKWebView: WKWebView {
    var bodyHitRect = NormRect(minX: 0.18, maxX: 0.82, minY: 0.12, maxY: 0.98)
    var bubbleHitRect: NormRect? = nil
    var menuProvider: (() -> NSMenu)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        let nx = local.x / max(1, bounds.width)
        let nyTop = 1.0 - (local.y / max(1, bounds.height))
        if bodyHitRect.contains(nx: nx, nyTopDown: nyTop) { return super.hitTest(point) }
        if let b = bubbleHitRect, b.contains(nx: nx, nyTopDown: nyTop) { return super.hitTest(point) }
        return nil
    }

    override func rightMouseDown(with event: NSEvent) {
        if let menu = menuProvider?() {
            NSMenu.popUpContextMenu(menu, with: event, for: self)
        } else {
            super.rightMouseDown(with: event)
        }
    }
}

// MARK: - AppDelegate + Live Antigravity IDE Monitor

final class AppDelegate: NSObject, NSApplicationDelegate, WKScriptMessageHandler, NSMenuDelegate {
    private var panel: CompanionPanel!
    private var webView: PassthroughWKWebView!
    private var statusItem: NSStatusItem!
    private var server: LocalAssetServer!
    private var gazeTimer: Timer?
    private var agentWatchSource: DispatchSourceTimer?
    private let bgWatchQueue = DispatchQueue(label: "com.opensource.companion.agentwatch", qos: .utility)

    private let aspectRatio: CGFloat = 0.62
    private var baseHeight: CGFloat = 245
    private var followMouse: Bool = true
    private var linkAgentStatus: Bool = true
    private var semiTransparent: Bool = false
    private var voiceEnabled: Bool = (UserDefaults.standard.object(forKey: "companionVoiceEnabled") as? Bool) ?? true

    private var activeSlug: String = ""
    private var lastSentMouse: NSPoint = .zero
    private var dragStartScreen: NSPoint = .zero
    private var dragStartWinOrigin: NSPoint = .zero
    private var isOrbitDrag: Bool = false

    private var lastAnimState: String = ""
    private var lastBubbleLabel: String = ""
    private var lastAnimChangeTime: TimeInterval = 0
    private var lastCompletedStepKey: String = ""
    private var completedUntilTime: TimeInterval = 0
    private var pendingStepSince: [String: TimeInterval] = [:]

    private lazy var wardrobeRootURL: URL = {
        let bundleSibling = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("wardrobe")
        if FileManager.default.fileExists(atPath: bundleSibling.path) {
            return bundleSibling
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/MacAgentCompanionWardrobe")
    }()

    private var webRootURL: URL {
        if let u = Bundle.main.resourceURL?.appendingPathComponent("web"),
           FileManager.default.fileExists(atPath: u.appendingPathComponent("index.html").path) {
            return u
        }
        let execDir = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        return execDir.deletingLastPathComponent().appendingPathComponent("Resources/web")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let myPID = ProcessInfo.processInfo.processIdentifier
        for old in NSRunningApplication.runningApplications(withBundleIdentifier: "com.opensource.mac-agent-companion") where old.processIdentifier != myPID {
            old.forceTerminate()
        }

        try? FileManager.default.createDirectory(at: wardrobeRootURL, withIntermediateDirectories: true)
        NSApp.setActivationPolicy(.accessory)
        server = LocalAssetServer(webRoot: webRootURL, wardrobeRoot: wardrobeRootURL)
        _ = server.start()

        setupPanelAndWebView()
        setupStatusBar()
        startLoops()
    }

    private func currentVisibleFrame() -> NSRect {
        let mouse = NSEvent.mouseLocation
        let sc = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main ?? NSScreen.screens.first
        return sc?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    }

    private func setupPanelAndWebView() {
        let winH = baseHeight
        let winW = round(winH * aspectRatio)
        let vf = currentVisibleFrame()
        panel = CompanionPanel(
            contentRect: NSRect(x: vf.maxX - winW - 180, y: vf.minY + 4, width: winW, height: winH),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false

        let cfg = WKWebViewConfiguration()
        cfg.mediaTypesRequiringUserActionForPlayback = []
        cfg.userContentController.add(self, name: "petBridge")
        webView = PassthroughWKWebView(frame: NSRect(x: 0, y: 0, width: winW, height: winH), configuration: cfg)
        webView.autoresizingMask = [.width, .height]
        webView.setValue(false, forKey: "drawsBackground")
        webView.menuProvider = { [weak self] in self?.buildMenu() ?? NSMenu() }

        panel.contentView = webView
        panel.orderFrontRegardless()

        if let url = URL(string: "http://127.0.0.1:\(server.port)/index.html") {
            webView.load(URLRequest(url: url))
        }
    }

    private func setupStatusBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "✨"
        let m = buildMenu()
        m.delegate = self
        statusItem.menu = m
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let fresh = buildMenu()
        while let first = fresh.items.first {
            fresh.removeItem(first)
            menu.addItem(first)
        }
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        let header = NSMenuItem(title: "双击切角色 · Shift+单击换装 · Option+单击静音", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)

        let muteTitle = voiceEnabled ? "🔇 一键静音桌宠 (Option+单击)" : "🔊 恢复桌宠语音（当前已静音）"
        let muteItem = NSMenuItem(title: muteTitle, action: #selector(toggleVoiceMode), keyEquivalent: "m")
        muteItem.target = self
        menu.addItem(muteItem)
        menu.addItem(.separator())

        let models = server.scanModels()
        for m in models {
            let item = NSMenuItem(title: "🧍 \(m.title) (.\(m.ext))", action: #selector(selectDiscoveredModel(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = m
            item.state = (activeSlug == m.slug) ? .on : .off
            menu.addItem(item)
        }

        let cycleOutfitItem = NSMenuItem(title: "👗 下一套 3D 服装 (Shift+单击)", action: #selector(cycleOutfit), keyEquivalent: "")
        cycleOutfitItem.target = self
        menu.addItem(cycleOutfitItem)

        let importItem = NSMenuItem(title: "➕ 导入模型 (.vrm / .pmx 文件夹)…", action: #selector(importModel), keyEquivalent: "")
        importItem.target = self
        menu.addItem(importItem)

        let folderItem = NSMenuItem(title: "📁 打开 wardrobe 模型目录", action: #selector(openWardrobe), keyEquivalent: "")
        folderItem.target = self
        menu.addItem(folderItem)
        menu.addItem(.separator())

        let motionMenu = NSMenu()
        for (title, pose) in [
            ("👋 挥手 (Goodbye)", "wave"),
            ("😉 眨眼 (Blush)", "wink"),
            ("🤔 思考 (Thinking)", "thinking"),
            ("👏 鼓掌 (Clapping)", "completed"),
            ("🚀 跳跃 (Jump)", "jump"),
            ("🙆 伸展 (Relax)", "stretch"),
            ("💤 小憩 (Sleepy)", "sleepy")
        ] {
            let mi = NSMenuItem(title: title, action: #selector(triggerPoseItem(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = pose
            motionMenu.addItem(mi)
        }
        let motionParent = NSMenuItem(title: "🎬 触发真人动捕动作", action: nil, keyEquivalent: "")
        motionParent.submenu = motionMenu
        menu.addItem(motionParent)

        let linkItem = NSMenuItem(title: "🔗 联动 Antigravity 实时状态", action: #selector(toggleAgentLink), keyEquivalent: "")
        linkItem.target = self
        linkItem.state = linkAgentStatus ? .on : .off
        menu.addItem(linkItem)

        let gazeItem = NSMenuItem(title: "👀 3D 视线跟随鼠标", action: #selector(toggleGaze), keyEquivalent: "")
        gazeItem.target = self
        gazeItem.state = followMouse ? .on : .off
        menu.addItem(gazeItem)

        let alphaItem = NSMenuItem(title: "💧 半透明模式 (82%)", action: #selector(toggleAlpha), keyEquivalent: "")
        alphaItem.target = self
        alphaItem.state = semiTransparent ? .on : .off
        menu.addItem(alphaItem)

        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "❌ 退出", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
        return menu
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let dict = message.body as? [String: Any],
              let type = dict["type"] as? String else { return }

        switch type {
        case "dragStart":
            isOrbitDrag = (dict["orbit"] as? Bool) ?? false
            dragStartScreen = NSEvent.mouseLocation
            dragStartWinOrigin = panel.frame.origin
        case "dragMove":
            guard !isOrbitDrag else { return }
            let cur = NSEvent.mouseLocation
            panel.setFrameOrigin(NSPoint(
                x: dragStartWinOrigin.x + (cur.x - dragStartScreen.x),
                y: dragStartWinOrigin.y + (cur.y - dragStartScreen.y)
            ))
        case "scrollZoom":
            if let dy = dict["deltaY"] as? Double {
                let newH = max(170, min(430, round(baseHeight + CGFloat(dy) * 0.45)))
                guard abs(newH - baseHeight) >= 1 else { return }
                baseHeight = newH
                let newW = round(newH * aspectRatio)
                var f = panel.frame
                f.origin.x = round(f.midX - newW / 2)
                f.size = NSSize(width: newW, height: newH)
                panel.setFrame(f, display: true, animate: false)
            }
        case "activateAgent":
            activateCodingAgentApp()
        case "toggleMute":
            toggleVoiceMode()
        case "activeChanged":
            if let s = dict["slug"] as? String { activeSlug = s }
            if !voiceEnabled {
                webView.evaluateJavaScript("window.petAPI && window.petAPI.setVoiceEnabled(false);", completionHandler: nil)
            }
        case "hitBox":
            if let b = dict["body"] as? [String: Double] {
                webView.bodyHitRect = NormRect(
                    minX: CGFloat(b["minX"] ?? 0.15), maxX: CGFloat(b["maxX"] ?? 0.85),
                    minY: CGFloat(b["minY"] ?? 0.12), maxY: CGFloat(b["maxY"] ?? 0.99)
                )
            }
            if let bb = dict["bubble"] as? [String: Double] {
                webView.bubbleHitRect = NormRect(
                    minX: CGFloat(bb["minX"] ?? 0.08), maxX: CGFloat(bb["maxX"] ?? 0.92),
                    minY: CGFloat(bb["minY"] ?? 0.0),  maxY: CGFloat(bb["maxY"] ?? 0.16)
                )
            } else {
                webView.bubbleHitRect = nil
            }
        default:
            break
        }
    }

    private func activateCodingAgentApp() {
        for bundleId in ["com.google.antigravity", "com.anthropic.claudefordesktop"] {
            if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).first {
                app.activate()
                return
            }
        }
    }

    private func startLoops() {
        gazeTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            guard let self = self, self.followMouse, let win = self.panel else { return }
            let m = NSEvent.mouseLocation
            guard hypot(m.x - self.lastSentMouse.x, m.y - self.lastSentMouse.y) > 2.8 else { return }
            self.lastSentMouse = m
            let nx = max(-1.0, min(1.0, Double(m.x - win.frame.midX) / 380.0))
            let ny = max(-1.0, min(1.0, Double(m.y - (win.frame.minY + win.frame.height * 0.72)) / 300.0))
            self.webView.evaluateJavaScript(String(format: "window.petAPI && window.petAPI.setCursorGaze(%.3f, %.3f);", nx, ny), completionHandler: nil)
        }
        RunLoop.main.add(gazeTimer!, forMode: .common)

        let timer = DispatchSource.makeTimerSource(queue: bgWatchQueue)
        timer.schedule(deadline: .now() + 0.5, repeating: .milliseconds(250))
        timer.setEventHandler { [weak self] in self?.pollLiveAgentStatusOnBackground() }
        timer.resume()
        agentWatchSource = timer
    }

    private func pollLiveAgentStatusOnBackground() {
        guard linkAgentStatus else { return }
        let now = Date().timeIntervalSince1970
        let brainDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini/antigravity/brain")
        guard let entries = try? FileManager.default.contentsOfDirectory(at: brainDir, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) else { return }

        var newestLog: URL? = nil
        var newestMTime: TimeInterval = 0
        var newestCID: String = ""

        for dir in entries {
            let logURL = dir.appendingPathComponent(".system_generated/logs/transcript.jsonl")
            if let attrs = try? FileManager.default.attributesOfItem(atPath: logURL.path),
               let mdate = attrs[.modificationDate] as? Date,
               mdate.timeIntervalSince1970 > newestMTime {
                newestMTime = mdate.timeIntervalSince1970
                newestLog = logURL
                newestCID = dir.lastPathComponent
            }
        }
        guard let logPath = newestLog else { return }
        let idleAge = now - newestMTime

        if idleAge > 180 { dispatchAgentState(state: "sleepy", label: ""); return }
        if idleAge > 15 && now > completedUntilTime { dispatchAgentState(state: "idle", label: ""); return }

        guard let fh = try? FileHandle(forReadingFrom: logPath) else { return }
        defer { try? fh.close() }
        let fileLen = (try? fh.seekToEnd()) ?? 0
        let readOff = fileLen > 98304 ? (fileLen - 98304) : 0
        try? fh.seek(toOffset: readOff)
        guard let chunk = try? fh.readToEnd(), let text = String(data: chunk, encoding: .utf8) else { return }

        var lines = text.components(separatedBy: .newlines)
        if readOff > 0 && !lines.isEmpty { lines.removeFirst() }

        let steps: [[String: Any]] = lines.compactMap { ln in
            guard !ln.isEmpty, let d = ln.data(using: .utf8) else { return nil }
            return (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
        }
        guard let lastPlannerIdx = steps.lastIndex(where: { ($0["type"] as? String) == "PLANNER_RESPONSE" }) else { return }

        let pl = steps[lastPlannerIdx]
        let stepNo = (pl["step_index"] as? Int) ?? lastPlannerIdx
        let stepKey = "\(newestCID):\(stepNo)"
        let toolCalls = (pl["tool_calls"] as? [[String: Any]]) ?? []
        let doneCount = steps[(lastPlannerIdx + 1)...].filter { ($0["type"] as? String) == "GENERIC" }.count

        if !toolCalls.isEmpty && doneCount < toolCalls.count {
            let t0 = pendingStepSince[stepKey] ?? { pendingStepSince[stepKey] = now; return now }()
            for tc in toolCalls[min(doneCount, toolCalls.count)...] {
                let name = (tc["name"] as? String) ?? ""
                let args = (tc["args"] as? [String: Any]) ?? [:]
                if name == "ask_question" && (now - t0 >= 1.6) {
                    dispatchAgentState(state: "approval", label: "✋ 等你确认选项 · 点我跳转")
                    return
                }
                if name == "run_command" && (now - t0 >= 2.8) {
                    let cmdStr = String(describing: args["CommandLine"] ?? "")
                    let taskDir = brainDir.appendingPathComponent("\(newestCID)/.system_generated/tasks")
                    let hasRecentTask = ((try? FileManager.default.contentsOfDirectory(at: taskDir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []).contains {
                        (((try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?.timeIntervalSince1970) ?? 0) >= (t0 - 1.5)
                    }
                    if !hasRecentTask && !isCommandRunningInPS(cmdStr) {
                        dispatchAgentState(state: "approval", label: "✋ 等你点 Allow · 点我跳转")
                        return
                    }
                }
            }
            let activeTC = toolCalls[min(doneCount, toolCalls.count - 1)]
            dispatchAgentState(state: "working", label: "⚡ 执行 \(activeTC["name"] ?? "任务")…")
            return
        }

        if !toolCalls.isEmpty && doneCount >= toolCalls.count && idleAge <= 15.0 {
            dispatchAgentState(state: "working", label: "⚡ 正在推进下一步…")
            return
        }
        if let lastStep = steps.last, (lastStep["source"] as? String)?.contains("USER") == true, idleAge <= 15.0 {
            dispatchAgentState(state: "thinking", label: "🤔 正在思考规划…")
            return
        }
        if toolCalls.isEmpty && idleAge < 5.0 && lastCompletedStepKey != stepKey {
            lastCompletedStepKey = stepKey
            completedUntilTime = now + 3.6
            dispatchAgentState(state: "completed", label: "🎉 回复已完成！")
            return
        }
        if now > completedUntilTime && idleAge > 6.0 {
            dispatchAgentState(state: "idle", label: "")
        }
    }

    private func isCommandRunningInPS(_ rawCmd: String) -> Bool {
        let clean = rawCmd.trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
        let parts = clean.split(separator: " ").map(String.init).filter { $0.count >= 6 && !$0.hasPrefix("python") && !$0.hasPrefix("/bin/") }
        guard let needle = parts.first else { return false }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/ps")
        proc.arguments = ["-ax", "-o", "command="]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        try? proc.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        return (String(data: data, encoding: .utf8) ?? "").components(separatedBy: .newlines).contains { $0.contains(needle) }
    }

    private func dispatchAgentState(state: String, label: String) {
        let now = Date().timeIntervalSince1970
        let safeLabel = label.replacingOccurrences(of: "\\", with: "").replacingOccurrences(of: "'", with: "’")
        let isUrgent = (state == "approval" || state == "completed")

        if state != lastAnimState {
            if !isUrgent && !lastAnimState.isEmpty && (now - lastAnimChangeTime) < 1.1 {
                if label != lastBubbleLabel && !label.isEmpty {
                    lastBubbleLabel = label
                    DispatchQueue.main.async { [weak self] in
                        self?.webView.evaluateJavaScript("window.petAPI && window.petAPI.updateBubbleText('\(safeLabel)', '\(state)');", completionHandler: nil)
                    }
                }
                return
            }
            lastAnimState = state
            lastBubbleLabel = label
            lastAnimChangeTime = now
            DispatchQueue.main.async { [weak self] in
                self?.webView.evaluateJavaScript("window.petAPI && window.petAPI.setAgentState('\(state)', '\(safeLabel)');", completionHandler: nil)
            }
        } else if label != lastBubbleLabel {
            lastBubbleLabel = label
            DispatchQueue.main.async { [weak self] in
                self?.webView.evaluateJavaScript("window.petAPI && window.petAPI.updateBubbleText('\(safeLabel)', '\(state)');", completionHandler: nil)
            }
        }
    }

    @objc private func selectDiscoveredModel(_ sender: NSMenuItem) {
        guard let m = sender.representedObject as? DiscoveredModel else { return }
        let safeTitle = m.title.replacingOccurrences(of: "'", with: "’")
        webView.evaluateJavaScript("window.petAPI && window.petAPI.loadExternalModel('\(m.slug)', '\(m.url)', '\(m.ext)', '\(safeTitle)');", completionHandler: nil)
    }

    @objc private func cycleOutfit() {
        webView.evaluateJavaScript("window.petAPI && window.petAPI.cycleOutfit();", completionHandler: nil)
    }

    @objc private func openWardrobe() {
        NSWorkspace.shared.open(wardrobeRootURL)
    }

    @objc private func importModel() {
        NSApp.activate(ignoringOtherApps: true)
        let p = NSOpenPanel()
        p.title = "选择 .vrm 模型或包含贴图的 .pmx 文件夹"
        p.canChooseFiles = true
        p.canChooseDirectories = true
        guard p.runModal() == .OK, let picked = p.url else { return }
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: picked.path, isDirectory: &isDir) else { return }
        if !isDir.boolValue && picked.pathExtension.lowercased() == "vrm" {
            let dst = wardrobeRootURL.appendingPathComponent(picked.lastPathComponent)
            if picked.standardizedFileURL != dst.standardizedFileURL {
                try? fm.removeItem(at: dst); try? fm.copyItem(at: picked, to: dst)
            }
        } else {
            let srcFolder = isDir.boolValue ? picked : picked.deletingLastPathComponent()
            let dstFolder = wardrobeRootURL.appendingPathComponent(srcFolder.lastPathComponent)
            if srcFolder.standardizedFileURL != dstFolder.standardizedFileURL {
                try? fm.removeItem(at: dstFolder); try? fm.copyItem(at: srcFolder, to: dstFolder)
            }
        }
        if let found = server.scanModels().last {
            let safeTitle = found.title.replacingOccurrences(of: "'", with: "’")
            webView.evaluateJavaScript("window.petAPI && window.petAPI.loadExternalModel('\(found.slug)', '\(found.url)', '\(found.ext)', '\(safeTitle)');", completionHandler: nil)
        }
    }

    @objc private func triggerPoseItem(_ sender: NSMenuItem) {
        guard let pose = sender.representedObject as? String else { return }
        webView.evaluateJavaScript("window.petAPI && window.petAPI.triggerPose('\(pose)', '✨ 动捕动作');", completionHandler: nil)
    }

    @objc private func toggleAgentLink() { linkAgentStatus.toggle() }
    @objc private func toggleGaze() { followMouse.toggle() }
    @objc private func toggleAlpha() {
        semiTransparent.toggle()
        panel.alphaValue = semiTransparent ? 0.82 : 1.0
    }
    @objc private func toggleVoiceMode() {
        voiceEnabled.toggle()
        UserDefaults.standard.set(voiceEnabled, forKey: "companionVoiceEnabled")
        let flag = voiceEnabled ? "true" : "false"
        webView.evaluateJavaScript("window.petAPI && window.petAPI.setVoiceEnabled(\(flag));", completionHandler: nil)
    }
    @objc private func quitApp() { NSApp.terminate(nil) }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
