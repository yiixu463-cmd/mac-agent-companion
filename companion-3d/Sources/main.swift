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
        case "mp4", "m4v": mime = "video/mp4"
        case "webm": mime = "video/webm"
        case "mov": mime = "video/quicktime"
        default: mime = "application/octet-stream"
        }

        var rangeStart = 0
        var rangeEnd = max(0, data.count - 1)
        var isPartial = false
        for line in req.components(separatedBy: "\r\n") {
            let low = line.lowercased()
            if low.hasPrefix("range: bytes=") {
                let spec = line.dropFirst("range: bytes=".count).trimmingCharacters(in: .whitespaces)
                let pair = spec.split(separator: "-", omittingEmptySubsequences: false)
                if pair.count >= 2, let s = Int(pair[0]), s >= 0, s < data.count {
                    rangeStart = s
                    if let e = Int(pair[1]), e >= s, e < data.count { rangeEnd = e } else { rangeEnd = data.count - 1 }
                    isPartial = true
                }
                break
            }
        }
        let sliceLen = data.isEmpty ? 0 : (rangeEnd - rangeStart + 1)
        let cacheHeader = sub.hasPrefix("api/") ? "no-cache" : "max-age=3600"
        let header: String
        if isPartial {
            header = "HTTP/1.1 206 Partial Content\r\nContent-Type: \(mime)\r\nAccept-Ranges: bytes\r\nContent-Range: bytes \(rangeStart)-\(rangeEnd)/\(data.count)\r\nContent-Length: \(sliceLen)\r\nCache-Control: no-cache\r\nAccess-Control-Allow-Origin: *\r\nConnection: close\r\n\r\n"
        } else {
            header = "HTTP/1.1 200 OK\r\nContent-Type: \(mime)\r\nAccept-Ranges: bytes\r\nContent-Length: \(data.count)\r\nCache-Control: \(cacheHeader)\r\nAccess-Control-Allow-Origin: *\r\nConnection: close\r\n\r\n"
        }
        header.withCString { _ = send(fd, $0, strlen($0), 0) }
        if sliceLen > 0 {
            data.withUnsafeBytes { rawBuf in
                guard let base = rawBuf.baseAddress else { return }
                var sent = 0
                while sent < sliceLen {
                    let w = send(fd, base.advanced(by: rangeStart + sent), sliceLen - sent, 0)
                    if w <= 0 { break }
                    sent += w
                }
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
    private var playBootFx: Bool = (UserDefaults.standard.object(forKey: "companionPlayBootFx") as? Bool) ?? true
    private var bootFxMode: String = UserDefaults.standard.string(forKey: "companionBootFxMode") ?? "catgirl_boot"
    private var customBootVideoRel: String = UserDefaults.standard.string(forKey: "companionCustomBootVideoRel") ?? ""
    private var bootFxTheme: String = UserDefaults.standard.string(forKey: "companionBootFxTheme") ?? "electro_violet"
    private var skinOverlayEnabled: Bool = (UserDefaults.standard.object(forKey: "companionSkinOverlayEnabled") as? Bool) ?? true
    private var skinPortraitOpacity: Double = (UserDefaults.standard.object(forKey: "companionSkinPortraitOpacity") as? Double) ?? 0.26
    private var skinPanel: NSPanel?
    private var skinWebView: WKWebView?
    private var skinTrackTimer: Timer?
    private var lastTrackedAgyFrame: NSRect = .zero
    private var lastTrackedAgyWinNum: Int = -1
    private var bootFxPanel: NSPanel?
    private var bootFxWebView: WKWebView?
    private var bootFxWatchdog: DispatchWorkItem?
    private var lastBootFxAt: TimeInterval = 0
    private var activeModelInfo: DiscoveredModel?

    private var activeSlug: String = UserDefaults.standard.string(forKey: "companionActiveSlug") ?? "catgirl"
    private var loadedPetPage: String = ""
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
        setupSkinOverlayIfNeeded()
        setupStatusBar()
        startLoops()

        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleSystemDidWake(_:)),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )

        if playBootFx {
            panel.alphaValue = 0.0
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.triggerBootFx(force: true)
            }
        }
    }

    @objc private func handleSystemDidWake(_ note: Notification) {
        guard playBootFx else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
            self?.triggerBootFx(force: false)
        }
    }

    @objc private func replayBootFxNow() {
        triggerBootFx(force: true)
    }

    @objc private func importCustomBootVideo() {
        NSApp.activate(ignoringOtherApps: true)
        let p = NSOpenPanel()
        p.title = "导入自定义全屏唤醒视频 (.mp4 / .mov / .webm)"
        p.canChooseFiles = true
        p.canChooseDirectories = false
        p.allowsMultipleSelection = false
        guard p.runModal() == .OK, let picked = p.url else { return }
        let ext = picked.pathExtension.lowercased()
        guard ["mp4", "m4v", "mov", "webm"].contains(ext) else { return }
        let dir = wardrobeRootURL.appendingPathComponent("boot_videos", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dstName = "boot_video.\(ext)"
        let dst = dir.appendingPathComponent(dstName)
        try? FileManager.default.removeItem(at: dst)
        try? FileManager.default.copyItem(at: picked, to: dst)
        customBootVideoRel = "./wardrobe/boot_videos/\(dstName)"
        bootFxMode = "video"
        UserDefaults.standard.set(customBootVideoRel, forKey: "companionCustomBootVideoRel")
        UserDefaults.standard.set(bootFxMode, forKey: "companionBootFxMode")
        statusItem.menu = buildMenu()
        triggerBootFx(force: true)
    }

    @objc private func useCatgirlBootMode() {
        bootFxMode = "catgirl_boot"
        UserDefaults.standard.set(bootFxMode, forKey: "companionBootFxMode")
        statusItem.menu = buildMenu()
        triggerBootFx(force: true)
    }

    @objc private func useProceduralBootMode() {
        bootFxMode = "procedural"
        UserDefaults.standard.set(bootFxMode, forKey: "companionBootFxMode")
        statusItem.menu = buildMenu()
        triggerBootFx(force: true)
    }

    // MARK: - Antigravity Window-Tracking Translucent Starlight Skin Overlay

    private func setupSkinOverlayIfNeeded() {
        guard skinOverlayEnabled else {
            teardownSkinOverlay()
            return
        }
        if skinPanel == nil {
            let sp = NSPanel(
                contentRect: NSRect(x: 100, y: 100, width: 1200, height: 800),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            sp.isOpaque = false
            sp.backgroundColor = .clear
            sp.hasShadow = false
            sp.ignoresMouseEvents = true
            sp.hidesOnDeactivate = false
            sp.isFloatingPanel = true
            sp.level = NSWindow.Level(rawValue: 18)
            sp.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
            sp.isReleasedWhenClosed = false

            let cfg = WKWebViewConfiguration()
            let wv = WKWebView(frame: sp.contentRect(forFrameRect: sp.frame), configuration: cfg)
            wv.autoresizingMask = [.width, .height]
            wv.setValue(false, forKey: "drawsBackground")
            sp.contentView = wv
            skinPanel = sp
            skinWebView = wv

            let urlStr = String(format: "http://127.0.0.1:%d/catgirl/skin_overlay.html?portrait=%.2f", server.port, skinPortraitOpacity)
            if let url = URL(string: urlStr) { wv.load(URLRequest(url: url)) }
        }
        if skinTrackTimer == nil {
            let t = Timer.scheduledTimer(withTimeInterval: 0.06, repeats: true) { [weak self] _ in
                self?.syncSkinOverlayToAntigravity()
            }
            RunLoop.main.add(t, forMode: .common)
            skinTrackTimer = t
        }
        syncSkinOverlayToAntigravity()
    }

    private func teardownSkinOverlay() {
        skinTrackTimer?.invalidate()
        skinTrackTimer = nil
        skinPanel?.orderOut(nil)
        skinWebView?.loadHTMLString("", baseURL: nil)
        skinWebView = nil
        skinPanel = nil
        lastTrackedAgyFrame = .zero
        lastTrackedAgyWinNum = -1
    }

    private func syncSkinOverlayToAntigravity() {
        guard skinOverlayEnabled, let sp = skinPanel else { return }
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            sp.orderOut(nil)
            return
        }
        let primaryH = NSScreen.screens.first?.frame.height ?? 1117.0
        var bestBounds: CGRect? = nil
        var bestWinNum: Int = -1
        var bestArea: CGFloat = 0

        for w in list {
            let owner = (w[kCGWindowOwnerName as String] as? String) ?? ""
            let layer = (w[kCGWindowLayer as String] as? Int) ?? -1
            guard layer == 0, owner == "Antigravity" else { continue }
            guard let bDict = w[kCGWindowBounds as String] as? [String: Any],
                  let x = (bDict["X"] as? NSNumber)?.doubleValue,
                  let y = (bDict["Y"] as? NSNumber)?.doubleValue,
                  let bw = (bDict["Width"] as? NSNumber)?.doubleValue,
                  let bh = (bDict["Height"] as? NSNumber)?.doubleValue,
                  bw >= 480, bh >= 320 else { continue }
            let area = CGFloat(bw * bh)
            if area > bestArea {
                bestArea = area
                bestBounds = CGRect(x: x, y: y, width: bw, height: bh)
                bestWinNum = (w[kCGWindowNumber as String] as? Int) ?? -1
            }
        }
        let frontName = NSWorkspace.shared.frontmostApplication?.localizedName ?? ""
        guard let qb = bestBounds, bestWinNum > 0, (frontName == "Antigravity" || frontName == "Finder") else {
            if sp.isVisible { sp.orderOut(nil) }
            lastTrackedAgyWinNum = -1
            return
        }
        let cocoaFrame = NSRect(
            x: round(qb.origin.x),
            y: round(primaryH - qb.origin.y - qb.size.height),
            width: round(qb.size.width),
            height: round(qb.size.height)
        )
        if abs(cocoaFrame.origin.x - lastTrackedAgyFrame.origin.x) >= 1 ||
           abs(cocoaFrame.origin.y - lastTrackedAgyFrame.origin.y) >= 1 ||
           abs(cocoaFrame.size.width - lastTrackedAgyFrame.size.width) >= 1 ||
           abs(cocoaFrame.size.height - lastTrackedAgyFrame.size.height) >= 1 {
            lastTrackedAgyFrame = cocoaFrame
            sp.setFrame(cocoaFrame, display: true, animate: false)
        }
        if !sp.isVisible || lastTrackedAgyWinNum != bestWinNum {
            lastTrackedAgyWinNum = bestWinNum
            sp.orderFrontRegardless()
            panel.orderFrontRegardless()
        }
    }

    @objc private func toggleSkinOverlay() {
        skinOverlayEnabled.toggle()
        UserDefaults.standard.set(skinOverlayEnabled, forKey: "companionSkinOverlayEnabled")
        setupSkinOverlayIfNeeded()
        statusItem.menu = buildMenu()
    }

    @objc private func selectSkinPortraitOpacity(_ sender: NSMenuItem) {
        guard let val = sender.representedObject as? Double else { return }
        skinPortraitOpacity = val
        UserDefaults.standard.set(val, forKey: "companionSkinPortraitOpacity")
        if !skinOverlayEnabled {
            skinOverlayEnabled = true
            UserDefaults.standard.set(true, forKey: "companionSkinOverlayEnabled")
            setupSkinOverlayIfNeeded()
        } else {
            skinWebView?.evaluateJavaScript(String(format: "window.skinAPI && window.skinAPI.setPortraitOpacity(%.2f);", val), completionHandler: nil)
        }
        statusItem.menu = buildMenu()
    }

    @objc private func toggleBootFxPref() {
        playBootFx.toggle()
        UserDefaults.standard.set(playBootFx, forKey: "companionPlayBootFx")
        statusItem.menu = buildMenu()
    }

    @objc private func selectBootFxTheme(_ sender: NSMenuItem) {
        guard let theme = sender.representedObject as? String else { return }
        bootFxTheme = theme
        UserDefaults.standard.set(theme, forKey: "companionBootFxTheme")
        statusItem.menu = buildMenu()
        triggerBootFx(force: true)
    }

    private func triggerBootFx(force: Bool) {
        let now = Date().timeIntervalSince1970
        if !force && (now - lastBootFxAt) < 10.0 { return }
        lastBootFxAt = now
        cleanupBootFx(restorePet: false)

        let mouse = NSEvent.mouseLocation
        let sc = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main ?? NSScreen.screens.first
        let sf = sc?.frame ?? NSRect(x: 0, y: 0, width: 1728, height: 1117)
        let pf = panel.frame
        let dx = max(0.05, min(0.95, (pf.midX - sf.minX) / max(1, sf.width)))
        let dy = max(0.05, min(0.95, 1.0 - (pf.midY - sf.minY) / max(1, sf.height)))
        panel.alphaValue = 0.0

        let sp = NSPanel(contentRect: sf, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        sp.isOpaque = false
        sp.backgroundColor = .clear
        sp.hasShadow = false
        sp.ignoresMouseEvents = true
        sp.hidesOnDeactivate = false
        sp.isFloatingPanel = true
        sp.level = NSWindow.Level(rawValue: 27)
        sp.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        sp.alphaValue = 0.0
        sp.isReleasedWhenClosed = false

        let cfg = WKWebViewConfiguration()
        cfg.mediaTypesRequiringUserActionForPlayback = []
        cfg.userContentController.add(self, name: "bootFxBridge")
        let swv = WKWebView(frame: NSRect(origin: .zero, size: sf.size), configuration: cfg)
        swv.autoresizingMask = [.width, .height]
        swv.setValue(false, forKey: "drawsBackground")
        sp.contentView = swv
        sp.orderFrontRegardless()
        bootFxPanel = sp
        bootFxWebView = swv

        let mutedFlag = voiceEnabled ? "0" : "1"
        let ts = Int(now * 1000)
        if bootFxMode == "catgirl_boot" {
            var comps = URLComponents(string: "http://127.0.0.1:\(server.port)/catgirl/boot.html")!
            comps.queryItems = [
                URLQueryItem(name: "muted", value: mutedFlag),
                URLQueryItem(name: "dx", value: String(format: "%.3f", dx)),
                URLQueryItem(name: "dy", value: String(format: "%.3f", dy)),
                URLQueryItem(name: "welcome", value: "欢迎回到 Antigravity"),
                URLQueryItem(name: "ts", value: "\(ts)")
            ]
            if let url = comps.url { swv.load(URLRequest(url: url)) }
        } else if bootFxMode == "video", !customBootVideoRel.isEmpty {
            var comps = URLComponents(string: "http://127.0.0.1:\(server.port)/video_boot.html")!
            comps.queryItems = [
                URLQueryItem(name: "muted", value: mutedFlag),
                URLQueryItem(name: "video", value: customBootVideoRel),
                URLQueryItem(name: "videoAudio", value: "1"),
                URLQueryItem(name: "dx", value: String(format: "%.3f", dx)),
                URLQueryItem(name: "dy", value: String(format: "%.3f", dy)),
                URLQueryItem(name: "ts", value: "\(ts)")
            ]
            if let url = comps.url { swv.load(URLRequest(url: url)) }
        } else {
            let picked = activeModelInfo ?? server.scanModels().first
            let modelEnc = (picked?.url ?? "").addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
            let extStr = picked?.ext ?? ""
            let urlStr = String(format: "http://127.0.0.1:%d/boot_fx.html?muted=%@&theme=%@&model=%@&ext=%@&dx=%.3f&dy=%.3f&ts=%d", server.port, mutedFlag, bootFxTheme, modelEnc, extStr, dx, dy, ts)
            if let url = URL(string: urlStr) { swv.load(URLRequest(url: url)) }
        }

        let wd = DispatchWorkItem { [weak self] in self?.cleanupBootFx(restorePet: true) }
        bootFxWatchdog = wd
        DispatchQueue.main.asyncAfter(deadline: .now() + 9.0, execute: wd)
    }

    private func cleanupBootFx(restorePet: Bool) {
        bootFxWatchdog?.cancel()
        bootFxWatchdog = nil
        if let swv = bootFxWebView {
            swv.configuration.userContentController.removeScriptMessageHandler(forName: "bootFxBridge")
            swv.loadHTMLString("", baseURL: nil)
        }
        bootFxPanel?.orderOut(nil)
        bootFxWebView = nil
        bootFxPanel = nil
        if restorePet {
            let targetAlpha: CGFloat = semiTransparent ? 0.82 : 1.0
            if panel.alphaValue < targetAlpha - 0.05 { panel.alphaValue = targetAlpha }
        }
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

        loadActivePetPage()
    }

    private func loadActivePetPage() {
        let targetPage = (activeSlug == "catgirl") ? "catgirl/pet.html" : "index.html"
        loadedPetPage = targetPage
        if let url = URL(string: "http://127.0.0.1:\(server.port)/\(targetPage)") {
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

        let skinToggleItem = NSMenuItem(title: "🌌 Antigravity 星穹玻璃皮肤叠层（追踪窗口 · 点击穿透）", action: #selector(toggleSkinOverlay), keyEquivalent: "s")
        skinToggleItem.target = self
        skinToggleItem.state = skinOverlayEnabled ? .on : .off
        menu.addItem(skinToggleItem)

        let skinAlphaMenu = NSMenu()
        for (title, val) in [
            ("✨ 纯星穹边框 + 落星粒子 (0%)", 0.0),
            ("🐱 轻透猫姬立绘 + 星穹玻璃 (26% · 默认)", 0.26),
            ("🌟 梦幻猫姬立绘 + 星穹玻璃 (45%)", 0.45)
        ] {
            let item = NSMenuItem(title: title, action: #selector(selectSkinPortraitOpacity(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = val
            item.state = abs(skinPortraitOpacity - val) < 0.03 ? .on : .off
            skinAlphaMenu.addItem(item)
        }
        let skinAlphaParent = NSMenuItem(title: "🎨 星穹皮肤立绘透明度", action: nil, keyEquivalent: "")
        skinAlphaParent.submenu = skinAlphaMenu
        menu.addItem(skinAlphaParent)

        let catgirlBootItem = NSMenuItem(title: "✦ 播放「Gemini · 星语猫姬」全屏唤醒（欢迎回到 Antigravity）", action: #selector(useCatgirlBootMode), keyEquivalent: "g")
        catgirlBootItem.target = self
        catgirlBootItem.state = (bootFxMode == "catgirl_boot") ? .on : .off
        menu.addItem(catgirlBootItem)

        let bootNowItem = NSMenuItem(title: "⚡ 释放全屏唤醒演出", action: #selector(replayBootFxNow), keyEquivalent: "k")
        bootNowItem.target = self
        menu.addItem(bootNowItem)

        let importBootVidItem = NSMenuItem(title: "🎬 导入现成全屏大招视频 (.mp4 / .mov / .webm)…", action: #selector(importCustomBootVideo), keyEquivalent: "")
        importBootVidItem.target = self
        importBootVidItem.state = (bootFxMode == "video") ? .on : .off
        menu.addItem(importBootVidItem)

        let procModeItem = NSMenuItem(title: "✨ 切回 3D 程序实时生成拔刀模式", action: #selector(useProceduralBootMode), keyEquivalent: "")
        procModeItem.target = self
        procModeItem.state = (bootFxMode != "video") ? .on : .off
        menu.addItem(procModeItem)

        let themeMenu = NSMenu()
        for (label, key) in [
            ("🟣 星夜紫（星穹光效风格）", "electro_violet"),
            ("🩵 赛博霓虹青（大肥鱼开屏风格）", "cyber_cyan"),
            ("🔴 绯红斩月（高燃红橙刀光）", "crimson_blade"),
            ("🟡 鎏金破晓（神辉金光）", "gold_divine")
        ] {
            let ti = NSMenuItem(title: label, action: #selector(selectBootFxTheme(_:)), keyEquivalent: "")
            ti.target = self
            ti.representedObject = key
            ti.state = (bootFxTheme == key) ? .on : .off
            themeMenu.addItem(ti)
        }
        let themeParent = NSMenuItem(title: "🎨 切换全屏唤醒配色主题", action: nil, keyEquivalent: "")
        themeParent.submenu = themeMenu
        menu.addItem(themeParent)

        let wakeToggle = NSMenuItem(title: "✨ 启动/唤醒 Mac 时自动播放全屏特效", action: #selector(toggleBootFxPref), keyEquivalent: "")
        wakeToggle.target = self
        wakeToggle.state = playBootFx ? .on : .off
        menu.addItem(wakeToggle)
        menu.addItem(.separator())

        let catgirlPetItem = NSMenuItem(title: "✦ Gemini · 星语猫姬（Live2D 动态桌宠 · 内置原创）", action: #selector(selectCatgirlPet), keyEquivalent: "")
        catgirlPetItem.target = self
        catgirlPetItem.state = (activeSlug == "catgirl") ? .on : .off
        menu.addItem(catgirlPetItem)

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
        case "bootFxReady":
            if let sp = bootFxPanel {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.08
                    sp.animator().alphaValue = 1.0
                }
            }
        case "bootFxRevealPet":
            let targetAlpha: CGFloat = semiTransparent ? 0.82 : 1.0
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.36
                self.panel.animator().alphaValue = targetAlpha
            }
            panel.orderFrontRegardless()
        case "bootFxDone", "bootFxError":
            cleanupBootFx(restorePet: true)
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
                        self?.skinWebView?.evaluateJavaScript("window.skinAPI && window.skinAPI.setAgentState('\(state)', '\(safeLabel)');", completionHandler: nil)
                    }
                }
                return
            }
            lastAnimState = state
            lastBubbleLabel = label
            lastAnimChangeTime = now
            DispatchQueue.main.async { [weak self] in
                self?.webView.evaluateJavaScript("window.petAPI && window.petAPI.setAgentState('\(state)', '\(safeLabel)');", completionHandler: nil)
                self?.skinWebView?.evaluateJavaScript("window.skinAPI && window.skinAPI.setAgentState('\(state)', '\(safeLabel)');", completionHandler: nil)
            }
        } else if label != lastBubbleLabel {
            lastBubbleLabel = label
            DispatchQueue.main.async { [weak self] in
                self?.webView.evaluateJavaScript("window.petAPI && window.petAPI.updateBubbleText('\(safeLabel)', '\(state)');", completionHandler: nil)
                self?.skinWebView?.evaluateJavaScript("window.skinAPI && window.skinAPI.setAgentState('\(state)', '\(safeLabel)');", completionHandler: nil)
            }
        }
    }

    @objc private func selectCatgirlPet() {
        activeSlug = "catgirl"
        UserDefaults.standard.set("catgirl", forKey: "companionActiveSlug")
        if loadedPetPage != "catgirl/pet.html" {
            loadActivePetPage()
        }
        statusItem.menu = buildMenu()
    }

    @objc private func selectDiscoveredModel(_ sender: NSMenuItem) {
        guard let m = sender.representedObject as? DiscoveredModel else { return }
        activeModelInfo = m
        activeSlug = m.slug
        UserDefaults.standard.set(m.slug, forKey: "companionActiveSlug")
        let safeTitle = m.title.replacingOccurrences(of: "'", with: "’")
        if loadedPetPage != "index.html" {
            loadActivePetPage()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
                self?.webView.evaluateJavaScript("window.petAPI && window.petAPI.loadExternalModel('\(m.slug)', '\(m.url)', '\(m.ext)', '\(safeTitle)');", completionHandler: nil)
            }
        } else {
            webView.evaluateJavaScript("window.petAPI && window.petAPI.loadExternalModel('\(m.slug)', '\(m.url)', '\(m.ext)', '\(safeTitle)');", completionHandler: nil)
        }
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
