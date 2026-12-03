import AppKit
import CoreText

enum ScrollingDirection: String, Codable, CaseIterable {
  case left, right, up, down

  var vertical: Bool { self == .up || self == .down }
  var sign: CGFloat { self == .right || self == .up ? 1 : -1 }
  var title: String {
    switch self {
    case .left: return L("向左滚动")
    case .right: return L("向右滚动")
    case .up: return L("向上滚动")
    case .down: return L("向下滚动")
    }
  }
}

struct EditorialScroller: Codable, Equatable {
  static let bandPosition = 0.88
  static let bandHeight = 0.13
  static let verticalPosition = 0.5
  static let verticalHeight = 0.72
  static let speedRange = 20.0...2000.0

  var direction = ScrollingDirection.left
  var speed = 320.0
  var repeats = true
  var font = ""
  var fontSize = 56.0
  var bold = true
  var background = "#111827"
  var backgroundOpacity = 0.85
  var phaseFrames = 0

  var valid: Bool {
    Self.speedRange.contains(speed) && fontSize.isFinite && fontSize >= 8
      && (0...1).contains(backgroundOpacity) && (-maxFrames...maxFrames).contains(phaseFrames)
  }
}

extension Clip {
  mutating func setScrollingDirection(_ direction: ScrollingDirection) {
    guard var settings = editorial?.scrollingSettings else { return }
    if direction.vertical != settings.direction.vertical {
      let oldY = settings.direction.vertical ? EditorialScroller.verticalPosition : EditorialScroller.bandPosition
      let oldHeight = settings.direction.vertical ? EditorialScroller.verticalHeight : EditorialScroller.bandHeight
      if y == oldY && h == oldHeight {
        y = direction.vertical ? EditorialScroller.verticalPosition : EditorialScroller.bandPosition
        h = direction.vertical ? EditorialScroller.verticalHeight : EditorialScroller.bandHeight
      }
    }
    settings.direction = direction
    editorial?.scroller = settings
  }
}

struct ScrollingTextLayout {
  let extent: CGFloat
  private let lines: [(CTLine, CGPoint)]
  private let linePadding: CGFloat

  init(_ text: String, settings: EditorialScroller, color: String, width: CGFloat, unit: CGFloat) {
    let size = max(1, min(4096, settings.fontSize * unit))
    let font = textFont(settings.font, bold: settings.bold, size: size)
    let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
      .replacingOccurrences(of: "\r", with: "\n")
    let attributes: [NSAttributedString.Key: Any] = [
      .font: font, .foregroundColor: NSColor(cgColor: ink(color)) ?? .white,
    ]
    linePadding = size * 2
    if settings.direction.vertical {
      let paragraph = NSMutableParagraphStyle()
      paragraph.alignment = .center
      paragraph.lineBreakMode = .byWordWrapping
      paragraph.lineSpacing = size * 0.18
      var style = attributes
      style[.paragraphStyle] = paragraph
      let attributed = NSAttributedString(string: normalized, attributes: style)
      let typesetter = CTFramesetterCreateWithAttributedString(attributed)
      let margin = min(width * 0.12, 32 * unit)
      let lineWidth = max(1, width - margin * 2)
      let measure = CTFramesetterSuggestFrameSizeWithConstraints(typesetter, CFRangeMake(0, 0), nil,
        CGSize(width: lineWidth, height: CGFloat.greatestFiniteMagnitude), nil)
      extent = ceil(measure.height) + 2
      let path = CGPath(rect: CGRect(x: margin, y: 0, width: lineWidth, height: extent), transform: nil)
      let frame = CTFramesetterCreateFrame(typesetter, CFRangeMake(0, 0), path, nil)
      lines = textLines(frame, origin: path.boundingBoxOfPath.origin)
    } else {
      let text = normalized.components(separatedBy: .newlines).joined(separator: "   ")
      let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
      var ascent: CGFloat = 0
      var descent: CGFloat = 0
      let width = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
      let glyphs = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
      let left = glyphs.isNull ? 0 : min(0, glyphs.minX)
      extent = max(width, glyphs.isNull ? 0 : glyphs.maxX) - left
      lines = [(line, CGPoint(x: -left, y: (descent - ascent) / 2))]
    }
  }

  func draw(_ spec: EditorialScroller, frame: Int, in rect: CGRect, unit: CGFloat, context g: CGContext) {
    g.saveGState()
    defer { g.restoreGState() }
    g.clip(to: rect)
    if spec.backgroundOpacity > 0 {
      g.setFillColor(ink(spec.background, spec.backgroundOpacity))
      g.fill(rect)
    }
    guard extent > 0, !lines.isEmpty, rect.width > 0, rect.height > 0 else { return }
    let vertical = spec.direction.vertical
    let low = vertical ? rect.minY : rect.minX
    let high = vertical ? rect.maxY : rect.maxX
    let forward = spec.direction.sign > 0
    let displacement = spec.direction.sign * CGFloat(frame + spec.phaseFrames) * spec.speed * unit / CGFloat(fps)
    let spacing = extent + max(40 * unit, (high - low) * 0.14)
    let first: CGFloat
    let last: CGFloat
    if spec.repeats {
      let padding = min(24 * unit, (high - low) / 8)
      let initial = vertical ? high - extent - padding : low + padding
      let origin = initial + displacement.truncatingRemainder(dividingBy: spacing)
      first = origin + (floor((low - origin - extent) / spacing) + 1) * spacing
      last = high
    } else {
      first = (forward ? low - extent : high) + displacement
      last = min(high, first + spacing / 2)
    }
    g.textMatrix = .identity
    for location in stride(from: first, to: last, by: spacing) where location + extent > low {
      let offset = vertical ? CGPoint(x: rect.minX, y: location) : CGPoint(x: location, y: rect.midY)
      for (line, point) in lines {
        let baseline = CGPoint(x: offset.x + point.x, y: offset.y + point.y)
        guard baseline.y + linePadding >= rect.minY, baseline.y - linePadding <= rect.maxY else { continue }
        g.textPosition = baseline
        CTLineDraw(line, g)
      }
    }
  }
}
