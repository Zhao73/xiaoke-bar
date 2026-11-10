import Foundation
import Observation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// 通用宠物格式（Codex 宠物用的格式，Petdex 等社区网站也是它）：
// 一个文件夹里放 pet.json（名字、说明、图片文件名）和一张精灵图。精灵图是 8 列的网格，每格 192×208，
// 一行一种动作：0 发呆、1 往右跑、2 往左跑、3 挥手、4 跳、5 失败、6 等待、7 跑、8 检查（新版多两行看左右）。
// 小克读进来后缩成一半大小的图集（每格 96×104，只留前 9 行），给某只宠物换上；Mac 和 iPhone 都按动作挑行播放。

/// 一套换好的精灵图（不含图片本身，图片按 tag 存在缓存目录里）
struct SpriteSheet: Codable, Hashable, Sendable {
    var name: String
    /// 内容指纹（图集 PNG 的哈希）：图片文件名、同步记录名、灵动岛字体名都带它
    var tag: String
    var cols: Int
    /// 每行有几帧（按格子里有没有画东西数出来的）
    var frames: [Int]
    /// 同步时分成几块（每块不超过 150KB，中转单条记录有大小上限）
    var parts: Int = 1

    static let cellW = 96, cellH = 104

    var rows: Int { frames.count }
}

/// 换了宠物时 +1：只画一次的小头像（PixelBadge）靠它知道该重画了
@Observable
final class PetLooks: @unchecked Sendable {
    static let shared = PetLooks()
    var revision = 0

    static func bump() {
        if Thread.isMainThread { shared.revision += 1 } else { DispatchQueue.main.async { shared.revision += 1 } }
    }
}

/// 精灵图的读取、缓存和「动作 → 第几行」
enum SpritePets {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var assignedSheets: [Provider: SpriteSheet] = [:]
    nonisolated(unsafe) private static var atlases: [String: CGImage] = [:]
    nonisolated(unsafe) private static var frameCache: [String: CGImage] = [:]

    /// 哪几只宠物换成了精灵图（优先于自定义像素形象）
    static var assigned: [Provider: SpriteSheet] {
        get { lock.lock(); defer { lock.unlock() }; return assignedSheets }
        set {
            lock.lock(); let changed = assignedSheets != newValue; assignedSheets = newValue; lock.unlock()
            if changed { PetLooks.bump() }
        }
    }

    static func sheet(_ p: Provider) -> SpriteSheet? { assigned[p] }

    nonisolated(unsafe) private static var islandSheet: SpriteSheet?
    /// iPhone 上单独给灵动岛 / 锁屏选的宠物（nil = 跟着正在干活的那个 AI）
    static var island: SpriteSheet? {
        get { lock.lock(); defer { lock.unlock() }; return islandSheet }
        set { lock.lock(); islandSheet = newValue; lock.unlock() }
    }
    /// 分配表里灵动岛那一项的键（不是 Provider，Mac 端读的时候会自动忽略）
    static let islandKey = "island"

    /// 图集缓存目录：Mac 在 Application Support/XiaokeBar/sprites，iPhone 和小组件在 App Group 里（两边都能读）
    static var directory: URL? {
        #if os(macOS)
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("XiaokeBar")
        #else
        let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.zjp73.xiaoke")
        #endif
        return base?.appendingPathComponent("sprites", isDirectory: true)
    }

    static func fileURL(_ tag: String) -> URL? { directory?.appendingPathComponent(tag + ".png") }

    static func hasAtlas(_ tag: String) -> Bool { fileURL(tag).map { FileManager.default.fileExists(atPath: $0.path) } ?? false }

    static func saveAtlas(_ png: Data, tag: String) throws {
        guard let dir = directory, let url = fileURL(tag) else { return }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try png.write(to: url, options: .atomic)
    }

    static func atlasData(_ tag: String) -> Data? { fileURL(tag).flatMap { try? Data(contentsOf: $0) } }

    private static func atlas(_ tag: String) -> CGImage? {
        lock.lock()
        if let a = atlases[tag] { lock.unlock(); return a }
        lock.unlock()
        guard let url = fileURL(tag), let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        lock.lock(); defer { lock.unlock() }
        if atlases.count > 8 { atlases.removeAll(); frameCache.removeAll() }
        atlases[tag] = img
        return img
    }

