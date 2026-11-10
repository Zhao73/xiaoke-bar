import SwiftUI

/// 一次截图从框选到完成的全部状态。每块屏幕一个覆盖窗口，共用这一个对象；选区只在其中一块屏幕上。
@MainActor @Observable
final class ShotSession {
    struct Screen: Identifiable {
        let id: CGDirectDisplayID
        let frame: CGRect           // 系统坐标（Cocoa，左下角原点），覆盖窗口就放在这里
        let image: CGImage          // 按下快捷键那一刻的画面
        let scale: CGFloat          // 截图像素 ÷ 屏幕点
        let windows: [ShotWindow]   // 屏幕上各个窗口（本地坐标，从前到后），鼠标悬停时自动框出
        var bounds: CGRect { CGRect(origin: .zero, size: frame.size) }
    }

    enum Phase { case choosing, editing }
    enum Finish { case copy, save, send(LiveSession), cancel }

    struct TextEdit: Equatable { var markID: UUID?; var origin: CGPoint; var text: String; var style: ShotStyle }
    struct Composer: Equatable { var commentID: UUID?; var rect: CGRect; var text: String; var whole = false }

    let screens: [Screen]
    let sessions: [LiveSession]               // 「发给会话」能选的、正在运行的会话
    var onFinish: (Finish) -> Void = { _ in }
    /// 点选了某个窗口：由外面单独截这个窗口，截好后调 liftWindow，被别的窗口挡住的部分也是完整的
    var onPickWindow: ((Screen, ShotWindow) -> Void)?

    var phase = Phase.choosing
    var activeScreen: CGDirectDisplayID?
    var selection: CGRect?
    var hoverScreen: CGDirectDisplayID?
    var hoverRect: CGRect?                    // 框选前鼠标下面的窗口
    var hoverComment: UUID?
    var tool: ShotTool?
    var styles: [ShotTool: ShotStyle] = [:]
    var marks: [ShotMark] = []
    var comments: [ShotComment] = []
    var draft: ShotMark?
    var draftComment: CGRect?
    var textEdit: TextEdit?
    var composer: Composer?
    var dragging = false
    var toolbarSize = CGSize(width: 560, height: 40)

    private var undoStack: [([ShotMark], [ShotComment])] = []
    /// 每块屏幕当前的底图（默认就是定格画面；点选窗口后是叠上了完整窗口的版本）
    private(set) var bases: [CGDirectDisplayID: CGImage] = [:]
    private var pickToken = 0
    @ObservationIgnored private var pixelCache: [CGDirectDisplayID: CGImage] = [:]
    private enum DragMode { case newSelection(CGPoint), resize(ShotHandle, CGRect), move(CGRect), draw, comment(CGPoint), badge(UUID), none }
    private var dragMode = DragMode.none
    private var isAdjusting: Bool {
        switch dragMode { case .resize, .move: return true; default: return false }
    }
    private var lastTap: (Date, CGPoint)?

    init(screens: [Screen], sessions: [LiveSession]) {
        self.screens = screens
        self.sessions = sessions
    }

