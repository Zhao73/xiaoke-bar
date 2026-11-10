import SwiftUI
import AppKit

/// 截图功能的检查模式：XiaokeBar --shot-demo <输出目录>
/// 用一张假桌面（不截真屏幕）把框选、批注、工具栏、导出结果各渲染成 PNG，用来检查界面。
/// XIAOKE_SHOT_FAKE=1 启动时，真正按快捷键也会用这张假桌面，方便自动化测试操作流程。
@MainActor
enum ShotDemo {
    /// 假桌面上两个窗口的位置（本地坐标）
    static func fakeWindows(size: CGSize) -> [CGRect] {
        [CGRect(x: size.width * 0.1, y: size.height * 0.12, width: size.width * 0.52, height: size.height * 0.64),
         CGRect(x: size.width * 0.66, y: size.height * 0.3, width: size.width * 0.28, height: size.height * 0.44)]
    }

    static func fakeDesktop(size: CGSize, scale: CGFloat) -> CGImage {
        let w = fakeWindows(size: size)
        let view = ZStack(alignment: .topLeading) {
            LinearGradient(colors: [Color(red: 0.16, green: 0.2, blue: 0.42), Color(red: 0.46, green: 0.28, blue: 0.52), Color(red: 0.93, green: 0.6, blue: 0.5)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            fakeAppWindow.frame(width: w[0].width, height: w[0].height).offset(x: w[0].minX, y: w[0].minY)
            fakeTerminal.frame(width: w[1].width, height: w[1].height).offset(x: w[1].minX, y: w[1].minY)
            HStack(spacing: 14) {
                Text("Finder").fontWeight(.bold); Text("文件"); Text("编辑"); Text("显示"); Spacer(); Text("10月21日 周三 20:15")
            }
            .font(.system(size: 13)).foregroundStyle(.white).padding(.horizontal, 16)
            .frame(width: size.width, height: 26).background(.black.opacity(0.25))
        }
        .frame(width: size.width, height: size.height)
        .environment(\.colorScheme, .light)
        let r = ImageRenderer(content: view)
        r.scale = scale
        return r.cgImage!
    }

    private static var fakeAppWindow: some View {
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                ForEach([Color.red, .yellow, .green], id: \.self) { c in Circle().fill(c.opacity(0.85)).frame(width: 12, height: 12) }
                Spacer()
                Text("订单管理 — 后台").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 14).frame(height: 38).background(Color(white: 0.95))
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(["概览", "订单", "客户", "商品", "设置"], id: \.self) { t in
                        Text(t).font(.system(size: 13)).foregroundStyle(t == "订单" ? .white : .primary)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(t == "订单" ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 6))
                    }
                    Spacer()
                }
                .padding(12).frame(width: 150).background(Color(white: 0.97))
                VStack(alignment: .leading, spacing: 14) {
                    Text("本月订单").font(.system(size: 22, weight: .bold))
                    HStack(spacing: 12) {
                        ForEach([("新订单", "128"), ("待发货", "36"), ("退款", "4")], id: \.0) { k, v in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(k).font(.system(size: 11)).foregroundStyle(.secondary)
                                Text(v).font(.system(size: 24, weight: .semibold, design: .rounded))
                            }
                            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color(white: 0.96), in: RoundedRectangle(cornerRadius: 10))
                        }
                    }
                    ForEach(["#10293  田中 様  ¥12,800  tanaka@example.jp", "#10292  佐藤 様  ¥4,200  sato@example.jp", "#10291  鈴木 様  ¥31,000  suzuki@example.jp"], id: \.self) { t in
                        Text(t).font(.system(size: 12.5, design: .monospaced)).padding(.vertical, 6)
                        Divider()
                    }
                    Spacer()
                    HStack {
                        Spacer()
                        Text("导出 CSV").font(.system(size: 11)).foregroundStyle(Color(white: 0.75))
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(Color(white: 0.92), in: RoundedRectangle(cornerRadius: 6))
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(.white)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 11))
        .shadow(color: .black.opacity(0.35), radius: 22, y: 10)
    }

    private static var fakeTerminal: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                ForEach([Color.red, .yellow, .green], id: \.self) { c in Circle().fill(c.opacity(0.85)).frame(width: 12, height: 12) }
                Spacer()
            }
            .padding(.horizontal, 12).frame(height: 30).background(Color(white: 0.2))
            VStack(alignment: .leading, spacing: 5) {
                Text("~/shop  claude").foregroundStyle(.green)
                Text("> 帮我把订单页的导出按钮改明显一点")
                Text("⏺ 好的，先看一下 OrderList.tsx …").foregroundStyle(.secondary)
            }
            .font(.system(size: 12, design: .monospaced)).foregroundStyle(.white)
            .padding(12)
            Spacer()
        }
        .background(Color(white: 0.1))
        .clipShape(RoundedRectangle(cornerRadius: 11))
        .shadow(color: .black.opacity(0.35), radius: 22, y: 10)
    }

    // MARK: 渲染检查图

    static func run(dir: String) {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let out = URL(fileURLWithPath: dir)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let size = CGSize(width: 1440, height: 900)
        let windows = fakeWindows(size: size)
        let screen = ShotSession.Screen(id: 1, frame: CGRect(origin: .zero, size: size), image: fakeDesktop(size: size, scale: 2),
                                        scale: 2, windows: windows.map { ShotWindow(id: 1, rect: $0) })
        let demoLive = LiveSession(pid: 1, provider: .claude, sessionId: nil, cwd: "/Users/demo/shop", configDir: nil, name: nil,
                                   busy: false, startedAt: nil)
        let s = ShotSession(screens: [screen], sessions: [demoLive])

        // 1. 框选前：鼠标停在窗口上
        s.hover(CGPoint(x: windows[0].midX, y: windows[0].midY), on: screen)
        var steps: [(String, () -> Void)] = [("1-choosing", {})]

        // 1b. 刚点选了窗口：批注卡立刻弹出来
        steps.append(("1b-framed", {
            s.dragBegan(CGPoint(x: windows[0].midX, y: windows[0].midY), on: screen)
            s.dragEnded(CGPoint(x: windows[0].midX, y: windows[0].midY), start: CGPoint(x: windows[0].midX, y: windows[0].midY), on: screen)
        }))
        // 2. 选好窗口，画了几笔，加了两条批注，正在写第三条
        steps.append(("2-comment", {
            s.phase = .editing; s.activeScreen = screen.id; s.selection = windows[0]; s.hoverRect = nil
            let w = windows[0]
            s.marks = [
                ShotMark(tool: .rect, points: [CGPoint(x: w.maxX - 128, y: w.maxY - 52), CGPoint(x: w.maxX - 14, y: w.maxY - 12)], style: ShotStyle(color: 0, size: 1)),
                ShotMark(tool: .arrow, points: [CGPoint(x: w.maxX - 300, y: w.maxY - 150), CGPoint(x: w.maxX - 135, y: w.maxY - 45)], style: ShotStyle(color: 0, size: 1)),
                ShotMark(tool: .text, points: [CGPoint(x: w.maxX - 380, y: w.maxY - 185)], style: ShotStyle(color: 0, size: 1), text: "太浅了看不见"),
                ShotMark(tool: .mosaic, points: stride(from: 0.0, through: 1.0, by: 0.05).map { CGPoint(x: w.minX + 352 + $0 * 120, y: w.minY + 196) }, style: ShotStyle(size: 1)),
                ShotMark(tool: .mosaic, points: stride(from: 0.0, through: 1.0, by: 0.05).map { CGPoint(x: w.minX + 352 + $0 * 120, y: w.minY + 252) }, style: ShotStyle(size: 1)),
            ]
            s.comments = [
                ShotComment(rect: w, text: "整体留白太少，看着很挤", whole: true),
                ShotComment(rect: CGRect(x: w.minX + 170, y: w.minY + 90, width: w.width - 190, height: 76), text: "三个数字卡片太挤，改成横向滚动，每张卡加一个小图标"),
                ShotComment(rect: CGRect(x: w.minX + 75, y: w.minY + 106, width: 0, height: 0), text: "侧边栏选中颜色和品牌色不一致"),
            ]
            s.tool = .comment
            s.composer = .init(commentID: nil, rect: CGRect(x: w.minX + 190, y: w.minY + 330, width: 260, height: 40), text: "订单号点了要能跳到详情页")
        }))
        // 3. 选了矩形工具（显示颜色和粗细），鼠标停在 1 号批注上
        steps.append(("3-tools", {
            s.composer = nil; s.tool = .rect; s.hoverComment = s.comments.first?.id
            s.setStyle(ShotStyle(color: 0, size: 1), for: .rect)
        }))

        func step(_ i: Int) {
            guard i < steps.count else {
                s.composer = nil; s.hoverComment = nil
                for (name, legend) in [("4-export", true), ("5-export-plain", false)] {
                    if let img = ShotExport.render(s, withLegend: legend), let png = ShotExport.png(img) {
                        try? png.write(to: out.appendingPathComponent("\(name).png"))
                        print("\(name).png \(img.width)×\(img.height)")
                    }
                }
                print(ShotGeometry.promptText(path: "/tmp/shot.png", comments: s.comments, selection: s.selection ?? .zero, scale: 2))
                exit(0)
            }
            steps[i].1()
            let host = NSHostingView(rootView: ShotCanvas(session: s, screen: screen))
            host.sizingOptions = []
            host.frame = CGRect(origin: .zero, size: size)
            let win = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            win.contentView = host
            win.setFrameOrigin(NSPoint(x: -5000, y: -5000))
            win.orderFrontRegardless()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                host.layoutSubtreeIfNeeded()
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("\(steps[i].0).png"))
                }
                win.orderOut(nil)
                step(i + 1)
            }
        }
        DispatchQueue.main.async { step(0) }
        // 自己跑事件循环，画完 exit；不让 App 正常启动（菜单栏、通知那些检查模式用不上）
        NSApplication.shared.run()
    }
}
