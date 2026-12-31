import Accelerate
import AppKit
import CoreGraphics
import CoreText

let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
let bgra = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
func bitmap(_ w: Int, _ h: Int, data: UnsafeMutableRawPointer? = nil, row: Int? = nil) -> CGContext?
{
  CGContext(
    data: data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: row ?? w * 4, space: rgb,
    bitmapInfo: bgra)
}
func ink(_ hex: String, _ alpha: CGFloat = 1) -> CGColor {
  let v = UInt32(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0xFFFFFF
  return CGColor(
    srgbRed: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255,
    blue: CGFloat(v & 255) / 255, alpha: alpha)
}
func textFont(_ family: String, bold: Bool, size: CGFloat) -> NSFont {
  if !family.isEmpty, let font = NSFontManager.shared.font(
    withFamily: family, traits: bold ? .boldFontMask : [], weight: bold ? 8 : 5, size: size)
  {
    return font
  }
  return .systemFont(ofSize: size, weight: bold ? .semibold : .regular)
}

func setTextShadow(_ shadow: TextShadow, unit: CGFloat, in g: CGContext) {
  g.setShadow(offset: CGSize(width: shadow.x * unit, height: -shadow.y * unit),
              blur: shadow.blur * unit, color: ink(shadow.color, shadow.opacity))
}

// Shape glyphs at a normal font size and draw them into the output canvas.
// Increasing the authored size never allocates a larger bitmap.
private struct FixedText {
  private let lines: [(CTLine, CGPoint)]
  private let face: CGPath?
  init(_ text: String, appearance: TextAppearance, color: CGColor, relief: ReliefStyle?) {
    lines = fixedTextLines(text, appearance: appearance, color: color)
    face = relief != nil || appearance.activeDuotone != nil ? glyphFace(lines) : nil
  }

  func draw(
    _ appearance: TextAppearance, unit: CGFloat, relief: ReliefStyle?, color: CGColor,
    in g: CGContext
  ) {
    // Keep Core Graphics coordinates representable even for numbers far beyond the canvas.
    let scale = min(appearance.size / fixedTextPointSize * unit, 65536)
    let shadow = appearance.shadow ?? TextShadow()
    let useShadow = shadow.enabled && shadow.opacity > 0
    g.saveGState()
    if useShadow {
      setTextShadow(shadow, unit: unit, in: g)
      g.beginTransparencyLayer(auxiliaryInfo: nil)
    }
    g.saveGState()
    g.scaleBy(x: scale, y: scale)
    g.textMatrix = .identity
    if let relief, let face { ReliefPaint.depth(face, relief, color, unit / scale, in: g) }
    let outline = appearance.outline
    if outline.style != .none {
      configureOutline(outline, width: max(0.5, outline.width * unit) / scale, in: g)
      for (line, baseline) in lines { traceGlyphs(line, baseline: baseline, in: g) }
    }
    for (line, baseline) in lines {
      g.textPosition = baseline
      CTLineDraw(line, g)
    }
    if let duotone = appearance.activeDuotone, let face {
      TextColorPaint.draw(duotone, face: face, in: g)
    } else if let relief, let face {
      ReliefPaint.front(face, relief, color, in: g)
    }
    g.restoreGState()
    if useShadow { g.endTransparencyLayer() }
    g.restoreGState()
  }
}

let fixedTextPointSize = 64.0

func fixedTextLines(
  _ text: String, appearance: TextAppearance, color: CGColor, animateCharacters: Bool = false
) -> [(CTLine, CGPoint)] {
  let font = textFont(appearance.font, bold: appearance.bold, size: fixedTextPointSize)
  var attributes: [NSAttributedString.Key: Any] = [
    .font: font, .foregroundColor: NSColor(cgColor: color) ?? .white,
  ]
  if animateCharacters { attributes[.ligature] = 0 }
  let rows = text.components(separatedBy: "\n")
  let spacing = font.ascender - font.descender + font.leading
  let top = Double(rows.count - 1) * spacing / 2 - (font.ascender + font.descender) / 2
  return rows.enumerated().map { index, row in
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: row, attributes: attributes))
    let width = CTLineGetTypographicBounds(line, nil, nil, nil)
    return (line, CGPoint(x: -width / 2, y: top - Double(index) * spacing))
  }
}

struct WrappedText {
  let frame: CTFrame
  let origin: CGPoint
  let measured: CGSize
  let fontSize: CGFloat
  let padding: CGFloat
  var lines: [(CTLine, CGPoint)] { textLines(frame, origin: origin) }

  func draw(lifted range: Range<Int>, by offset: CGFloat, in g: CGContext) {
    g.saveGState()
    defer { g.restoreGState() }
    g.textMatrix = .identity
    for (line, baseline) in lines {
      for run in CTLineGetGlyphRuns(line) as! [CTRun] {
        let count = CTRunGetGlyphCount(run)
        guard count > 0 else { continue }
        let string = CTRunGetStringRange(run)
        let bounds = string.location..<(string.location + string.length)
        let overlaps = bounds.overlaps(range)
        if !overlaps || (range.lowerBound <= bounds.lowerBound && bounds.upperBound <= range.upperBound) {
          let dy = overlaps ? offset : 0
          g.textPosition = CGPoint(x: baseline.x, y: baseline.y + dy)
          CTRunDraw(run, g, CFRange(location: 0, length: 0))
          continue
        }
        var indices = [CFIndex](repeating: 0, count: count)
        CTRunGetStringIndices(run, CFRange(location: 0, length: 0), &indices)
        var start = 0
        for i in 1...count where i == count || range.contains(indices[i]) != range.contains(indices[start]) {
          let dy = range.contains(indices[start]) ? offset : 0
          g.textPosition = CGPoint(x: baseline.x, y: baseline.y + dy)
          CTRunDraw(run, g, CFRange(location: start, length: i - start))
          start = i
        }
      }
    }
  }

  init(_ c: Clip, in rect: CGRect, unit: CGFloat, style: CaptionStyle? = nil, spokenPrefix: Int = 0) {
    let caption = c.kind == .caption ? style : nil
    let appearance = c.kind == .caption ? nil : c.textAppearance
    let outline = appearance?.outline
    let col = ink(c.color)
    let relief = c.relief
    let pad = min(
      max(2, rect.height * 0.07, (caption?.outlineWidth ?? outline?.width ?? 0) * unit,
          relief == nil ? 0 : 16 * unit),
      (min(rect.width, rect.height) - 1) / 2)

    let box = rect.insetBy(dx: pad, dy: pad)
    let para = NSMutableParagraphStyle()
    para.alignment = .center
    para.lineBreakMode = .byWordWrapping
    var fs =
      caption.map { $0.fontSize * unit } ?? appearance.map { $0.size * unit }
      ?? (rect.height * (c.kind == .caption ? (c.captionTranslation == nil ? 0.60 : 0.30) : 0.71))
    let text = c.kind == .caption ? c.captionText : c.text
    var setter: CTFramesetter!
    var measured = CGSize.zero
    for _ in 0..<32 {
      let pointSize = max(2, fs)
      let bold = caption?.bold ?? appearance?.bold ?? true
      let family = caption?.font ?? appearance?.font ?? ""
      var attributes: [NSAttributedString.Key: Any] = [
        .font: textFont(family, bold: bold, size: pointSize),
        .foregroundColor: NSColor(cgColor: caption.map { ink($0.foreground) } ?? col) ?? .white,
        .paragraphStyle: para,
      ]
      if let style = caption, style.outlineWidth > 0 {
        attributes[.strokeColor] = NSColor(cgColor: ink(style.outline))
        attributes[.strokeWidth] = -100 * style.outlineWidth * unit / pointSize
      }
      if c.kind == .text && c.textAnimation?.characters == true { attributes[.ligature] = 0 }
      let attr = NSMutableAttributedString(string: text, attributes: attributes)
      if let caption, spokenPrefix > 0, let color = NSColor(cgColor: ink(caption.spokenColor)) {
        attr.addAttribute(.foregroundColor, value: color, range: NSRange(location: 0, length: spokenPrefix))
      }
      setter = CTFramesetterCreateWithAttributedString(attr)
      measured = CTFramesetterSuggestFrameSizeWithConstraints(
        setter, CFRangeMake(0, 0), nil,
        CGSize(width: box.width, height: CGFloat.greatestFiniteMagnitude), nil)
      if measured.height <= box.height { break }
      fs *= 0.87
    }
    let rh = min(box.height, ceil(measured.height) + 1)
    let path = CGPath(
      rect: CGRect(x: box.minX, y: (rect.height - rh) / 2, width: box.width, height: rh),
      transform: nil)
    frame = CTFramesetterCreateFrame(setter, CFRangeMake(0, 0), path, nil)
    origin = path.boundingBoxOfPath.origin
    self.measured = measured
    fontSize = fs
    padding = pad
  }
}

