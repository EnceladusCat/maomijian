import Foundation
import CoreGraphics

enum KeyCurve: String, Codable, CaseIterable {
  case smooth = "缓入缓出", linear = "匀速", brake = "急停", spring = "弹性", hold = "保持", custom = "贝塞尔"
  func map(_ t: Double, _ a: Double, _ b: Double) -> Double {
    if t <= 0 || t >= 1 { return t }
    switch self {
    case .smooth: return t*t*(3-2*t)
    case .linear: return t
    case .brake: return 1-pow(1-t,3)
    case .spring: return 1-pow(1-t,3)*cos(t*Double.pi*3)
    case .hold: return 0
    case .custom: return 3*(1-t)*(1-t)*t*a + 3*(1-t)*t*t*b + t*t*t
    }
  }
}

enum KeyChannel: String, Codable, CaseIterable {
  case x = "水平位移", y = "垂直位移", scale = "缩放", rotation = "旋转", alpha = "不透明度"
  case width = "宽度比例", height = "高度比例", number = "数字", red = "红", green = "绿", blue = "蓝"
  case focusX = "镜头中心 X", focusY = "镜头中心 Y", zoom = "镜头倍率"
  var limits: ClosedRange<Double> {
    switch self {
    case .x,.y: return -300...300
    case .focusX,.focusY,.alpha: return 0...100
    case .zoom: return 100...1200
    case .rotation: return -3600...3600
    case .scale,.width,.height: return 0.1...10000
    case .number: return -1e12...1e12
    case .red,.green,.blue: return 0...255
    }
  }
  var initial: Double {
    switch self {
    case .scale,.width,.height,.zoom,.alpha: return 100
    case .focusX,.focusY:return 50
    default:return 0
    }
  }
  var unit: String { self == .rotation ? "°" : [.number,.red,.green,.blue].contains(self) ? "" : "%" }
  static let camera: [Self] = [.focusX,.focusY,.zoom]
}

struct FrameKey: Codable, Equatable {
  var frame: Int
  var value: Double
  var curve: KeyCurve = .smooth
  var a = 0.0, b = 1.0
}

struct KeyTracks: Codable, Equatable {
  var lanes = [KeyChannel:[FrameKey]]()
  var follow: UUID?
  var empty: Bool { lanes.isEmpty && follow == nil }
  var valid: Bool {
    lanes.allSatisfy { channel, keys in
      var previous = -maxFrames-1
      for key in keys {
        guard key.frame > previous, key.frame <= maxFrames, channel.limits.contains(key.value),
              (-2...3).contains(key.a), (-2...3).contains(key.b) else { return false }
        previous = key.frame
      }
      return true
    }
  }
  func sample(_ channel: KeyChannel, _ frame: Int, fallback: Double? = nil) -> Double {
    guard let keys = lanes[channel], let first = keys.first, let last = keys.last else { return fallback ?? channel.initial }
    if frame <= first.frame { return first.value }
    if frame >= last.frame { return last.value }
    var low = 0, high = keys.count-1
    while high-low > 1 {
      let mid = (high+low)/2
      if keys[mid].frame <= frame { low = mid } else { high = mid }
    }
    let l = keys[low], r = keys[high]
    let t = Double(frame-l.frame)/Double(r.frame-l.frame)
    let value = l.value + (r.value-l.value)*l.curve.map(t,l.a,l.b)
    return bound(value,channel.limits.lowerBound,channel.limits.upperBound)
  }
  mutating func set(_ channel: KeyChannel, _ frame: Int, _ value: Double) {
    var row = lanes[channel] ?? []
    let i = row.firstIndex { $0.frame >= frame } ?? row.count
    let value = bound(value,channel.limits.lowerBound,channel.limits.upperBound)
    if i < row.count && row[i].frame == frame { row[i].value = value }
    else { row.insert(FrameKey(frame:frame,value:value),at:i) }
    lanes[channel] = row
  }
  mutating func move(_ channel: KeyChannel, _ frame: Int, to target: Int?) {
    guard var row = lanes[channel], let i = row.firstIndex(where: { $0.frame == frame }) else { return }
    var key = row.remove(at:i)
    if let target {
      guard !row.contains(where: { $0.frame == target }) else { return }
      key.frame = target
      row.insert(key,at:row.firstIndex(where: { $0.frame > target }) ?? row.count)
    }
    lanes[channel] = row.isEmpty ? nil : row
  }
  mutating func trim(_ shift: Int, length: Int) {
    for (channel,row) in lanes {
      let first = row.lastIndex { $0.frame <= shift } ?? 0
      let end = row.firstIndex { $0.frame >= shift+length-1 }.map { $0+1 } ?? row.count
      lanes[channel] = row[first..<end].map { var k = $0; k.frame -= shift; return k }
    }
  }
}

