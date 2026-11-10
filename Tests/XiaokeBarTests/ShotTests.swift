import XCTest
import SwiftUI
@testable import XiaokeBar

final class ShotTests: XCTestCase {
    @MainActor
    func testHoleMaskDimsOutsideOnly() throws {
        let v = ZStack(alignment: .topLeading) {
            Color.white
            HoleMask(hole: CGRect(x: 20, y: 20, width: 40, height: 40)).fill(Color.black.opacity(0.5), style: FillStyle(eoFill: true))
        }.frame(width: 100, height: 100)
        let r = ImageRenderer(content: v); r.scale = 1
        let img = try XCTUnwrap(r.cgImage)
        let rep = NSBitmapImageRep(cgImage: img)
        let outside = rep.colorAt(x: 5, y: 5)!.brightnessComponent
        let inside = rep.colorAt(x: 40, y: 40)!.brightnessComponent
        XCTAssertLessThan(outside, 0.7)
        XCTAssertGreaterThan(inside, 0.95)
    }
}

extension ShotTests {
    @MainActor
    func testCanvasDimsOutsideHoveredWindow() throws {
        let size = CGSize(width: 400, height: 300)
        let r0 = ImageRenderer(content: Color.white.frame(width: 400, height: 300)); r0.scale = 1
        let white = try XCTUnwrap(r0.cgImage)
        let win = CGRect(x: 100, y: 100, width: 100, height: 100)
        let screen = ShotSession.Screen(id: 1, frame: CGRect(origin: .zero, size: size), image: white, scale: 1, windows: [ShotWindow(id: 1, rect: win)])
        let s = ShotSession(screens: [screen], sessions: [])
        s.hover(CGPoint(x: 150, y: 150), on: screen)
        XCTAssertEqual(s.hoverRect, win)
        let r = ImageRenderer(content: ShotCanvas(session: s, screen: screen)); r.scale = 1
        let rep = NSBitmapImageRep(cgImage: try XCTUnwrap(r.cgImage))
        XCTAssertLessThan(rep.colorAt(x: 20, y: 20)!.brightnessComponent, 0.7, "窗口外面应该变暗")
        XCTAssertGreaterThan(rep.colorAt(x: 150, y: 150)!.brightnessComponent, 0.95, "悬停的窗口保持原样")
    }
}

// MARK: 几何 / 交互逻辑
extension ShotTests {
    func testResizeFlipsAndClampsToScreen() {
        let b = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let r = CGRect(x: 100, y: 100, width: 200, height: 100)
        XCTAssertEqual(ShotGeometry.resize(r, handle: .bottomRight, to: CGPoint(x: 400, y: 300), bounds: b), CGRect(x: 100, y: 100, width: 300, height: 200))
        // 左边拖过右边：翻转而不是变成负宽
        XCTAssertEqual(ShotGeometry.resize(r, handle: .left, to: CGPoint(x: 350, y: 0), bounds: b), CGRect(x: 300, y: 100, width: 50, height: 100))
        // 拖出屏幕：停在边上
        XCTAssertEqual(ShotGeometry.resize(r, handle: .topLeft, to: CGPoint(x: -50, y: -50), bounds: b), CGRect(x: 0, y: 0, width: 300, height: 200))
    }

    func testMoveStaysOnScreen() {
        let b = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let r = CGRect(x: 100, y: 100, width: 200, height: 100)
        XCTAssertEqual(ShotGeometry.move(r, by: CGSize(width: 2000, height: -500), bounds: b), CGRect(x: 800, y: 0, width: 200, height: 100))
    }

    func testToolbarGoesBelowThenAboveThenInside() {
        let b = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let size = CGSize(width: 400, height: 40)
        XCTAssertEqual(ShotGeometry.toolbarOrigin(selection: CGRect(x: 500, y: 100, width: 300, height: 200), size: size, bounds: b), CGPoint(x: 400, y: 308))
        let low = ShotGeometry.toolbarOrigin(selection: CGRect(x: 500, y: 500, width: 300, height: 290), size: size, bounds: b)
        XCTAssertEqual(low.y, 452)                                   // 下面放不下 → 上面
        let full = ShotGeometry.toolbarOrigin(selection: b, size: size, bounds: b)
        XCTAssertTrue(b.contains(CGRect(origin: full, size: size)))  // 全屏 → 贴在里面
        let left = ShotGeometry.toolbarOrigin(selection: CGRect(x: 0, y: 100, width: 100, height: 100), size: size, bounds: b)
        XCTAssertGreaterThanOrEqual(left.x, 0)                       // 靠左的小选区不会把工具栏挤出屏幕
    }

    func testWindowRectToScreenLocal() {
        // 主屏 1440×900；副屏在主屏右边、上沿对齐 → 系统坐标里窗口 (1500, 100) 在副屏本地是 (60, 100)
        let second = CGRect(x: 1440, y: -180, width: 1920, height: 1080)   // Cocoa：左下角原点
        let r = ShotGeometry.local(CGRect(x: 1500, y: 100, width: 300, height: 200), screenFrame: second, primaryHeight: 900)
        XCTAssertEqual(r, CGRect(x: 60, y: 100, width: 300, height: 200))
    }

