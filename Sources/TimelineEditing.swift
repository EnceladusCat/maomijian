import AppKit
import Combine

struct TimelineMarker: Codable, Equatable, Identifiable {
  var id = UUID()
  var frame: Int
  var name = ""
  var title: String { name.isEmpty ? tc(frame) : "\(tc(frame))  \(name)" }
}

/// In and out are boundaries between frames, just like Clip.start and Clip.end.
struct TimelineSelection: Equatable {
  var start: Int?
  var end: Int?
  var range: Range<Int>? {
    guard let start, let end, start < end else { return nil }
    return start..<end
  }
  mutating func mark(_ frame: Int, isStart: Bool) {
    if isStart {
      start = frame
      if let end, end <= frame { self.end = nil }
    } else {
      end = frame
      if let start, start >= frame { self.start = nil }
    }
  }
  static func spanning(_ a: Int, _ b: Int) -> Self {
    Self(start: min(a, b), end: max(a, b))
  }
}

enum TimelineZoom { case closer, wider, fit, selection }

enum TimelineTime {
  static func parse(_ text: String) -> Int? {
    let parts = text.trimmingCharacters(in: .whitespacesAndNewlines)
      .replacingOccurrences(of: "：", with: ":").split(separator: ":", omittingEmptySubsequences: false)
    guard (1...3).contains(parts.count) else { return nil }
    if parts.count == 1, let seconds = Double(parts[0]), seconds.isFinite,
       (0...Double(maxFrames) / Double(fps)).contains(seconds) {
      return Int((seconds * Double(fps)).rounded())
    }
    let values = parts.compactMap { Int($0) }
    guard parts.count >= 2, values.count == parts.count, let minutes = values.first,
      (0...1440).contains(minutes), (0..<60).contains(values[1]) else { return nil }
    let frames = values.count == 3 ? values[2] : 0
    guard (0..<fps).contains(frames) else { return nil }
    let result = (minutes * 60 + values[1]) * fps + frames
    return result <= maxFrames ? result : nil
  }
}

extension Project {
  var timelineMarkers: [TimelineMarker] { markers ?? [] }

  mutating func toggleMarker(at frame: Int) {
    guard (0...duration).contains(frame) else { return }
    var list = timelineMarkers
    if let index = list.firstIndex(where: { $0.frame == frame }) {
      list.remove(at: index)
    } else {
      list.append(TimelineMarker(frame: frame))
      list.sort { $0.frame < $1.frame }
    }
    markers = list.isEmpty ? nil : list
  }

  func editPoint(from frame: Int, forward: Bool, markersOnly: Bool) -> Int? {
    var best: Int?
    func consider(_ point: Int) {
      if forward ? point > frame && point < (best ?? Int.max) : point < frame && point > (best ?? Int.min) {
        best = point
      }
    }
    if markersOnly {
      let limit = duration
      for marker in timelineMarkers where marker.frame <= limit { consider(marker.frame) }
    } else {
      consider(0)
      for clip in clips { consider(clip.start); consider(clip.end) }
    }
    return best
  }

  // Never move another track over material. A gap must be empty on every lane.
  var emptyIntervals: [Range<Int>] {
    var right = 0, gaps = [Range<Int>]()
    for clip in clips.sorted(by: { $0.start < $1.start }) {
      if clip.start > right { gaps.append(right..<clip.start) }
      right = max(right, clip.end)
    }
    return gaps
  }

  mutating func closeGaps(_ gaps: [Range<Int>]) {
    guard !gaps.isEmpty else { return }
    var removed = [0]
    for gap in gaps { removed.append(removed.last! + gap.count) }
    func shifted(_ frame: Int) -> Int {
      var low = 0, high = gaps.count
      while low < high {
        let middle = (low + high) / 2
        if gaps[middle].upperBound <= frame { low = middle + 1 } else { high = middle }
      }
      return frame - removed[low]
    }
    for i in clips.indices { clips[i].start = shifted(clips[i].start) }
    let kept = timelineMarkers.compactMap { marker -> TimelineMarker? in
      guard !gaps.contains(where: { $0.contains(marker.frame) }) else { return nil }
      var updated = marker
      updated.frame = shifted(marker.frame)
      return updated
    }
    markers = kept.isEmpty ? nil : kept
  }

  mutating func trimSelection(_ ids: Set<UUID>, at frame: Int, start: Bool) {
    let media = mediaByID
    for i in clips.indices where ids.contains(clips[i].id) {
      let clip = clips[i]
      guard clip.start < frame, frame < clip.end else { continue }
      let range = start ? frame..<clip.end : clip.start..<frame
      var part = clip.segment(range, timedSource: clip.asset.flatMap { media[$0] }?.isStill != true)
      part.id = clip.id
      clips[i] = part
    }
  }

