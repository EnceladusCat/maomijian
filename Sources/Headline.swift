import SwiftUI
import CoreText
import CoreImage

struct Headline: Codable, Equatable {
  enum Finish: String, Codable, CaseIterable {
    case flow = "流动渐变", chrome = "金属扫光", glass = "磨砂玻璃", shadow = "长阴影", window = "视频镂空"
  }
  var finish = Finish.flow
  var subtitle = L("副标题")
  var accent = "#31D4FB"
  var rule = true
  var period = 90
  private static let paths: NSCache<NSString, CGPath> = {
    let cache = NSCache<NSString, CGPath>()
    cache.countLimit = 96
    return cache
  }()
  private static let ci = CIContext(options: [.cacheIntermediates: false])
  private func glyphs(_ text: String, family: String, bold: Bool) -> CGPath {
    let key = "\(family.utf8.count):\(family):\(bold):\(text)" as NSString
    if let path = Self.paths.object(forKey: key) { return path }
    let path = CGMutablePath()
    let font = textFont(family, bold: bold, size: 100)
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
    for run in CTLineGetGlyphRuns(line) as! [CTRun] {
      let attrs = CTRunGetAttributes(run) as NSDictionary
      guard let actual = attrs[kCTFontAttributeName] else { continue }
      for i in 0..<CTRunGetGlyphCount(run) {
        var glyph = CGGlyph(), point = CGPoint.zero
        CTRunGetGlyphs(run, CFRangeMake(i, 1), &glyph)
        CTRunGetPositions(run, CFRangeMake(i, 1), &point)
        if let outline = CTFontCreatePathForGlyph(actual as! CTFont, glyph, nil) {
          path.addPath(outline, transform: .init(translationX: point.x, y: point.y))
        }
      }
    }
    let fixed = path.copy() ?? path
    Self.paths.setObject(fixed, forKey: key)
    return fixed
  }
  func draw(_ c: Clip, age: Int, in r: CGRect, context g: CGContext) {
    let family = c.textAppearance?.font ?? ""
    func fitted(_ string: String, height: CGFloat, y: CGFloat, bold: Bool) -> CGPath {
      let base = glyphs(string.replacingOccurrences(of: "\n", with: " "), family: family, bold: bold)
      let b = base.boundingBoxOfPath
      guard b.width > 0, b.height > 0 else { return base }
      let s = min(r.width*0.91/b.width, height/b.height)
      var t = CGAffineTransform(translationX: r.midX, y: y).scaledBy(x: s, y: s).translatedBy(x: -b.midX, y: -b.midY)
      return base.copy(using: &t) ?? base
    }
    let h = r.height
    let face = fitted(c.text, height: h*(subtitle.isEmpty ? 0.68 : 0.48),
                      y: r.midY - h*(subtitle.isEmpty ? 0 : 0.095), bold: c.textAppearance?.bold ?? true)
    let b = face.boundingBoxOfPath
    guard b.width > 0, b.height > 0 else { return }
    let phase = CGFloat(age % max(1,period))/CGFloat(max(1,period))
    g.saveGState()
    defer { g.restoreGState() }
    let backdrop = finish == .glass ? g.makeImage() : nil
    g.beginTransparencyLayer(auxiliaryInfo: nil)
    defer { g.endTransparencyLayer() }
    if finish == .window {
      g.addPath(CGPath(roundedRect: r, cornerWidth: h*0.06, cornerHeight: h*0.06, transform: nil))
      g.addPath(face)
      g.setFillColor(ink(accent, 0.95))
      g.drawPath(using: .eoFill)
    } else {
      if finish == .shadow {
        g.setFillColor(ink("#0B1831"))
        for i in 1...18 {
          let d = CGFloat(i)*h/185
          g.saveGState()
          g.translateBy(x: d, y: -d)
          g.addPath(face)
          g.fillPath()
          g.restoreGState()
        }
      }
      g.saveGState()
      g.addPath(face)
      g.clip()
      if finish == .glass, let snap = backdrop {
        let ci = CIImage(cgImage: snap)
        let blur = ci.clampedToExtent().applyingGaussianBlur(sigma: 9)
        let area = b.applying(g.ctm).integral.intersection(ci.extent)
        if !area.isEmpty, let image = Self.ci.createCGImage(blur, from: area) {
          g.saveGState()
          g.concatenate(g.ctm.inverted())
          g.draw(image, in: area)
          g.restoreGState()
        }
      }
      let colors = finish == .chrome ? [c.color, accent, "#FAFFFF", "#678093", c.color] : [accent, c.color, accent]
      let alpha = finish == .glass ? 0.36 : 1.0
      if let gradient = CGGradient(colorsSpace: rgb, colors: colors.map { ink($0,alpha) } as CFArray, locations: nil) {
        let x = b.midX + (finish == .flow ? sin(phase*2*CGFloat.pi)*b.width*0.42 : 0)
        let width = finish == .chrome ? 0 : b.width*0.45
        g.drawLinearGradient(gradient, start: CGPoint(x: x-width, y: b.minY), end: CGPoint(x: x+width, y: b.maxY),
                             options: [.drawsBeforeStartLocation,.drawsAfterEndLocation])
      }
      if finish == .chrome || finish == .glass {
        let x = b.minX + b.width * (phase*1.8 - 0.4)
        if let shine = CGGradient(colorsSpace: rgb, colors: [0.0,0.93,0.0].map { ink("#FFFFFF",$0) } as CFArray, locations: nil) {
          g.drawLinearGradient(shine, start: CGPoint(x: x-b.width*0.11,y: b.midY),
                               end: CGPoint(x: x+b.width*0.11,y: b.midY-h*0.13), options: [])
        }
      }
      g.restoreGState()
      if finish == .glass {
        g.addPath(face)
        g.setStrokeColor(ink("#FFFFFF",0.85))
        g.setLineWidth(max(1,h/190))
        g.strokePath()
      }
    }
    let progress = min(1, CGFloat(age)/CGFloat(min(15, max(1,c.length/3))))
    g.setFillColor(ink(c.color,progress))
    if !subtitle.isEmpty {
      g.addPath(fitted(subtitle, height: h*0.14, y: r.midY+h*(0.31+0.06*progress), bold: false))
      g.fillPath()
    }
    if rule {
      let w = b.width*progress
      g.setFillColor(ink(finish == .window ? c.color : accent))
      g.fill(CGRect(x: b.midX-w/2, y: b.minY-h*0.085, width: w, height: h*0.021))
    }
  }
}

