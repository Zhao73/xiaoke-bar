import SwiftUI

/// 画框、箭头、马赛克、文字和批注圆标。屏幕上的覆盖层和导出的图片用的是同一个视图，保证看到的就是得到的。
/// 坐标都是这块屏幕的本地坐标（左上角原点、单位是点）。
struct ShotMarksLayer: View {
    var marks: [ShotMark]
    var comments: [ShotComment]
    var draftComment: CGRect? = nil
    var pixelated: CGImage?
    var screenSize: CGSize
    var hiddenTextID: UUID? = nil          // 正在编辑的那段文字先不画，免得和输入框重叠

    var body: some View {
        Canvas { ctx, _ in
            for m in marks where m.id != hiddenTextID { Self.draw(m, in: &ctx, pixelated: pixelated, screenSize: screenSize) }
            for c in comments where !c.whole { Self.drawRegion(c.rect, isPoint: c.isPoint, in: &ctx) }
            if let d = draftComment { Self.drawRegion(d, isPoint: false, in: &ctx) }
            for (i, c) in comments.enumerated() { Self.drawBadge(i + 1, at: c.badgeCenter, in: &ctx) }
        }
        .frame(width: screenSize.width, height: screenSize.height)
        .allowsHitTesting(false)
    }

    static func draw(_ m: ShotMark, in ctx: inout GraphicsContext, pixelated: CGImage?, screenSize: CGSize) {
        let color = m.style.swiftColor
        let w = m.style.lineWidth
        switch m.tool {
        case .rect:
            ctx.stroke(Path(roundedRect: m.rect, cornerRadius: 2), with: .color(color), style: StrokeStyle(lineWidth: w, lineJoin: .round))
        case .ellipse:
            ctx.stroke(Path(ellipseIn: m.rect), with: .color(color), lineWidth: w)
        case .arrow:
            guard let a = m.points.first, let b = m.points.last else { return }
            ctx.fill(ShotGeometry.arrowPath(from: a, to: b, width: w), with: .color(color))
        case .pen:
            ctx.stroke(ShotGeometry.smoothPath(m.points), with: .color(color), style: StrokeStyle(lineWidth: w, lineCap: .round, lineJoin: .round))
        case .mosaic:
            guard let pix = pixelated else { return }
            let stroke = ShotGeometry.smoothPath(m.points).strokedPath(StrokeStyle(lineWidth: m.style.mosaicWidth, lineCap: .round, lineJoin: .round))
            ctx.drawLayer { l in
                l.clip(to: stroke)
                l.draw(Image(decorative: pix, scale: 1), in: CGRect(origin: .zero, size: screenSize))
            }
        case .text:
            guard let o = m.points.first else { return }
            let t = Text(m.text).font(.system(size: m.style.fontSize, weight: .semibold)).foregroundStyle(color)
            // 浅色字加一点暗描边、深色字加一点亮描边，放在什么背景上都看得清
            let halo: Color = m.style.color == 5 ? .white.opacity(0.7) : .black.opacity(0.45)
            ctx.drawLayer { l in
                l.addFilter(.shadow(color: halo, radius: 1.2))
                l.draw(t, at: CGPoint(x: o.x + 4, y: o.y + 2), anchor: .topLeading)
            }
        case .comment:
            break
        }
    }

    static func drawRegion(_ r: CGRect, isPoint: Bool, in ctx: inout GraphicsContext) {
        guard !isPoint else { return }
        let p = Path(roundedRect: r, cornerRadius: 4)
        ctx.fill(p, with: .color(ShotGeometry.comment.opacity(0.12)))
        ctx.stroke(p, with: .color(ShotGeometry.comment), style: StrokeStyle(lineWidth: 1.6, dash: [5, 3]))
    }

    static func drawBadge(_ n: Int, at c: CGPoint, in ctx: inout GraphicsContext, diameter d: CGFloat = 22) {
        let r = CGRect(x: c.x - d / 2, y: c.y - d / 2, width: d, height: d)
        ctx.drawLayer { l in
            l.addFilter(.shadow(color: .black.opacity(0.35), radius: 3, y: 1))
            l.fill(Path(ellipseIn: r.insetBy(dx: -2, dy: -2)), with: .color(.white))
        }
        ctx.fill(Path(ellipseIn: r), with: .color(ShotGeometry.comment))
        ctx.draw(Text("\(n)").font(.system(size: d * 0.55, weight: .bold, design: .rounded)).foregroundStyle(.white), at: c)
    }
}

/// 编号圆标（批注输入框、说明卡里用）
struct ShotBadge: View {
    var number: Int
    var size: CGFloat = 20
    var body: some View {
        Text("\(number)")
            .font(.system(size: size * 0.55, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(ShotGeometry.comment, in: Circle())
            .overlay(Circle().stroke(.white, lineWidth: 1.5))
    }
}

/// 导出图片下面附的批注说明卡：图贴到哪里（微信、文档、AI 对话框），编号和评论都跟着走
struct ShotLegend: View {
    var comments: [ShotComment]
    var width: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 5) {
                Image(systemName: "text.bubble.fill").foregroundStyle(ShotGeometry.comment)
                Text(L("批注 · %d 条", comments.count))
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Color(white: 0.4))
            ForEach(Array(comments.enumerated()), id: \.element.id) { i, c in
                HStack(alignment: .top, spacing: 8) {
                    ShotBadge(number: i + 1, size: 18)
                    Text(c.text.isEmpty ? L("（没写评论）") : c.text)
                        .font(.system(size: 13))
                        .foregroundStyle(Color(white: 0.1))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(width: width, alignment: .leading)
        .background(Color(white: 0.965))
        .environment(\.colorScheme, .light)
    }
}

enum ShotExport {
    /// 把选区连同画上去的东西渲染成原始分辨率的图片。withLegend 时有批注会在下方附说明卡
    @MainActor
    static func render(_ s: ShotSession, withLegend: Bool) -> CGImage? {
        guard let screen = s.active, let sel = s.selection else { return nil }
        let size = screen.frame.size
        let crop = ZStack(alignment: .topLeading) {
            Image(decorative: s.base(screen), scale: screen.scale).resizable().frame(width: size.width, height: size.height)
            ShotMarksLayer(marks: s.marks, comments: s.comments, pixelated: s.marks.contains { $0.tool == .mosaic } ? s.pixelated(screen) : nil,
                           screenSize: size)
        }
        .frame(width: size.width, height: size.height)
        .offset(x: -sel.minX, y: -sel.minY)
        .frame(width: sel.width, height: sel.height, alignment: .topLeading)
        .clipped()

        let legend = withLegend && !s.comments.isEmpty
        let width = legend ? max(sel.width, 360) : sel.width
        let content = VStack(alignment: .leading, spacing: 0) {
            crop
            if legend { ShotLegend(comments: s.comments, width: width) }
        }
        .frame(width: width, alignment: .leading)
        .background(legend ? Color(white: 0.965) : .clear)

        let r = ImageRenderer(content: content)
        r.scale = screen.scale
        r.isOpaque = true
        return r.cgImage
    }

    static func png(_ img: CGImage) -> Data? {
        NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])
    }
}
