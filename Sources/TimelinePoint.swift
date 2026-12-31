import SwiftUI

struct TimelinePoint {
  let title: String
  let bounds: ClosedRange<Int>
  let apply: (Editor, Int) -> Void

  func frame(_ x: CGFloat, left: Double, per: Double) -> Int {
    bound(Int((left + x / per).rounded()), bounds.lowerBound, bounds.upperBound)
  }
}

extension Editor {
  func pickPoint(_ title: String, within range: ClosedRange<Int>, apply: @escaping (Editor,Int)->Void) {
    finishWorkspaceTextEditing()
    pause()
    timelinePoint = TimelinePoint(title: title, bounds: range, apply: apply)
  }

  func pickMark(_ start: Bool) {
    pickPoint(start ? L("设置入点") : L("设置出点"), within: 0...timelineDuration) { editor, frame in
      editor.markTime(start: start, at: frame)
    }
  }

  func pickClipEdge(_ clip: Clip, end: Bool) {
    let edge = end ? 1 : 0
    let range = dragRange(for: clip, edge: edge)
    let anchor = end ? clip.end : clip.start
    let id = clip.id
    pickPoint(end ? L("片段终点") : L("片段起点"),
              within: (anchor + range.lowerBound)...(anchor + range.upperBound)) { editor, frame in
      guard let c = editor.p.clips.first(where: { $0.id == id }) else { return }
      editor.move(c, by: frame - (end ? c.end : c.start), edge: edge)
    }
  }
}

struct TimelinePointOverlay: View {
  let editor: Editor
  let point: TimelinePoint
  let left: Double
  let per: Double
  @State private var hover: Int?

  var body: some View {
    GeometryReader { geo in
      let lo = bound((Double(point.bounds.lowerBound)-left)*per,0,geo.size.width)
      let hi = bound((Double(point.bounds.upperBound)-left)*per,0,geo.size.width)
      ZStack(alignment: .topLeading) {
        Color.black.opacity(0.14)
        Rectangle().fill(UI.mint.opacity(0.12)).frame(width: hi-lo).offset(x: lo)
        if let hover {
          let x = (Double(hover)-left)*per
          Rectangle().fill(UI.mint).frame(width: 2).offset(x:x-1)
          Text(tc(hover)).font(.caption.monospacedDigit().bold())
            .foregroundStyle(UI.deep).padding(4).background(UI.mint,in:RoundedRectangle(cornerRadius:4))
            .offset(x:bound(x+6,0,geo.size.width-85),y:1)
        }
      }
      .contentShape(Rectangle())
      .onContinuousHover { phase in
        if case .active(let p) = phase { hover = point.frame(p.x,left:left,per:per) }
        else { hover = nil }
      }
      .gesture(SpatialTapGesture().onEnded { tap in
        let frame = point.frame(tap.location.x,left:left,per:per)
        editor.timelinePoint = nil
        point.apply(editor,frame)
        editor.seek(frame)
      })
    }
  }
}