  func clipboard(for span: Range<Int>) -> TimelineClipboard {
    var excerpt = self
    // Reuse cut's handling of fractional media times, links and transition followers.
    for boundary in [span.lowerBound, span.upperBound] {
      for c in excerpt.clips where c.start < boundary && c.end > boundary {
        _ = excerpt.cut(c.id, at: boundary)
      }
    }
    excerpt.clips.removeAll { $0.start < span.lowerBound || $0.end > span.upperBound }
    excerpt.clearSingletonGroups()
    return TimelineClipboard(project: excerpt, selection: excerpt.clips.map(\.id), origin: span.lowerBound)
  }
}

extension Editor {
  func selectTime(_ selection: TimelineSelection) {
    pause()
    selected = nil
    timeSelection = selection
  }
  func markTime(start: Bool, at frame: Int? = nil) {
    var next = timeSelection
    next.mark(frame ?? transport.frame, isStart: start)
    selectTime(next)
    status = start ? L("已设入点，按 O 设置出点") : L("已设出点，按 I 设置入点")
    if let range = next.range { status = L("选区时长 ") + tc(range.count) }
  }
  func selectClipTime() {
    let clips = selectedClips
    guard let a = clips.map(\.start).min(), let b = clips.map(\.end).max() else { return }
    selectTime(.spanning(a, b))
    seek(a)
  }
  func clearSelection() {
    clearTimeSelection()
    if libraryFocus && toolTab == .media { libraryIDs = [] }
    else { selected = nil }
  }
  func deleteTime(_ span: Range<Int>, ripple: Bool) {
    guard span.lowerBound >= 0, !span.isEmpty, span.upperBound <= timelineDuration else { return }
    clearTimeSelection()
    change { $0.deleteInterval(span.lowerBound, span.upperBound, ripple: ripple) }
    seek(span.lowerBound)
  }
  func closeGaps(all: Bool) {
    let frame = transport.frame
    let gaps = p.emptyIntervals.filter { all || $0.contains(frame) }
    guard !gaps.isEmpty else { status = L("没有可合拢的全轨空档"); return }
    change { $0.closeGaps(gaps) }
    seek(frame - gaps.reduce(0) { $0 + bound(frame - $1.lowerBound, 0, $1.count) })
  }
  func jump(forward: Bool, markersOnly: Bool = false) {
    if let frame = p.editPoint(from: transport.frame, forward: forward, markersOnly: markersOnly) {
      navigate(to: frame)
    } else { NSSound.beep() }
  }
  func navigate(to frame: Int) {
    seek(frame)
    revealFrame.send(transport.frame)
  }
  func nudgeClips(_ offset: Int) {
    guard let clip, !libraryFocus else { return }
    move(clip, by: offset, edge: 0)
  }
  func duplicateClips() {
    guard canCopyClips, timeSelection.range == nil, let end = selectedClips.map(\.end).max() else { return }
    paste(TimelineClipboard(project: p, selection: selectedIDs), at: end)
    revealFrame.send(transport.frame)
  }
  func trimToPlayhead(start: Bool) {
    let ids = Set(selectedIDs), frame = transport.frame
    guard p.clips.contains(where: { ids.contains($0.id) && $0.start < frame && frame < $0.end })
    else { status = L("请把播放头移到所选片段的中间"); return }
    change { $0.trimSelection(ids, at: frame, start: start) }
  }
  func selectFollowing() {
    let frame = transport.frame
    selected = nil
    selectedIDs = p.expandingGroups(p.clips.filter { $0.start >= frame }.map(\.id))
  }

  func toggleMarker() {
    let frame = transport.frame
    change { $0.toggleMarker(at: frame) }
  }
  func renameMarker(_ marker: TimelineMarker) {
    askForTimelineText(title: L("标记名称"), value: marker.name, hint: tc(marker.frame)) { editor, value in
      editor.change { project in
        if let index = project.markers?.firstIndex(where: { $0.id == marker.id }) {
          project.markers?[index].name = String(value.prefix(120))
        }
      }
    }
  }
  func goToTime() {
    askForTimelineText(title: L("跳转到时间"), value: tc(transport.frame),
      hint: L("输入秒数、分:秒或分:秒:帧")) { editor, value in
      guard let frame = TimelineTime.parse(value), frame <= editor.timelineDuration else {
        editor.error = L("请输入工程范围内的时间，帧数为 0 到 29。")
        return
      }
      editor.navigate(to: frame)
    }
  }
  private func askForTimelineText(title: String, value: String, hint: String,
                                  submit: @escaping (Editor, String) -> Void) {
    guard let window = workspaceWindow, window.attachedSheet == nil else { return }
    pause()
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = hint
    let field = NSTextField(string: value)
    field.frame.size = CGSize(width: 290, height: 24)
    alert.accessoryView = field
    alert.addButton(withTitle: L("确定"))
    alert.addButton(withTitle: L("取消"))
    alert.window.initialFirstResponder = field
    alert.beginSheetModal(for: window) { [weak self] result in
      guard let self, result == .alertFirstButtonReturn else { return }
      submit(self, field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines))
    }
  }
}