extension Clip {
  var pinnedToScreen: Bool { kind == .caption || screenLock == true }
  func channelBase(_ channel: KeyChannel) -> Double {
    switch channel {
    case .alpha:return opacity*100
    case .number:return editorial?.value ?? 0
    case .red,.green,.blue:
      let rgb = Int(color.dropFirst(),radix:16) ?? 0
      return Double((rgb >> (channel == .red ? 16 : channel == .green ? 8 : 0)) & 255)
    default:return channel.initial
    }
  }

  func keyed(at frame: Int) -> Clip {
    guard let tracks = keys, !tracks.empty else { return self }
    let age = bound(frame-start,0,length-1)
    var c = self
    c.x += tracks.sample(.x,age)/100
    c.y += tracks.sample(.y,age)/100
    c.angle += tracks.sample(.rotation,age)
    c.opacity = tracks.sample(.alpha,age,fallback:opacity*100)/100
    if tracks.lanes[.number] != nil, editorial?.style == .metric {
      c.editorial?.value = tracks.sample(.number,age)
    }
    if tracks.lanes[.red] != nil || tracks.lanes[.green] != nil || tracks.lanes[.blue] != nil {
      func component(_ k: KeyChannel) -> Int { Int(tracks.sample(k,age,fallback:channelBase(k)).rounded()) }
      c.color = String(format:"#%02X%02X%02X",component(.red),component(.green),component(.blue))
    }
    return c
  }
}

extension Project {
  func cameraTransform(_ frame: Int, size: CGSize, active: [Clip]) -> CGAffineTransform {
    guard let camera else { return .identity }
    let scale = camera.sample(.zoom,frame)/100
    guard scale > 1 else { return .identity }
    var x = camera.sample(.focusX,frame)/100, y = camera.sample(.focusY,frame)/100
    if let id = camera.follow, let clip = active.first(where: { $0.id == id && $0.start <= frame && frame < $0.end }) {
      let pos = clip.keyed(at:frame).placement(at:frame,canvas:size).center
      x = pos.x/size.width
      y = pos.y/size.height
    }
    let edge = 0.5/scale
    return CGAffineTransform(a:scale,b:0,c:0,d:scale,
      tx:(0.5-scale*bound(x,edge,1-edge))*size.width,ty:(0.5-scale*bound(y,edge,1-edge))*size.height)
  }

  mutating func syncEnd(_ ids: Set<UUID>, at endFrame: Int) throws {
    let media = mediaByID
    var next = self
    for i in clips.indices where ids.contains(clips[i].id) {
      let c = clips[i], length = endFrame-c.start
      guard length > 0, endFrame <= maxFrames else { throw EditError.message(L("终点必须晚于所有选中片段的起点。")) }
      if length == c.length { continue }
      if c.kind.isMedia && c.asset.flatMap({media[$0]})?.isStill != true {
        try next.clips[i].retime(c.sourceLength/Double(length))
      } else {
        next.clips[i].length = length
      }
    }
    self = try next.checked()
  }
}

extension Project {
  // Each common marker is the same fraction of every selected source.
  mutating func syncSections(_ ids: Set<UUID>, at endFrame: Int) throws {
    let selected = clips.filter { ids.contains($0.id) }
    let first = selected.map(\.start).max() ?? endFrame
    let cuts = Set((markers ?? []).map(\.frame).filter { first < $0 && $0 < endFrame }).sorted()
    guard !cuts.isEmpty, cuts.count <= 1000/max(1,selected.count),
          selected.allSatisfy({ $0.kind.isMedia && $0.audioLoop == nil && asset($0.asset)?.isStill == false })
    else { throw EditError.message(L("请选非循环音视频，在共同区间内添加标记，分割点总数不超过 1000。")) }
    var next = self
    try next.syncEnd(ids,at:endFrame)
    for original in selected {
      var id = original.id
      let step = original.sourceLength / Double(cuts.count+1)
      var parts = [id]
      for cutFrame in cuts {
        guard let right = next.cut(id,at:cutFrame) else { throw EditError.message(L("无法在标记处分割。")) }
        parts.append(right)
        id = right
      }
      for (n,part) in parts.enumerated() {
        guard let i = next.clips.firstIndex(where: { $0.id == part }) else { throw EditError.message(L("无法在标记处分割。")) }
        var c = next.clips[i]
        let begin = original.sourceIn + step*Double(n)
        let end = n == cuts.count ? original.sourceEnd : original.sourceIn + step*Double(n+1)
        c.setSource(begin,end)
        try c.retime(c.sourceLength / Double(c.length))
        next.clips[i] = c
      }
    }
    self = try next.checked()
  }
}
