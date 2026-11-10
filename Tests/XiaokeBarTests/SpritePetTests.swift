import XCTest
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import XiaokeBar

final class SpritePetTests: XCTestCase {
    /// 画一张假的 Codex 宠物精灵图：8 列 × rows 行，每格 192×208，第 r 行前 frames[r] 格画个方块
    private func makeSheet(frames: [Int], at url: URL) throws {
        let w = 8 * 192, h = frames.count * 208
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 1, green: 0.5, blue: 0.2, alpha: 1))
        for (r, n) in frames.enumerated() {
            for c in 0..<n {
                // CG 原点在左下：第 r 行在图里从上往下数
                ctx.fill(CGRect(x: c * 192 + 60, y: h - (r + 1) * 208 + 50, width: 70, height: 100))
            }
        }
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
    }

    private func tempDir() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("xk-sprite-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: d) }
        return d
    }

    func testAtlasCountsFramesPerRow() throws {
        let dir = try tempDir()
        let frames = [6, 8, 8, 4, 5, 8, 6, 6, 6, 8, 8]          // 新版 11 行
        let url = dir.appendingPathComponent("spritesheet.png")
        try makeSheet(frames: frames, at: url)
        let (sheet, png) = try XCTUnwrap(SpritePets.makeAtlas(from: url, name: "Test"))
        XCTAssertEqual(sheet.cols, 8)
        XCTAssertEqual(sheet.frames, Array(frames.prefix(9)), "只留前 9 行，每行帧数按画了东西的格子数")
        XCTAssertEqual(sheet.tag, SpritePets.fingerprint(png))
        XCTAssertEqual(sheet.parts, (png.count + SpritePets.chunk - 1) / SpritePets.chunk)
        // 图集是半尺寸：8 × 96 宽，9 × 104 高
        let img = try XCTUnwrap(CGImageSourceCreateWithData(png as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        XCTAssertEqual(img.width, 8 * SpriteSheet.cellW)
        XCTAssertEqual(img.height, 9 * SpriteSheet.cellH)
    }

    func testOldNineRowSheet() throws {
        let dir = try tempDir()
        let frames = [7, 8, 8, 4, 5, 8, 6, 6, 6]
        let url = dir.appendingPathComponent("s.png")
        try makeSheet(frames: frames, at: url)
        XCTAssertEqual(SpritePets.makeAtlas(from: url, name: "Old")?.0.frames, frames)
    }

    func testReadFolderUsesPetJSONAndStaysInFolder() throws {
        let dir = try tempDir()
        try makeSheet(frames: [2, 2], at: dir.appendingPathComponent("spritesheet.png"))
        // 图片路径写成跑到文件夹外面：只取文件名，还在这个文件夹里找
        let json = #"{"id":"boba","displayName":"Boba","description":"A tiny cat","spritesheetPath":"../../etc/spritesheet.png"}"#
        try json.write(to: dir.appendingPathComponent("pet.json"), atomically: true, encoding: .utf8)
        let f = try XCTUnwrap(SpritePets.readFolder(dir))
        XCTAssertEqual(f.name, "Boba")
        XCTAssertEqual(f.description, "A tiny cat")
        XCTAssertEqual(f.image.deletingLastPathComponent().standardizedFileURL.path, dir.standardizedFileURL.path)
    }

    func testRejectsNonSheet() throws {
        let dir = try tempDir()
        let url = dir.appendingPathComponent("tiny.png")
        // 太小（不到 8 列 × 32 像素）
        let ctx = CGContext(data: nil, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 160,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
        CGImageDestinationFinalize(dest)
        XCTAssertNil(SpritePets.makeAtlas(from: url, name: "x"))
    }

    func testActionRows() {
        XCTAssertEqual(SpritePets.row(for: .idle, strolling: false, faceLeft: false), 0)
        XCTAssertEqual(SpritePets.row(for: .idle, strolling: true, faceLeft: true), 2)
        XCTAssertEqual(SpritePets.row(for: .wave, strolling: false, faceLeft: false), 3)
        XCTAssertEqual(SpritePets.row(for: .celebrate, strolling: false, faceLeft: false), 4)
        XCTAssertEqual(SpritePets.row(for: .asking, strolling: false, faceLeft: false), 6)
        XCTAssertEqual(SpritePets.row(for: .typing, strolling: false, faceLeft: false), 7)
        XCTAssertEqual(SpritePets.row(for: .reading, strolling: false, faceLeft: false), 8)
    }

    /// 动作行超出图集行数时不崩：夹到最后一行
    func testFrameClampsRow() throws {
        let dir = try tempDir()
        let url = dir.appendingPathComponent("s.png")
        try makeSheet(frames: [3, 2], at: url)
        let (sheet, png) = try XCTUnwrap(SpritePets.makeAtlas(from: url, name: "Two"))
        try SpritePets.saveAtlas(png, tag: sheet.tag)
        addTeardownBlock { if let u = SpritePets.fileURL(sheet.tag) { try? FileManager.default.removeItem(at: u) } }
        XCTAssertNotNil(SpritePets.frame(sheet, row: 8, index: 5))
        XCTAssertNotNil(SpritePets.frame(sheet, row: 0, index: 100))
    }
}
