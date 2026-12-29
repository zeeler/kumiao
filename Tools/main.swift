import AppKit
import ImageIO
import SwiftUI

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
for points in [16, 32, 128, 256, 512] {
  for scale in [1, 2] {
    let n = points * scale
    let context = CGContext(
      data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.translateBy(x: 0, y: CGFloat(n))
    context.scaleBy(x: CGFloat(n) / 1024, y: -CGFloat(n) / 1024)
    let bounds = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tile = RoundedRectangle(cornerRadius: 205, style: .continuous).path(in: bounds).cgPath
    context.saveGState()
    context.setShadow(
      offset: CGSize(width: 0, height: -CGFloat(n) * 0.015), blur: CGFloat(n) * 0.022,
      color: CGColor(gray: 0, alpha: 0.18))
    context.addPath(tile)
    context.setFillColor(CGColor(gray: 1, alpha: 1))
    context.fillPath()
    context.restoreGState()
    context.addPath(tile)
    context.clip()
    let gradient = CGGradient(
      colorsSpace: colorSpace,
      colors: [
        CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1),
        CGColor(srgbRed: 0.91, green: 0.97, blue: 0.93, alpha: 1),
      ] as CFArray, locations: [0, 1])!
    context.drawLinearGradient(
      gradient, start: CGPoint(x: 512, y: 100), end: CGPoint(x: 512, y: 925),
      options: [.drawsAfterEndLocation])
    let rect =
      n <= 32
      ? CGRect(x: 161, y: 198, width: 706, height: 648)
      : CGRect(x: 200, y: 209, width: 640, height: 589)
    context.addPath(LeafMark().path(in: rect).cgPath)
    context.setFillColor(CGColor(srgbRed: 0.13, green: 0.76, blue: 0.30, alpha: 1))
    context.fillPath()
    let url = folder.appendingPathComponent(
      "icon_\(points)x\(points)" + (scale == 2 ? "@2x" : "") + ".png")
    let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, context.makeImage()!, nil)
    precondition(CGImageDestinationFinalize(dest))
  }
}