struct HeadlineControls: View {
  let editor: Editor
  let clip: Clip
  private func set<T>(_ key: WritableKeyPath<Headline,T>, _ value: T) {
    editor.edit(clip.id) { $0.headline?[keyPath: key] = value }
  }
  var body: some View {
    Toggle(L("动态标题"), isOn: Binding(get: { clip.headline != nil }, set: { on in
      editor.edit(clip.id) { $0.headline = on ? Headline() : nil }
    }))
    if let h = clip.headline {
      QuickTextField(label: L("主标题"), value: clip.text) { v in editor.edit(clip.id) { $0.text = v } }
      QuickTextField(label: L("副标题"), value: h.subtitle) { set(\.subtitle, $0) }
      MenuField(title: L("标题材质"), choices: Headline.Finish.allCases.map { LKey($0.rawValue) },
                selectedIndex: Headline.Finish.allCases.firstIndex(of: h.finish) ?? 0) { set(\.finish, Headline.Finish.allCases[$0]) }
      ProjectColorPicker(title: L("强调色"), hex: h.accent) { set(\.accent, $0) }
      Toggle(L("动态装饰线"), isOn: Binding(get: { h.rule }, set: { set(\.rule, $0) }))
      if h.finish != .window && h.finish != .shadow {
        NumberRow(label: L("周期"), value: Double(h.period)/30, range: 0.2...30, unit: L("秒"), precision: 2) {
          set(\.period, Int(($0*30).rounded()))
        }
      }
      MenuField(title: L("字体"), choices: [L("系统字体")] + CaptionPanel.families,
                selectedIndex: ([""] + CaptionPanel.families).firstIndex(of: clip.textAppearance?.font ?? "") ?? 0) { i in
        editor.edit(clip.id) { c in
          var font = c.textAppearance ?? TextAppearance()
          font.font = ([""] + CaptionPanel.families)[i]
          c.textAppearance = font
        }
      }
      Divider()
    }
  }
}
