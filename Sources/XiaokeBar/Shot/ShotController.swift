import SwiftUI
import AppKit
import Carbon
import ScreenCaptureKit

// MARK: - 截屏

enum ShotCapture {
    /// QA 用：XIAOKE_SHOT_FAKE=1 时不截真屏幕，用一张假桌面（测试截图里不会出现真实内容）
    static var fakeMode: Bool { ProcessInfo.processInfo.environment["XIAOKE_SHOT_FAKE"] == "1" }

    static func screenNumber(_ s: NSScreen) -> CGDirectDisplayID {
        (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    /// 每块屏幕截一张，同时记下各窗口的位置（框选前悬停自动框出窗口用）
    @MainActor
    static func capture() async throws -> [ShotSession.Screen] {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let windows = windowList()
        if fakeMode {
            return NSScreen.screens.map { s in
                let img = ShotDemo.fakeDesktop(size: s.frame.size, scale: s.backingScaleFactor)
                return .init(id: screenNumber(s), frame: s.frame, image: img, scale: s.backingScaleFactor,
                             windows: ShotDemo.fakeWindows(size: s.frame.size).enumerated().map { ShotWindow(id: CGWindowID($0.offset + 1), rect: $0.element) })
            }
        }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        scWindows = Dictionary(content.windows.map { ($0.windowID, $0) }, uniquingKeysWith: { a, _ in a })
        var out: [ShotSession.Screen] = []
        for s in NSScreen.screens {
            let num = screenNumber(s)
            guard let d = content.displays.first(where: { $0.displayID == num }) else { continue }
            let cfg = SCStreamConfiguration()
            cfg.width = Int(s.frame.width * s.backingScaleFactor)
            cfg.height = Int(s.frame.height * s.backingScaleFactor)
            cfg.showsCursor = false
            cfg.captureResolution = .best
            let img = try await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(display: d, excludingWindows: []), configuration: cfg)
            let local = windows.map { ShotWindow(id: $0.id, rect: ShotGeometry.local($0.rect, screenFrame: s.frame, primaryHeight: primaryHeight)) }
                .filter { $0.rect.intersects(CGRect(origin: .zero, size: s.frame.size)) }
            out.append(.init(id: num, frame: s.frame, image: img, scale: CGFloat(img.width) / s.frame.width, windows: local))
        }
        return out
    }

    /// 这次截屏时屏幕上的窗口（单独截某个窗口时要用）
    @MainActor static var scWindows: [CGWindowID: SCWindow] = [:]

    /// 单独截一个窗口：不管它有没有被别的窗口挡住，拿到的都是完整的窗口本身（不带阴影）
    @MainActor
    static func captureWindow(_ id: CGWindowID, scale: CGFloat) async -> CGImage? {
        guard !fakeMode, let w = scWindows[id] else { return nil }
        let cfg = SCStreamConfiguration()
        cfg.width = Int(w.frame.width * scale)
        cfg.height = Int(w.frame.height * scale)
        cfg.showsCursor = false
        cfg.captureResolution = .best
        cfg.ignoreShadowsSingleWindow = true
        return try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: w), configuration: cfg)
    }

    /// 屏幕上的普通窗口，从最前面到最后面（只要位置和窗口号，不读标题，不需要额外权限）
    static func windowList() -> [ShotWindow] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
        let me = ProcessInfo.processInfo.processIdentifier
        return list.compactMap { w in
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  (w[kCGWindowOwnerPID as String] as? Int32) != me,
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.05,
                  let b = w[kCGWindowBounds as String] as? [String: CGFloat],
                  let r = CGRect(dictionaryRepresentation: b as CFDictionary),
                  r.width >= 40, r.height >= 40,
                  let id = w[kCGWindowNumber as String] as? CGWindowID else { return nil }
            return ShotWindow(id: id, rect: r)
        }
    }
}

// MARK: - 全局快捷键（Carbon 热键：不需要辅助功能权限）

@MainActor
final class ShotHotkey {
    static let shared = ShotHotkey()

