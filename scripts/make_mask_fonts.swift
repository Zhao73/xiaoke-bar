// 生成灵动岛用的 10 个「遮罩字体」XKMask-0…9（打包进小组件扩展，见 PetFontFile.swift）。
// 第 i 个字体里只有数字 i 是实心矢量方块，其余数字是空的（纯矢量字体，不带位图）。用法：
//   cp scripts/make_mask_fonts.swift /tmp/main.swift && swiftc -O Apple/Shared/PetFontFile.swift /tmp/main.swift -o /tmp/mkmask && /tmp/mkmask Apple/Widgets/Fonts
import Foundation

let out = URL(fileURLWithPath: CommandLine.arguments[1])
for i in 0..<10 {
    let data = PetFont.makeFont(name: PetFont.maskName(i), aspect: PetFont.aspect, strikes: [], solid: [i])
    try! data.write(to: out.appendingPathComponent(PetFont.maskName(i) + ".ttf"))
}
print("ok")
