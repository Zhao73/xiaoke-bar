import SwiftUI

/// 一块屏幕上的截图覆盖层：定格画面 + 变暗遮罩 + 选区 + 工具栏 + 批注输入框
struct ShotCanvas: View {
    @Bindable var session: ShotSession
    let screen: ShotSession.Screen
    @State private var dragStart: CGPoint?

    private var size: CGSize { screen.frame.size }
    private var isActive: Bool { session.activeScreen == screen.id }
    private var selection: CGRect? { isActive ? session.selection : nil }

    /// 遮罩上挖的洞：编辑时是选区，框选前是鼠标下面的窗口
    private var hole: CGRect? {
        if let s = selection { return s }
        if session.phase == .choosing, session.hoverScreen == screen.id, !session.dragging { return session.hoverRect }
        return nil
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Image(decorative: session.base(screen), scale: screen.scale)
                .resizable().interpolation(.high)
                .frame(width: size.width, height: size.height)
                .allowsHitTesting(false)

            if let s = selection { marks(clip: s) }

            HoleMask(hole: hole)
                .fill(Color.black.opacity(0.45), style: FillStyle(eoFill: true))
                .animation(.easeOut(duration: 0.12), value: hole)
                .allowsHitTesting(false)

            if let h = hole {
                Rectangle().path(in: h).stroke(ShotGeometry.frame, lineWidth: selection == nil ? 2.5 : 1.5)
                    .animation(.easeOut(duration: 0.12), value: h)
                    .allowsHitTesting(false)
                sizeLabel(h)
            }

            // 收鼠标的底层：拖动框选 / 调整 / 画画都在这里
            Color.clear
                .contentShape(Rectangle())
                .gesture(drag)
                .onContinuousHover(coordinateSpace: .local) { phase in
                    switch phase {
                    case .active(let p):
                        session.hover(p, on: screen)
                        session.cursor(at: p, on: screen).set()
                    case .ended:
                        session.hover(nil, on: screen)
                    }
                }

            if let s = selection, session.phase == .editing {
                if session.textEdit == nil, !session.dragging { handles(s) }
                if let e = session.textEdit { ShotTextEditor(session: session, edit: e) }
                if let id = session.hoverComment, session.composer == nil, !session.dragging,
                   let c = session.comments.first(where: { $0.id == id }) { hoverCard(c) }
                if let c = session.composer { ShotComposer(session: session, composer: c, bounds: screen.bounds) }
                if !session.dragging { toolbar(s) }
            }
        }
        .frame(width: size.width, height: size.height)
        .environment(\.colorScheme, .dark)
    }

    // MARK: 画上去的东西

    private func marks(clip s: CGRect) -> some View {
        let all = session.marks + (session.draft.map { [$0] } ?? [])
        let needsPix = all.contains { $0.tool == .mosaic }
        return ShotMarksLayer(marks: all, comments: session.comments, draftComment: session.draftComment,
                              pixelated: needsPix ? session.pixelated(screen) : nil, screenSize: size,
                              hiddenTextID: session.textEdit?.markID)
            .mask(alignment: .topLeading) {
                Rectangle().frame(width: s.width, height: s.height).offset(x: s.minX, y: s.minY)
            }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { v in
                if dragStart == nil {
                    dragStart = v.startLocation
                    session.dragBegan(v.startLocation, on: screen)
                }
                session.dragChanged(v.location, start: v.startLocation, on: screen)
            }
            .onEnded { v in
                if dragStart == nil { session.dragBegan(v.startLocation, on: screen) }
                session.dragEnded(v.location, start: v.startLocation, on: screen)
                dragStart = nil
            }
    }

    // MARK: 选区装饰

    private func handles(_ s: CGRect) -> some View {
        ForEach(ShotHandle.allCases, id: \.self) { h in
            let p = h.point(in: s)
            Circle().fill(.white).frame(width: 8, height: 8)
                .overlay(Circle().stroke(ShotGeometry.frame, lineWidth: 1.5))
                .position(p)
                .allowsHitTesting(false)
        }
    }

    private func sizeLabel(_ r: CGRect) -> some View {
        let (w, h) = ShotGeometry.pixelSize(r, scale: screen.scale)
        let above = r.minY >= 26
        return Text(verbatim: "\(w) × \(h)")
            .font(.system(size: 11, weight: .medium, design: .rounded)).monospacedDigit()
            .foregroundStyle(.white)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 5))
            .fixedSize()
            .offset(x: max(0, min(r.minX, size.width - 110)), y: above ? r.minY - 24 : r.minY + 6)
            .allowsHitTesting(false)
    }

    private func hoverCard(_ c: ShotComment) -> some View {
        let n = session.commentNumber(c.id)
        let a = CGRect(origin: c.badgeCenter, size: .zero).insetBy(dx: -12, dy: -12)
        let o = ShotGeometry.popoverOrigin(anchor: a, size: CGSize(width: 240, height: 60), bounds: screen.bounds, gap: 6)
        return HStack(alignment: .top, spacing: 7) {
            ShotBadge(number: n, size: 18)
            VStack(alignment: .leading, spacing: 3) {
                Text(c.text.isEmpty ? L("（没写评论）") : c.text).font(.system(size: 12)).lineLimit(4)
                Text(L("点一下编辑")).font(.system(size: 10)).foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .frame(width: 240, alignment: .leading)
        .background(ShotChrome.panel, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.white.opacity(0.12)))
        .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
        .offset(x: o.x, y: o.y)
        .allowsHitTesting(false)
    }

    // MARK: 工具栏

    private func toolbar(_ s: CGRect) -> some View {
        let o = ShotGeometry.toolbarOrigin(selection: s, size: session.toolbarSize, bounds: screen.bounds)
        return ShotToolbar(session: session)
            .fixedSize()
            .onGeometryChange(for: CGSize.self) { $0.size } action: { session.toolbarSize = $0 }
            .offset(x: o.x, y: o.y)
            .transition(.opacity)
    }
}

