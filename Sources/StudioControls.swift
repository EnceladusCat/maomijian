import SwiftUI

struct StudioLauncher: View {
  @ObservedObject var e: Editor
  var body: some View {
    HStack(spacing:6) {
      Button { e.studioMode = e.studioMode == .camera ? nil : .camera; e.studioChannel = .zoom } label: {
        Label(L("摄影机"),systemImage:"viewfinder").frame(maxWidth:.infinity)
      }
      Button { e.studioMode = e.studioMode == .clip ? nil : .clip; e.studioChannel = .x } label: {
        Label(L("关键帧"),systemImage:"diamond.fill").frame(maxWidth:.infinity)
      }
    }.buttonStyle(QuietButton())
    HStack {
      if let scene = e.sceneStart {
        Button { e.finishScene() } label: {
          Label("A  " + tc(scene.frame) + "  →  B",systemImage:"wand.and.stars").frame(maxWidth:.infinity)
        }.buttonStyle(PrimaryButton()).help(L("将当前画面设为 B 并试播"))
        Button { e.sceneStart = nil } label: { Image(systemName:"xmark") }.buttonStyle(QuietButton())
      } else {
        Button { e.captureScene() } label: {
          Label(L("状态过渡 · 记录 A"),systemImage:"wand.and.stars").frame(maxWidth:.infinity)
        }.buttonStyle(QuietButton()).help(L("记录所选素材，移到稍后时间调整画面，再生成 B。"))
      }
    }
  }
}

struct SyncControls: View {
  let e: Editor
  let clips: [Clip]
  var body: some View {
    let ids = Set(clips.map(\.id))
    let first = (clips.map(\.start).max() ?? 0)+1
    let last = clips.map(\.end).max() ?? first
    Menu {
      Button(L("对齐最晚终点") + "  " + tc(last)) { e.synchronize(ids,at:last) }
      Button(L("对齐播放头")) { e.synchronize(ids,at:e.transport.frame) }
      Button(L("点时间轴指定终点")) {
        e.pickPoint(L("同步结束时间"),within:first...maxFrames) { editor,frame in
          editor.synchronize(ids,at:frame)
        }
      }
      Menu(L("跟随所选片段")) {
        ForEach(clips,id: \.id) { clip in
          Button(e.p.name(clip) + "  " + tc(clip.end)) { e.synchronize(ids,at:clip.end) }
            .disabled(clip.end < first)
        }
      }
      if let markers = e.p.markers, !markers.isEmpty {
        Button(L("按标记分割并等分原素材进度")) { e.synchronize(ids,at:last,sections:true) }
        Menu(L("对齐标记")) {
          ForEach(markers) { m in Button(m.title) { e.synchronize(ids,at:m.frame) }.disabled(m.frame < first) }
        }
      }
    } label: {
      Label(L("同步结束时间"),systemImage:"arrow.right.to.line").frame(maxWidth:.infinity)
    }.help(L("保留起点，按原素材范围自动计算倍速。"))
  }
}

struct StudioStrip: View {
  @ObservedObject var e: Editor
  @ObservedObject var transport: Transport
  let left: Double, per: Double, head: Double
  @State private var drag: (Int,Int)?
  @State private var custom = false