    func testPromptTextListsCommentsInImagePixels() {
        let sel = CGRect(x: 100, y: 50, width: 400, height: 300)
        let cs = [ShotComment(rect: CGRect(x: 110, y: 60, width: 50, height: 20), text: " 按钮太浅 "),
                  ShotComment(rect: CGRect(x: 300, y: 200, width: 0, height: 0), text: "")]
        let t = ShotGeometry.promptText(path: "/x/a.png", comments: cs, selection: sel, scale: 2)
        let lines = t.components(separatedBy: "\n")
        XCTAssertEqual(lines.count, 4)
        XCTAssertTrue(lines[0].contains("/x/a.png"))
        XCTAssertTrue(lines[2].hasPrefix("1. 按钮太浅"))
        XCTAssertTrue(lines[2].contains("x 20–120, y 20–60"))
        XCTAssertTrue(lines[3].hasPrefix("2. "))
        XCTAssertTrue(lines[3].contains("x 400, y 300"))
    }

    @MainActor
    func testEmptyFirstCommentReturnFinishes() {
        let img = ImageRenderer(content: Color.gray.frame(width: 400, height: 300)).cgImage!
        let screen = ShotSession.Screen(id: 7, frame: CGRect(x: 0, y: 0, width: 400, height: 300), image: img, scale: 1, windows: [])
        let s = ShotSession(screens: [screen], sessions: [])
        var finished: ShotSession.Finish?
        s.onFinish = { finished = $0 }
        s.dragBegan(CGPoint(x: 10, y: 10), on: screen)
        s.dragChanged(CGPoint(x: 200, y: 150), start: CGPoint(x: 10, y: 10), on: screen)
        s.dragEnded(CGPoint(x: 200, y: 150), start: CGPoint(x: 10, y: 10), on: screen)
        XCTAssertEqual(s.composer?.whole, true)
        s.submitComposer()
        guard case .copy = finished else { return XCTFail("回车应该直接完成") }
        XCTAssertTrue(s.comments.isEmpty)
        let t = ShotGeometry.promptText(path: "/x.png", comments: [ShotComment(rect: CGRect(x: 10, y: 10, width: 190, height: 140), text: "太挤", whole: true)],
                                        selection: CGRect(x: 10, y: 10, width: 190, height: 140), scale: 2)
        XCTAssertTrue(t.contains("1. 太挤（整张图）"), t)
    }

    @MainActor
    func testClickSelectsWindowThenCommentFlow() {
        let img = ImageRenderer(content: Color.gray.frame(width: 400, height: 300)).cgImage!
        let win = CGRect(x: 50, y: 50, width: 200, height: 150)
        let screen = ShotSession.Screen(id: 7, frame: CGRect(x: 0, y: 0, width: 400, height: 300), image: img, scale: 1, windows: [ShotWindow(id: 1, rect: win)])
        let s = ShotSession(screens: [screen], sessions: [])
        // 单击 = 选中鼠标下面的窗口
        let p = CGPoint(x: 100, y: 100)
        s.dragBegan(p, on: screen); s.dragEnded(p, start: p, on: screen)
        XCTAssertEqual(s.phase, .editing)
        XCTAssertEqual(s.selection, win)
        // 和 Codex 一样：框好立刻弹批注卡（说整张图），默认工具就是批注
        XCTAssertEqual(s.tool, .comment)
        XCTAssertEqual(s.composer?.whole, true)
        XCTAssertEqual(s.composer?.rect, win)
        // 拖右下角调选区：批注卡不关，跟着选区走
        s.dragBegan(CGPoint(x: 250, y: 200), on: screen)
        s.dragChanged(CGPoint(x: 300, y: 250), start: CGPoint(x: 250, y: 200), on: screen)
        s.dragEnded(CGPoint(x: 300, y: 250), start: CGPoint(x: 250, y: 200), on: screen)
        let sel = CGRect(x: 50, y: 50, width: 250, height: 200)
        XCTAssertEqual(s.selection, sel)
        XCTAssertEqual(s.composer?.rect, sel)
        s.composer?.text = "整体太挤"
        s.submitComposer()
        XCTAssertEqual(s.comments.first?.whole, true)
        XCTAssertEqual(s.comments.first?.badgeCenter, CGPoint(x: 66, y: 66))
        // 不用再点工具：直接拖一个框 → 弹卡 → 保存 → 编号 2
        s.dragBegan(CGPoint(x: 100, y: 100), on: screen)
        s.dragChanged(CGPoint(x: 160, y: 140), start: CGPoint(x: 100, y: 100), on: screen)
        s.dragEnded(CGPoint(x: 160, y: 140), start: CGPoint(x: 100, y: 100), on: screen)
        XCTAssertEqual(s.composer?.rect, CGRect(x: 100, y: 100, width: 60, height: 40))
        XCTAssertEqual(s.commentNumber(s.composer?.commentID), 2)
        s.composer?.text = "颜色太浅"
        s.saveComposer()
        XCTAssertEqual(s.comments.map(\.text), ["整体太挤", "颜色太浅"])
        // 点一下但什么都没写 = 不加
        s.dragBegan(CGPoint(x: 200, y: 200), on: screen); s.dragEnded(CGPoint(x: 200, y: 200), start: CGPoint(x: 200, y: 200), on: screen)
        XCTAssertNotNil(s.composer)
        s.saveComposer()
        XCTAssertEqual(s.comments.count, 2)
        // 换成矩形工具画一个框，可以撤销
        s.tool = .rect
        s.dragBegan(CGPoint(x: 120, y: 160), on: screen)
        s.dragChanged(CGPoint(x: 180, y: 220), start: CGPoint(x: 120, y: 160), on: screen)
        s.dragEnded(CGPoint(x: 180, y: 220), start: CGPoint(x: 120, y: 160), on: screen)
        XCTAssertEqual(s.marks.count, 1)
        s.undo()
        XCTAssertEqual(s.marks.count, 0)
        XCTAssertEqual(s.comments.count, 2)
        // 点编号圆标 = 编辑那条批注；删掉后编号自动往前补
        s.dragBegan(CGPoint(x: 101, y: 101), on: screen); s.dragEnded(CGPoint(x: 101, y: 101), start: CGPoint(x: 101, y: 101), on: screen)
        XCTAssertEqual(s.composer?.commentID, s.comments[1].id)
        s.deleteComment(s.comments[0].id)
        XCTAssertEqual(s.comments.map(\.text), ["颜色太浅"])
        XCTAssertEqual(s.commentNumber(s.comments[0].id), 1)
        XCTAssertNotNil(s.composer)
        s.composer = nil
        // 右键：回到重新框选
        s.back()
        XCTAssertEqual(s.phase, .choosing)
        XCTAssertNil(s.selection)
    }

