import SwiftUI

// 截图批注：⌃⌘A 截屏 → 框选（和微信一样）→ 画框/箭头/马赛克/文字 + 编号批注（参考 Codex 画布）→ 复制 / 保存 / 发给会话。
// 这个文件只放数据和几何计算，不碰窗口，方便单独测试。

enum ShotTool: String, CaseIterable, Identifiable {
    case rect, ellipse, arrow, pen, mosaic, text, comment
    var id: String { rawValue }

    static let drawing: [ShotTool] = [.rect, .ellipse, .arrow, .pen, .mosaic, .text]

    var icon: String {
        switch self {
        case .rect: return "square"
        case .ellipse: return "circle"
        case .arrow: return "arrow.up.right"
        case .pen: return "scribble"
        case .mosaic: return "checkerboard.rectangle"
        case .text: return "t.square"   // textformat 在中文系统里会显示成「格式」两个字
        case .comment: return "text.bubble"
        }
    }

    var title: String {
        switch self {
        case .rect: return L("矩形")
        case .ellipse: return L("椭圆")
        case .arrow: return L("箭头")
        case .pen: return L("画笔")
        case .mosaic: return L("马赛克")
        case .text: return L("文字")
        case .comment: return L("批注")
        }
    }

    /// 这个工具有没有颜色可选（马赛克只有粗细，批注固定蓝色）
    var hasColor: Bool { self != .mosaic && self != .comment }
}

/// 画笔样式：颜色 + 粗细三档
struct ShotStyle: Equatable {
    var color = 0
    var size = 1

    static let colors: [Color] = [
        Color(red: 0.96, green: 0.27, blue: 0.23),   // 红（默认，和微信一样）
        Color(red: 1.0, green: 0.77, blue: 0.0),
        Color(red: 0.13, green: 0.77, blue: 0.37),
        Color(red: 0.23, green: 0.51, blue: 0.96),
        .white,
        Color(white: 0.1),
    ]

    var swiftColor: Color { Self.colors[min(max(color, 0), Self.colors.count - 1)] }
    var lineWidth: CGFloat { [2, 4, 7][size] }
    var fontSize: CGFloat { [14, 20, 30][size] }
    var mosaicWidth: CGFloat { [14, 26, 44][size] }
}

/// 画在截图上的一笔
struct ShotMark: Identifiable, Equatable {
    var id = UUID()
    var tool: ShotTool          // rect / ellipse / arrow / pen / mosaic / text
    var points: [CGPoint]       // 框和箭头：[起点, 终点]；画笔和马赛克：整条轨迹；文字：[左上角]
    var style: ShotStyle
    var text = ""

    var rect: CGRect { ShotGeometry.rect(points.first ?? .zero, points.last ?? .zero) }

    /// 太小的一笔（手抖点了一下）不留
    var isMeaningful: Bool {
        switch tool {
        case .text: return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .pen, .mosaic: return points.count > 1
        default: return rect.width > 3 || rect.height > 3
        }
    }
}

/// 一条批注：框住的区域（宽高为 0 表示只点了一个位置）+ 评论。编号就是它在列表里的位置，删掉一条后面的自动往前补
/// whole = 框选完自动弹出的那条，说的是整张图（区域跟着选区走，不画虚线框）
struct ShotComment: Identifiable, Equatable {
    var id = UUID()
    var rect: CGRect
    var text: String
    var whole = false

    var isPoint: Bool { !whole && rect.width < 4 && rect.height < 4 }
    /// 编号圆标的位置：区域的左上角，或者点的那个位置；整张图的放在选区里面左上角（贴角会被裁掉一半）
    var badgeCenter: CGPoint {
        if whole { return CGPoint(x: rect.minX + 16, y: rect.minY + 16) }
        return isPoint ? CGPoint(x: rect.midX, y: rect.midY) : rect.origin
    }
}

/// 屏幕上的一个窗口：系统窗口号 + 完整位置（本地坐标，可能有一部分在屏幕外）
struct ShotWindow: Equatable {
    var id: CGWindowID
    var rect: CGRect
}

enum ShotHandle: CaseIterable {
    case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left