/// 截图界面统一用的深色面板（放在任何截图上都清楚）
enum ShotChrome {
    static let panel = Color(white: 0.13).opacity(0.96)
    static let icon = Color.white.opacity(0.86)
}

/// 整块屏幕挖掉一个洞的遮罩；洞移动时有过渡动画
struct HoleMask: Shape {
    var hole: CGRect?

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>> {
        get {
            let h = hole ?? .zero
            return AnimatablePair(AnimatablePair(h.minX, h.minY), AnimatablePair(h.width, h.height))
        }
        set {
            guard hole != nil else { return }
            hole = CGRect(x: newValue.first.first, y: newValue.first.second, width: newValue.second.first, height: newValue.second.second)
        }
    }

    func path(in r: CGRect) -> Path {
        var p = Path(r)
        if let h = hole, h.width > 0, h.height > 0 { p.addRect(h) }
        return p
    }
}

// MARK: - 工具栏

struct ShotToolbar: View {
    @Bindable var session: ShotSession

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            HStack(spacing: 2) {
                ForEach(ShotTool.drawing) { t in toolButton(t) }
                divider
                commentButton
                divider
                iconButton("arrow.uturn.backward", L("撤销（⌘Z）"), enabled: session.canUndo || session.isTyping) { session.undo() }
                iconButton("square.and.arrow.down", Sandbox.isOn ? L("保存…（⌘S）") : L("保存到桌面（⌘S）")) { finish(.save) }
                sendMenu
                iconButton("xmark", L("取消（Esc）")) { finish(.cancel) }
                Button { finish(.copy) } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark").font(.system(size: 12, weight: .bold))
                        Text(L("完成")).font(.system(size: 12.5, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11).frame(height: 28)
                    .background(ShotGeometry.frame, in: RoundedRectangle(cornerRadius: 7))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L("复制到剪贴板（⏎ 或双击选区）"))
                .padding(.leading, 4)
            }
            .padding(5)
            .background(ShotChrome.panel, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(.white.opacity(0.1)))
            .shadow(color: .black.opacity(0.4), radius: 12, y: 5)

