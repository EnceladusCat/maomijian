import CoreGraphics
import Foundation

enum EditorialMotif: String, Codable, CaseIterable {
  case star, capsule, dot, custom

  var title: String {
    switch self {
    case .star: return L("四角星")
    case .capsule: return L("胶囊")
    case .dot: return L("圆点")
    case .custom: return L("自定义")
    }
  }
}

struct EditorialPattern: Codable, Equatable {
  static let densityRange = 3...14
  static let rpmRange = 0.0...60.0
  static let sizeRange = 0.22...0.80

  var motif = EditorialMotif.star
  var picture: Data?
  var clockwise = true
  var rpm = 9.0
  var globalRotation: Bool?
  var selfRotation: PatternSpin?
  var movement: PatternMovement?
  var density = 6
  var size = 0.56
  var background = "#17263A"
  var phaseFrames = 0
  var rotatesLayout: Bool { globalRotation ?? true }

  var valid: Bool {
    Self.rpmRange.contains(rpm) && Self.densityRange.contains(density) && Self.sizeRange.contains(size)
      && (-maxFrames...maxFrames).contains(phaseFrames)
      && selfRotation?.valid != false && movement?.valid != false
      && (picture?.count ?? 0) <= EditorialCard.maximumPictureBytes
      && (motif != .custom || picture?.isEmpty == false)
  }

  func angle(at frame: Int) -> CGFloat {
    .pi / 12 + (rotatesLayout ? rotation(at: frame, rpm: rpm, clockwise: clockwise) : 0)
  }

  func motifAngle(at frame: Int) -> CGFloat {
    guard motif != .dot, let selfRotation, selfRotation.enabled else { return 0 }
    return rotation(at: frame, rpm: selfRotation.rpm, clockwise: selfRotation.clockwise)
  }

  func gridOffset(at frame: Int, angle: CGFloat, spacing: CGFloat, size: CGSize) -> CGPoint {
    guard let movement, movement.enabled, movement.speed > 0 else { return .zero }
    let direction = -movement.direction * .pi / 180
    let distance = min(size.width, size.height) * movement.speed * seconds(at: frame)
    // Wrap in the rotated grid. Staggered rows repeat at two rows per vertical period.
    return CGPoint(x: (cos(direction - angle) * distance).truncatingRemainder(dividingBy: spacing),
                   y: (sin(direction - angle) * distance).truncatingRemainder(dividingBy: 2 * spacing))
  }

  private func seconds(at frame: Int) -> Double { Double(frame + phaseFrames) / Double(fps) }

  private func rotation(at frame: Int, rpm: Double, clockwise: Bool) -> CGFloat {
    let turns = Double(frame + phaseFrames) * rpm / (Double(fps) * 60)
    let sign: Double = clockwise ? -1 : 1
    return sign * (turns - floor(turns)) * 2 * .pi
  }
}

struct PatternSpin: Codable, Equatable {
  var enabled = true
  var clockwise = true
  var rpm = 20.0

  var valid: Bool { EditorialPattern.rpmRange.contains(rpm) }
}

struct PatternMovement: Codable, Equatable {
  static let speedRange = 0.0...1.5

  var enabled = true
  var direction = 0.0
  var speed = 0.25

  var valid: Bool { (0...360).contains(direction) && Self.speedRange.contains(speed) }
}

