import AppKit

/// Store display-local fractions in preferences. Display IDs may change on reconnect.
struct RecordingRegionMemory {
  let display: String
  var defaults: UserDefaults = .standard
  private var key: String { "editor.recording.region.v1." + display }

  func save(_ rect: CGRect, in size: CGSize) {
    guard size.width > 0, size.height > 0, !rect.isEmpty,
      CGRect(origin: .zero, size: size).contains(rect) else { return }
    let unit = CGRect(x: rect.minX / size.width, y: rect.minY / size.height,
      width: rect.width / size.width, height: rect.height / size.height)
    if let data = try? JSONEncoder().encode(unit) { defaults.set(data, forKey: key) }
  }

  func restore(in size: CGSize) -> CGRect? {
    guard let data = defaults.data(forKey: key),
      let unit = try? JSONDecoder().decode(CGRect.self, from: data),
      unit.size.width > 0, unit.size.height > 0, unit.minX >= 0, unit.minY >= 0,
      unit.maxX <= 1.000001, unit.maxY <= 1.000001 else { return nil }
    let width = min(size.width, max(64, (unit.width * size.width).rounded()))
    let height = min(size.height, max(64, (unit.height * size.height).rounded()))
    return CGRect(x: min((unit.minX * size.width).rounded(), size.width - width),
      y: min((unit.minY * size.height).rounded(), size.height - height),
      width: width, height: height)
  }
}

/// Coordinates are local to the selected display, with the origin at its upper left.
struct RecordingRegion {
  private let screen: CGRect
  private(set) var rect: CGRect
  private var drag: Drag?

  private struct Drag {
    let point: CGPoint
    let original: CGRect
    let mode: Mode
  }

  private enum Mode {
    case move, create, resize(x: Int, y: Int)
  }

  init(size: CGSize, memory: RecordingRegionMemory? = nil) {
    screen = CGRect(origin: .zero, size: size)
    rect = memory?.restore(in: size) ?? screen.insetBy(dx: size.width * 0.15, dy: size.height * 0.15).integral
  }

  var handles: [CGPoint] {
    [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
     CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.maxY)]
  }

  mutating func begin(at point: CGPoint) {
    let grip: CGFloat = 10
    var mode = Mode.create
    if (rect.minX - grip...rect.maxX + grip).contains(point.x),
      (rect.minY - grip...rect.maxY + grip).contains(point.y) {
      let x = abs(point.x - rect.minX) <= grip ? -1 : abs(point.x - rect.maxX) <= grip ? 1 : 0
      let y = abs(point.y - rect.minY) <= grip ? -1 : abs(point.y - rect.maxY) <= grip ? 1 : 0
      mode = x == 0 && y == 0 ? .move : .resize(x: x, y: y)
    }
    drag = Drag(point: point, original: rect, mode: mode)
  }

  mutating func update(to input: CGPoint) {
    guard let drag else { return }
    // Measure from mouseDown, even when the press was off-center in a grip.
    // Rounding the rectangle outwards would grow both axes on fractional moves.
    let dx = (input.x - drag.point.x).rounded()
    let dy = (input.y - drag.point.y).rounded()
    let minWidth = min(64, screen.width)
    let minHeight = min(64, screen.height)
    let start = drag.original
    switch drag.mode {
    case .move:
      rect = CGRect(origin: CGPoint(
        x: bound(start.minX + dx, 0, screen.width - start.width),
        y: bound(start.minY + dy, 0, screen.height - start.height)), size: start.size)
    case .create:
      let x = bound(drag.point.x.rounded(), 0, screen.width)
      let y = bound(drag.point.y.rounded(), 0, screen.height)
      let new = CGRect(x: x, y: y, width: bound(x + dx, 0, screen.width) - x,
        height: bound(y + dy, 0, screen.height) - y).standardized
      if new.width >= minWidth && new.height >= minHeight { rect = new }
    case .resize(let x, let y):
      let left = x < 0 ? bound(start.minX + dx, 0, start.maxX - minWidth) : start.minX
      let right = x > 0 ? bound(start.maxX + dx, start.minX + minWidth, screen.width) : start.maxX
      let top = y < 0 ? bound(start.minY + dy, 0, start.maxY - minHeight) : start.minY
      let bottom = y > 0 ? bound(start.maxY + dy, start.minY + minHeight, screen.height) : start.maxY
      rect = CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }
  }

  mutating func end() { drag = nil }
}

final class RecordingRegionView: NSView {
  private(set) var region: RecordingRegion
  var useRegion = false {
    didSet {
      if !useRegion { region.end() }
      needsDisplay = true
    }
  }

  private let memory: RecordingRegionMemory
  private var original: CGRect?

  init(size: CGSize, memory: RecordingRegionMemory) {
    self.memory = memory
    region = RecordingRegion(size: size, memory: memory)
    super.init(frame: CGRect(origin: .zero, size: size))
    setAccessibilityLabel(L("拖动框选录屏区域"))
  }
  required init?(coder: NSCoder) { fatalError() }
  override var isFlipped: Bool { true }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)
    let accent = NSColor(srgbRed: 0.67, green: 0.65, blue: 1, alpha: 1)
    let rect = useRegion ? region.rect : bounds.insetBy(dx: 2, dy: 2)
    if useRegion {
      let shade = NSBezierPath(rect: bounds)
      shade.appendRect(rect)
      shade.windingRule = .evenOdd
      NSColor.black.withAlphaComponent(0.45).setFill()
      shade.fill()
    }
    accent.setStroke()
    let outline = NSBezierPath(rect: rect)
    outline.lineWidth = useRegion ? 2 : 3
    outline.stroke()
    if useRegion {
      accent.setFill()
      for point in region.handles {
        NSBezierPath(roundedRect: CGRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8),
          xRadius: 2, yRadius: 2).fill()
      }
    }
  }

  override func mouseDown(with event: NSEvent) {
    guard useRegion else { return }
    original = region.rect
    region.begin(at: convert(event.locationInWindow, from: nil))
  }

  override func mouseDragged(with event: NSEvent) {
    updateDrag(with: event)
  }

  private func updateDrag(with event: NSEvent) {
    let before = region.rect
    region.update(to: convert(event.locationInWindow, from: nil))
    if region.rect != before { needsDisplay = true }
  }

  override func mouseUp(with event: NSEvent) {
    // AppKit may coalesce the last few drag events before the release.
    updateDrag(with: event)
    region.end()
    if useRegion, let original, original != region.rect {
      memory.save(region.rect, in: bounds.size)
    }
    original = nil
  }
}