private func captionBaseHeight(_ c: Clip, size: CGSize, style: CaptionStyle?) -> CGFloat {
  let original = size.height * c.h
  guard c.kind == .caption, let style else { return original }
  let unit = min(size.width, size.height) / 1080
  return max(original, (style.fontSize * 1.6 + style.outlineWidth * 2 + 18) * unit)
}

func artworkBounds(_ c: Clip, size: CGSize, style: CaptionStyle?) -> CGRect {
  let width = c.w * size.width
  let base = captionBaseHeight(c, size: size, style: style)
  let height = c.kind == .caption && c.captionTranslation != nil ? min(base * 2, max(base, size.height)) : base
  // Keep the lower edge in the same place when a second language is added.
  return CGRect(x: -width / 2, y: -base / 2, width: width, height: height)
}
func artwork(
  _ c: Clip, size: CGSize, style: CaptionStyle? = nil, waitingForReveal: Bool = false, localFrame: Int = 0
) -> CGImage? {
  let w = max(2, Int((c.w * size.width).rounded()))
  let h = max(2, Int(artworkBounds(c, size: size, style: style).height.rounded()))
  guard let g = bitmap(w, h) else { return nil }
  let rect = CGRect(x: 0, y: 0, width: w, height: h)
  let col = ink(c.color)
  let relief = c.relief
  g.setFillColor(col)
  g.setStrokeColor(col)
  switch c.kind {
  case .editorial:
    guard let spec = c.editorial else { return nil }
    if let settings = spec.scrollingSettings {
      let unit = min(size.width, size.height) / 1080
      ScrollingTextLayout(c.text, settings: settings, color: c.color, width: rect.width, unit: unit)
        .draw(settings, frame: 0, in: rect, unit: unit, context: g)
    } else {
      EditorialPaint.draw(spec, title: c.text, accent: c.color, in: rect,
                          progress: waitingForReveal ? 0 : 1, frame: localFrame, context: g)
    }
  case .rectangle, .ellipse:
    ShapePaint.draw(c, in: rect, canvas: size, color: col, context: g)
  case .arrow:
    let unit = min(size.width, size.height) / 1080
    let face = relief == nil ? rect : ReliefPaint.faceRect(rect, unit: unit)
    let neck = face.maxX - min(face.width * 0.45, face.height * 1.25)
    let mid = face.midY, stem = face.height * 0.135
    let path = CGMutablePath()
    path.addLines(between: [
      CGPoint(x: face.minX, y: mid - stem), CGPoint(x: neck, y: mid - stem),
      CGPoint(x: neck, y: face.minY), CGPoint(x: face.maxX, y: mid),
      CGPoint(x: neck, y: face.maxY), CGPoint(x: neck, y: mid + stem),
      CGPoint(x: face.minX, y: mid + stem),
    ])
    path.closeSubpath()
    if let relief {
      ReliefPaint.draw(path, relief, col, unit, in: g)
    } else {
      g.addPath(path)
      g.fillPath()
    }
  case .text, .caption, .timer:
    let caption = c.kind == .caption ? style : nil
    let unit = min(size.width, size.height) / 1080
    let appearance = c.kind == .caption ? nil : c.textAppearance
    let outline = appearance?.outline
    let spoken = c.captionHighlight(at: localFrame, style: caption)
    let layout = WrappedText(c, in: rect, unit: unit, style: style, spokenPrefix: spoken.prefix)
    let pad = layout.padding
    let measured = layout.measured
    if c.kind == .caption && !c.captionText.isEmpty {
      let bw = min(rect.width, max(10, measured.width + 4 * pad))
      let bh = min(rect.height, measured.height + 2 * pad)
      let back = CGRect(x: (rect.width - bw) / 2, y: (rect.height - bh) / 2, width: bw, height: bh)
      let radius = min(min(bw, bh) / 2, caption.map { $0.radius * unit } ?? pad)
      let path = CGPath(
        roundedRect: back, cornerWidth: radius, cornerHeight: radius, transform: nil)
      g.setFillColor(ink(caption?.background ?? "#111827", caption?.backgroundOpacity ?? 0.82))
      g.addPath(path)
      g.fillPath()
      if let style = caption, style.border != .none {
        let line = style.borderWidth * unit
        let innerRadius = max(0, radius - line / 2)
        g.setStrokeColor(ink(style.borderColor))
        g.setLineWidth(line)
        if style.border == .dashed { g.setLineDash(phase: 0, lengths: [3 * line, 2 * line]) }
        g.addPath(
          CGPath(
            roundedRect: back.insetBy(dx: line / 2, dy: line / 2), cornerWidth: innerRadius,
            cornerHeight: innerRadius, transform: nil))
        g.strokePath()
      }
    } else if appearance?.shadow == nil && relief == nil {
      g.setShadow(
        offset: CGSize(width: 0, height: -1), blur: max(1, layout.fontSize * 0.08), color: ink("#000000", 0.8))
    }
    let textFrame = layout.frame
    let origin = layout.origin
    let duotone = c.kind == .text ? appearance?.activeDuotone : nil
    let face = relief != nil || duotone != nil ? glyphFace(layout.lines) : nil
    if let relief, let face { ReliefPaint.depth(face, relief, col, unit, in: g) }
    if let outline, outline.style != .none {
      traceGlyphs(textFrame, outline, origin: origin, scale: unit, in: g)
    }
    if let lifted = spoken.liftedRange {
      let rise = min(layout.fontSize * 0.17, layout.padding * 0.85)
      layout.draw(lifted: lifted, by: rise * spoken.lift, in: g)
    } else {
      CTFrameDraw(textFrame, g)
    }
    if let duotone, let face {
      g.setShadow(offset: .zero, blur: 0, color: nil)
      TextColorPaint.draw(duotone, face: face, in: g)
    } else if let relief, let face {
      ReliefPaint.front(face, relief, col, in: g)
    }
  default: return nil
  }
  return g.makeImage()
}
private func traceGlyphs(
  _ frame: CTFrame, _ outline: VisualBorder, origin: CGPoint, scale: CGFloat, in g: CGContext
) {
  g.saveGState()
  configureOutline(outline, width: max(0.5, outline.width * scale), in: g)
  for (line, baseline) in textLines(frame, origin: origin) { traceGlyphs(line, baseline: baseline, in: g) }
  g.restoreGState()
}

func textLines(_ frame: CTFrame, origin: CGPoint) -> [(CTLine, CGPoint)] {
  let lines = CTFrameGetLines(frame) as! [CTLine]
  guard !lines.isEmpty else { return [] }
  var origins = [CGPoint](repeating: .zero, count: lines.count)
  CTFrameGetLineOrigins(frame, CFRangeMake(0, 0), &origins)
  return zip(lines, origins).map { ($0, CGPoint(x: origin.x + $1.x, y: origin.y + $1.y)) }
}

private func glyphFace(_ lines: [(CTLine, CGPoint)]) -> CGPath {
  let path = CGMutablePath()
  for (line, baseline) in lines { visitGlyphs(line, baseline: baseline) { path.addPath($0) } }
  return path
}

func configureOutline(_ outline: VisualBorder, width: CGFloat, in g: CGContext) {
  g.setStrokeColor(ink(outline.color))
  g.setLineJoin(.round)
  g.setLineWidth(width * 2)
  if outline.style == .dashed { g.setLineDash(phase: 0, lengths: [3 * width, 2 * width]) }
}

private func traceGlyphs(_ line: CTLine, baseline: CGPoint, in g: CGContext) {
  visitGlyphs(line, baseline: baseline) {
    g.addPath($0)
    g.strokePath()
  }
}

private func visitGlyphs(_ line: CTLine, baseline: CGPoint, _ visit: (CGPath) -> Void) {
  for run in CTLineGetGlyphRuns(line) as! [CTRun] {
    let attributes = CTRunGetAttributes(run) as NSDictionary
    guard let font = attributes[kCTFontAttributeName] else { continue }
    for index in 0..<CTRunGetGlyphCount(run) {
      var glyph: CGGlyph = 0
      var position = CGPoint.zero
      CTRunGetGlyphs(run, CFRangeMake(index, 1), &glyph)
      CTRunGetPositions(run, CFRangeMake(index, 1), &position)
      var transform = CGAffineTransform(translationX: baseline.x + position.x, y: baseline.y + position.y)
      if let outlinePath = CTFontCreatePathForGlyph(font as! CTFont, glyph, &transform) {
        visit(outlinePath)
      }
    }
  }
}