  private var camera: Bool { e.studioMode == .camera }
  private var subject: Clip? { e.clip.flatMap { $0.supportsMotion ? $0 : nil } }
  private var clip: Clip? { camera ? nil : subject }
  private var tracks: KeyTracks { (camera ? e.p.camera : clip?.keys) ?? KeyTracks() }
  private var channels: [KeyChannel] {
    if camera { return KeyChannel.camera }
    var list: [KeyChannel] = [.x,.y,.scale,.rotation,.alpha,.width,.height]
    if clip?.editorial?.style == .metric { list.append(.number) }
    if clip?.kind != .video { list += [.red,.green,.blue] }
    return list
  }
  private var lane: KeyChannel { channels.contains(e.studioChannel) ? e.studioChannel : channels[0] }
  private var start: Int { clip?.start ?? 0 }
  private var count: Int { max(1,clip?.length ?? e.timelineDuration) }
  private var local: Int { transport.frame-start }
  private var inside: Bool { local >= 0 && local < count && e.timelineDuration > 0 }
  private var row: [FrameKey] { tracks.lanes[lane] ?? [] }
  private var value: Double { tracks.sample(lane,local,fallback:clip?.channelBase(lane)) }
  private var point: FrameKey? { row.first { $0.frame == local } }
  private func change(_ edit: (inout KeyTracks) -> Void) {
    guard camera || clip != nil else { return }
    e.editKeys(clip?.id,edit)
  }
  private func editPoint(_ edit: (inout FrameKey) -> Void) {
    change { track in
      track.set(lane,local,value)
      if let i = track.lanes[lane]?.firstIndex(where: { $0.frame == local }) {
        edit(&track.lanes[lane]![i])
      }
    }
  }
  private func frame(_ x: Double) -> Int { bound(Int((left+x/per).rounded())-start,0,count-1) }
  private func aim(_ x: Double,_ y: Double,_ zoom: Double) {
    change { k in
      k.beginCamera(at:local)
      k.follow = nil
      k.set(.focusX,local,x); k.set(.focusY,local,y); k.set(.zoom,local,zoom)
    }
  }
  @ViewBuilder private var options: some View {
    if camera {
      Button(L("全景")) { aim(50,50,100) }
      if let target = subject, !target.pinnedToScreen {
        Button(L("推近所选素材")) {
          let c = target.keyed(at:transport.frame)
          aim(c.x*100,c.y*100,200)
        }
        Button(L("跟随所选素材")) {
          change { k in k.follow = target.id; k.set(.zoom,local,max(150,k.sample(.zoom,local))) }
        }
      }
      if tracks.follow != nil { Button(L("取消跟随")) { change { $0.follow = nil } } }
    }
    if let c = subject, c.kind != .caption {
      Button(c.pinnedToScreen ? L("随镜头移动") : L("固定在屏幕上")) {
        e.edit(c.id) { $0.screenLock = !c.pinnedToScreen }
      }
    }
    Divider()
    Button(L("清空当前属性")) { change { $0.lanes[lane] = nil } }
    Button(camera ? L("重置摄影机") : L("清空片段关键帧")) { change { $0 = KeyTracks() } }
  }
  private var curveControls: some View {
    HStack(spacing:4) {
      Menu {
        ForEach(KeyCurve.allCases,id:\.self) { curve in
          Button(LKey(curve.rawValue)) {
            editPoint { $0.curve = curve }
            custom = curve == .custom
          }
        }
      } label: { Text(LKey((point?.curve ?? .smooth).rawValue)) }.frame(width:95)
        .help(L("当前关键帧到下一帧的曲线"))
      if point?.curve == .custom {
        Button { custom.toggle() } label: { Image(systemName:"slider.horizontal.3") }
      }
    }.popover(isPresented:$custom) {
      VStack {
        ForEach([true,false],id:\.self) { first in
          NumberRow(label:first ? "Y₁" : "Y₂",value:first ? point?.a ?? 0 : point?.b ?? 1,
                    range:-2...3,unit:"",precision:2) { v in
            editPoint { if first { $0.a = v } else { $0.b = v } }
          }
        }
      }.frame(width:180).padding()
    }
  }
  private var laneView: some View {
    GeometryReader { geo in
      let visible = row.filter { Double(start+$0.frame) >= left-12/per && Double(start+$0.frame) <= left+(geo.size.width+12)/per }
      ZStack(alignment:.leading) {
        UI.deep.opacity(0.9).contentShape(Rectangle()).gesture(SpatialTapGesture().onEnded { tap in
          e.seek(start+frame(tap.location.x))
        })
        Rectangle().fill(UI.mint.opacity(0.38)).frame(width:Double(count)*per,height:2)
          .offset(x:(Double(start)-left)*per).allowsHitTesting(false)
        Rectangle().fill(UI.accent).frame(width:2).offset(x:(Double(transport.frame)-left)*per).allowsHitTesting(false)
        ForEach(visible,id:\.frame) { key in
          let f = drag?.0 == key.frame ? drag!.1 : key.frame
          Image(systemName:"diamond.fill").font(.system(size:12))
            .foregroundStyle(key.frame == local || drag?.0 == key.frame ? UI.mint : Color.white)
            .frame(width:18,height:22).contentShape(Rectangle())
            .onTapGesture { e.seek(start+key.frame) }
            .gesture(DragGesture(minimumDistance:3,coordinateSpace:.named("keyLane")).onChanged { d in
              drag = (key.frame,frame(d.location.x))
            }.onEnded { d in
              let target = frame(d.location.x)
              drag = nil
              guard !row.contains(where: { $0.frame == target }) else { return }
              change { $0.move(lane,key.frame,to:target) }
              e.seek(start+target)
            }).offset(x:(Double(start+f)-left)*per-9)
        }
      }.frame(width:geo.size.width,alignment:.leading).coordinateSpace(name:"keyLane").clipped()
    }
  }
  var body: some View {
    HStack(spacing:6) {
      Menu {
        Button(L("素材关键帧")) { e.studioMode = .clip; e.studioChannel = .x }
        Button(L("摄影机")) { e.studioMode = .camera; e.studioChannel = .zoom }
      } label: { Text(camera ? L("摄影机") : L("关键帧")) }.frame(width:head-12).padding(.leading,6)
      if !camera && clip == nil {
        Text(L("选择一个可动画的片段")).foregroundStyle(UI.muted)
        Spacer()
      } else {
        Menu {
          ForEach(channels,id:\.self) { k in
            Button(LKey(k.rawValue) + (tracks.lanes[k] == nil ? "" : " ◆")) { e.studioChannel = k }
          }
        } label: { Text(LKey(lane.rawValue)) }.frame(width:110)
        NumberRow(label:"",value:value,range:lane.limits,unit:lane.unit,precision:2,fieldWidth:68) { v in
          change { $0.set(lane,local,v) }
        }.frame(width:108).disabled(!inside)
        Button {
          change { k in
            if point != nil { k.move(lane,local,to:nil) } else { k.set(lane,local,value) }
          }
        } label: { Image(systemName:point == nil ? "diamond" : "diamond.fill").foregroundStyle(UI.mint) }
          .disabled(!inside).help(L("添加或移除关键帧"))
        curveControls.disabled(!inside)
        if camera {
          Button { e.pause(); e.framing.toggle() } label: {
            Image(systemName:"viewfinder").foregroundStyle(e.framing ? UI.mint : UI.muted)
          }.disabled(!inside).help(L("拖框取景"))
        }
        Menu { options } label: { Image(systemName:"ellipsis.circle") }.frame(width:46)
          .disabled(!inside)
        Spacer()
        Text(drag.map { tc(start+$0.1) } ?? tc(transport.frame)).monospacedDigit().foregroundStyle(UI.muted)
      }
      Button { e.studioMode = nil } label: { Image(systemName:"xmark") }.padding(.trailing,12)
    }.font(.system(size:11)).buttonStyle(QuietButton()).frame(height:30)
    if camera || clip != nil {
      if let c = clip, c.motion != .none, c.length > 1 {
        MotionLane(e:e,clip:c,left:left,per:per).id(c.id)
          .padding(.leading,head).padding(.trailing,12).frame(height:18)
      }
      laneView.padding(.leading,head).padding(.trailing,12).frame(height:24)
    }
  }
}

