import AppKit

// 把 DeepSeek 鲸鱼标志处理成适合小组件的素材。
// 注意：鲸鱼是横向标志（约 224x165），强行做正方形会引入透明留白，
// 导致放进小尺寸框里显得很小。所以保持宽高比紧裁。

let args = CommandLine.arguments
let source = args.count > 1 ? args[1] : "/tmp/ds_favicon.png"
let output = args.count > 2 ? args[2] : "assets/DeepSeekLogo.png"
let targetHeight = 128

guard let image = NSImage(contentsOfFile: source),
      let tiff = image.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff) else {
    print("读取源图失败"); exit(1)
}

let width = rep.pixelsWide
let height = rep.pixelsHigh

var minX = width, minY = height, maxX = -1, maxY = -1
for y in 0..<height {
    for x in 0..<width {
        guard let color = rep.colorAt(x: x, y: y) else { continue }
        if color.alphaComponent > 0.03 {
            if x < minX { minX = x }
            if x > maxX { maxX = x }
            if y < minY { minY = y }
            if y > maxY { maxY = y }
        }
    }
}
guard maxX >= minX, maxY >= minY else { print("图像全透明？"); exit(1) }

print("源图 \(width)x\(height)，内容 x[\(minX)...\(maxX)] y[\(minY)...\(maxY)]")

// 内容尺寸 + 4% 边距，保持宽高比，并夹回图像边界内
let margin: CGFloat = 0.04
let contentW = CGFloat(maxX - minX + 1)
let contentH = CGFloat(maxY - minY + 1)
let cropW = contentW * (1 + margin * 2)
let cropH = contentH * (1 + margin * 2)
let centerX = CGFloat(minX + maxX) / 2
let centerY = CGFloat(minY + maxY) / 2

var cropX = centerX - cropW / 2
var cropYFromBottom = centerY - cropH / 2
cropX = max(0, min(cropX, CGFloat(width) - cropW))
cropYFromBottom = max(0, min(cropYFromBottom, CGFloat(height) - cropH))
// NSBitmapImageRep 的 y 自下而上，CGImage 自上而下
let cropY = CGFloat(height) - cropYFromBottom - cropH

guard let cgSource = rep.cgImage,
      let cropped = cgSource.cropping(to: CGRect(x: cropX, y: cropY, width: cropW, height: cropH)) else {
    print("裁剪失败"); exit(1)
}

let outH = targetHeight
let outW = Int((CGFloat(targetHeight) * cropW / cropH).rounded())
print("输出 \(outW)x\(outH)（宽高比 \(String(format: "%.2f", cropW / cropH))）")

guard let context = CGContext(
    data: nil, width: outW, height: outH,
    bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpaceCreateDeviceRGB(),
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else { print("创建上下文失败"); exit(1) }

context.interpolationQuality = .high
context.draw(cropped, in: CGRect(x: 0, y: 0, width: outW, height: outH))

guard let outImage = context.makeImage() else { print("生成图像失败"); exit(1) }

let outRep = NSBitmapImageRep(cgImage: outImage)
outRep.size = NSSize(width: outW, height: outH)

try? FileManager.default.createDirectory(
    atPath: (output as NSString).deletingLastPathComponent,
    withIntermediateDirectories: true
)

guard let png = outRep.representation(using: .png, properties: [:]) else {
    print("编码 PNG 失败"); exit(1)
}
try? png.write(to: URL(fileURLWithPath: output))
print("已输出 \(output)  \(outW)x\(outH)  \(png.count) 字节")
