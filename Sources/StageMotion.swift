import SwiftUI

enum StageEdge: String, Codable, CaseIterable {
  case off = "无", fade = "淡化", pop = "弹性缩放", rise = "向上滑动", wipe = "中心展开", slide = "横向滑动"
}
enum StageLoop: String, Codable, CaseIterable {
  case off = "无", breathe = "呼吸", float = "漂浮", push = "缓慢推进", sway = "左右摇摆"
}
enum StageOrder: String, CaseIterable {
  case horizontal = "从左到右", vertical = "从上到下", radial = "中心向外", random = "随机",
       custom = "选择顺序"
  func sorted(_ clips: [Clip], selection: [UUID]) -> [Clip] {
    if self == .random { return clips.shuffled() }
    let rank = Dictionary(selection.enumerated().map { ($1, $0) }, uniquingKeysWith: min)
    func key(_ c: Clip) -> Double {
      switch self {
      case .horizontal: return c.x
      case .vertical: return c.y
      case .radial: return hypot(c.x - 0.5, c.y - 0.5)
      case .custom: return Double(rank[c.id] ?? selection.count)
      case .random: return 0
      }
    }
    return clips.sorted { key($0) < key($1) }
  }
}

struct StageMotion: Codable, Equatable {
  var entry = StageEdge.off, exit = StageEdge.off
  var loop = StageLoop.off
  var intro = 12, outro = 10, cycle = 75, delay = 0
  var active: Bool { entry != .off || exit != .off || loop != .off || delay > 0 }
  var valid: Bool {
    (1...900).contains(intro) && (1...900).contains(outro) && (3...1800).contains(cycle)
      && (0...maxFrames).contains(delay)
  }
  struct Pose {
    var alpha = 1.0, scale = 1.0, reveal = 1.0
    var dx = 0.0, dy = 0.0
  }
  func pose(age: Int, length: Int) -> Pose {
    let wait = min(delay, max(0, length - 2))
    if age < wait { return Pose(alpha: 0) }
    let span = length - wait - 1
    guard span >= 2 else { return Pose() }
    let t = min(age - wait, span)
    let a = entry == .off ? 0 : intro, b = exit == .off ? 0 : outro
    let split = a + b <= span ? a : (b == 0 ? span : a == 0 ? 0 : bound(span*a/(a+b), 1, span-1))
    let tail = min(b, span - split)
    var p = Pose()
    let phase = 2 * Double.pi * Double(t) / Double(cycle)
    switch loop {
    case .breathe: p.scale += 0.022 * (1 - cos(phase))
    case .float: p.dy = -0.018 * sin(phase)
    case .push: p.scale += 0.12 * Double(t) / Double(span)
    case .sway: p.dx = 0.025 * sin(phase)
    case .off: break
    }
    let entering = t < split
    guard entering || t > span - tail else { return p }
    let u = entering ? Double(t)/Double(split) : Double(span-t)/Double(tail)
    let k = u*u*(3-2*u)
    let direction = entering ? 1.0 : -1.0
    switch entering ? entry : exit {
    case .off: break
    case .fade: p.alpha = k
    case .pop:
      p.alpha = min(1, u*4)
      p.scale *= 1 + 0.84 * pow(u-1, 2) * (2.8*(u-1) + 1.8)
    case .rise: p.dy += direction * 0.14 * (1-k); p.alpha = k
    case .slide: p.dx -= direction * 0.18 * (1-k); p.alpha = k
    case .wipe: p.reveal = k
    }
    return p
  }
}

extension Clip {
  func stagePose(_ frame: Int) -> StageMotion.Pose {
    stages?.pose(age: bound(frame - start, 0, length - 1), length: length) ?? .init()
  }
  func placement(at frame: Int, canvas: CGSize, geometry: VisualGeometry? = nil,
                 captionStyle: CaptionStyle? = nil, audioLevel: Double = 0) -> ClipPlacement {
    var pose = stagedPlacement(at:frame, canvas:canvas, geometry:geometry, captionStyle:captionStyle, audioLevel:audioLevel)
    if let keys {
      let local = bound(frame-start,0,length-1)
      let scale = keys.sample(.scale,local)/100
      pose.scaleX *= scale * keys.sample(.width,local)/100
      pose.scaleY *= scale * keys.sample(.height,local)/100
    }
    return pose
  }
  private func stagedPlacement(at frame: Int, canvas: CGSize, geometry: VisualGeometry?,
                 captionStyle: CaptionStyle?, audioLevel: Double) -> ClipPlacement {
    let base = basePlacement(at: frame, canvas: canvas, geometry: geometry, captionStyle: captionStyle, audioLevel: audioLevel)
    guard stages != nil else { return base }
    let p = stagePose(frame)
    return ClipPlacement(center: CGPoint(x: base.center.x + canvas.width*p.dx, y: base.center.y + canvas.height*p.dy),
      scaleX: base.scaleX*p.scale, scaleY: base.scaleY*p.scale, anchorY: base.anchorY, anchorsToCanvas: base.anchorsToCanvas)
  }
}

