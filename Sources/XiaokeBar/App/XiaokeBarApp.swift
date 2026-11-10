import SwiftUI
import AppKit
import Observation

@main
struct XiaokeBarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    init() {
        // 最先做：清掉从启动小克的那个 Claude 会话继承来的变量，免得手机开的终端用错账号
        InheritedEnv.scrub()
        // 沙盒版：先恢复个人文件夹的访问权限，后面读 ~/.claude 等才不会失败
        HomeAccess.restore()
        // 打印增强组件脚本（App Store 版也可以手动安装：存到 ~/Library/Application Scripts/<bundle id>/xiaoke-helper.sh）
        if CommandLine.arguments.contains("--print-helper") { print(Helper.script); exit(0) }
        // 命令行自检：XiaokeBar --selftest 打印扫描结果，方便核对数字
        if CommandLine.arguments.contains("--selftest") {
            SelfTest.run()
            exit(0)
        }
        // 截图批注功能的检查图：XiaokeBar --shot-demo <输出目录>（用假桌面，不截真屏幕）
        if let i = CommandLine.arguments.firstIndex(of: "--shot-demo"), i + 1 < CommandLine.arguments.count {
            let dir = CommandLine.arguments[i + 1]
            MainActor.assumeIsolated { ShotDemo.run(dir: dir) }
        }
        #if XIAOKE_PRIVATE && !APPSTORE
        // 小克快传窗口的检查图：XiaokeBar --drop-snapshot <输出目录>（假数据，不连网络）
        if let i = CommandLine.arguments.firstIndex(of: "--drop-snapshot"), i + 1 < CommandLine.arguments.count {
            let dir = CommandLine.arguments[i + 1]
            MainActor.assumeIsolated { DropSnapshot.run(dir: dir) }
            // 自己跑事件循环，画完 exit(0)：不走正常启动（不建菜单栏图标、不刷新额度、不发通知）
            NSApplication.shared.run()
        }
        #endif
        if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), i + 1 < CommandLine.arguments.count {
            Snapshot.run(dir: CommandLine.arguments[i + 1])
        }
    }

    var body: some Scene {
        Settings { EmptyView() }
    }
}