struct Picture {
  let image: CGImage
  var transform = CGAffineTransform.identity
  var still = false
  var opaque = false
}
private func ease(_ p: Double) -> Double {
  let t = bound(p, 0, 1)
  return t * t * (3 - 2 * t)
}
struct SlidePhase {
  let travel: Double, blur: Double
  init(_ t: Double) {
    travel = ease((t - 0.26) / 0.67)
    blur = ease(t / 0.24) * (1 - ease((t - 0.76) / 0.24))
  }
  var overlap: Double { min(0.46, min(travel, 1 - travel) * 1.2) }
}
private func smear(_ image: CGImage, amount: Double) -> CGImage {
  guard amount >= 1, let a = bitmap(image.width, image.height) else { return image }
  a.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
  return horizontalExposure(a, radius: amount) ?? image
}
private func horizontalExposure(_ a: CGContext, radius: Double) -> CGImage? {
  guard radius >= 1, let b = bitmap(a.width, a.height),
    let src = a.data, let dst = b.data
  else { return nil }
  var u = vImage_Buffer(
    data: src, height: UInt(a.height), width: UInt(a.width), rowBytes: a.bytesPerRow)
  var v = vImage_Buffer(
    data: dst, height: UInt(a.height), width: UInt(a.width), rowBytes: b.bytesPerRow)
  let kernel = UInt32(min((a.width - 1) / 2, Int(radius)) * 2 + 1)
  guard
    vImageBoxConvolve_ARGB8888(&u, &v, nil, 0, 0, 1, kernel, nil, vImage_Flags(kvImageEdgeExtend))
      == kvImageNoError
  else { return nil }
  return b.makeImage()
}
private let slideFeather = CGGradient(
  colorsSpace: rgb, colors: [ink("#FFFFFF", 0), ink("#FFFFFF")] as CFArray, locations: [0, 1])!
// Keep just one filtered video frame per export. Comparing decoded pixels also
// covers repeated frames in screen recordings with variable frame rates.
private final class FilteredVideoFrame {
  let clip: UUID
  let filters: [ClipFilter]
  let pixels: CFData
  let width: Int, height: Int, stride: Int
  let ready = DispatchGroup()
  var result: CGImage?

  init(_ image: CGImage, _ pixels: CFData, _ clip: UUID, _ filters: [ClipFilter]) {
    self.clip = clip
    self.filters = filters
    self.pixels = pixels
    width = image.width
    height = image.height
    stride = image.bytesPerRow
    ready.enter()
  }

  func matches(_ image: CGImage, _ data: CFData, _ id: UUID, _ effects: [ClipFilter]) -> Bool {
    clip == id && filters == effects && image.width == width && image.height == height
      && image.bytesPerRow == stride && CFEqual(data, pixels)
  }
}

final class FramePainter {
  let size: CGSize
  let project: Project
  private let preview: Bool
  private let motionPreview: FramePainter?
  private let artworkJoins: [UUID: [Project.Join]]
  private let groupedArtworkJoins: [UUID: ArtworkGroupSeam]
  private let groupMembers: GroupTransitionMembers
  private let transitionEdges: GroupTransitionEdges
  private let sceneGroups: Set<UUID>
  private let artworkEdgeGroups: Set<UUID>
  private let clipOrder: [UUID: Int]
  private let trackDepth: [UUID: Int]?
  private let audioSignals: [UUID: AudioSignalTrack]
  private let audioMotionSignals: [AudioMotionSource: AudioSignalTrack]
  private var animatedText = [UUID: (Clip, AnimatedTextLayout)]()
  private struct ArtworkKey: Hashable {
    let id: UUID
    let variant: Int
  }
  // Budget raster bytes rather than assuming a subtitle and a full-frame
  // graphic cost the same. Keep layers used together hot even at 4K.
  private struct ArtworkEntry {
    let text: String
    let waiting: Bool
    let spoken: CaptionSpeechHighlight
    let color: String
    let number: Double?
    let image: CGImage
    var lastFrame: Int
    var access: UInt64
    var cost: Int { image.bytesPerRow * image.height }
  }
  private var artworks = [ArtworkKey: ArtworkEntry]()
  private var artworkBytes = 0
  private var artworkAccess: UInt64 = 0
  private static let artworkBudget = 16 * 1024 * 1024
  private var textLayouts = [UUID: (text: String, appearance: TextAppearance, color: String, layout: FixedText)]()
  private var scrollLayouts = [UUID: (
    text: String, settings: EditorialScroller, color: String, width: CGFloat, layout: ScrollingTextLayout)]()
  private var chartLayouts = [UUID: (
    spec: ChartSpec, aspect: Double, color: String, appearance: ChartAppearance?, layout: ChartLayout)]()
  private let finishedCharts: NSCache<NSUUID, CGImage> = {
    let cache = NSCache<NSUUID, CGImage>()
    cache.totalCostLimit = 32 * 1024 * 1024
    return cache
  }()
  private let filteredImages: NSCache<NSString, CGImage> = {
    let cache = NSCache<NSString, CGImage>()
    cache.totalCostLimit = 64 * 1024 * 1024
    return cache
  }()
  private let lock = NSLock()
  private struct ArtworkGroupSeam {
    let join: Project.Join
    let outgoing: [Clip]
    let entering: [Clip]
    let members: Set<UUID>
  }