enum PatternPaint {
  static func draw(_ spec: EditorialPattern, color: String, in rect: CGRect, frame: Int, context g: CGContext) {
    guard rect.width > 0, rect.height > 0 else { return }
    g.saveGState()
    defer { g.restoreGState() }
    g.clip(to: rect)
    g.setFillColor(ink(spec.background))
    g.fill(rect)

    let angle = spec.angle(at: frame)
    g.translateBy(x: rect.midX, y: rect.midY)
    g.rotate(by: angle)
    let spacing = max(min(rect.width, rect.height), max(rect.width, rect.height) / 2) / CGFloat(spec.density)
    let drift = spec.gridOffset(at: frame, angle: angle, spacing: spacing, size: rect.size)
    g.translateBy(x: drift.x, y: drift.y)
    // Measure the visible region in grid coordinates so motion keeps every edge covered.
    let viewport = CGRect(x: -rect.width / 2, y: -rect.height / 2, width: rect.width, height: rect.height)
      .applying(CGAffineTransform(rotationAngle: -angle)).offsetBy(dx: -drift.x, dy: -drift.y)
    let side = spacing * spec.size
    let spin = spec.motifAngle(at: frame)
    var rotation = CGAffineTransform(rotationAngle: spin)
    let picture = spec.motif == .custom ? spec.picture.flatMap(EditorialCardImages.photo) : nil
    let pictureScale = picture.map { side / CGFloat(max($0.width, $0.height)) } ?? 0
    let imageSize = CGSize(width: CGFloat(picture?.width ?? 0) * pictureScale,
                           height: CGFloat(picture?.height ?? 0) * pictureScale)
    let imageRect = CGRect(x: -imageSize.width / 2, y: -imageSize.height / 2,
                          width: imageSize.width, height: imageSize.height)
    let padding = spin == 0 ? side / 2 : max(side, hypot(imageSize.width, imageSize.height)) / 2
    let bounds = viewport.insetBy(dx: -padding, dy: -padding)
    let firstRow = Int(ceil(bounds.minY / spacing)), lastRow = Int(floor(bounds.maxY / spacing))
    guard firstRow <= lastRow else { return }
    let shape = picture == nil ? motifPath(spec.motif, size: side).copy(using: &rotation) : nil
    let path = CGMutablePath()
    for row in firstRow...lastRow {
      let y = CGFloat(row) * spacing
      let inset = row.isMultiple(of: 2) ? 0 : spacing / 2
      let first = Int(ceil((bounds.minX - inset) / spacing))
      let last = Int(floor((bounds.maxX - inset) / spacing))
      guard first <= last else { continue }
      for column in first...last {
        let x = CGFloat(column) * spacing + inset
        if let picture {
          if spin == 0 {
            g.draw(picture, in: imageRect.offsetBy(dx: x, dy: y))
          } else {
            g.saveGState()
            g.translateBy(x: x, y: y)
            g.concatenate(rotation)
            g.draw(picture, in: imageRect)
            g.restoreGState()
          }
        } else if let shape {
          path.addPath(shape, transform: CGAffineTransform(translationX: x, y: y))
        }
      }
    }
    if shape != nil {
      g.setFillColor(ink(color))
      g.beginPath()
      g.addPath(path)
      g.fillPath()
    }
  }

  private static func motifPath(_ motif: EditorialMotif, size: CGFloat) -> CGPath {
    let r = size / 2
    switch motif {
    case .dot:
      return CGPath(ellipseIn: CGRect(x: -r, y: -r, width: size, height: size), transform: nil)
    case .capsule:
      let h = size * 0.25
      return CGPath(roundedRect: CGRect(x: -r, y: -h, width: size, height: h * 2),
                    cornerWidth: h, cornerHeight: h, transform: nil)
    case .star, .custom:
      let point = r * 0.22
      let path = CGMutablePath()
      path.move(to: CGPoint(x: 0, y: r))
      path.addQuadCurve(to: CGPoint(x: r, y: 0), control: CGPoint(x: point, y: point))
      path.addQuadCurve(to: CGPoint(x: 0, y: -r), control: CGPoint(x: point, y: -point))
      path.addQuadCurve(to: CGPoint(x: -r, y: 0), control: CGPoint(x: -point, y: -point))
      path.addQuadCurve(to: CGPoint(x: 0, y: r), control: CGPoint(x: -point, y: point))
      path.closeSubpath()
      return path
    }
  }
}