struct CameraFraming: View {
  let e: Editor
  let size: CGSize
  @State private var selection: CGRect?
  private func box(_ drag: DragGesture.Value) -> CGRect {
    let a = drag.startLocation, b = drag.location
    let extent = min(1,max(1/12,max(abs(a.x-b.x)/size.width,abs(a.y-b.y)/size.height)))
    let width = size.width*extent,height = size.height*extent
    return CGRect(x:bound((a.x+b.x-width)/2,0,size.width-width),
                  y:bound((a.y+b.y-height)/2,0,size.height-height),width:width,height:height)
  }
  var body: some View {
    ZStack {
      Color.black.opacity(0.16)
      if let r = selection {
        Rectangle().stroke(UI.mint,lineWidth:2).frame(width:r.width,height:r.height)
          .position(x:r.midX,y:r.midY)
      }
      Text(L("拖框取景 · Esc 取消")).font(.caption.bold()).padding(7)
        .background(UI.deep,in:Capsule()).frame(maxHeight:.infinity,alignment:.top).padding(8)
    }.contentShape(Rectangle()).gesture(DragGesture(minimumDistance:2).onChanged { selection = box($0) }
      .onEnded { d in
        let r = box(d)
        let frame = bound(e.transport.frame,0,e.timelineDuration-1)
        let previous = e.p.cameraTransform(frame,size:size,active:e.p.clips)
        let center = CGPoint(x:r.midX,y:r.midY).applying(previous.inverted())
        e.framing = false
        e.editKeys(nil) { track in
          track.beginCamera(at:frame)
          track.follow = nil
          track.set(.focusX,frame,center.x*100/size.width)
          track.set(.focusY,frame,center.y*100/size.height)
          track.set(.zoom,frame,previous.a*100*size.width/r.width)
        }
      })
  }
}

private extension KeyTracks {
  mutating func beginCamera(at frame: Int) {
    guard frame > 0 else { return }
    for k in KeyChannel.camera where lanes[k] == nil { set(k,0,k.initial) }
  }
}

private struct MotionLane: View {
  let e: Editor
  let clip: Clip
  let left: Double, per: Double
  @State private var draft: MotionTiming?
  var body: some View {
    let original = clip.visibleMotion
    let t = draft ?? original
    let x = (Double(clip.start+t.first)-left)*per
    let width = max(3,Double(t.span+1)*per)
    GeometryReader { geo in
      ZStack(alignment:.leading) {
        UI.deep
        RoundedRectangle(cornerRadius:4).fill(UI.accent.opacity(0.5))
          .frame(width:width,height:16).offset(x:x)
        ForEach([x,x+width-2],id:\.self) { position in
          Rectangle().fill(UI.mint).frame(width:2,height:12).offset(x:position)
        }
      }.frame(width:geo.size.width,alignment:.leading).contentShape(Rectangle()).clipped()
        .gesture(DragGesture(minimumDistance:2).onChanged { d in
          let start = (Double(clip.start+original.first)-left)*per
          let end = start+Double(original.span+1)*per
          let p = d.startLocation.x
          guard p >= start-5 && p <= end+5 else { return }
          let delta = Int((d.translation.width/per).rounded())
          var v = original
          if abs(p-start) < min(8,abs(p-end)) { v.first = bound(v.first+delta,0,v.last-1) }
          else if abs(p-end) < 8 { v.last = bound(v.last+delta,v.first+1,clip.length-1) }
          else {
            let shift = bound(delta,-v.first,clip.length-1-v.last)
            v.first += shift; v.last += shift
          }
          draft = v
        }.onEnded { _ in
          if let draft, draft != original { e.editMotion([clip.id]) { $0.motionTiming = draft } }
          draft = nil
        }).help(L("拖动动画区间，两端可调整起止时间"))
    }
  }
}
