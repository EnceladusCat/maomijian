import SwiftUI

// Both endpoints are visible frames. A split can leave one endpoint outside
// the new clip. Keep that phase so cutting never restarts an animation.
struct MotionTiming: Codable, Equatable {
  var first: Int
  var last: Int
  var smooth = true
  var valid: Bool { first >= -maxFrames && last <= maxFrames && first < last }
  var span: Int { last - first }

  func progress(_ local: Int) -> Double {
    let t = bound(Double(local - first) / Double(span), 0, 1)
    return smooth ? t*t*(3-2*t) : t
  }
  func envelope(_ local: Int) -> Double {
    guard (first...last).contains(local) else { return 0 }
    guard smooth, span > 1 else { return 1 }
    let t = min(1, Double(min(local-first,last-local)) / Double(min(5,span/2)))
    return t*t*(3-2*t)
  }
}

extension Clip {
  var visibleMotion: MotionTiming {
    let endFrame = max(1,length-1)
    var timing = motionTiming ?? MotionTiming(first: 0, last: endFrame)
    timing.first = bound(timing.first,0,endFrame-1)
    timing.last = bound(timing.last,timing.first+1,endFrame)
    return timing
  }
  var motionRange: Range<Int> {
    guard length > 1, motionTiming != nil else { return start..<end }
    return (start + visibleMotion.first)..<(start + visibleMotion.last + 1)
  }
}

struct MotionTimingControls: View {
  let editor: Editor
  let clips: [Clip]
  @State private var draft: MotionTiming?
  @State private var movingStart: Bool?
  private var ids: Set<UUID> { Set(clips.map(\.id)) }
  private func set(_ first: Bool, _ frame: Int, absolute: Bool = false) {
    editor.setMotionPoint(ids,first,frame,absolute:absolute)
  }
  private func bar(_ clip: Clip, _ timing: MotionTiming) -> some View {
    GeometryReader { geo in
      let width = max(1,geo.size.width-14)
      let step = width / CGFloat(clip.length-1)
      let left = CGFloat(timing.first)*step
      let right = CGFloat(timing.last)*step
      ZStack(alignment: .leading) {
        Capsule().fill(UI.deep).frame(height: 6)
        Capsule().fill(UI.mint.opacity(0.68)).frame(width: right-left,height: 6).offset(x: left)
        Circle().fill(UI.mint).frame(width: 13).offset(x: left-6.5)
        Circle().fill(UI.mint).frame(width: 13).offset(x: right-6.5)
      }
      .frame(width: width,height: 24).padding(.horizontal,7).contentShape(Rectangle())
      .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
        let x = drag.startLocation.x-7
        let first = movingStart ?? (abs(x-left) < abs(x-right))
        movingStart = first
        var value = clip.visibleMotion
        let f = Int(((drag.location.x-7)/step).rounded())
        if first { value.first = bound(f,0,value.last-1) }
        else { value.last = bound(f,value.first+1,clip.length-1) }
        draft = value
      }.onEnded { _ in
        if let draft, let first = movingStart { set(first,first ? draft.first : draft.last) }
        draft = nil
        movingStart = nil
      })
    }.frame(height: 24)
  }
  @ViewBuilder var body: some View {
    if let clip = clips.first(where: { $0.length > 1 }) {
      let timing = draft ?? clip.visibleMotion
      let custom = clips.contains { $0.motionTiming != nil }
      VStack(spacing: 6) {
        HStack {
          Text(L("动画区间")).font(.caption).foregroundStyle(UI.muted)
          Spacer()
          Button { editor.editMotion(ids) { $0.motionTiming = nil } } label: {
            Image(systemName: "arrow.counterclockwise")
          }.disabled(!custom).help(L("恢复默认时序"))
          Button { editor.previewMotion(clips) } label: { Image(systemName:"play.fill") }.help(L("试播动画"))
        }.buttonStyle(QuietButton())
        if clips.count == 1 { bar(clip,timing) }
        ForEach([true,false],id: \.self) { first in
          HStack(spacing: 4) {
            let value = first ? timing.first : timing.last
            NumberRow(label: first ? L("起点") : L("终点"), value: Double(value)/Double(fps),
              range: 0...Double((clips.map(\.length).max() ?? 2)-1)/Double(fps), unit: L("秒"), precision: 3,
              mixed: clips.count > 1 && clips.contains { (first ? $0.visibleMotion.first : $0.visibleMotion.last) != value }
            ) { set(first,Int(($0*Double(fps)).rounded())) }
            Button {
              let targets = ids
              let title = first ? L("动画起点") : L("动画终点")
              let valid = clips.filter { $0.length > 1 }
              let start = valid.map(\.start).min() ?? 0
              let end = valid.map(\.end).max() ?? 2
              editor.pickPoint(title,within: first ? start...(end-2) : (start+1)...(end-1)) { e, frame in
                e.setMotionPoint(targets,first,frame,absolute:true)
              }
            } label: { Image(systemName:"scope") }
              .buttonStyle(QuietButton()).help(first ? L("点时间轴设动画起点") : L("点时间轴设动画终点"))
            if clips.count == 1 {
              Button { set(first,editor.transport.frame,absolute: true) } label: {
                Image(systemName: first ? "arrow.right.to.line" : "arrow.left.to.line")
              }.buttonStyle(QuietButton()).help(first ? L("播放头设为起点") : L("播放头设为终点"))
            }
          }
        }
        if custom {
          Toggle(L("平滑缓入缓出"),isOn: Binding(get: { timing.smooth },set: { value in
            editor.editMotion(ids) { c in
              if c.length > 1 {
                var t = c.motionTiming ?? c.visibleMotion
                t.smooth = value
                c.motionTiming = t
              }
            }
          }))
        }
      }.padding(8).background(UI.deep.opacity(0.45), in: RoundedRectangle(cornerRadius: 9))
    }
  }
}

extension Editor {
  func setMotionPoint(_ ids: Set<UUID>, _ first: Bool, _ frame: Int, absolute: Bool = false) {
    editMotion(ids) { clip in
      guard clip.length > 1 else { return }
      var timing = clip.visibleMotion
      let local = absolute ? frame - clip.start : frame
      if first {
        timing.first = bound(local,0,clip.length-2)
        timing.last = max(timing.last,timing.first+1)
      } else {
        timing.last = bound(local,1,clip.length-1)
        timing.first = min(timing.first,timing.last-1)
      }
      clip.motionTiming = timing
    }
  }
}