    func point(in r: CGRect) -> CGPoint {
        switch self {
        case .topLeft: return CGPoint(x: r.minX, y: r.minY)
        case .top: return CGPoint(x: r.midX, y: r.minY)
        case .topRight: return CGPoint(x: r.maxX, y: r.minY)
        case .right: return CGPoint(x: r.maxX, y: r.midY)
        case .bottomRight: return CGPoint(x: r.maxX, y: r.maxY)
        case .bottom: return CGPoint(x: r.midX, y: r.maxY)
        case .bottomLeft: return CGPoint(x: r.minX, y: r.maxY)
        case .left: return CGPoint(x: r.minX, y: r.midY)
        }
    }
}

enum ShotGeometry {
    static let comment = Color(red: 0.2, green: 0.47, blue: 1.0)     // 批注用的蓝（Codex 画布的感觉）
    static let frame = Color(red: 0.03, green: 0.76, blue: 0.38)     // 选区边框用的绿（微信截图的感觉）

    static func rect(_ a: CGPoint, _ b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    static func clamp(_ p: CGPoint, to r: CGRect) -> CGPoint {
        CGPoint(x: min(max(p.x, r.minX), r.maxX), y: min(max(p.y, r.minY), r.maxY))
    }

    /// 按住某个角/边拖动后的新选区（拖过头会翻转，和微信一样），不超出屏幕
    static func resize(_ r: CGRect, handle: ShotHandle, to p: CGPoint, bounds: CGRect) -> CGRect {
        let p = clamp(p, to: bounds)
        var minX = r.minX, minY = r.minY, maxX = r.maxX, maxY = r.maxY
        switch handle {
        case .topLeft: minX = p.x; minY = p.y
        case .top: minY = p.y
        case .topRight: maxX = p.x; minY = p.y
        case .right: maxX = p.x
        case .bottomRight: maxX = p.x; maxY = p.y
        case .bottom: maxY = p.y
        case .bottomLeft: minX = p.x; maxY = p.y
        case .left: minX = p.x
        }
        return rect(CGPoint(x: minX, y: minY), CGPoint(x: maxX, y: maxY))
    }

    /// 整体拖动选区，贴着屏幕边停住
    static func move(_ r: CGRect, by d: CGSize, bounds: CGRect) -> CGRect {
        var o = CGPoint(x: r.minX + d.width, y: r.minY + d.height)
        o.x = min(max(o.x, bounds.minX), bounds.maxX - r.width)
        o.y = min(max(o.y, bounds.minY), bounds.maxY - r.height)
        return CGRect(origin: o, size: r.size)
    }

    /// 鼠标在哪个控制点上（控制点周围 8pt 都算）
    static func handle(at p: CGPoint, in r: CGRect, slop: CGFloat = 8) -> ShotHandle? {
        ShotHandle.allCases.first { h in
            let c = h.point(in: r)
            return abs(c.x - p.x) <= slop && abs(c.y - p.y) <= slop
        }
    }

    /// 工具栏放哪：优先选区下方靠右对齐（微信的位置），下面放不下放上面，都放不下就贴在选区里面底部
    static func toolbarOrigin(selection s: CGRect, size: CGSize, bounds: CGRect, gap: CGFloat = 8) -> CGPoint {
        var x = s.maxX - size.width
        x = min(max(x, bounds.minX + 6), bounds.maxX - size.width - 6)
        if s.maxY + gap + size.height <= bounds.maxY - 4 { return CGPoint(x: x, y: s.maxY + gap) }
        if s.minY - gap - size.height >= bounds.minY + 4 { return CGPoint(x: x, y: s.minY - gap - size.height) }
        return CGPoint(x: x, y: max(bounds.minY + 4, s.maxY - size.height - gap))
    }

    /// 批注输入框放哪：优先目标右边，放不下放左边，再不行压在屏幕里
    static func popoverOrigin(anchor a: CGRect, size: CGSize, bounds: CGRect, gap: CGFloat = 12) -> CGPoint {
        var x = a.maxX + gap
        if x + size.width > bounds.maxX - 6 { x = a.minX - gap - size.width }
        x = min(max(x, bounds.minX + 6), bounds.maxX - size.width - 6)
        let y = min(max(a.minY, bounds.minY + 6), bounds.maxY - size.height - 6)
        return CGPoint(x: x, y: y)
    }

    /// 系统窗口坐标（左上角为原点、以主屏为基准）→ 某块屏幕内的本地坐标（左上角为原点）
    static func local(_ global: CGRect, screenFrame cocoa: CGRect, primaryHeight: CGFloat) -> CGRect {
        let top = primaryHeight - cocoa.maxY
        return global.offsetBy(dx: -cocoa.minX, dy: -top)
    }

    /// 选区换算成截图里的像素尺寸（显示在左上角，例如 1280 × 720）
    static func pixelSize(_ r: CGRect, scale: CGFloat) -> (Int, Int) {
        (Int((r.width * scale).rounded()), Int((r.height * scale).rounded()))
    }

    /// 箭头：前细后粗的杆 + 实心三角头（和微信的箭头一个样子）
    static func arrowPath(from a: CGPoint, to b: CGPoint, width w: CGFloat) -> Path {
        let dx = b.x - a.x, dy = b.y - a.y
        let len = max(hypot(dx, dy), 0.001)
        let ux = dx / len, uy = dy / len          // 方向
        let nx = -uy, ny = ux                     // 法线
        let head = min(max(12, w * 4.2), len * 0.6)
        let half = head * 0.48
        let neck = CGPoint(x: b.x - ux * head, y: b.y - uy * head)
        let tail = w * 0.25, body = w * 0.75
        var p = Path()
        p.move(to: CGPoint(x: a.x + nx * tail, y: a.y + ny * tail))
        p.addLine(to: CGPoint(x: neck.x + nx * body, y: neck.y + ny * body))
        p.addLine(to: CGPoint(x: neck.x + nx * half, y: neck.y + ny * half))
        p.addLine(to: b)
        p.addLine(to: CGPoint(x: neck.x - nx * half, y: neck.y - ny * half))
        p.addLine(to: CGPoint(x: neck.x - nx * body, y: neck.y - ny * body))
        p.addLine(to: CGPoint(x: a.x - nx * tail, y: a.y - ny * tail))
        p.closeSubpath()
        return p
    }

    /// 平滑的手绘轨迹（相邻点取中点画二次曲线，画笔看起来不会一节一节的）
    static func smoothPath(_ pts: [CGPoint]) -> Path {
        var p = Path()
        guard let first = pts.first else { return p }
        p.move(to: first)
        if pts.count < 3 { pts.dropFirst().forEach { p.addLine(to: $0) }; return p }
        for i in 1..<pts.count - 1 {
            let mid = CGPoint(x: (pts[i].x + pts[i + 1].x) / 2, y: (pts[i].y + pts[i + 1].y) / 2)
            p.addQuadCurve(to: mid, control: pts[i])
        }
        p.addLine(to: pts.last!)
        return p
    }

    /// 发给 AI 会话时附带的文字：截图路径 + 每条批注和它对应的像素位置（相对截图左上角）
    static func promptText(path: String, comments: [ShotComment], selection: CGRect, scale: CGFloat) -> String {
        var lines = [L("请看这张截图：%@", path)]
        guard !comments.isEmpty else { return lines.joined(separator: "\n") }
        lines.append(L("图上标了 %d 处批注，编号对应图上的蓝色圆标：", comments.count))
        for (i, c) in comments.enumerated() {
            let r = c.rect.offsetBy(dx: -selection.minX, dy: -selection.minY)
            func px(_ v: CGFloat) -> Int { Int((v * scale).rounded()) }
            let place = c.whole ? L("整张图")
                : c.isPoint ? L("位置 x %d, y %d", px(r.midX), px(r.midY))
                : L("区域 x %d–%d, y %d–%d", px(r.minX), px(r.maxX), px(r.minY), px(r.maxY))
            let text = c.text.trimmingCharacters(in: .whitespacesAndNewlines)
            lines.append("\(i + 1). \(text.isEmpty ? L("（没写评论）") : text)（\(place)）")
        }
        return lines.joined(separator: "\n")
    }

    /// 文件名用的时间：2026-10-21 19.50.12（和系统截图一样不用冒号）
    static func stamp(_ d: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return f.string(from: d)
    }
}
