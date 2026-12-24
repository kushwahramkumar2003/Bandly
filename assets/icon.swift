import AppKit

// Draw at each backing resolution so the 16 pt icon keeps its crisp edges.
func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
  NSColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a)
}
func render(_ size: Int) -> Data {
  let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
  let context = NSGraphicsContext.current!.cgContext
  context.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
  let tile = NSBezierPath(
    roundedRect: NSRect(x: 82, y: 82, width: 860, height: 860), xRadius: 202, yRadius: 202)
  context.saveGState()
  context.setShadow(
    offset: CGSize(width: 0, height: -14), blur: 24, color: color(0, 20, 65, 0.36).cgColor)
  color(10, 24, 65).setFill()
  tile.fill()
  context.restoreGState()
  NSGradient(colors: [color(19, 212, 233), color(0, 111, 244), color(39, 39, 176)])!.draw(
    in: tile, angle: -65)
  color(255, 255, 255, 0.34).setStroke()
  tile.lineWidth = 5
  tile.stroke()
  let shield = NSBezierPath()
  shield.move(to: CGPoint(x: 512, y: 849))
  shield.curve(
    to: CGPoint(x: 803, y: 749), controlPoint1: CGPoint(x: 634, y: 783),
    controlPoint2: CGPoint(x: 685, y: 782))
  shield.line(to: CGPoint(x: 803, y: 562))
  shield.curve(
    to: CGPoint(x: 512, y: 176), controlPoint1: CGPoint(x: 803, y: 358),
    controlPoint2: CGPoint(x: 685, y: 249))
  shield.curve(
    to: CGPoint(x: 221, y: 562), controlPoint1: CGPoint(x: 339, y: 249),
    controlPoint2: CGPoint(x: 221, y: 358))
  shield.line(to: CGPoint(x: 221, y: 749))
  shield.curve(
    to: CGPoint(x: 512, y: 849), controlPoint1: CGPoint(x: 339, y: 782),
    controlPoint2: CGPoint(x: 390, y: 783))
  shield.close()
  context.saveGState()
  context.setShadow(
    offset: CGSize(width: 0, height: -12), blur: 22, color: color(4, 17, 99, 0.45).cgColor)
  color(255, 255, 255).setFill()
  shield.fill()
  context.restoreGState()
  NSGradient(colors: [color(255, 255, 255), color(186, 236, 255)])!.draw(in: shield, angle: -90)
  let wave = NSBezierPath()
  wave.move(to: CGPoint(x: 222, y: 515))
  for (x, y) in [(364, 515), (446, 668), (558, 374), (640, 515), (802, 515)] {
    wave.line(to: CGPoint(x: x, y: y))
  }
  wave.lineWidth = 72
  wave.lineCapStyle = .round
  wave.lineJoinStyle = .round
  color(15, 92, 222).setStroke()
  wave.stroke()
  NSGraphicsContext.restoreGraphicsState()
  return rep.representation(using: .png, properties: [:])!
}
let directory = URL(fileURLWithPath: "build/Bandly.iconset")
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
  for scale in [1, 2] {
    let name = "icon_\(points)x\(points)" + (scale == 2 ? "@2x" : "") + ".png"
    try render(points * scale).write(to: directory.appendingPathComponent(name))
  }
}
