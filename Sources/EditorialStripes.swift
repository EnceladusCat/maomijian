import CoreGraphics

enum StripePattern: String, Codable, CaseIterable {
  case linear, radial

  var title: String { self == .linear ? L("直线") : L("径向") }
}

struct EditorialStripes: Codable, Equatable {
  static let densityRange = 2...48
  static let speedRange = 0.0...6.0
  static let widthRange = 0.1...0.9

  var pattern = StripePattern.linear
  var direction = 47.0
  var clockwise = true
  var speed = 1.4
  var density = 6
  var width = 0.38
  var background = "#069CF4"
  var phaseFrames = 0

  var valid: Bool {
    (0...360).contains(direction) && Self.speedRange.contains(speed)
      && Self.densityRange.contains(density) && Self.widthRange.contains(width)
      && (-maxFrames...maxFrames).contains(phaseFrames)
  }

  func phase(at frame: Int) -> Double {
    let cycles = (Double(frame + phaseFrames) / Double(fps)) * speed
    return cycles - floor(cycles)
  }
}

enum StripePaint {
  // The drawing context is y-up. The controls express direction in screen coordinates.
  static func draw(_ spec: EditorialStripes, color: String, in rect: CGRect, frame: Int, context g: CGContext) {
    guard rect.width > 0, rect.height > 0 else { return }
    g.saveGState()
    defer { g.restoreGState() }
    g.clip(to: rect)
    g.setFillColor(ink(spec.background))
    g.fill(rect)
    g.setFillColor(ink(color))
    g.translateBy(x: rect.midX, y: rect.midY)
    let phase = spec.phase(at: frame)
    switch spec.pattern {
    case .linear:
      let angle = -spec.direction * .pi / 180
      let c = abs(cos(angle)), s = abs(sin(angle))
      let span = rect.width * c + rect.height * s
      let cross = rect.width * s + rect.height * c
      let spacing = span / CGFloat(spec.density)
      let first = -span / 2 + (phase - 1) * spacing
      g.rotate(by: angle)
      g.beginPath()
      for i in 0...(spec.density + 1) {
        g.addRect(CGRect(x: first + CGFloat(i) * spacing, y: -cross / 2 - 1,
                         width: spacing * spec.width, height: cross + 2))
      }
      g.fillPath()
    case .radial:
      let spacing = 2 * Double.pi / Double(spec.density)
      let radius = hypot(rect.width, rect.height) / 2 + 1
      let offset = phase * spacing * (spec.clockwise ? -1 : 1)
      g.beginPath()
      for i in 0..<spec.density {
        let start = Double(i) * spacing + offset
        g.move(to: .zero)
        g.addArc(center: .zero, radius: radius, startAngle: start,
                 endAngle: start + spacing * spec.width, clockwise: false)
        g.closePath()
      }
      g.fillPath()
    }
  }
}