/// 菜单栏图标用原生 NSStatusItem 做：SwiftUI 的 MenuBarExtra 每次换图标都会再触发一次刷新，
/// 会陷入 CPU 100% 的死循环。这里只在内容真的变了才更新图标。
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    let model = AppModel()
    private var item: NSStatusItem!
    private let popover = NSPopover()
    private var animTimer: Timer?
    private var tickerTimer: Timer?
    private var frame = 0
    private var tickerIndex = 0
    private var images: [String: NSImage] = [:]
    private var lastTitle = NSAttributedString()
    /// 刘海屏菜单栏右半边放不下时，系统会把图标塞到刘海底下，看起来就是「消失了」。
    /// 检测到被挡就临时换更窄的样式（轮播 → 百分比 → 只有宠物），不改用户在设置里选的
    private var squeeze = 0
    private var squeezedFor: AppModel.MenuMode?
    private var fitCheck: DispatchWorkItem?
    private lazy var floating = FloatingPetController(model: model)

    func applicationDidFinishLaunching(_ note: Notification) {
        // 已经有一个小克在跑（比如点了另一份拷贝）：把那个的面板叫出来，自己退出，菜单栏里不会出现两个
        if let id = Bundle.main.bundleIdentifier,
           let other = NSRunningApplication.runningApplications(withBundleIdentifier: id).first(where: { $0 != .current }),
           let url = other.bundleURL {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            NSApp.terminate(nil)
            return
        }
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        // 记住用户按住 ⌘ 拖动后的位置。刘海屏菜单栏放不下时，系统会先藏最左边的图标，拖到靠右就不会被挡
        item.autosaveName = "XiaokeBarMain"
        if let b = item.button {
            b.imagePosition = .imageLeading
            b.target = self
            b.action = #selector(clicked(_:))
            b.sendAction(on: [.leftMouseUp, .rightMouseUp])
            b.wantsLayer = true
        }
        popover.contentSize = NSSize(width: 420, height: 680)
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        model.start()
        floating.onOpen = { [weak self] in self?.togglePopover() }
        observe()
        tickerTimer = Timer.scheduledTimer(withTimeInterval: 3.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.advanceTicker() }
        }
        // 换显示器、别的菜单栏图标退出后空位可能变大：隔一阵按原样式再试一次，放不下会马上又收窄
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.unsqueeze() }
        }
        Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.unsqueeze() }
        }
        // 常驻后台的工具：开源版第一次运行时默认设为开机自动打开（之后在设置里可以关）。
        // App Store 版不行：审核规则 2.4.5(iii) 要求开机自启必须用户自己打开，只在设置里提供开关
        if !Sandbox.isOn, !UserDefaults.standard.bool(forKey: "didSetupLoginItem"), Bundle.main.bundlePath.hasSuffix(".app") {
            UserDefaults.standard.set(true, forKey: "didSetupLoginItem")
            model.launchAtLogin = true
        }
        // 调试：XIAOKE_DEBUG_OPEN=1 时启动 5 秒后自动弹出面板（不抢焦点），用于截图检查
        if let tab = ProcessInfo.processInfo.environment["XIAOKE_DEBUG_OPEN"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [self] in
                if let t = AppModel.Tab(rawValue: tab) { model.tab = t }
                if let b = item.button { attachContent(); popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY); model.popoverOpened() }
            }
        }
        if ProcessInfo.processInfo.environment["XIAOKE_DEBUG_PET"] == "1" { model.floatingPet = true }
        // 截图批注（⌃⌘A）：发给会话时从正在运行的会话里选；截屏前先收起面板
        ShotController.shared.liveSessions = { [unowned self] in model.live }
        ShotController.shared.beforeCapture = { [unowned self] in
            guard popover.isShown else { return false }
            popover.performClose(nil)
            return true
        }
        ShotHotkey.shared.onPress = { ShotController.shared.start() }
        model.applyShotHotkey()
        Pro.shared.start()
        #if XIAOKE_PRIVATE
        CustomPetStore.shared.apply()   // 菜单栏和桌面宠物换上自定义形象
        SpritePetStore.shared.apply()   // 和换上的通用宠物（精灵图）
        #endif
        #if XIAOKE_PRIVATE && (!APPSTORE || IPHONE_SYNC)
        // 额度和会话同步到 iPhone，执行 iPhone 发来的指令。App Store 版走 iCloud（IPHONE_SYNC 编译条件），
        // 两个版本都能扫码配对走实时中转
        if !AppModel.demo { DeskSync.shared.start(model: model) }
        #endif
        #if XIAOKE_PRIVATE && !APPSTORE
        // 小克快传：同一个 Wi-Fi 下的设备互传东西、搬家。收到搬家请求时把窗口叫出来
        if !AppModel.demo, UserDefaults.standard.object(forKey: "dropEnabled") as? Bool ?? true {
            DataCenter.shared.install()
            DataCenter.shared.onRequest = { DropWindowController.shared.show(.data) }
            DropService.shared.pairingHook = { DropWindowController.shared.show() }
            // iPhone 上选了「发给会话」：和截图批注一样，放进剪贴板、切到那个会话的终端，提示按 ⌘V（不自动往会话里打字）
            DropService.shared.sessionHook = { [unowned self] id, text, url in
                guard let live = model.live.first(where: { $0.id == id }) else {
                    ShotToast.show(L("那个会话已经结束了，内容在小克快传里"), icon: "exclamationmark.triangle.fill"); return
                }
                let prompt = [url?.path, text].compactMap { $0 }.joined(separator: "\n")
                if let url, DropService.isImage(url), let img = NSImage(contentsOf: url), let png = img.pngData {
                    ShotController.writePasteboard(png: png, text: prompt)
                } else {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(prompt, forType: .string)
                }
                let app = SessionOpener.open(live)
                ShotToast.show(app == nil ? L("已复制，找不到那个会话的窗口，请手动粘贴") : L("手机发来的内容已复制，按 ⌘V 粘贴到会话"),
                               icon: "paperplane.fill")
            }
            DropService.shared.start()
        }
        if ProcessInfo.processInfo.environment["XIAOKE_DEBUG_DROP"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { DropWindowController.shared.show() }
        }
        #endif
    }

    #if XIAOKE_PRIVATE && APPSTORE && IPHONE_SYNC
    func application(_ application: NSApplication, didReceiveRemoteNotification userInfo: [String: Any]) {
        DeskSync.shared.remoteNotification()
    }
    #endif

    /// 只追踪菜单栏需要的几个值，变了才重画
    private func observe() {
        withObservationTracking {
            _ = model.tickerEntries
            _ = model.sideEntries
            _ = model.menuMode
            _ = model.pet.kind
            _ = model.pet.action
            _ = model.menuPercent
            _ = model.floatingPet
            _ = model.menuShowPet
        } onChange: {
            Task { @MainActor in self.observe() }
        }
        updateButton()
        updateAnimation()
        floating.sync()
    }

    private func image(_ kind: Provider, _ key: String, _ pose: PetArt.Pose) -> NSImage {
        let k = kind.rawValue + key
        if let i = images[k] { return i }
        let i = PetArt.menuImage(kind, pose: pose)
        images[k] = i
        return i
    }

    private var petBusy: Bool { ![.idle, .sleep, .worried].contains(model.pet.action) }

    /// 只换宠物那一帧图片：动画计时器每 0.45 秒调一次，不碰文字和宽度（那些重算很贵）
    private func updateImage() {
        guard let b = item.button else { return }
        guard showsPet else { if b.image != nil { b.image = nil }; return }
        let pet = model.pet
        let img: NSImage
        if petBusy {
            img = image(pet.kind, "walk\(frame)", .init(armWave: frame + 1, legPhase: frame + 1))
        } else if pet.action == .sleep {
            img = image(pet.kind, "sleep", .init(eyesClosed: true))
        } else {
            img = image(pet.kind, "idle", .init())
        }
        if b.image !== img { b.image = img }
    }

    /// 关掉头像后只剩文字；没有文字可显示时还是要露出小克，不然菜单栏里什么都没有
    private var showsPet: Bool { model.menuShowPet || shownMode == .icon || lastTitle.length == 0 }

    private func updateButton() {
        guard let b = item.button else { return }
        let title = currentTitle()
        if !title.isEqual(to: lastTitle) {
            lastTitle = title
            b.attributedTitle = title
        }
        updateImage()
        let len = fixedLength()
        if item.length != len { item.length = len }
        scheduleFitCheck()
        let tip = model.tickerEntries.filter { e in shownMode != .side || e.provider != nil }.map(\.text).joined(separator: "  ·  ")
        let t = tip.isEmpty ? L("小克额度栏") : tip
        if b.toolTip != t { b.toolTip = t }
    }

    /// 实际显示的样式：用户选的样式，放不下时按 squeeze 逐级收窄
    private var shownMode: AppModel.MenuMode {
        if squeezedFor != model.menuMode { squeeze = 0; squeezedFor = model.menuMode }   // 用户刚换了样式，先按新样式试
        let order: [AppModel.MenuMode] = [.ticker, .side, .percent, .icon]
        let start = order.firstIndex(of: model.menuMode) ?? 0
        return order[min(start + squeeze, order.count - 1)]
    }

    /// 图标在刘海底下（或被挤出屏幕）就算看不见。刘海位置用屏幕宽减去左右两块可用区来算
    private var itemHiddenByNotch: Bool {
        guard let f = item.button?.window?.frame, f.width > 0,
              let screen = NSScreen.screens.first(where: { $0.frame.intersects(f) }) ?? NSScreen.screens.first
        else { return false }
        if f.maxX > screen.frame.maxX + 1 || f.minX < screen.frame.minX - 1 { return true }
        guard screen.auxiliaryTopLeftArea != nil, let r = screen.auxiliaryTopRightArea else { return false }
        let notchRight = screen.frame.maxX - r.width
        return f.minX < notchRight - 1
    }

    /// 菜单栏重新排版要一点时间，等它摆好再看
    private func scheduleFitCheck() {
        fitCheck?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self, self.itemHiddenByNotch, self.shownMode != .icon else { return }
            self.squeeze += 1
            self.updateButton()
        }
        fitCheck = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: w)
    }

    private func unsqueeze() {
        guard squeeze > 0 else { return }
        squeeze = 0
        updateButton()
    }

    private func currentTitle() -> NSAttributedString {
        switch shownMode {
        case .icon: return NSAttributedString()
        case .percent:
            let t = model.menuPercent.map { " \(Int($0))%" } ?? ""
            return NSAttributedString(string: t, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)])
        case .ticker:
            let list = model.tickerEntries
            guard !list.isEmpty else { return NSAttributedString() }
            return attributed(list[tickerIndex % list.count])
        case .side:
            let out = NSMutableAttributedString()
            let font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
            for e in model.sideEntries {
                out.append(NSAttributedString(string: out.length == 0 ? " " : "  ", attributes: [.font: font]))
                if let p = e.provider, let icon = menuIcon(p, size: 11) {
                    let att = NSTextAttachment()
                    att.image = icon
                    att.bounds = CGRect(x: 0, y: -1.5, width: icon.size.width, height: icon.size.height)
                    out.append(NSAttributedString(attachment: att))
                }
                var attrs: [NSAttributedString.Key: Any] = [.font: font]
                if e.low { attrs[.foregroundColor] = NSColor.systemRed }   // 快用完了标红，一眼能看到
                out.append(NSAttributedString(string: "\u{2009}" + e.text, attributes: attrs))
            }
            return out
        }
    }

    private func menuIcon(_ p: Provider, size: CGFloat) -> NSImage? {
        #if APPSTORE
        return PetArt.menuImage(p, scale: 0.8)
        #else
        guard let logo = LogoStore.image(p.logo)?.copy() as? NSImage else { return nil }
        logo.size = NSSize(width: size, height: size)
        logo.isTemplate = p == .grok
        return logo
        #endif
    }

    private func attributed(_ e: AppModel.TickerEntry) -> NSAttributedString {
        let out = NSMutableAttributedString(string: " ")
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        var icon: NSImage?
        // 商店版不用官方标志，用宠物像素小图
        if let p = e.provider { icon = menuIcon(p, size: 12) }
        if icon != nil {
        } else if let s = e.symbol {
            icon = NSImage(systemSymbolName: s, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))
        }
        if let icon {
            let att = NSTextAttachment()
            att.image = icon
            att.bounds = CGRect(x: 0, y: -2, width: icon.size.width, height: icon.size.height)
            out.append(NSAttributedString(attachment: att))
            out.append(NSAttributedString(string: " "))
        }
        out.append(NSAttributedString(string: e.text, attributes: [.font: font]))
        return out
    }

    /// 轮播时宽度固定为最长那条，切换时菜单栏其他图标不会被挤来挤去
    private func fixedLength() -> CGFloat {
        guard shownMode == .ticker, !model.tickerEntries.isEmpty else { return NSStatusItem.variableLength }
        // 文字没变就用上次量好的宽度（量宽度要排版每一条，开销不小）
        let key = model.tickerEntries.map(\.text).joined(separator: "|") + (showsPet ? "+pet" : "")
        if key == lengthKey { return lengthCache }
        let w = model.tickerEntries.map { attributed($0).size().width }.max() ?? 0
        lengthKey = key
        lengthCache = min(170, ceil(w) + (showsPet ? 24 : 0) + 10)   // 24 = 小克头像的位置
        return lengthCache
    }
    private var lengthKey = ""
    private var lengthCache: CGFloat = NSStatusItem.variableLength

    private func advanceTicker() {
        guard shownMode == .ticker, model.tickerEntries.count > 1, let b = item.button else { return }
        tickerIndex = (tickerIndex + 1) % model.tickerEntries.count
        // 向上滚动切换
        let tr = CATransition()
        tr.type = .push
        tr.subtype = .fromTop
        tr.duration = 0.35
        tr.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        b.layer?.add(tr, forKey: "ticker")
        updateButton()
    }

    /// 宠物在干活时菜单栏图标两帧交替（每 0.45 秒），不干活就停计时器
    private func updateAnimation() {
        if petBusy, animTimer == nil {
            animTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.frame = (self.frame + 1) % 2
                    self.updateImage()
                }
            }
        } else if !petBusy, let t = animTimer {
            t.invalidate(); animTimer = nil; frame = 0
        }
    }

    @objc private func clicked(_ sender: NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseUp {
            let m = NSMenu()
            m.addItem(withTitle: L("立即刷新"), action: #selector(refresh), keyEquivalent: "r").target = self
            let pet = m.addItem(withTitle: model.floatingPet ? L("隐藏桌面宠物") : L("显示桌面宠物"), action: #selector(togglePet), keyEquivalent: "")
            pet.target = self
            let songs = NSMenu()
            songs.addItem(withTitle: L("随手扫一段 🎸"), action: #selector(guitar), keyEquivalent: "").target = self
            songs.addItem(.separator())
            for song in Song.all {
                let it = songs.addItem(withTitle: song.title, action: #selector(playSong(_:)), keyEquivalent: "")
                it.target = self
                it.representedObject = song.id
                it.state = model.nowPlaying?.song == song ? .on : .off
            }
            if model.nowPlaying != nil {
                songs.addItem(.separator())
                songs.addItem(withTitle: L("停止演奏"), action: #selector(stopSong), keyEquivalent: "").target = self
            }
            let songItem = m.addItem(withTitle: L("弹一首歌"), action: nil, keyEquivalent: "")
            m.setSubmenu(songs, for: songItem)
            m.addItem(.separator())
            #if XIAOKE_PRIVATE && !APPSTORE
            m.addItem(withTitle: L("小克快传…"), action: #selector(openDrop), keyEquivalent: "").target = self
            #endif
            let shot = m.addItem(withTitle: L("截图并批注"), action: #selector(screenshot), keyEquivalent: "")
            shot.target = self
            if let p = ShotHotkey.shared.registered { shot.keyEquivalent = p.menuKey; shot.keyEquivalentModifierMask = p.menuModifiers }
            m.addItem(.separator())
            m.addItem(withTitle: L("退出小克额度栏"), action: #selector(quit), keyEquivalent: "q").target = self
            item.menu = m
            item.button?.performClick(nil)
            item.menu = nil
            return
        }
        togglePopover()
    }

    #if XIAOKE_PRIVATE && !APPSTORE
    @objc func openDrop() {
        if popover.isShown { popover.performClose(nil) }
        DropWindowController.shared.show()
    }
    #endif

    @objc private func screenshot() {
        // 等菜单收起来再截，不然菜单会被截进去
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { ShotController.shared.start() }
    }

    /// 已经开着时再从「应用程序」、程序坞或聚焦搜索点开：没有窗口可显示，直接弹出面板，不然看起来像点了没反应
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !popover.isShown { togglePopover() }
        return false
    }

    private func togglePopover() {
        guard let b = item.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            attachContent()
            popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
            NSApp.activate(ignoringOtherApps: true)
            model.popoverOpened()
        }
    }

    /// 面板内容只在打开时存在：里面有不少动画，关着还挂在那里会一直耗 CPU
    private func attachContent() {
        guard popover.contentViewController == nil else { return }
        let host = NSHostingController(rootView: RootView().environment(model))
        host.view.frame = NSRect(x: 0, y: 0, width: 420, height: 680)
        popover.contentViewController = host
    }

    func popoverDidClose(_ notification: Notification) {
        popover.contentViewController = nil
        model.popoverClosed()
    }

    @objc private func refresh() { Task { await model.refreshAll(); await model.rescan() } }
    @objc private func togglePet() { model.floatingPet.toggle() }
    @objc private func guitar() { model.perform(.guitar, seconds: 9); if !model.floatingPet { model.floatingPet = true } }
    @objc private func playSong(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, let song = Song.all.first(where: { $0.id == id }) else { return }
        model.play(song)
        if !model.floatingPet { model.floatingPet = true }
    }
    @objc private func stopSong() { model.stopSong() }
    @objc private func quit() { NSApp.terminate(nil) }
}
