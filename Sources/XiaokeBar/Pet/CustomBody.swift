import SwiftUI

/// 自定义形象：用一张小像素图替换某只宠物的身体（道具、动作、影子照旧）。
/// 最大 16 列 × 12 行，脚踩在和原来身体一样的地面上。数据很小（几百字节），能跟着快照同步到 iPhone。
struct CustomBody: Codable, Hashable, Sendable {
    static let maxWidth = 16, maxHeight = 12

    var palette: [String]      // "RRGGBB"
    var rows: [String]         // 每格一个字符：「.」透明，「a」起依次对应 palette

    var width: Int { rows.map(\.count).max() ?? 0 }
    var height: Int { rows.count }

    /// 内容指纹：形象一变，灵动岛的动画字体就换新的
    var tag: String {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325          // FNV-1a，跨进程、跨设备都一样
        for b in (palette.joined(separator: ",") + "|" + rows.joined(separator: "/")).utf8 { h = (h ^ UInt64(b)) &* 0x100_0000_01b3 }
        return String(h, radix: 36)
    }

    func color(_ ch: Character) -> Color? {
        guard ch != ".", let a = ch.asciiValue, a >= 97 else { return nil }
        let i = Int(a) - 97
        guard i < palette.count, let v = UInt32(palette[i], radix: 16) else { return nil }
        return Color(red: Double(v >> 16 & 0xFF) / 255, green: Double(v >> 8 & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }

    /// 手臂用的颜色：最常用颜色调暗一点
    var limb: Color {
        var count: [Character: Int] = [:]
        for r in rows { for ch in r where ch != "." { count[ch, default: 0] += 1 } }
        guard let main = count.max(by: { $0.value < $1.value })?.key, let a = main.asciiValue,
              Int(a) - 97 < palette.count, let v = UInt32(palette[Int(a) - 97], radix: 16) else { return .gray }
        return Color(red: Double(v >> 16 & 0xFF) / 255 * 0.7, green: Double(v >> 8 & 0xFF) / 255 * 0.7, blue: Double(v & 0xFF) / 255 * 0.7)
    }
}

extension PetArt {
    private static let customLock = NSLock()
    nonisolated(unsafe) private static var customBodies: [Provider: CustomBody] = [:]

    /// 哪几只宠物换成了自定义形象（Mac 从设置里读，iPhone 从同步过来的快照里读）
    static var custom: [Provider: CustomBody] {
        get { customLock.lock(); defer { customLock.unlock() }; return customBodies }
        set {
            customLock.lock(); let changed = customBodies != newValue; customBodies = newValue; customLock.unlock()
            if changed { PetLooks.bump() }
        }
    }

    static func customBody(_ k: Provider) -> CustomBody? { custom[k] }

    nonisolated(unsafe) private static var cellCache: [String: [(Int, Int, Color)]] = [:]

    /// 身体本身的格子（每帧都要画，按指纹缓存，不用每次重新解析颜色）
    private static func cells(_ b: CustomBody, squash: Bool) -> [(Int, Int, Color)] {
        let key = b.tag + (squash ? "s" : "")
        customLock.lock(); defer { customLock.unlock() }
        if let c = cellCache[key] { return c }
        var px: [(Int, Int, Color)] = []
        let ox = (16 - b.width) / 2, oy = 10 - b.height
        for (y, row) in b.rows.enumerated() where !(squash && y == 0) {
            for (x, ch) in row.enumerated() {
                if let c = b.color(ch) { px.append((ox + x, oy + y, c)) }
            }
        }
        if cellCache.count > 16 { cellCache.removeAll() }
        cellCache[key] = px
        return px
    }

    /// 自定义身体的像素：水平居中、脚踩地面；压扁时去掉最上面一行
    static func customPixels(_ b: CustomBody, _ p: Pose) -> [(Int, Int, Color)] {
        var px = cells(b, squash: p.squash)
        let ox = (16 - b.width) / 2, oy = 10 - b.height
        // 只在举手时画一小截手臂（打招呼、等你确认、庆祝），平时不画，免得像插了两根棍子
        guard !p.armsHidden else { return px }
        let midY = oy + b.height / 2
        let left = ox - 1, right = ox + b.width
        if p.armsUp || p.armWave == 1 { px.append((left, midY - 1, b.limb)); px.append((left - 1, midY - 2, b.limb)) }
        if p.armsUp || p.armWave == 2 { px.append((right, midY - 1, b.limb)); px.append((right + 1, midY - 2, b.limb)) }
        return px
    }
}
