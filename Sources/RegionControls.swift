import SwiftUI

private func normalized(_ p: CGPoint, _ size: CGSize) -> CGPoint {
  CGPoint(x: bound(p.x / size.width, 0, 1), y: bound(p.y / size.height, 0, 1))
}
private func box(_ a: CGPoint, _ b: CGPoint) -> CGRect {
  CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
}
struct RegionControls: View {
  @ObservedObject var e: Editor
  let c: Clip?, size: CGSize
  @State private var draft: CGRect?
  @State private var move: CanvasMove?
  @State private var xGuide: CanvasMove.Guide?
  @State private var yGuide: CanvasMove.Guide?
  private var shape: RegionShape { e.regionTool == nil ? c?.shape ?? .rectangle : e.drawShape }
  private var displayed: CGRect? { (draft ?? c?.region).map { shape.fit($0, in: size) } }
  var body: some View {
    ZStack(alignment: .topLeading) {
      if let tool = e.regionTool {
        RegionDrawingSurface(
          shape: shape, update: { draft = $0 },
          finish: { rect in
            if rect.width * size.width >= 5, rect.height * size.height >= 5, rect.width >= 0.01,
              rect.height >= 0.01
            {
              e.finishRegion(rect)
            }
            draft = nil
          }
        ).frame(width: size.width, height: size.height)
        HStack(spacing: 8) {
          Text(tool == .zoom ? L("拖出需要放大的区域") : L("拖出需要保留亮度的区域"))
            .fixedSize(horizontal: false, vertical: true).layoutPriority(1)
          Button(L("取消")) {
            e.regionTool = nil
            draft = nil
          }.buttonStyle(.borderless)
        }.font(.callout).padding(.horizontal, 10).padding(.vertical, 5).background(
          UI.panel, in: Capsule()
        ).padding(.horizontal, 8).frame(maxWidth: .infinity).padding(.top, 7)
      }
      if let rect = displayed, e.regionTool == nil || draft != nil {
        let r = rect.applying(CGAffineTransform(scaleX: size.width, y: size.height))
        let stroke = RegionOutline(shape: shape).stroke(
          .white, style: StrokeStyle(lineWidth: 1.2, dash: [5, 3])
        )
        .shadow(color: .black, radius: 1)
        if e.regionTool != nil {
          stroke.frame(width: r.width, height: r.height).position(x: r.midX, y: r.midY)
            .allowsHitTesting(false)
        } else if let c {
          stroke.background(Color.white.opacity(0.001)).frame(width: r.width, height: r.height)
            .position(x: r.midX, y: r.midY)
            .gesture(
              DragGesture(minimumDistance: 1, coordinateSpace: .named("canvas")).onChanged { v in
                if move == nil {
                  let item = CanvasObject(clip: c, frame: e.transport.frame, canvas: size, mediaSize: nil, style: nil)
                  move = CanvasMove(item: item, canvas: size, neighbors: e.canvasObjects(at: e.transport.frame, size: size))
                }
                guard let result = move?.translated(by: v.translation, snapping: e.snapCanvas) else { return }
                draft = result.clip.region
                xGuide = result.x
                yGuide = result.y
                e.previewCanvas(result.clip)
              }.onEnded { v in
                if let result = move?.translated(by: v.translation, snapping: e.snapCanvas) { e.commitCanvas(result.clip) }
                draft = nil
                move = nil
                xGuide = nil
                yGuide = nil
              })
          AnnotationHandles(editor: e, original: c, shown: regionObject(c, rect), canvas: size) {
            draft = $0?.region
          }.id(c.id)
        }
      }
      CanvasGuides(x: xGuide, y: yGuide, canvas: size,
                   pixelsPerPoint: e.p.canvas.size(e.preview).width / size.width)
    }.frame(width: size.width, height: size.height)
      .onChange(of: e.regionTool) { _ in draft = nil }
  }
  private func regionObject(_ c: Clip, _ rect: CGRect) -> CanvasObject {
    var copy = c
    copy.setRegion(rect)
    return CanvasObject(clip: copy, frame: e.transport.frame, canvas: size, mediaSize: nil, style: nil)
  }
}

private struct RegionOutline: Shape {
  let shape: RegionShape
  func path(in rect: CGRect) -> Path { Path(shape.path(rect)) }
}

private struct RegionDrawingSurface: NSViewRepresentable {
  let shape: RegionShape, update: (CGRect) -> Void, finish: (CGRect) -> Void
  func makeNSView(context: Context) -> Surface {
    let v = Surface()
    v.tool = self
    return v
  }
  func updateNSView(_ v: Surface, context: Context) { v.tool = self }
  final class Surface: NSView {
    var tool: RegionDrawingSurface?, anchor = CGPoint.zero
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() {
      super.resetCursorRects()
      addCursorRect(bounds, cursor: .crosshair)
    }
    override func mouseDown(with event: NSEvent) {
      anchor = point(event)
      tool?.update(.zero)
    }
    override func mouseDragged(with event: NSEvent) { tool?.update(area(event)) }
    override func mouseUp(with event: NSEvent) { tool?.finish(area(event)) }
    func point(_ e: NSEvent) -> CGPoint {
      normalized(convert(e.locationInWindow, from: nil), bounds.size)
    }
    func area(_ e: NSEvent) -> CGRect {
      let p = point(e)
      if tool?.shape == .rectangle { return box(anchor, p) }
      let sx = p.x >= anchor.x ? 1.0 : -1.0
      let sy = p.y >= anchor.y ? 1.0 : -1.0
      let dx = abs(p.x - anchor.x) * bounds.width
      let dy = abs(p.y - anchor.y) * bounds.height
      let xmax = (sx > 0 ? 1 - anchor.x : anchor.x) * bounds.width
      let ymax = (sy > 0 ? 1 - anchor.y : anchor.y) * bounds.height
      let side = min(max(dx, dy), min(xmax, ymax))
      return box(
        anchor,
        CGPoint(x: anchor.x + sx * side / bounds.width, y: anchor.y + sy * side / bounds.height))
    }
  }
}
