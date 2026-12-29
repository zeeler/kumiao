import SwiftUI

// 侧栏和应用图标使用同一条矢量路径。
struct LeafMark: Shape {
  func path(in rect: CGRect) -> Path {
    var p = Path()
    p.move(to: CGPoint(x: 4, y: 4))
    p.addCurve(
      to: CGPoint(x: 88, y: 64), control1: CGPoint(x: 33, y: 27), control2: CGPoint(x: 89, y: 2))
    p.addCurve(
      to: CGPoint(x: 96, y: 83), control1: CGPoint(x: 92, y: 70), control2: CGPoint(x: 95, y: 77))
    p.addCurve(
      to: CGPoint(x: 87, y: 86), control1: CGPoint(x: 98, y: 89), control2: CGPoint(x: 90, y: 92))
    p.addCurve(
      to: CGPoint(x: 26, y: 35), control1: CGPoint(x: 73, y: 52), control2: CGPoint(x: 40, y: 57))
    p.addCurve(
      to: CGPoint(x: 75, y: 76), control1: CGPoint(x: 34, y: 55), control2: CGPoint(x: 63, y: 57))
    p.addCurve(
      to: CGPoint(x: 4, y: 4), control1: CGPoint(x: 38, y: 90), control2: CGPoint(x: 0, y: 64))
    p.closeSubpath()
    return p.applying(
      CGAffineTransform(translationX: rect.minX, y: rect.minY).scaledBy(
        x: rect.width / 100, y: rect.height / 92))
  }
}