    enum Preset: String, CaseIterable, Identifiable {
        case ctrlCmdA, ctrlOptA, ctrlCmdX, optCmdA
        var id: String { rawValue }
        var label: String {
            switch self {
            case .ctrlCmdA: return "⌃⌘A"
            case .ctrlOptA: return "⌃⌥A"
            case .ctrlCmdX: return "⌃⌘X"
            case .optCmdA: return "⌥⌘A"
            }
        }
        var keyCode: UInt32 { self == .ctrlCmdX ? UInt32(kVK_ANSI_X) : UInt32(kVK_ANSI_A) }
        var modifiers: UInt32 {
            switch self {
            case .ctrlCmdA, .ctrlCmdX: return UInt32(controlKey | cmdKey)
            case .ctrlOptA: return UInt32(controlKey | optionKey)
            case .optCmdA: return UInt32(optionKey | cmdKey)
            }
        }
        var menuModifiers: NSEvent.ModifierFlags {
            switch self {
            case .ctrlCmdA, .ctrlCmdX: return [.control, .command]
            case .ctrlOptA: return [.control, .option]
            case .optCmdA: return [.option, .command]
            }
        }
        var menuKey: String { self == .ctrlCmdX ? "x" : "a" }
    }

    var onPress: () -> Void = {}
    private(set) var registered: Preset?
    private var ref: EventHotKeyRef?
    private var handlerInstalled = false

    /// 换成新的快捷键（nil = 关掉）。被别的 App 占用时返回 false
    @discardableResult
    func register(_ p: Preset?) -> Bool {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
        registered = nil
        guard let p else { return true }
        installHandler()
        var r: EventHotKeyRef?
        let st = RegisterEventHotKey(p.keyCode, p.modifiers, EventHotKeyID(signature: OSType(0x584B_5348), id: 1),
                                     GetApplicationEventTarget(), 0, &r)
        guard st == noErr, let r else { return false }
        ref = r
        registered = p
        return true
    }

    private func installHandler() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { ShotHotkey.shared.onPress() } }
            return noErr
        }, 1, &spec, nil, nil)
    }
}

// MARK: - 总控

/// 能成为键盘焦点的无边框面板（批注输入框要能打字）
final class ShotPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
final class ShotController {
    static let shared = ShotController()

    /// 「发给会话」的候选（由 App 提供正在运行的会话）
    var liveSessions: () -> [LiveSession] = { [] }
    /// 截屏前要收起来的东西（菜单栏弹出的面板）。收起了什么就返回 true，等它淡出再截
    var beforeCapture: () -> Bool = { false }

    private(set) var session: ShotSession?
    private var panels: [NSPanel] = []
    private var monitors: [Any] = []
    private var previousApp: NSRunningApplication?
    private var starting = false

    var isRunning: Bool { session != nil || starting }

    func start() {
        guard !isRunning else { return }
        if !ShotCapture.fakeMode && !CGPreflightScreenCaptureAccess() {
            askPermission()
            return
        }
        starting = true
        let closedSomething = beforeCapture()
        previousApp = NSWorkspace.shared.frontmostApplication
        Task { @MainActor in
            defer { starting = false }
            if closedSomething { try? await Task.sleep(for: .milliseconds(250)) }
            do {
                let screens = try await ShotCapture.capture()
                guard !screens.isEmpty else { return }
                present(screens)
            } catch {
                ShotToast.show(L("截图失败：%@", error.localizedDescription), icon: "exclamationmark.triangle.fill")
            }
        }
    }