    var active: Screen? { screens.first { $0.id == activeScreen } }
    var isTyping: Bool { textEdit != nil || composer != nil }
    var canUndo: Bool { !undoStack.isEmpty }
    /// 框完自动弹出、还一个字没写的那张批注卡（右键重选时不用先关它）
    var composerIsBlankFirst: Bool {
        guard let c = composer else { return false }
        return c.whole && c.commentID == nil && c.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func style(for t: ShotTool) -> ShotStyle { styles[t] ?? ShotStyle() }
    func setStyle(_ s: ShotStyle, for t: ShotTool) { styles[t] = s }

    // MARK: 鼠标

    func hover(_ p: CGPoint?, on screen: Screen) {
        guard let p else { if hoverScreen == screen.id { hoverRect = nil; hoverComment = nil }; return }
        hoverScreen = screen.id
        if phase == .choosing {
            hoverRect = screen.windows.first { $0.rect.contains(p) }?.rect.intersection(screen.bounds) ?? screen.bounds
        } else if screen.id == activeScreen {
            hoverComment = commentAt(p)?.id
        }
    }

    /// 当前位置该显示什么光标
    func cursor(at p: CGPoint, on screen: Screen) -> NSCursor {
        guard phase == .editing, screen.id == activeScreen, let s = selection else { return .crosshair }
        if hoverComment != nil { return .pointingHand }
        if textEdit == nil, let h = ShotGeometry.handle(at: p, in: s) {
            switch h {
            case .left, .right: return .resizeLeftRight
            case .top, .bottom: return .resizeUpDown
            default: return .crosshair
            }
        }
        if tool == nil { return s.contains(p) ? .openHand : .arrow }
        if tool == .text { return s.contains(p) ? .iBeam : .arrow }
        return s.contains(p) ? .crosshair : .arrow
    }

    func dragBegan(_ p: CGPoint, on screen: Screen) {
        dragging = true
        commitText()
        defer {
            // 点别处 = 放弃这条还没写完的批注（和 Codex 一样不会丢已保存的）；只是拖边角调选区时，整张图那条留着
            if composer != nil, !(composer?.whole == true && isAdjusting) { composer = nil }
        }
        switch phase {
        case .choosing:
            dragMode = .newSelection(p)
        case .editing:
            guard screen.id == activeScreen, let s = selection else { dragMode = .none; return }
            if let hit = commentAt(p) {
                dragMode = .badge(hit.id)       // 点编号圆标 = 打开这条批注，用什么工具都一样
            } else if let h = ShotGeometry.handle(at: p, in: s) {
                dragMode = .resize(h, s)        // 边角用什么工具都能拖（默认工具就是批注，不能让它挡住调选区）
            } else if let t = tool {
                guard s.insetBy(dx: -2, dy: -2).contains(p) else { dragMode = .none; return }
                let q = ShotGeometry.clamp(p, to: s)
                switch t {
                case .comment:
                    dragMode = .comment(q)
                case .text:
                    dragMode = .none
                default:
                    draft = ShotMark(tool: t, points: [q, q], style: style(for: t))
                    dragMode = .draw
                }
            } else if s.contains(p) {
                dragMode = .move(s)
            } else {
                dragMode = .none
            }
        }
    }

    func dragChanged(_ p: CGPoint, start: CGPoint, on screen: Screen) {
        switch dragMode {
        case .newSelection(let a):
            guard hypot(p.x - a.x, p.y - a.y) > 4 else { return }
            activeScreen = screen.id
            selection = ShotGeometry.rect(ShotGeometry.clamp(a, to: screen.bounds), ShotGeometry.clamp(p, to: screen.bounds))
            hoverRect = nil
        case .resize(let h, let r0):
            selection = ShotGeometry.resize(r0, handle: h, to: p, bounds: screen.bounds)
            followSelection()
        case .move(let r0):
            selection = ShotGeometry.move(r0, by: CGSize(width: p.x - start.x, height: p.y - start.y), bounds: screen.bounds)
            followSelection()
        case .draw:
            guard var d = draft, let s = selection else { return }
            let q = ShotGeometry.clamp(p, to: s)
            if d.tool == .pen || d.tool == .mosaic {
                if let last = d.points.last, hypot(last.x - q.x, last.y - q.y) < 1.5 { return }
                d.points.append(q)
            } else {
                d.points = [d.points[0], q]
            }
            draft = d
        case .comment(let a):
            guard let s = selection else { return }
            let q = ShotGeometry.clamp(p, to: s)
            draftComment = hypot(q.x - a.x, q.y - a.y) > 6 ? ShotGeometry.rect(a, q) : nil
        case .badge, .none:
            break
        }
    }

    func dragEnded(_ p: CGPoint, start: CGPoint, on screen: Screen) {
        defer { dragging = false; dragMode = .none }
        let moved = hypot(p.x - start.x, p.y - start.y) > 4
        switch dragMode {
        case .newSelection:
            if selection == nil || !moved {
                // 只是点了一下：选中鼠标下面那个窗口（没有窗口就是整块屏幕）
                activeScreen = screen.id
                if let w = screen.windows.first(where: { $0.rect.contains(p) }) {
                    selection = w.rect.intersection(screen.bounds)
                    pickToken += 1
                    onPickWindow?(screen, w)
                } else {
                    selection = screen.bounds
                }
            }
            if let s = selection, s.width >= 4, s.height >= 4 {
                phase = .editing; hoverRect = nil
                // 和 Codex 一样「定位置」和「写评论」是同一下：框好立刻弹批注卡（说整张图），
                // 默认工具也是批注，想指具体地方直接在图上点一下或拖个框，不用再去点工具
                tool = .comment
                composer = Composer(commentID: nil, rect: s, text: "", whole: true)
            } else { selection = nil }
        case .resize, .move:
            if !moved, isDoubleTap(p) { onFinish(.copy) }
        case .draw:
            if let d = draft, d.isMeaningful { pushUndo(); marks.append(d) }
            draft = nil
        case .comment(let a):
            let r = draftComment ?? CGRect(origin: a, size: .zero)
            composer = Composer(commentID: nil, rect: r, text: "")
            draftComment = nil
        case .badge(let id):
            if !moved, let c = comments.first(where: { $0.id == id }) { composer = Composer(commentID: c.id, rect: c.rect, text: c.text, whole: c.whole) }
        case .none:
            if phase == .editing, tool == .text, screen.id == activeScreen, let s = selection, s.contains(p), !moved {
                if let hit = marks.last(where: { $0.tool == .text && textBounds($0).contains(p) }) {
                    textEdit = TextEdit(markID: hit.id, origin: hit.points[0], text: hit.text, style: hit.style)
                } else {
                    textEdit = TextEdit(markID: nil, origin: p, text: "", style: style(for: .text))
                }
            }
        }
    }

    func commentAt(_ p: CGPoint) -> ShotComment? {
        comments.last { hypot($0.badgeCenter.x - p.x, $0.badgeCenter.y - p.y) <= 13 }
    }

    private func isDoubleTap(_ p: CGPoint) -> Bool {
        defer { lastTap = (Date(), p) }
        guard let (t, q) = lastTap else { return false }
        return Date().timeIntervalSince(t) < 0.35 && hypot(q.x - p.x, q.y - p.y) < 6
    }

    /// 文字大致占的范围（点到已有文字上可以再编辑）
    func textBounds(_ m: ShotMark) -> CGRect {
        let lines = m.text.split(separator: "\n", omittingEmptySubsequences: false)
        let longest = lines.map(\.count).max() ?? 1
        let w = CGFloat(max(longest, 1)) * m.style.fontSize * 0.62 + 8
        let h = CGFloat(max(lines.count, 1)) * m.style.fontSize * 1.25 + 4
        return CGRect(origin: m.points[0], size: CGSize(width: w, height: h))
    }

    // MARK: 文字和批注

    func commitText() {
        guard let e = textEdit else { return }
        textEdit = nil
        let text = e.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let id = e.markID, let i = marks.firstIndex(where: { $0.id == id }) {
            pushUndo()
            if text.isEmpty { marks.remove(at: i) } else { marks[i].text = text; marks[i].style = e.style }
        } else if !text.isEmpty {
            pushUndo()
            marks.append(ShotMark(tool: .text, points: [e.origin], style: e.style, text: text))
        }
    }

    func saveComposer() {
        guard let c = composer else { return }
        composer = nil
        let text = c.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let id = c.commentID, let i = comments.firstIndex(where: { $0.id == id }) {
            pushUndo()
            comments[i].text = text
        } else if !text.isEmpty {               // 新的一条什么都没写就当没加
            pushUndo()
            comments.append(ShotComment(rect: c.rect, text: text, whole: c.whole))
        }
    }

    /// 批注卡里按回车：写了字就保存；框完弹出的那张一个字没写就回车 = 不想批注，直接完成（和微信回车一样）
    func submitComposer() {
        guard let c = composer else { return }
        if composerIsBlankFirst {
            composer = nil
            onFinish(.copy)
        } else {
            saveComposer()
        }
    }

    /// 选区调了大小/位置：说整张图的那条批注跟着走
    private func followSelection() {
        guard let s = selection else { return }
        for i in comments.indices where comments[i].whole { comments[i].rect = s }
        if composer?.whole == true { composer?.rect = s }
    }

    func deleteComment(_ id: UUID) {
        guard let i = comments.firstIndex(where: { $0.id == id }) else { return }
        pushUndo()
        comments.remove(at: i)
        if composer?.commentID == id { composer = nil }
    }

    func commentNumber(_ id: UUID?) -> Int {
        guard let id, let i = comments.firstIndex(where: { $0.id == id }) else { return comments.count + 1 }
        return i + 1
    }

    // MARK: 撤销 / 重选

    private func pushUndo() {
        undoStack.append((marks, comments))
        if undoStack.count > 80 { undoStack.removeFirst() }
    }

    func undo() {
        if textEdit != nil { textEdit = nil; return }
        if composer != nil { composer = nil; return }
        guard let (m, c) = undoStack.popLast() else { return }
        marks = m; comments = c
    }

    /// 右键：编辑中回到重新框选（画的东西清掉），框选阶段直接退出
    func back() {
        if textEdit != nil || (composer != nil && !composerIsBlankFirst) { textEdit = nil; composer = nil; return }
        composer = nil
        if phase == .editing {
            phase = .choosing; selection = nil; activeScreen = nil; tool = nil
            marks = []; comments = []; undoStack = []
            bases = [:]; pixelCache = [:]; pickToken += 1
        } else {
            onFinish(.cancel)
        }
    }

    // MARK: 底图

    func base(_ s: Screen) -> CGImage { bases[s.id] ?? s.image }

    /// 当前这次点选的编号：异步截窗口回来时用来判断用户是不是已经改主意了
    var currentPick: Int { pickToken }

    /// 把单独截到的完整窗口叠到定格画面上它原来的位置（只在用户还停留在这次点选时）
    func liftWindow(_ win: CGImage, window: ShotWindow, on s: Screen, pick: Int) {
        guard pick == pickToken, phase == .editing, activeScreen == s.id else { return }
        let w = s.image.width, h = s.image.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.interpolationQuality = .high
        ctx.draw(s.image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let r = window.rect
        ctx.draw(win, in: CGRect(x: r.minX * s.scale, y: CGFloat(h) - r.maxY * s.scale, width: r.width * s.scale, height: r.height * s.scale))
        guard let out = ctx.makeImage() else { return }
        bases[s.id] = out
        pixelCache[s.id] = nil
    }

    // MARK: 马赛克

    /// 整块屏幕的马赛克版本，涂到哪里就露出哪里。第一次用到时才算。
    /// 先缩小（每格取平均色）再不插值放大成方块；CIPixellate 只取格子中心一个点，细字会被「采样」没了
    func pixelated(_ s: Screen) -> CGImage? {
        if let c = pixelCache[s.id] { return c }
        let cell = max(8, Int(11 * s.scale))
        let img = base(s)
        let w = img.width, h = img.height
        let sw = max(1, w / cell), sh = max(1, h / cell)
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let info = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let small = CGContext(data: nil, width: sw, height: sh, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: info) else { return nil }
        small.interpolationQuality = .high
        small.draw(img, in: CGRect(x: 0, y: 0, width: sw, height: sh))
        guard let tiny = small.makeImage(),
              let big = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: info) else { return nil }
        big.interpolationQuality = .none
        big.draw(tiny, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let out = big.makeImage() else { return nil }
        pixelCache[s.id] = out
        return out
    }
}