struct StageControls: View {
  let editor: Editor
  let clips: [Clip]
  @State private var order = StageOrder.horizontal
  @State private var interval = 3
  @State private var expanded = false
  private func change(_ body: (inout StageMotion) -> Void) {
    let ids = Set(clips.map(\.id))
    editor.change { project in
      for i in project.clips.indices where ids.contains(project.clips[i].id) {
        var value = project.clips[i].stages ?? StageMotion()
        body(&value)
        project.clips[i].stages = value.active ? value : nil
      }
    }
  }
  private func sequence() {
    let ordered = order.sorted(clips, selection: editor.selectedIDs)
    let delays = Dictionary(uniqueKeysWithValues: ordered.enumerated().map { ($1.id, $0*interval) })
    guard ordered.allSatisfy({ (delays[$0.id] ?? 0) + 2 < $0.length }) else {
      editor.error = L("错峰间隔过长，请缩短间隔或拉长片段。"); return
    }
    editor.change { project in
      for i in project.clips.indices {
        guard let delay = delays[project.clips[i].id] else { continue }
        var s = project.clips[i].stages ?? StageMotion()
        if s.entry == .off { s.entry = .pop }
        s.delay = delay
        project.clips[i].stages = s
      }
    }
  }
  private func duration(_ title: String, _ key: WritableKeyPath<StageMotion, Int>, _ s: StageMotion) -> some View {
    NumberRow(label: title, value: Double(s[keyPath: key])/30, range: (key == \.cycle ? 0.1 : 1.0/30)...30,
              unit: L("秒"), precision: 2) { v in change { $0[keyPath: key] = Int((v*30).rounded()) } }
  }
  var body: some View {
    let s = clips.first?.stages ?? StageMotion()
    DisclosureGroup(isExpanded: $expanded) {
      VStack(spacing: 8) {
        HStack {
          Button(L("轻盈")) { change { $0.entry = .rise; $0.loop = .float; $0.exit = .fade } }
          Button(L("聚焦")) { change { $0.entry = .wipe; $0.loop = .push; $0.exit = .fade } }
          Button(L("弹动")) { change { $0.entry = .pop; $0.loop = .breathe; $0.exit = .pop } }
        }.buttonStyle(QuietButton())
        edge(L("入场"), \.entry, s)
        if s.entry != .off { duration(L("入场时长"), \.intro, s) }
        HStack {
          Text(L("持续")).font(.caption).foregroundStyle(UI.muted)
          MenuField(title: L("持续"), choices: StageLoop.allCases.map { LKey($0.rawValue) },
                  selectedIndex: StageLoop.allCases.firstIndex(of: s.loop) ?? 0) { i in change { $0.loop = StageLoop.allCases[i] } }.frame(height: 22)
        }
        if s.loop != .off && s.loop != .push { duration(L("周期"), \.cycle, s) }
        edge(L("退场"), \.exit, s)
        if s.exit != .off { duration(L("退场时长"), \.outro, s) }
        if clips.count > 1 {
          Divider()
          let orders = StageOrder.allCases
          MenuField(title: L("错峰顺序"), choices: orders.map { LKey($0.rawValue) },
                    selectedIndex: orders.firstIndex(of: order) ?? 0) { order = orders[$0] }
          NumberRow(label: L("间隔"), value: Double(interval)/30, range: 0...10, unit: L("秒"), precision: 2) {
            interval = Int(($0*30).rounded())
          }
          Button(L("应用错峰入场"), action: sequence).buttonStyle(QuietButton())
        }
        if clips.contains(where: { ($0.stages?.delay ?? 0) > 0 }) {
          Button(L("清除延迟")) { change { $0.delay = 0 } }.buttonStyle(QuietButton())
        }
        HStack {
          Button(L("试播动画")) { editor.previewMotion(clips) }
          Button(L("重置阶段")) { change { $0 = StageMotion() } }
        }.buttonStyle(QuietButton())
      }.padding(.vertical, 6)
    } label: {
      Label(clips.count > 1 ? L("多阶段动画与错峰") : L("多阶段动画"), systemImage: "square.stack.3d.forward.dottedline")
        .foregroundStyle(UI.mint)
    }
  }
  private func edge(_ title: String, _ key: WritableKeyPath<StageMotion, StageEdge>, _ s: StageMotion) -> some View {
    HStack {
      Text(title).font(.caption).foregroundStyle(UI.muted)
      MenuField(title: title, choices: StageEdge.allCases.map { LKey($0.rawValue) },
              selectedIndex: StageEdge.allCases.firstIndex(of: s[keyPath: key]) ?? 0) { i in
        change { $0[keyPath: key] = StageEdge.allCases[i] }
      }.frame(height: 22)
    }
  }
}
