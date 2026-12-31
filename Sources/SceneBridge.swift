import Foundation

enum StudioMode { case clip, camera }

struct SceneStart {
  let frame: Int
  let clips: [UUID:Clip]
  let existing: Set<UUID>
  init(project: Project, frame: Int, selection: Set<UUID>) {
    self.frame = frame
    existing = Set(project.clips.map(\.id))
    let items = project.clips.filter {
      $0.supportsMotion && $0.kind != .caption && (selection.isEmpty || selection.contains($0.id))
        && $0.start <= frame && frame < $0.end
    }
    clips = Dictionary(uniqueKeysWithValues:items.map { ($0.id,$0) })
  }

  func apply(to project: inout Project, through end: Int) throws {
    guard end > frame else { throw EditError.message(L("请将播放头移到状态 A 之后。")) }
    var changed = false
    for i in project.clips.indices {
      let b = project.clips[i]
      guard b.supportsMotion, b.kind != .caption, b.start <= end, b.end > frame else { continue }
      let l = max(0,frame-b.start), r = min(b.length-1,end-b.start)
      guard r > l else { continue }
      var keys = b.keys ?? KeyTracks()
      func pair(_ channel: KeyChannel,_ from: Double,_ to: Double) {
        guard abs(from-to)>0.0000001 else { return }
        keys.set(channel,l,from)
        keys.set(channel,r,to)
        changed = true
      }
      if let old = clips[b.id] {
        let a = old.keyed(at:frame)
        let final = b.keyed(at:end)
        let ak = old.keys ?? KeyTracks()
        let age = frame-old.start
        pair(.x,(a.x-b.x)*100,(final.x-b.x)*100)
        pair(.y,(a.y-b.y)*100,(final.y-b.y)*100)
        pair(.rotation,a.angle-b.angle,final.angle-b.angle)
        pair(.alpha,a.opacity*100,b.end <= end ? 0 : final.opacity*100)
        let size = b.kind == .video ? a.displayScale/max(0.0001,b.displayScale) : a.scale/max(0.0001,b.scale)
        pair(.scale,ak.sample(.scale,age)*size,keys.sample(.scale,r))
        if !b.kind.isMedia {
          pair(.width,ak.sample(.width,age)*a.w/max(b.w,0.0001),keys.sample(.width,r))
          pair(.height,ak.sample(.height,age)*a.h/max(b.h,0.0001),keys.sample(.height,r))
        }
        if a.color != final.color {
          for k in [KeyChannel.red,.green,.blue] { pair(k,a.channelBase(k),final.channelBase(k)) }
        }
        if a.editorial?.style == .metric && b.editorial?.style == .metric {
          pair(.number,a.channelBase(.number),final.channelBase(.number))
        }
      } else if !existing.contains(b.id) && b.start >= frame {
        pair(.alpha,0,b.opacity*100)
      } else { continue }
      project.clips[i].keys = keys.empty ? nil : keys
    }
    if !changed { throw EditError.message(L("没有检测到变化。移动、缩放或改色后再生成。")) }
  }
}

extension Editor {
  func captureScene() {
    finishWorkspaceTextEditing()
    pause()
    let a = SceneStart(project:p,frame:transport.frame,selection:Set(selectedIDs))
    guard !a.clips.isEmpty else { error = L("请在可见素材上记录状态 A。"); return }
    sceneStart = a
    status = L("已记录 A，移到稍后时间，调整画面再生成 B。")
  }
  func finishScene() {
    finishWorkspaceTextEditing()
    guard let a = sceneStart else { return }
    let end = transport.frame
    do {
      var next = p
      try a.apply(to:&next,through:end)
      _ = try next.checked()
      change { $0 = next }
      sceneStart = nil
      studioMode = .clip
      studioChannel = .x
      previewRange(a.frame..<(end+1))
    } catch { self.error = error.localizedDescription }
  }

  func synchronize(_ ids: Set<UUID>, at frame:Int, sections: Bool = false) {
    do {
      var next = p
      if sections { try next.syncSections(ids,at:frame) }
      else { try next.syncEnd(ids,at:frame) }
      change { $0 = next }
    } catch { self.error = error.localizedDescription }
  }
  func editKeys(_ id: UUID?, _ update: (inout KeyTracks) -> Void) {
    change { project in
      if let id {
        guard let i = project.clips.firstIndex(where: { $0.id == id && $0.supportsMotion }) else { return }
        var keys = project.clips[i].keys ?? KeyTracks()
        update(&keys)
        project.clips[i].keys = keys.empty ? nil : keys
      } else {
        var keys = project.camera ?? KeyTracks()
        update(&keys)
        project.camera = keys.empty ? nil : keys
      }
    }
  }
}