            if let t = session.tool, t != .comment { ShotStyleBar(session: session, tool: t) }
            if session.tool == .comment, session.comments.isEmpty, session.composer == nil {
                Text(L("点一下或拖一个框，写下要改的地方"))
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.85))
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(ShotGeometry.comment.opacity(0.9), in: Capsule())
            }
        }
        .onHover { inside in if inside { NSCursor.arrow.set() } }
    }

    private func finish(_ f: ShotSession.Finish) {
        session.commitText()
        if session.composer?.text.isEmpty == false { session.saveComposer() } else { session.composer = nil }
        session.onFinish(f)
    }

    private var divider: some View {
        Rectangle().fill(.white.opacity(0.14)).frame(width: 1, height: 18).padding(.horizontal, 4)
    }

    private func select(_ t: ShotTool) {
        session.commitText()
        withAnimation(.snappy(duration: 0.18)) { session.tool = session.tool == t ? nil : t }
    }

    private func toolButton(_ t: ShotTool) -> some View {
        let on = session.tool == t
        return Button { select(t) } label: {
            Image(systemName: t.icon)
                .font(.system(size: 14, weight: .medium))
                // 选中时图标染成当前颜色，一眼看出接下来画什么颜色
                .foregroundStyle(on ? (t.hasColor && session.style(for: t).color != 5 ? session.style(for: t).swiftColor : .white) : ShotChrome.icon)
                .frame(width: 30, height: 28)
                .background(on ? Color.white.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(t.title)
    }

    private var commentButton: some View {
        let on = session.tool == .comment
        return Button { select(.comment) } label: {
            HStack(spacing: 5) {
                Image(systemName: on ? "text.bubble.fill" : "text.bubble").font(.system(size: 13.5, weight: .medium))
                Text(L("批注")).font(.system(size: 12, weight: .medium))
                if !session.comments.isEmpty {
                    Text("\(session.comments.count)")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(on ? ShotGeometry.comment : .white)
                        .padding(.horizontal, 5).frame(minWidth: 16, minHeight: 16)
                        .background(on ? Color.white : ShotGeometry.comment, in: Capsule())
                }
            }
            .fixedSize()
            .foregroundStyle(on ? .white : ShotChrome.icon)
            .padding(.horizontal, 8).frame(height: 28)
            .background(on ? ShotGeometry.comment : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(L("批注：点一下或拖一个框，写下要改的地方，发给 AI 时一条条带上"))
    }

    private func iconButton(_ icon: String, _ help: String, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 14, weight: .medium))
                .foregroundStyle(ShotChrome.icon.opacity(enabled ? 1 : 0.35))
                .frame(width: 30, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(help)
    }

    private var sendMenu: some View {
        Menu {
            if session.sessions.isEmpty {
                Text(L("现在没有正在运行的 AI 会话"))
            } else {
                Section(L("发给正在运行的会话")) {
                    ForEach(session.sessions) { s in
                        Button { finish(.send(s)) } label: {
                            Text("\(s.provider.name) · \(ShotToolbar.label(s))")
                        }
                    }
                }
            }
        } label: {
            Image(systemName: "paperplane").font(.system(size: 14, weight: .medium))
                .foregroundStyle(ShotChrome.icon)
                .frame(width: 30, height: 28)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(L("发给 AI 会话：切到那个终端，⌘V 粘贴就带上截图和每条批注"))
    }

    static func label(_ s: LiveSession) -> String {
        let folder = s.cwd.map { ($0 as NSString).lastPathComponent } ?? "-"
        if let n = s.name, !n.isEmpty, n != folder { return "\(n) · \(folder)" }
        return folder
    }
}

/// 颜色和粗细
struct ShotStyleBar: View {
    @Bindable var session: ShotSession
    var tool: ShotTool

    var body: some View {
        let st = session.style(for: tool)
        HStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { i in
                Button { var s = st; s.size = i; session.setStyle(s, for: tool) } label: {
                    Group {
                        if tool == .text {
                            Text("A").font(.system(size: [11, 14, 18][i], weight: .semibold))
                        } else {
                            Circle().frame(width: [5, 8, 12][i], height: [5, 8, 12][i])
                        }
                    }
                    .foregroundStyle(st.size == i ? .white : .white.opacity(0.5))
                    .frame(width: 26, height: 24)
                    .background(st.size == i ? Color.white.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 5))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if tool.hasColor {
                Rectangle().fill(.white.opacity(0.14)).frame(width: 1, height: 16).padding(.horizontal, 4)
                ForEach(ShotStyle.colors.indices, id: \.self) { i in
                    Button { var s = st; s.color = i; session.setStyle(s, for: tool) } label: {
                        Circle().fill(ShotStyle.colors[i]).frame(width: 16, height: 16)
                            .overlay(Circle().stroke(.white.opacity(st.color == i ? 1 : 0.25), lineWidth: st.color == i ? 2 : 1))
                            .padding(3)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(5)
        .background(ShotChrome.panel, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(.white.opacity(0.1)))
        .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
    }
}

// MARK: - 批注输入框（参考 Codex 画布：编号 + 「描述更改或提出问题」）

struct ShotComposer: View {
    @Bindable var session: ShotSession
    var composer: ShotSession.Composer
    var bounds: CGRect
    @FocusState private var focused: Bool
    @State private var measured = CGSize(width: 290, height: 140)

    var body: some View {
        let n = session.commentNumber(composer.commentID)
        let isNew = composer.commentID == nil
        let empty = composer.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let anchor = composer.rect.width < 4 ? composer.rect.insetBy(dx: -12, dy: -12) : composer.rect
        let o = ShotGeometry.popoverOrigin(anchor: anchor, size: measured, bounds: bounds)
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                ShotBadge(number: n, size: 20)
                Text(isNew ? (composer.whole ? L("这张图想改什么？") : L("添加批注")) : L("编辑批注 %d", n))
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer(minLength: 0)
                if let id = composer.commentID {
                    Button { session.deleteComment(id) } label: { Image(systemName: "trash").font(.system(size: 12)) }
                        .buttonStyle(.plain).foregroundStyle(.secondary).help(L("删掉这条批注"))
                }
            }
            TextField(L("描述要改的地方，或者问个问题"), text: Binding(
                get: { session.composer?.text ?? "" },
                set: { session.composer?.text = $0 }), axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .lineLimit(2...7)
                .focused($focused)
                .onSubmit { session.submitComposer() }
                .padding(8)
                .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(ShotGeometry.comment.opacity(focused ? 0.8 : 0.25)))
            if isNew, composer.whole {
                Label(L("要指具体地方，直接在图上点一下或拖个框"), systemImage: "cursorarrow.click")
                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Text(isNew && composer.whole && empty ? L("⏎ 不写直接完成") : L("⏎ 保存 · ⌥⏎ 换行"))
                    .font(.system(size: 10)).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button(L("取消")) { session.composer = nil }
                    .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(.secondary)
                Button { session.saveComposer() } label: {
                    Text(isNew ? L("添加") : L("保存修改")).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 12).frame(height: 26)
                        .background(ShotGeometry.comment.opacity(isNew && empty ? 0.4 : 1), in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .disabled(isNew && empty)
            }
        }
        .padding(12)
        .frame(width: 290)
        .background(ShotChrome.panel, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(0.12)))
        .shadow(color: .black.opacity(0.45), radius: 16, y: 6)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { measured = $0 }
        .offset(x: o.x, y: o.y)
        .onHover { inside in if inside { NSCursor.arrow.set() } }
        .onAppear { DispatchQueue.main.async { focused = true } }
        .transition(.scale(scale: 0.96, anchor: .topLeading).combined(with: .opacity))
    }
}

// MARK: - 文字工具的输入框

struct ShotTextEditor: View {
    @Bindable var session: ShotSession
    var edit: ShotSession.TextEdit
    @FocusState private var focused: Bool

    var body: some View {
        TextField("", text: Binding(get: { session.textEdit?.text ?? "" }, set: { session.textEdit?.text = $0 }), axis: .vertical)
            .textFieldStyle(.plain)
            .font(.system(size: edit.style.fontSize, weight: .semibold))
            .foregroundStyle(edit.style.swiftColor)
            .focused($focused)
            .onSubmit { session.commitText() }
            .frame(minWidth: 80, maxWidth: 460, alignment: .leading)
            .fixedSize(horizontal: true, vertical: true)
            .padding(.horizontal, 4).padding(.vertical, 2)
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(.white.opacity(0.8), style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
            .offset(x: edit.origin.x, y: edit.origin.y)
            .onAppear { DispatchQueue.main.async { focused = true } }
    }
}