    /// 某一行的第几帧（从图集里切出来，切过的留着）
    static func frame(_ s: SpriteSheet, row: Int, index: Int) -> CGImage? {
        let r = min(max(0, row), s.rows - 1)
        let n = max(1, s.frames[r])
        let i = index % n
        let key = "\(s.tag)-\(r)-\(i)"
        lock.lock()
        if let f = frameCache[key] { lock.unlock(); return f }
        lock.unlock()
        guard let a = atlas(s.tag),
              let f = a.cropping(to: CGRect(x: i * SpriteSheet.cellW, y: r * SpriteSheet.cellH, width: SpriteSheet.cellW, height: SpriteSheet.cellH)) else { return nil }
        lock.lock(); defer { lock.unlock() }
        frameCache[key] = f
        return f
    }

    nonisolated(unsafe) private static var badgeCache: [String: CGImage] = [:]

    /// 小头像用：发呆第一帧，裁掉四周透明的部分（宠物在格子里通常只占中间一块）
    static func badge(_ s: SpriteSheet) -> CGImage? {
        lock.lock()
        if let b = badgeCache[s.tag] { lock.unlock(); return b }
        lock.unlock()
        guard let f = frame(s, row: 0, index: 0) else { return nil }
        let w = f.width, h = f.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return f }
        ctx.draw(f, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = ctx.data else { return f }
        let px = data.bindMemory(to: UInt8.self, capacity: w * h * 4)
        var minX = w, minY = h, maxX = -1, maxY = -1
        for y in 0..<h { for x in 0..<w where px[(y * w + x) * 4 + 3] > 24 {
            minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
        } }
        // 位图上下是反的（CG 原点在左下），这里按内存行号裁，和 cropping 的坐标一致
        let out = maxX >= minX ? (f.cropping(to: CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)) ?? f) : f
        lock.lock(); badgeCache[s.tag] = out; lock.unlock()
        return out
    }

    /// 小克的动作 → 精灵图第几行。faceLeft：溜达时往左走
    static func row(for a: PetAction, strolling: Bool, faceLeft: Bool) -> Int {
        if strolling { return faceLeft ? 2 : 1 }
        switch a {
        case .idle, .sleep, .coffee, .stretch, .catNap, .eat: return 0
        case .wave: return 3
        case .celebrate, .dance, .spin, .love, .laugh, .dangle, .juggle, .skate, .fetch, .walkDog: return 4
        case .worried, .angry, .sulk, .whipped: return 5
        case .asking: return 6
        case .reading, .searching, .planning, .photo: return 8
        default: return 7
        }
    }

    // MARK: 读入

    struct PetFolder: Hashable, Sendable {
        var id: String
        var name: String
        var description: String?
        var image: URL
    }

    /// 读一个宠物文件夹：有 pet.json 就按它找图片，没有就找 spritesheet.webp / .png
    static func readFolder(_ dir: URL) -> PetFolder? {
        let fm = FileManager.default
        var name = dir.lastPathComponent, desc: String?, imageName: String?
        if let d = try? Data(contentsOf: dir.appendingPathComponent("pet.json")), d.count < 64_000,
           let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] {
            if let n = j["displayName"] as? String, !n.isEmpty { name = String(n.prefix(40)) }
            desc = (j["description"] as? String).map { String($0.prefix(200)) }
            // 只认文件夹里的文件名，不跟着路径跑到别处
            imageName = (j["spritesheetPath"] as? String).map { ($0 as NSString).lastPathComponent }
        }
        let candidates = [imageName, "spritesheet.webp", "spritesheet.png"].compactMap { $0 }
        guard let img = candidates.map({ dir.appendingPathComponent($0) }).first(where: { fm.fileExists(atPath: $0.path) }) else { return nil }
        return PetFolder(id: dir.lastPathComponent, name: name, description: desc, image: img)
    }

    /// 精灵图 → 半尺寸图集（PNG）+ 每行帧数。图片太大、格子不对时返回 nil
    static func makeAtlas(from url: URL, name: String) -> (SpriteSheet, Data)? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int,
              w <= 4096, h <= 4096, w >= 8 * 32,
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        let cols = 8
        // 格子按 192×208 的比例：行数 = 高 ÷ (宽/8 × 208/192)，取最接近的整数
        let cellSrcW = Double(w) / Double(cols)
        let srcRows = max(1, Int((Double(h) / (cellSrcW * 208 / 192)).rounded()))
        let cellSrcH = Double(h) / Double(srcRows)
        let rows = min(9, srcRows)
        let cw = SpriteSheet.cellW, ch = SpriteSheet.cellH
        let outW = cols * cw, outH = rows * ch
        guard let ctx = CGContext(data: nil, width: outW, height: outH, bitsPerComponent: 8, bytesPerRow: outW * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        // CG 的原点在左下：把原图前 rows 行画进来，第 0 行在最上面
        let scale = Double(ch) / cellSrcH
        let drawH = Double(h) * scale, drawW = Double(w) * Double(cw) / cellSrcW
        ctx.draw(img, in: CGRect(x: 0, y: Double(outH) - drawH, width: drawW, height: drawH))
        guard let out = ctx.makeImage(), let data = ctx.data else { return nil }

        // 数每行有几帧：从右往左找第一个画了东西的格子
        let px = data.bindMemory(to: UInt8.self, capacity: outW * outH * 4)
        var frames: [Int] = []
        for r in 0..<rows {
            var last = 0
            for c in 0..<cols {
                var filled = false
                outer: for y in stride(from: r * ch, to: (r + 1) * ch, by: 2) {
                    for x in stride(from: c * cw, to: (c + 1) * cw, by: 2) where px[(y * outW + x) * 4 + 3] > 24 {
                        filled = true; break outer
                    }
                }
                if filled { last = c + 1 }
            }
            frames.append(max(1, last))
        }
        guard frames.contains(where: { $0 > 1 }) || rows == 1 else { return nil }

        let buf = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(buf, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, out, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        let png = buf as Data
        let parts = max(1, (png.count + chunk - 1) / chunk)
        return (SpriteSheet(name: name, tag: fingerprint(png), cols: cols, frames: frames, parts: parts), png)
    }

    /// 同步时每块的大小
    static let chunk = 150_000

    /// 同步记录名：sprite-<指纹>-<第几块>（借用「终端画面」记录类型存，不用改 iCloud 结构）
    static func recordName(_ tag: String, part: Int) -> String { "sprite-\(tag)-\(part)" }

    static func fingerprint(_ d: Data) -> String {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in d { h = (h ^ UInt64(b)) &* 0x100_0000_01b3 }
        return String(h, radix: 36)
    }

    // MARK: 小组件、灵动岛读分配表

    private static let assignKey = "spritePets"
    nonisolated(unsafe) private static var lastData: Data?

    /// iPhone App 写进 App Group；小组件进程画之前读一次（内容没变就不动）
    static func save(_ map: [String: SpriteSheet]?, to d: UserDefaults) {
        let data = map.flatMap { $0.isEmpty ? nil : try? JSONEncoder().encode($0) }
        if let data { d.set(data, forKey: assignKey) } else { d.removeObject(forKey: assignKey) }
        apply(data)
    }

    static func load(from d: UserDefaults) { apply(d.data(forKey: assignKey)) }

    private static func apply(_ data: Data?) {
        lock.lock()
        guard data != lastData else { lock.unlock(); return }
        lastData = data
        lock.unlock()
        let map = data.flatMap { try? JSONDecoder().decode([String: SpriteSheet].self, from: $0) } ?? [:]
        // 图集文件还没下载好的先不换，免得画成空白；下次再读时重新看
        let ready = map.compactMap { k, v -> (Provider, SpriteSheet)? in
            guard let p = Provider(rawValue: k), hasAtlas(v.tag) else { return nil }
            return (p, v)
        }
        let isl = map[islandKey].flatMap { hasAtlas($0.tag) ? $0 : nil }
        if ready.count + (map[islandKey] == nil ? 0 : 1) < map.count { lock.lock(); lastData = nil; lock.unlock() }
        assigned = Dictionary(uniqueKeysWithValues: ready)
        island = isl
    }
}