  init(
    _ project: Project, _ size: CGSize, preview: Bool = false,
    audioSignals: [UUID: AudioSignalTrack] = [:], audioMotionSignals: [AudioMotionSource: AudioSignalTrack] = [:]
  ) {
    self.project = project
    self.size = size
    self.preview = preview
    self.audioSignals = audioSignals
    self.audioMotionSignals = audioMotionSignals
    trackDepth = project.visualTrackDepth()
    let members = GroupTransitionMembers(project.clips)
    groupMembers = members
    transitionEdges = GroupTransitionEdges(project.clips)
    let sceneGroups = Set(project.clips.lazy.filter { $0.kind == .video || $0.kind.isRegion }.compactMap(\.groupID))
    self.sceneGroups = sceneGroups
    var links: [UUID: [Project.Join]] = [:]
    var groupedLinks: [UUID: ArtworkGroupSeam] = [:]
    for join in project.artworkJoins where join.active {
      links[join.before.id, default: []].append(join)
      links[join.after.id, default: []].append(join)
      let outgoing = join.before.groupID.map(sceneGroups.contains) == true
        ? [] : members.ending(with: join.before, at: join.frame)
      let entering = join.after.groupID.map(sceneGroups.contains) == true
        ? [] : members.starting(with: join.after, at: join.frame)
      if outgoing.count > 1 || entering.count > 1 {
        let before = outgoing.isEmpty ? [join.before] : outgoing
        let after = entering.isEmpty ? [join.after] : entering
        groupedLinks[join.id] = ArtworkGroupSeam(join: join, outgoing: before, entering: after,
          members: Set((before + after).map(\.id)))
      }
    }
    artworkJoins = links
    groupedArtworkJoins = groupedLinks
    artworkEdgeGroups = Set(project.clips.lazy.filter {
      $0.kind.supportsArtworkTransitions && ($0.startEffect != nil || $0.endEffect != nil)
    }.compactMap(\.groupID)).subtracting(sceneGroups)
    clipOrder = project.clips.contains { $0.groupID != nil && !$0.kind.isMedia } ? Dictionary(
      uniqueKeysWithValues: project.clips.enumerated().map { ($0.element.id, $0.offset) })
      : [:]
    let scale = 480 / min(size.width, size.height)
    if preview, scale < 1 {
      motionPreview = FramePainter(
        project,
        CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded()),
        preview: true, audioSignals: audioSignals, audioMotionSignals: audioMotionSignals)
    } else {
      motionPreview = nil
    }
  }
  func audioMotionLevel(for clip: Clip, at frame: Int) -> Double {
    guard clip.motion == .audioPulse else { return 0 }
    let source = (clip.audioMotion ?? AudioMotion()).source
    let sample = bound(frame, clip.start, clip.end - 1)
    return audioMotionSignals[source]?.pulse(at: sample) ?? 0
  }

  func transitionRange(of clip: Clip, at side: ClipEnd) -> Range<Int>? {
    transitionEdges.range(of: clip, at: side)
  }

  private func image(for c: Clip, at frame: Int, waitingForReveal: Bool = false) -> CGImage? {
    let text = c.displayedText(at: frame)
    let spoken = c.captionHighlight(at: frame - c.start, style: project.captionStyle)
    let key = ArtworkKey(id: c.id, variant: c.editorial?.textureVariant(at: frame - c.start) ?? 0)
    lock.lock()
    defer { lock.unlock() }
    artworkAccess &+= 1
    if let cached = artworks[key], cached.text == text, cached.waiting == waitingForReveal, cached.spoken == spoken,
      cached.color == c.color, cached.number == c.editorial?.value {
      artworks[key]?.lastFrame = frame
      artworks[key]?.access = artworkAccess
      return cached.image
    }
    var drawing = c
    drawing.text = text
    guard let result = artwork(drawing, size: size, style: project.captionStyle,
                               waitingForReveal: waitingForReveal, localFrame: frame - c.start) else { return nil }
    let entry = ArtworkEntry(text: text, waiting: waitingForReveal, spoken: spoken,
                             color:c.color, number:c.editorial?.value, image: result, lastFrame: frame, access: artworkAccess)
    if let old = artworks.removeValue(forKey: key) { artworkBytes -= old.cost }
    while artworks.count >= 48 || artworkBytes + entry.cost > Self.artworkBudget {
      let full = artworks.count >= 48
      guard let oldest = artworks.lazy.filter({
        full || $0.key.id == key.id || $0.value.lastFrame != frame
      }).min(by: { $0.value.access < $1.value.access }) else { break }
      artworks.removeValue(forKey: oldest.key)
      artworkBytes -= oldest.value.cost
    }
    artworks[key] = entry
    artworkBytes += entry.cost
    return result
  }
  private func layout(for c: Clip, appearance: TextAppearance, at frame: Int) -> FixedText {
    let text = c.displayedText(at: frame)
    return lock.withLock {
      if let cached = textLayouts[c.id], cached.text == text, cached.appearance == appearance,
        cached.color == c.color
      {
        return cached.layout
      }
      if textLayouts.count >= 48 { textLayouts.removeAll(keepingCapacity: true) }
      let layout = FixedText(text, appearance: appearance, color: ink(c.color), relief: c.relief)
      textLayouts[c.id] = (text, appearance, c.color, layout)
      return layout
    }
  }
  private func animationLayout(for clip: Clip) -> AnimatedTextLayout {
    lock.withLock {
      if let (original, layout) = animatedText[clip.id], original == clip { return layout }
      if animatedText.count >= 48 { animatedText.removeAll(keepingCapacity: true) }
      let layout = AnimatedTextLayout(clip, canvas: size)
      animatedText[clip.id] = (clip, layout)
      return layout
    }
  }
  private func scrollingLayout(for clip: Clip, settings: EditorialScroller, width: CGFloat,
                               unit: CGFloat) -> ScrollingTextLayout {
    lock.withLock {
      if let cached = scrollLayouts[clip.id], cached.text == clip.text, cached.settings == settings,
        cached.color == clip.color, cached.width == width { return cached.layout }
      if scrollLayouts.count >= 24 { scrollLayouts.removeAll(keepingCapacity: true) }
      let layout = ScrollingTextLayout(clip.text, settings: settings, color: clip.color, width: width, unit: unit)
      scrollLayouts[clip.id] = (clip.text, settings, clip.color, width, layout)
      return layout
    }
  }
  private func sampledFilters(_ clip: Clip, at frame: Int) -> (filters: [ClipFilter], stable: Bool) {
    var stable = true
    let filters = clip.filters.compactMap { filter -> ClipFilter? in
      var current = filter
      current.amount = clip.filterIntensity(filter, at: frame)
      if filter.look != .camera && current.amount != filter.amount { stable = false }
      return current.amount > 0 ? current : nil
    }
    return (filters, stable)
  }

  private func filteredImage(
    _ source: CGImage, clipID: UUID, filters: [ClipFilter], cacheable: Bool, variant: Int = 0, exportVideo: Bool = false
  ) -> CGImage {
    let styles = filters.filter { $0.look != .camera }
    guard !styles.isEmpty else { return source }
    func filtered() -> CGImage {
      styles.reduce(source) { image, filter in
        switch filter.look {
        case .prism: return ChromaticRadial.shift(image, amount: filter.amount)
        case .backgroundKey:
          return BackgroundKey.image(image, sensitivity: filter.sensitivity, strength: filter.amount,
            color: filter.keyColor, outsideOnly: filter.outsideOnly)
        default:
          return FootageLook.image(image, look: filter.look, amount: filter.amount,
            exportVideo: exportVideo, edgesOnly: filter.bokehEdgesOnly == true)
        }
      }
    }
    guard cacheable else { return filtered() }
    let key = "\(clipID)-\(variant)" as NSString
    if let cached = filteredImages.object(forKey: key) { return cached }
    let rendered = filtered()
    filteredImages.setObject(rendered, forKey: key, cost: rendered.bytesPerRow * rendered.height)
    return rendered
  }
  private struct LensPatch {
    let clip: Clip, box: CGRect, destination: CGRect, image: CGImage, amount: Double
  }
  private func lensPatch(for clip: Clip, at frame: Int, in g: CGContext) -> LensPatch? {
    let amount = clip.zoomAmount(at: frame)
    guard amount > 0, let source = g.data else { return nil }
    let box = clip.shape.fit(clip.region, in: size).applying(
      CGAffineTransform(scaleX: size.width, y: size.height))
    let factor = 1 + (clip.scale - 1) * amount
    let xScale = CGFloat(g.width) / size.width
    let yScale = CGFloat(g.height) / size.height
    let src = CGRect(
      x: (box.midX - box.width / (2 * factor)) * xScale,
      y: (box.midY - box.height / (2 * factor)) * yScale, width: box.width * xScale / factor,
      height: box.height * yScale / factor)
    let pixels = src.integral.intersection(CGRect(x: 0, y: 0, width: g.width, height: g.height))
    let w = Int(pixels.width)
    let h = Int(pixels.height)
    let row = w * 4
    guard w > 0, h > 0, let bytes = NSMutableData(length: row * h) else { return nil }
    let start = source.advanced(by: Int(pixels.minY) * g.bytesPerRow + Int(pixels.minX) * 4)
    for y in 0..<h {
      memcpy(bytes.mutableBytes.advanced(by: y * row), start.advanced(by: y * g.bytesPerRow), row)
    }
    guard let provider = CGDataProvider(data: bytes),
      let image = CGImage(
        width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: row, space: rgb,
        bitmapInfo: CGBitmapInfo(rawValue: bgra), provider: provider, decode: nil,
        shouldInterpolate: true, intent: .defaultIntent)
    else { return nil }
    // Snapshot all source patches before drawing any of them, including overlapping lenses.
    let sx = box.width / src.width
    let sy = box.height / src.height
    let dest = CGRect(
      x: (pixels.minX - src.minX) * sx, y: (src.maxY - pixels.maxY) * sy, width: pixels.width * sx,
      height: pixels.height * sy)
    return LensPatch(clip: clip, box: box, destination: dest, image: image, amount: amount)
  }
  func paint(_ g: CGContext, frame: Int, active: [Clip], source: (UUID) -> Picture?) {
    paint(g, frame: frame, active: active, sourceForCanvas: { id, _ in source(id) })
  }

  private func holdingArtwork(_ parts: [Clip], atEdge members: [Clip]) -> [Clip] {
    let present = Set(parts.map(\.id))
    let held = members.filter { !$0.kind.isMedia && !present.contains($0.id) }
    guard !held.isEmpty else { return parts }
    // Retain the authored layer order when a transition borrows a group's edge frame.
    return (parts + held).sorted {
      clipOrder[$0.id, default: Int.max] < clipOrder[$1.id, default: Int.max]
    }
  }

  private struct ActiveEdge {
    let anchor: Clip
    let side: ClipEnd
    let span: Range<Int>
    let look: TransitionLook

    init?(_ clip: Clip, at frame: Int, edges: GroupTransitionEdges) {
      for side in ClipEnd.allCases {
        guard let look = clip.effect(at: side)?.style,
          let span = edges.range(of: clip, at: side), span.contains(frame) else { continue }
        self.anchor = clip
        self.side = side
        self.span = span
        self.look = look
        return
      }
      return nil
    }

    func contains(_ clip: Clip) -> Bool {
      clip.id == anchor.id || clip.sharesTransitionEdge(with: anchor, side: side)
    }

    func progress(at frame: Int) -> Double {
      Double(frame - span.lowerBound) / Double(max(1, span.count - 1))
    }
  }

  private struct LayerTransition {
    let look: TransitionLook
    let progress: Double
    let before: [Clip]
    let after: [Clip]
    let edge: ClipEnd?
  }

  func paint(
    _ g: CGContext, frame: Int, active: [Clip], sourceForCanvas source: (UUID, CGSize) -> Picture?
  ) {
    guard project.camera != nil else {
      paintContent(g,frame:frame,active:active,source:source)
      return
    }
    let world = active.filter { !$0.pinnedToScreen }
    let view = project.cameraTransform(frame,size:size,active:world)
    let rect = CGRect(origin:.zero,size:size)
    g.saveGState()
    g.clip(to:rect)
    let flip = CGAffineTransform(translationX:0,y:size.height).scaledBy(x:1,y:-1)
    g.concatenate(flip.concatenating(view).concatenating(flip))
    // A lens samples pixels already on its canvas. Capture before the camera transform.
    if !view.isIdentity, world.contains(where: { $0.kind == .zoom }),
       let surface = bitmap(Int(size.width),Int(size.height)) {
      paintContent(surface,frame:frame,active:world,source:source)
      if let image = surface.makeImage() { g.draw(image,in:rect) }
    } else {
      paintContent(g,frame:frame,active:world,source:source)
    }
    g.restoreGState()
    let fixed = active.filter { $0.pinnedToScreen }
    if !fixed.isEmpty { paintContent(g,frame:frame,active:fixed,overlay:true,source:source) }
  }

  private func paintContent(_ g: CGContext, frame: Int, active: [Clip], overlay: Bool = false,
                            source: (UUID, CGSize) -> Picture?) {
    // Replace each affected track slot by one composited layer. Other tracks
    // are painted exactly once in their normal order, even during two overlaps.
    var layers = [UUID: LayerTransition]()
    var consumed = Set<UUID>()
    let videos = active.filter { $0.kind == .video }
    for incoming in videos where incoming.from != nil && incoming.blend > 0
      && frame >= incoming.blendStart && frame < incoming.blendStart + incoming.blend
    {
      guard let previous = videos.first(where: { $0.id == incoming.from }) else { continue }
      let progress = bound(Double(frame - incoming.blendStart) / Double(max(1, incoming.blend - 1)), 0, 1)
      let cut = incoming.start + (incoming.fixedCutOffset ?? 0)
      let beforeMembers = incoming.fixedCutOffset == nil ? [] : groupMembers.ending(with: previous, at: cut)
      let afterMembers = incoming.fixedCutOffset == nil ? [] : groupMembers.starting(with: incoming, at: cut)
      let beforeIDs = Set(beforeMembers.map(\.id)).union([previous.id])
      let afterIDs = Set(afterMembers.map(\.id)).union([incoming.id])
      let ids = beforeIDs.union(afterIDs)
      guard consumed.isDisjoint(with: ids) else { continue }
      let outgoing = holdingArtwork(active.filter { beforeIDs.contains($0.id) }, atEdge: beforeMembers)
      let entering = holdingArtwork(active.filter { afterIDs.contains($0.id) }, atEdge: afterMembers)
      if !overlay && previous.unmodifiedFullFrame && incoming.unmodifiedFullFrame
        && active.allSatisfy({ $0.kind == .caption || ids.contains($0.id) }) {
        paintTransition(incoming.transitionStyle, at: frame, progress: progress, outgoing: outgoing,
                        entering: entering, in: g, source: source)
        // Playback composites captions separately. Keep the same transition
        // path on export even when captions are supplied inline.
        if active.contains(where: { $0.kind == .caption }) {
          paintCaptions(g, frame: frame, active: active)
        }
        return
      }
      consumed.formUnion(ids)
      layers[frame < cut ? previous.id : incoming.id] = LayerTransition(
        look: incoming.transitionStyle, progress: progress, before: outgoing, after: entering, edge: nil)
    }
    for clip in backToFront(active.filter {
      ($0.startEffect != nil || $0.endEffect != nil)
        && ($0.kind == .video || $0.groupID.map(sceneGroups.contains) == true)
    }).reversed() {
      guard !consumed.contains(clip.id),
        let edge = ActiveEdge(clip, at: frame, edges: transitionEdges) else { continue }
      let parts = active.filter { !consumed.contains($0.id) && edge.contains($0) }
      consumed.formUnion(parts.map(\.id))
      layers[clip.id] = LayerTransition(look: edge.look, progress: edge.progress(at: frame),
        before: edge.side == .tail ? parts : [], after: edge.side == .head ? parts : [], edge: edge.side)
    }
    let visible = consumed.isEmpty ? active : active.filter { !consumed.contains($0.id) || layers[$0.id] != nil }
    paintScene(g, frame: frame, active: visible, layers: layers, overlay:overlay, source: source)
  }

  private func backToFront(_ clips: [Clip]) -> [Clip] {
    guard let trackDepth else { return clips }
    return clips.sorted { trackDepth[$0.id, default: Int.max] > trackDepth[$1.id, default: Int.max] }
  }

  private func paintTransition(
    _ look: TransitionLook, at frame: Int, progress: Double, outgoing: [Clip],
    entering: [Clip], edge: ClipEnd? = nil, in g: CGContext, isolated: Bool = false,
    source: (UUID, CGSize) -> Picture?
  ) {
    func paint(_ clips: [Clip], in target: CGContext) {
      guard !clips.isEmpty || !isolated else { return }
      paintScene(target, frame: frame, active: clips, isolated: isolated, source: source)
    }
    if progress <= 0 || progress >= 1 {
      paint(progress <= 0 ? outgoing : entering, in: g)
      return
    }
    let rect = CGRect(origin: .zero, size: size)
    // Keep erasing and additive blends on the transition's own transparent layer.
    if isolated { g.beginTransparencyLayer(auxiliaryInfo: nil) }
    defer { if isolated { g.endTransparencyLayer() } }
    if look == .dissolve {
      func fullFrame(_ parts: [Clip]) -> CGImage? {
        guard parts.count == 1, let clip = parts.first, clip.unmodifiedFullFrame,
          let picture = source(clip.id, size), picture.opaque, picture.transform.isIdentity,
          CGFloat(picture.image.width) == size.width, CGFloat(picture.image.height) == size.height
        else { return nil }
        return picture.image
      }
      let mix = ease(progress)
      g.saveGState()
      defer { g.restoreGState() }
      if !isolated {
        if let before = fullFrame(outgoing) { g.draw(before, in: rect) }
        else { paint(outgoing, in: g) }
        if let after = fullFrame(entering) {
          g.setAlpha(mix)
          g.draw(after, in: rect)
          return
        }
      }
      guard let scene = bitmap(Int(size.width), Int(size.height)) else {
        if progress >= 0.5 { paint(entering, in: g) }
        return
      }
      if isolated, !outgoing.isEmpty {
        paint(outgoing, in: scene)
        if let before = scene.makeImage() {
          g.setAlpha(1 - mix)
          g.draw(before, in: rect)
        }
        scene.clear(rect)
        g.setBlendMode(.plusLighter)
      }
      if !isolated || !entering.isEmpty {
        paint(entering, in: scene)
        if let after = scene.makeImage() {
          g.setAlpha(mix)
          g.draw(after, in: rect)
        }
      }
      return
    }
    if look == .unfold || look == .circleWipe {
      let closing = look == .circleWipe && edge == .tail
      let inside = closing ? outgoing : entering
      paint(closing ? entering : outgoing, in: g)
      let amount = ease(progress)
      g.saveGState()
      if look == .circleWipe {
        let radius = hypot(rect.width, rect.height) * (closing ? 1 - amount : amount) / 2
        g.addEllipse(in: CGRect(x: rect.midX - radius, y: rect.midY - radius,
                                width: radius * 2, height: radius * 2))
        g.clip()
      } else {
        g.clip(to: rect.insetBy(dx: rect.width * (1 - amount) / 2, dy: 0))
      }
      if isolated { g.clear(rect) }
      // A zoom lens reads pixels outside the mask, so it needs the whole scene.
      if inside.contains(where: { $0.kind == .zoom }),
        let scene = bitmap(Int(size.width), Int(size.height))
      {
        paint(inside, in: scene)
        if let image = scene.makeImage() { g.draw(image, in: rect) }
      } else {
        paint(inside, in: g)
      }
      g.restoreGState()
      return
    }
    // Keep the configured preview size for clear endpoints and other effects.
    if let reduced = motionPreview, look == .zoom || look == .shake,
      let surface = bitmap(Int(reduced.size.width), Int(reduced.size.height))
    {
      reduced.paintTransition(
        look, at: frame, progress: progress, outgoing: outgoing, entering: entering,
        edge: edge, in: surface, isolated: isolated, source: source)
      if let image = surface.makeImage() {
        g.saveGState()
        g.interpolationQuality = .low
        g.draw(image, in: rect)
        g.restoreGState()
        return
      }
    }
    guard let composite = bitmap(Int(size.width), Int(size.height)),
      let scene = bitmap(Int(size.width), Int(size.height))
    else {
      paint(progress < 0.5 ? outgoing : entering, in: g)
      return
    }
    func snapshot(_ parts: [Clip]) -> CGImage? {
      if isolated { scene.clear(rect) }
      paint(parts, in: scene)
      return scene.makeImage()
    }
    func drawScene(_ parts: [Clip], in target: CGContext, rect: CGRect) {
      if let image = snapshot(parts) { target.draw(image, in: rect) }
    }

    switch look {
    case .unfold, .circleWipe, .dissolve:
      break
    case .slide:
      let phase = SlidePhase(progress)
      let seam = size.width * (1 - phase.travel)
      let half = size.width * phase.overlap / 2
      let left = (seam - half).rounded()
      let right = (seam + half).rounded()
      if right > 0 {
        drawScene(outgoing, in: composite, rect: rect.offsetBy(dx: right - size.width, dy: 0))
      }
      if left < size.width {
        if right > left { composite.beginTransparencyLayer(auxiliaryInfo: nil) }
        drawScene(entering, in: composite, rect: rect.offsetBy(dx: left, dy: 0))
        if right > left {
          composite.saveGState()
          composite.setBlendMode(.destinationIn)
          composite.drawLinearGradient(
            slideFeather, start: CGPoint(x: left, y: 0), end: CGPoint(x: right, y: 0),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
          composite.restoreGState()
          composite.endTransparencyLayer()
        }
      }
      if let image = composite.makeImage() {
        let radius = size.width * 0.059 * phase.blur
        g.draw(horizontalExposure(composite, radius: radius) ?? image, in: rect)
        if radius >= 1 {
          g.saveGState()
          g.setAlpha(0.22 * phase.blur)
          g.draw(image, in: rect)
          g.restoreGState()
        }
      }
    case .flip:
      let travel = ease(progress)
      let edge = sin(travel * .pi)
      let width = max(1, size.width * abs(cos(travel * .pi)))
      let face = CGRect(x: (size.width - width) / 2, y: 0, width: width, height: size.height)
      if !isolated {
        composite.setFillColor(ink(project.background))
        composite.fill(rect)
      }
      drawScene(travel < 0.5 ? outgoing : entering, in: composite, rect: face)
      if isolated { composite.setBlendMode(.sourceAtop) }
      composite.setFillColor(ink("#000000", edge * 0.45))
      composite.fill(face)
      if let image = composite.makeImage() {
        g.draw(smear(image, amount: min(60, size.width * 0.043 * edge)), in: rect)
      }
    case .zoom:
      let mix = ease((progress - 0.36) / 0.28)
      if mix < 1 {
        if isolated { composite.setAlpha(1 - mix) }
        drawScene(outgoing, in: composite, rect: rect)
      }
      if mix > 0 {
        if isolated { composite.setBlendMode(.plusLighter) }
        composite.setAlpha(mix)
        drawScene(entering, in: composite, rect: rect)
      }
      guard let image = composite.makeImage() else { return }
      let peak = pow(sin(progress * .pi), 2)
      let zoom = 1 + 1.35 * peak
      let trail = 0.45 * peak
      g.saveGState()
      if preview { g.interpolationQuality = .none }
      let samples = preview ? 3 : 4
      for sample in 0..<samples {
        let scale = zoom - trail * Double(sample) / Double(samples - 1)
        let expanded = rect.insetBy(
          dx: -(scale - 1) * rect.width / 2,
          dy: -(scale - 1) * rect.height / 2)
        g.setAlpha(1 / Double(sample + 1))
        g.draw(image, in: expanded)
      }
      g.restoreGState()
    case .shake where preview && (progress <= 0.42 || progress >= 0.58):
      // The fade is fully opaque on one side outside the middle of the shake.
      if let image = snapshot(progress <= 0.42 ? outgoing : entering) {
        TransitionEffects.shake(image, progress: progress, in: g, canvas: rect, preview: true)
      }
    case .warp, .glitch, .comparison, .fire, .shake:
      guard let before = snapshot(outgoing), let after = snapshot(entering) else { return }
      TransitionEffects.draw(
        look, before: before, after: after,
        progress: progress, in: g, scratch: composite, canvas: rect, preview: preview,
        transparent: isolated)
    }
  }
  func paintCaptions(_ g: CGContext, frame: Int, active: [Clip]) {
    g.saveGState()
    defer { g.restoreGState() }
    prepareCanvas(g)
    for clip in active where clip.kind == .caption { paintArtwork(clip, frame: frame, in: g) }
  }

  private func prepareCanvas(_ g: CGContext) {
    g.clip(to: CGRect(origin: .zero, size: size))
    g.translateBy(x: 0, y: size.height)
    g.scaleBy(x: 1, y: -1)
    g.interpolationQuality = .medium
  }

  private func paintArtwork(_ c: Clip, frame: Int, in g: CGContext) {
    let W = size.width
    let H = size.height
    let sample = bound(frame, c.start, c.end - 1)
    let c = c.keyed(at:sample)
    let stage = c.stagePose(sample)
    guard stage.alpha > 0, stage.reveal > 0 else { return }
    let placement = c.placement(at: sample, canvas: size, captionStyle: project.captionStyle,
                                audioLevel: audioMotionLevel(for: c, at: sample))
    g.saveGState()
    g.concatenate(placement.transform(degrees: c.angle))
    if stage.reveal < 1 {
      let width = c.w * W * stage.reveal
      g.clip(to: CGRect(x: -width/2, y: -H*2, width: width, height: H*4))
    }
    if stage.alpha < 1 {
      g.setAlpha(stage.alpha)
      g.beginTransparencyLayer(auxiliaryInfo: nil)
    }
    g.setAlpha(c.opacity)
    g.scaleBy(x: 1, y: -1)
    let unit = min(W, H) / 1080
    if let style = c.audioVisualization, c.kind == .audioVisual {
      if let source = style.source, let track = audioSignals[source] {
        let levels = track.levels(at: sample, style: style)
        let w = c.w * W, h = c.h * H
        AudioVisualPaint.draw(levels, style: style, color: c.color,
                              in: CGRect(x: -w / 2, y: -h / 2, width: w, height: h), context: g)
      }
    } else if let spec = c.editorial, c.kind == .editorial {
      paintEditorial(c, spec: spec, frame: sample, in: g)
    } else if let chart = c.chart, c.kind == .chart {
      let w = c.w * W, h = c.h * H
      paintChart(c, spec: chart, progress: chart.progress(at: sample, in: c),
                 frame: CGRect(x: -w / 2, y: -h / 2, width: w, height: h), in: g)
    } else if let title = c.headline {
      title.draw(c, age: max(0, sample - c.start - (c.stages?.delay ?? 0)), in: artworkBounds(c, size: size, style: nil), context: g)
    } else if c.kind == .text, let animation = c.textAnimation, animation.enabled {
      animationLayout(for: c).draw(c, animation: animation, frame: sample, in: g)
    } else if (c.kind == .text || c.kind == .timer), var appearance = c.textAppearance, appearance.usesFixedSize {
      if c.kind != .text { appearance.duotone = nil }
      layout(for: c, appearance: appearance, at: sample)
        .draw(appearance, unit: unit, relief: c.relief, color: ink(c.color), in: g)
    } else if let image = image(for: c, at: sample) {
      if let shadow = c.textAppearance?.shadow, shadow.enabled && shadow.opacity > 0 {
        setTextShadow(shadow, unit: unit, in: g)
      }
      g.draw(image, in: artworkBounds(c, size: size, style: project.captionStyle))
    }
    if stage.alpha < 1 { g.endTransparencyLayer() }
    g.restoreGState()
  }

  private func paintEditorial(
    _ clip: Clip, spec: EditorialSpec, frame: Int, in g: CGContext, decorations: Bool = true
  ) {
    let rect = artworkBounds(clip, size: size, style: nil)
    let scroll = spec.scrollingSettings
    let animated = scroll != nil || spec.style.isAnimatedPattern
    let progress = animated ? 1 : spec.progress(frame: frame, clip: clip)
    let opacity = decorations ? clip.opacity * (animated ? 1 : spec.exitOpacity(frame: frame, clip: clip)) : 1
    guard opacity > 0 else { return }
    let waiting = progress == 0 && spec.activeMetricReveal != nil
    let base = !animated && (progress >= 1 || waiting)
      ? image(for: clip, at: frame, waitingForReveal: waiting) : nil
    let (filters, stable) = sampledFilters(clip, at: frame)
    let overlays = decorations && filters.contains { $0.look == .camera || $0.look == .vhs }

    func drawGraphic(in context: CGContext, rect: CGRect) {
      if let scroll {
        let unit = min(size.width, size.height) / 1080
        scrollingLayout(for: clip, settings: scroll, width: rect.width, unit: unit)
          .draw(scroll, frame: frame - clip.start, in: rect, unit: unit, context: context)
      } else {
        EditorialPaint.draw(spec, title: clip.text, accent: clip.color, in: rect, progress: progress,
                            frame: frame - clip.start, context: context)
      }
    }

    var source = base
    if source == nil && filters.contains(where: { $0.look != .camera }) {
      let w = max(2, Int(rect.width.rounded())), h = max(2, Int(rect.height.rounded()))
      if let surface = bitmap(w, h) {
        surface.scaleBy(x: CGFloat(w) / rect.width, y: CGFloat(h) / rect.height)
        drawGraphic(in: surface, rect: CGRect(origin: .zero, size: rect.size))
        source = surface.makeImage()
      }
    }

    g.setAlpha(opacity)
    let layered = overlays || (source == nil && opacity < 1)
    if layered { g.beginTransparencyLayer(auxiliaryInfo: nil) }
    if let source {
      let image = filteredImage(source, clipID: clip.id, filters: filters,
                                cacheable: decorations && base != nil && clip.keys == nil && progress >= 1 && stable,
                                variant: spec.textureVariant(at: frame - clip.start))
      g.draw(image, in: rect)
    } else {
      drawGraphic(in: g, rect: rect)
    }
    if overlays {
      g.saveGState()
      g.scaleBy(x: 1, y: -1)
      g.clip(to: rect)
      for filter in filters {
        // Keep scan lines on the graphic's matte, including after a color key.
        g.setBlendMode(filter.look == .vhs ? .sourceAtop : .normal)
        FootageLook.drawOverlay(filter.look, amount: filter.amount, in: g, rect: rect, frame: frame - clip.start)
      }
      g.restoreGState()
    }
    if layered { g.endTransparencyLayer() }
  }

  private func paintChart(_ c: Clip, spec: ChartSpec, progress: Double, frame: CGRect, in g: CGContext) {
    let aspect = Double(frame.width / frame.height)
    let layout = lock.withLock {
      if let cached = chartLayouts[c.id], cached.spec == spec, cached.aspect == aspect,
        cached.color == c.color, cached.appearance == c.chartAppearance
      {
        return cached.layout
      }
      if chartLayouts.count >= 8 { chartLayouts.removeAll(keepingCapacity: true) }
      let layout = ChartLayout(spec, color: c.color, aspect: aspect, appearance: c.chartAppearance)
      chartLayouts[c.id] = (spec, aspect, c.color, c.chartAppearance, layout)
      return layout
    }
    if progress >= 1 {
      if let image = finishedCharts.object(forKey: layout.id) {
        g.draw(image, in: layout.fitted(to: frame))
        return
      }
      if let image = layout.snapshot() {
        finishedCharts.setObject(image, forKey: layout.id, cost: image.bytesPerRow * image.height)
        g.draw(image, in: layout.fitted(to: frame))
        return
      }
    }
    layout.draw(in: frame, progress: progress, context: g)
  }

  func backgroundKeyPreview(_ clip: Clip, picture: Picture? = nil, frame: Int, filterIndex: Int) -> CGImage? {
    let stack = clip.filters
    guard stack.indices.contains(filterIndex), stack[filterIndex].look == .backgroundKey,
      let g = bitmap(Int(size.width), Int(size.height)) else { return nil }
    var input = clip
    input.filters = Array(stack.prefix(filterIndex))
    input.opacity = 1
    prepareCanvas(g)
    if input.kind == .editorial, let spec = input.editorial {
      let sample = bound(frame, input.start, input.end - 1)
      let placement = input.placement(at: sample, canvas: size, audioLevel: audioMotionLevel(for: input, at: sample))
      g.concatenate(placement.transform(degrees: input.angle))
      g.scaleBy(x: 1, y: -1)
      paintEditorial(input, spec: spec, frame: sample, in: g, decorations: false)
    } else if let picture {
      paintFootage(input, picture: picture, frame: frame, in: g, decorations: false)
    } else { return nil }
    return g.makeImage()
  }

  private var lastFilteredVideo: FilteredVideoFrame?
  private let videoFilterLock = NSLock()

  private func filteredVideo(_ image: CGImage, clip: Clip, filters: [ClipFilter]) -> CGImage {
    func render() -> CGImage {
      filteredImage(image, clipID: clip.id, filters: filters, cacheable: false,
                    exportVideo: !preview && !filters.contains(where: { $0.look == .backgroundKey }))
    }
    guard !preview, filters.contains(where: { $0.look != .camera }),
      image.bitmapInfo.rawValue == bgra, image.bitsPerPixel == 32, image.colorSpace == rgb,
      image.bytesPerRow * image.height <= 32 * 1024 * 1024,
      let data = image.dataProvider?.data, CFDataGetLength(data) >= image.bytesPerRow * image.height else { return render() }
    // Only the owner computes a miss. Never wait for another worker under the lock.
    videoFilterLock.lock()
    if let last = lastFilteredVideo, last.matches(image, data, clip.id, filters) {
      videoFilterLock.unlock()
      last.ready.wait()
      return last.result ?? render()
    }
    let entry = FilteredVideoFrame(image, data, clip.id, filters)
    lastFilteredVideo = entry
    videoFilterLock.unlock()
    let result = render()
    entry.result = result
    entry.ready.leave()
    return result
  }

  private func paintFootage(_ c: Clip, picture p: Picture, frame: Int, in g: CGContext, decorations: Bool = true) {
    g.saveGState()
    defer { g.restoreGState() }
    let c = c.keyed(at:frame)
    let stage = c.stagePose(frame)
    guard stage.alpha > 0, stage.reveal > 0 else { return }
    let (filters, stable) = sampledFilters(c, at: frame)
    let im = !p.still && !filters.isEmpty
      ? filteredVideo(p.image, clip: c, filters: filters)
      : filteredImage(p.image, clipID: c.id, filters: filters, cacheable: decorations && p.still && stable)
    let src = CGRect(x: 0, y: 0, width: im.width, height: im.height)
    let oriented = src.applying(p.transform)
    let layout = VisualGeometry(clip: c, canvas: size, aspect: oriented.width / oriented.height)
    let placement = c.placement(at: frame, canvas: size, geometry: layout,
                                audioLevel: audioMotionLevel(for: c, at: frame))
    g.concatenate(placement.transform(degrees: c.angle))
    if stage.reveal < 1 {
      let width = layout.visible.width * stage.reveal
      g.clip(to: CGRect(x: layout.visible.midX - width/2, y: layout.visible.minY, width: width, height: layout.visible.height))
    }
    if stage.alpha < 1 {
      g.setAlpha(stage.alpha)
      g.beginTransparencyLayer(auxiliaryInfo: nil)
    }
    defer { if stage.alpha < 1 { g.endTransparencyLayer() } }
    g.setAlpha(c.opacity)
    if let inset = c.pictureInset {
      g.addPath(inset.shape.path(layout.visible))
      g.clip()
    } else { g.clip(to: layout.visible) }
    let matteOverlays = decorations && filters.contains { $0.look == .backgroundKey && $0.amount > 0 }
      && filters.contains { $0.look == .vhs && $0.amount > 0 }
    if matteOverlays { g.beginTransparencyLayer(auxiliaryInfo: nil) }
    g.saveGState()
    g.translateBy(x: layout.full.minX, y: layout.full.minY)
    g.scaleBy(x: layout.full.width / oriented.width, y: layout.full.height / oriented.height)
    g.translateBy(x: -oriented.minX, y: -oriented.minY)
    g.concatenate(p.transform)
    g.translateBy(x: 0, y: src.height)
    g.scaleBy(x: 1, y: -1)
    g.draw(im, in: src)
    g.restoreGState()
    guard decorations else { return }
    for filter in filters {
      if matteOverlays && filter.look == .vhs { g.setBlendMode(.sourceAtop) }
      FootageLook.drawOverlay(
        filter.look, amount: filter.amount, in: g, rect: layout.visible,
        frame: max(0, frame - c.start))
      if matteOverlays && filter.look == .vhs { g.setBlendMode(.normal) }
    }
    if matteOverlays { g.endTransparencyLayer() }
    if let border = c.visualBorder, border.style != .none {
      let line = min(
        border.width * min(size.width, size.height) / 1080, min(layout.visible.width, layout.visible.height))
      g.setStrokeColor(ink(border.color))
      g.setLineWidth(line)
      if border.style == .dashed { g.setLineDash(phase: 0, lengths: [4 * line, 2.5 * line]) }
      let frame = layout.visible.insetBy(dx: line / 2, dy: line / 2)
      if let inset = c.pictureInset {
        g.addPath(inset.shape.path(frame))
        g.strokePath()
      } else { g.stroke(frame) }
    }
  }

  private func paintArtworkTransition(
    _ c: Clip, frame: Int, active: [Clip], in g: CGContext, source: (UUID, CGSize) -> Picture?
  ) {
    if let join = artworkJoins[c.id]?.first(where: { $0.range.contains(frame) }),
      let before = active.first(where: { $0.id == join.before.id }),
      let after = active.first(where: { $0.id == join.after.id })
    {
      if c.id == (frame < join.frame ? before.id : after.id) {
        let progress = Double(frame - join.range.lowerBound) / Double(max(1, join.range.count - 1))
        paintIsolatedTransition(after.transitionStyle, progress: progress, frame: frame,
          before: [before], after: [after], in: g, source: source)
      }
      return
    }
    if c.groupID.map(sceneGroups.contains) != true,
      let edge = ActiveEdge(c, at: frame, edges: transitionEdges)
    {
      paintArtworkEdge(edge, parts: [c], frame: frame, in: g, source: source)
      return
    }
    paintArtwork(c, frame: frame, in: g)
  }

  private func paintArtworkEdge(
    _ edge: ActiveEdge, parts: [Clip], frame: Int, in g: CGContext, source: (UUID, CGSize) -> Picture?
  ) {
    paintIsolatedTransition(edge.look, progress: edge.progress(at: frame), frame: frame,
      before: edge.side == .tail ? parts : [], after: edge.side == .head ? parts : [],
      edge: edge.side, in: g, source: source)
  }

  private func paintIsolatedTransition(
    _ look: TransitionLook, progress: Double, frame: Int, before: [Clip], after: [Clip],
    edge: ClipEnd? = nil, in g: CGContext, source: (UUID, CGSize) -> Picture?
  ) {
    g.saveGState()
    defer { g.restoreGState() }
    // Artwork is drawn top-down; the transition painter uses a bottom-up context.
    g.translateBy(x: 0, y: size.height)
    g.scaleBy(x: 1, y: -1)
    paintTransition(look, at: frame, progress: progress, outgoing: before, entering: after, edge: edge,
      in: g, isolated: true, source: source)
  }

  private func paintScene(
    _ g: CGContext, frame: Int, active: [Clip], layers: [UUID: LayerTransition] = [:],
    isolated: Bool = false, overlay: Bool = false, source: (UUID, CGSize) -> Picture?
  ) {
    let W = size.width
    let H = size.height
    let r = CGRect(origin: .zero, size: size)
    g.saveGState()
    defer { g.restoreGState() }
    if !isolated && !overlay {
      g.setFillColor(ink(project.background))
      g.fill(r)
    }
    prepareCanvas(g)
    let ordered = backToFront(active)
    var artworkSeams: [UUID: ArtworkGroupSeam] = [:]
    var paintedSeams = Set<UUID>()
    if !isolated && !groupedArtworkJoins.isEmpty {
      let activeIDs = Set(active.map(\.id))
      for clip in ordered {
        guard let seam = groupedArtworkJoins[clip.id], seam.join.range.contains(frame),
          activeIDs.contains(seam.join.before.id),
          seam.members.allSatisfy({ artworkSeams[$0] == nil }) else { continue }
        for part in seam.members { artworkSeams[part] = seam }
      }
    }
    var artworkEdges: [UUID: ActiveEdge] = [:]
    var artworkParts: [UUID: [Clip]] = [:]
    if !isolated && !artworkEdgeGroups.isEmpty {
      for clip in ordered.reversed() where artworkSeams[clip.id] == nil {
        guard let group = clip.groupID, artworkEdgeGroups.contains(group), artworkEdges[group] == nil,
          let edge = ActiveEdge(clip, at: frame, edges: transitionEdges) else { continue }
        artworkEdges[group] = edge
      }
      if !artworkEdges.isEmpty {
        for clip in ordered where artworkSeams[clip.id] == nil {
          if let group = clip.groupID, artworkEdges[group]?.contains(clip) == true {
            artworkParts[group, default: []].append(clip)
          }
        }
      }
    }
    func paintLayer(_ layer: LayerTransition) {
      paintIsolatedTransition(layer.look, progress: layer.progress, frame: frame,
        before: layer.before, after: layer.after, edge: layer.edge, in: g, source: source)
    }
    func paintOverlay(_ clip: Clip) {
      if isolated { paintArtwork(clip, frame: frame, in: g) }
      else if let layer = layers[clip.id] { paintLayer(layer) }
      else if let seam = artworkSeams[clip.id] {
        if paintedSeams.insert(seam.join.id).inserted {
          let span = seam.join.range
          let progress = Double(frame - span.lowerBound) / Double(max(1, span.count - 1))
          paintIsolatedTransition(seam.join.after.transitionStyle, progress: progress, frame: frame,
            before: backToFront(seam.outgoing), after: backToFront(seam.entering), in: g, source: source)
        }
      } else if let group = clip.groupID, let edge = artworkEdges[group], edge.contains(clip),
        let parts = artworkParts[group]
      {
        if parts.first?.id == clip.id { paintArtworkEdge(edge, parts: parts, frame: frame, in: g, source: source) }
      } else {
        paintArtworkTransition(clip, frame: frame, active: active, in: g, source: source)
      }
    }
    func paintVideo(_ c: Clip) {
      if let layer = layers[c.id] { paintLayer(layer); return }
      if let picture = source(c.id, size) { paintFootage(c, picture: picture, frame: frame, in: g) }
    }
    func paintLenses(_ lenses: [Clip]) {
      guard !lenses.isEmpty else { return }
      g.flush()
      let patches = lenses.compactMap { lensPatch(for: $0, at: bound(frame, $0.start, $0.end - 1), in: g) }
      for patch in patches {
        let clip = patch.clip
        let box = patch.box
        let path = clip.shape.path(box)
        g.saveGState()
        g.addPath(path)
        g.clip()
        g.translateBy(x: box.minX, y: box.maxY)
        g.scaleBy(x: 1, y: -1)
        g.draw(patch.image, in: patch.destination)
        g.restoreGState()
        let stroke = min(
          min(box.width, box.height) / 2,
          clip.lensBorderWidth.map { $0 * min(W, H) / 1080 } ?? max(1, min(W, H) * 0.0035))
        guard stroke > 0 else { continue }
        g.saveGState()
        g.addPath(path)
        g.clip()
        g.setStrokeColor(ink(clip.border, patch.amount))
        g.setLineWidth(stroke)
        g.addPath(clip.shape.path(box.insetBy(dx: stroke / 2, dy: stroke / 2)))
        g.strokePath()
        g.restoreGState()
      }
    }
    func paintHighlights(_ lights: [Clip]) {
      let active = lights.map { ($0, $0.highlightOpacity(at: bound(frame, $0.start, $0.end - 1))) }
        .filter { $0.1 > 0 }
      guard let darkness = active.map({ $0.1 }).max() else { return }
      g.saveGState()
      for (c, _) in active {
        g.beginPath()
        g.addRect(r)
        g.addPath(
          c.shape.path(c.shape.fit(c.region, in: size).applying(CGAffineTransform(scaleX: W, y: H)))
        )
        g.clip(using: .evenOdd)
      }
      g.setFillColor(ink("#000000", darkness))
      g.fill(r)
      g.restoreGState()
    }

    if trackDepth != nil {
      for clip in ordered {
        switch clip.kind {
        case .video: paintVideo(clip)
        case .zoom: paintLenses([clip])
        case .highlight: paintHighlights([clip])
        case .audio, .caption: break
        default: paintOverlay(clip)
        }
      }
    } else {
      for clip in active where clip.kind == .video && clip.pictureInset == nil { paintVideo(clip) }
      for clip in active where clip.kind.isArt && !clip.kind.isRegion && clip.kind != .caption {
        paintOverlay(clip)
      }
      paintLenses(active.filter { $0.kind == .zoom })
      let lights = active.filter { $0.kind == .highlight }
      paintHighlights(lights.filter { $0.highlightFadeIn != true && $0.highlightFadeOut != true })
      for light in lights where light.highlightFadeIn == true || light.highlightFadeOut == true {
        paintHighlights([light])
      }
      for clip in active where clip.kind == .video && clip.pictureInset != nil { paintVideo(clip) }
    }
    for clip in active where clip.kind == .caption { paintArtwork(clip, frame: frame, in: g) }
  }
}