    @MainActor
    func testExportIsNativeResolutionAndLegendAddsHeight() throws {
        let img = ImageRenderer(content: Color.gray.frame(width: 400, height: 300)).cgImage!
        let screen = ShotSession.Screen(id: 7, frame: CGRect(x: 0, y: 0, width: 200, height: 150), image: img, scale: 2, windows: [])
        let s = ShotSession(screens: [screen], sessions: [])
        s.phase = .editing; s.activeScreen = 7; s.selection = CGRect(x: 10, y: 10, width: 100, height: 50)
        let plain = try XCTUnwrap(ShotExport.render(s, withLegend: true))
        XCTAssertEqual(plain.width, 200); XCTAssertEqual(plain.height, 100)    // 没批注就没有说明卡
        s.comments = [ShotComment(rect: CGRect(x: 20, y: 20, width: 0, height: 0), text: "这里")]
        let withLegend = try XCTUnwrap(ShotExport.render(s, withLegend: true))
        XCTAssertEqual(withLegend.width, 720)                                    // 说明卡至少 360pt 宽
        XCTAssertGreaterThan(withLegend.height, 100)
    }
}

extension ShotTests {
    /// 点选被挡住的窗口：单独截到的完整窗口要盖回原位；用户已经重选了就不要再盖
    @MainActor
    func testPickedWindowIsLiftedOverCoveringWindows() throws {
        let screenImg = ImageRenderer(content: Color.white.frame(width: 200, height: 100)).cgImage!   // scale 1 → 200×100 像素
        let winImg = ImageRenderer(content: Color.red.frame(width: 50, height: 40)).cgImage!
        let win = ShotWindow(id: 9, rect: CGRect(x: 100, y: 20, width: 50, height: 40))
        let screen = ShotSession.Screen(id: 3, frame: CGRect(x: 0, y: 0, width: 200, height: 100), image: screenImg, scale: 1, windows: [win])
        let s = ShotSession(screens: [screen], sessions: [])
        var picked: ShotWindow?
        s.onPickWindow = { _, w in picked = w }
        let p = CGPoint(x: 120, y: 40)
        s.dragBegan(p, on: screen); s.dragEnded(p, start: p, on: screen)
        XCTAssertEqual(picked, win)
        s.liftWindow(winImg, window: win, on: screen, pick: s.currentPick)
        let rep = NSBitmapImageRep(cgImage: s.base(screen))
        let inside = try XCTUnwrap(rep.colorAt(x: 125, y: 40))       // 位图坐标左上角原点
        XCTAssertGreaterThan(inside.redComponent, 0.9); XCTAssertLessThan(inside.greenComponent, 0.4)   // 系统红不是纯红
        XCTAssertGreaterThan(try XCTUnwrap(rep.colorAt(x: 20, y: 40)).greenComponent, 0.9)   // 窗口外还是原画面
        // 右键重选后，迟到的窗口截图不能再盖上去
        s.back()
        s.liftWindow(winImg, window: win, on: screen, pick: s.currentPick - 1)
        XCTAssertTrue(s.base(screen) === screenImg)
    }
}