    private func present(_ screens: [ShotSession.Screen]) {
        let s = ShotSession(screens: screens, sessions: liveSessions().filter { $0.pid > 0 })
        s.onFinish = { [weak self] f in self?.finish(f) }
        // 点选窗口：单独再截一次这个窗口，盖掉被前面窗口挡住的部分（和系统截图按空格选窗口一样）
        s.onPickWindow = { [weak s] screen, w in
            guard let s else { return }
            let pick = s.currentPick
            Task { @MainActor in
                if let img = await ShotCapture.captureWindow(w.id, scale: screen.scale) { s.liftWindow(img, window: w, on: screen, pick: pick) }
            }
        }
        session = s
        let mouse = NSEvent.mouseLocation
        for sc in screens {
            let p = ShotPanel(contentRect: sc.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.level = .screenSaver
            p.isOpaque = true
            p.backgroundColor = .black
            p.hasShadow = false
            p.isMovable = false
            p.hidesOnDeactivate = false
            p.isReleasedWhenClosed = false
            p.acceptsMouseMovedEvents = true
            p.animationBehavior = .none
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            let host = NSHostingView(rootView: ShotCanvas(session: s, screen: sc))
            host.sizingOptions = []
            host.frame = CGRect(origin: .zero, size: sc.frame.size)
            p.contentView = host
            p.setFrame(sc.frame, display: true)
            p.orderFrontRegardless()
            if sc.frame.contains(mouse) { p.makeKey() }
            panels.append(p)
        }
        if panels.allSatisfy({ !$0.isKeyWindow }) { panels.first?.makeKey() }
        // 批注要打字（含中文输入法），所以把小克切到前台；结束后切回原来的 App
        NSApp.activate(ignoringOtherApps: true)
        NSCursor.crosshair.set()
        installMonitors(s)
    }

    private func installMonitors(_ s: ShotSession) {
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] e in self?.key(e, s) ?? e }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .rightMouseDown, handler: { _ in s.back(); return nil }) { monitors.append(m) }
    }

    private func key(_ e: NSEvent, _ s: ShotSession) -> NSEvent? {
        let cmd = e.modifierFlags.contains(.command)
        switch e.keyCode {
        case 53:                                   // Esc：先关输入框，再退出（框完自动弹的空卡不算，直接退出）
            if s.isTyping, !s.composerIsBlankFirst { s.textEdit = nil; s.composer = nil } else { finish(.cancel) }
            return nil
        case 36 where !s.isTyping, 76 where !s.isTyping:   // 回车 = 完成（复制）；打字时回车留给输入框
            if s.phase == .editing { finish(.copy) }
            return nil
        default:
            break
        }
        guard cmd, !s.isTyping || s.composerIsBlankFirst else { return e }
        switch e.charactersIgnoringModifiers?.lowercased() {
        case "z": s.undo(); return nil
        case "c": if s.phase == .editing { finish(.copy) }; return nil
        case "s": if s.phase == .editing { finish(.save) }; return nil
        default: return e
        }
    }

    func finish(_ f: ShotSession.Finish) {
        guard let s = session else { return }
        s.commitText()
        if s.composer?.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false { s.saveComposer() } else { s.composer = nil }
        var image: CGImage?
        switch f {
        case .cancel: break
        case .send: image = ShotExport.render(s, withLegend: false)
        default: image = ShotExport.render(s, withLegend: true)
        }
        let comments = s.comments, sel = s.selection ?? .zero, scale = s.active?.scale ?? 2
        close()
        ShotCapture.scWindows = [:]

        switch f {
        case .cancel:
            previousApp?.activate()
        case .copy:
            guard let image, let png = ShotExport.png(image) else { return }
            Self.writePasteboard(png: png, text: nil)
            previousApp?.activate()
            ShotToast.show(comments.isEmpty ? L("已复制，可以直接粘贴") : L("已复制（带 %d 条批注）", comments.count), icon: "checkmark.circle.fill")
        case .save:
            guard let image, let png = ShotExport.png(image) else { return }
            save(png)
        case .send(let live):
            guard let image, let png = ShotExport.png(image) else { return }
            let url = Self.shotsFolder().appendingPathComponent("shot-\(ShotGeometry.stamp().replacingOccurrences(of: " ", with: "_")).png")
            do { try png.write(to: url) } catch {
                ShotToast.show(L("截图没能存下来：%@", error.localizedDescription), icon: "exclamationmark.triangle.fill"); return
            }
            let text = ShotGeometry.promptText(path: url.path, comments: comments, selection: sel, scale: scale)
            Self.writePasteboard(png: png, text: text)
            let app = SessionOpener.open(live)
            ShotToast.show(app == nil ? L("已复制，找不到那个会话的窗口，请手动粘贴")
                                      : L("已切到会话，按 ⌘V 粘贴（截图和批注都会带上）"), icon: "paperplane.fill")
        }
    }

    private func close() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
        panels.forEach { $0.orderOut(nil) }
        panels = []
        session = nil
        NSCursor.arrow.set()
    }

    private func save(_ png: Data) {
        let name = L("小克截图 %@", ShotGeometry.stamp()) + ".png"
        if Sandbox.isOn {
            // App Store 版不能直接写桌面，走系统的保存面板
            let panel = NSSavePanel()
            panel.nameFieldStringValue = name
            panel.allowedContentTypes = [.png]
            NSApp.activate()
            guard panel.runModal() == .OK, let url = panel.url else { previousApp?.activate(); return }
            try? png.write(to: url)
            previousApp?.activate()
            ShotToast.show(L("已保存"), icon: "checkmark.circle.fill")
            return
        }
        let url = URL(fileURLWithPath: Paths.home + "/Desktop").appendingPathComponent(name)
        do {
            try png.write(to: url)
            previousApp?.activate()
            ShotToast.show(L("已保存到桌面"), icon: "checkmark.circle.fill")
        } catch {
            ShotToast.show(L("保存失败：%@", error.localizedDescription), icon: "exclamationmark.triangle.fill")
        }
    }

    static func writePasteboard(png: Data, text: String?) {
        let pb = NSPasteboard.general
        pb.clearContents()
        let item = NSPasteboardItem()
        item.setData(png, forType: .png)
        if let tiff = NSImage(data: png)?.tiffRepresentation { item.setData(tiff, forType: .tiff) }
        if let text { item.setString(text, forType: .string) }
        pb.writeObjects([item])
    }

    /// 发给会话的截图存这里，只留最近 40 张
    static func shotsFolder() -> URL {
        let dir = Paths.support.appendingPathComponent("Shots", isDirectory: true)
        let fm = FileManager.default
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        if let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]), files.count > 40 {
            let sorted = files.sorted {
                let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return a < b
            }
            sorted.prefix(files.count - 40).forEach { try? fm.removeItem(at: $0) }
        }
        return dir
    }

    private func askPermission() {
        // 第一次会弹系统的授权框；以前拒绝过就不会再弹，只能去系统设置里打开
        let firstTime = !UserDefaults.standard.bool(forKey: "shotAskedPermission")
        UserDefaults.standard.set(true, forKey: "shotAskedPermission")
        if firstTime {
            if CGRequestScreenCaptureAccess() { start() }   // 没授权过时这里弹系统框并返回 false，别再叠一个我们的说明框
            return
        }
        NSApp.activate()
        let a = NSAlert()
        a.messageText = L("截图需要「录屏与系统录音」权限")
        a.informativeText = L("在「系统设置 → 隐私与安全性 → 录屏与系统录音」里打开「小克额度栏」。系统可能会要求重新打开小克，之后再按一次快捷键就能用了。")
        a.addButton(withTitle: L("打开系统设置"))
        a.addButton(withTitle: L("以后再说"))
        if a.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }
}

// MARK: - 结束后的小提示

@MainActor
enum ShotToast {
    private static var panel: NSPanel?
    private static var hideWork: DispatchWorkItem?

    static func show(_ text: String, icon: String) {
        let view = HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(ShotGeometry.frame)
            Text(text).foregroundStyle(.white)
        }
        .font(.system(size: 13, weight: .medium))
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(Color(white: 0.12).opacity(0.94), in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.1)))
        .padding(10)
        .fixedSize()

        let host = NSHostingView(rootView: view)
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        let p = panel ?? {
            let p = NSPanel(contentRect: host.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true
            p.level = .statusBar; p.ignoresMouseEvents = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            return p
        }()
        panel = p
        p.contentView = host
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let f = screen?.visibleFrame {
            p.setFrame(CGRect(x: f.midX - host.frame.width / 2, y: f.minY + 80, width: host.frame.width, height: host.frame.height), display: true)
        }
        p.alphaValue = 0
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.18; p.animator().alphaValue = 1 }
        hideWork?.cancel()
        let w = DispatchWorkItem {
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.3; p.animator().alphaValue = 0 }, completionHandler: { p.orderOut(nil) })
        }
        hideWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4, execute: w)
    }
}
