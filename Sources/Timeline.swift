import Combine
import QuartzCore
import SwiftUI

private struct Needle: NSViewRepresentable {
  let t: Transport
  let first: Double, per: Double
  var ruler = false

  func makeNSView(context: Context) -> Surface { Surface() }

  func updateNSView(_ view: Surface, context: Context) {
    view.cap.isHidden = !ruler
    view.configure(t, first: first, per: per)
  }

  final class Surface: NSView {
    private let marker = CALayer()
    let cap = CAShapeLayer()
    private weak var transport: Transport?
    private var observer: AnyCancellable?
    private var frameNumber = 0
    private var first = 0.0, per = 1.0

    override init(frame: NSRect) {
      super.init(frame: frame)
      wantsLayer = true
      marker.backgroundColor = NSColor(UI.coral).cgColor
      let pointer = CGMutablePath()
      pointer.addLines(between: [.init(x: 0, y: 10), .init(x: 10, y: 10), .init(x: 10, y: 5),
                                 .init(x: 5, y: 0), .init(x: 0, y: 5)])
      pointer.closeSubpath()
      cap.path = pointer
      cap.fillColor = marker.backgroundColor
      marker.addSublayer(cap)
      layer?.addSublayer(marker)
    }
    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func configure(_ next: Transport, first: Double, per: Double) {
      self.first = first
      self.per = per
      if transport !== next {
        transport = next
        observer = next.$frame.removeDuplicates().sink { [weak self] frame in
          self?.frameNumber = frame
          self?.moveMarker()
        }
      }
      moveMarker()
    }

    override func layout() {
      super.layout()
      moveMarker()
    }

    private func moveMarker() {
      let x = (Double(frameNumber) - first) * per
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      marker.isHidden = x < 0 || x > bounds.width
      marker.frame = CGRect(x: x - 0.875, y: 0, width: 1.75, height: bounds.height)
      cap.frame = CGRect(x: -4.125, y: bounds.height - 10, width: 10, height: 10)
      CATransaction.commit()
    }
  }
}
private final class AlignmentState: ObservableObject {
  @Published private(set) var frame: Int?
  func show(_ value: Int?) { if frame != value { frame = value } }
}
private struct AlignmentLine: View {
  @ObservedObject var alignment: AlignmentState
  let first: Double, per: Double, inset: Double, width: Double

  var body: some View {
    GeometryReader { geometry in
      if let frame = alignment.frame {
        let x = (Double(frame) - first) * per
        if x >= 0 && x <= width {
          Path { p in
            p.move(to: CGPoint(x: inset + x, y: 0))
            p.addLine(to: CGPoint(x: inset + x, y: geometry.size.height))
          }.stroke(UI.color(.audio), lineWidth: 2)
        }
      }
    }.allowsHitTesting(false).accessibilityHidden(true)
  }
}
enum TimelineWheel {
  static func pan(x: Double, y: Double, precise: Bool, shift: Bool, verticalOverflow: Bool) -> Double? {
    let horizontal = abs(x) > abs(y)
    guard horizontal || shift || !precise || !verticalOverflow else { return nil }
    let delta = horizontal ? x : y
    return delta == 0 ? nil : -delta * (precise ? 1 : 54)
  }

  static func zoomed(_ zoom: Double, first: Double, x: Double, width: Double, total: Double,
                     factor: Double) -> (zoom: Double, first: Double) {
    let next = bound(zoom * factor, 1, max(1, 32 * total / width))
    let oldPer = bound(width / total * zoom, 0.0001, 32)
    let newPer = bound(width / total * next, 0.0001, 32)
    let anchor = first + x / oldPer
    return (next, bound(anchor - x / newPer, 0, max(0, total - width / newPer)))
  }
}

struct Timeline: View {
  @ObservedObject var e: Editor
  @ObservedObject var waveforms: WaveformStore
  @State private var draft: TimelineSelection?
  @State private var fixedBoundary: Int?
  @State private var scrubbing = false
  @State private var groupOffset = SelectionDrag()
  @StateObject private var alignment = AlignmentState()
  @Binding var zoom: Double
  @Binding var first: Double
  @State private var laneFrames = [String: CGRect]()
  @GestureState private var trackDrop: TrackDrop?
  private let marqueeSpace = "timelineMarquee"
  let head = AppLanguage.current == .english ? 128.0 : 90.0

  private struct TrackDrop {
    let destination: String, after: Bool
  }
  private func trackDestination(_ source: String, y: Double, order: [String]) -> TrackDrop? {
    guard let from = order.firstIndex(of: source), let to = order.indices.min(by: {
      abs((laneFrames[order[$0]]?.midY ?? .infinity) - y)
        < abs((laneFrames[order[$1]]?.midY ?? .infinity) - y)
    }), from != to, laneFrames[order[to]] != nil else { return nil }
    return TrackDrop(destination: order[to], after: to > from)
  }
  @ViewBuilder private func trackHeader(_ track: TimelineTrack, order: [String]) -> some View {
    let label = HStack(spacing: 4) {
      Image(systemName: track.kind.icon).foregroundStyle(UI.color(track.kind)).frame(width: 13)
      Text(track.name).truncationMode(.middle).font(.system(size: 11)).lineLimit(1).minimumScaleFactor(0.88).layoutPriority(1)
      Spacer(minLength: 0)
      Image(systemName: track.pinned ? "lock" : "line.3.horizontal")
        .font(.system(size: 8)).foregroundStyle(UI.muted.opacity(0.7))
    }.padding(.horizontal, 8).frame(width: head).frame(maxHeight: .infinity)
      .background(UI.deep.opacity(0.55))
      .overlay(alignment: .leading) { Rectangle().fill(UI.color(track.kind)).frame(width: 2) }
      .contentShape(Rectangle())
    let selectTrack = Button(L("选择整条轨道")) {
      e.selected = nil
      e.selectedIDs = e.p.expandingGroups(track.clips.map(\.id))
    }
    if let index = order.firstIndex(of: track.id) {
      label.help(L("拖动轨道标题调整层级"))
        .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named(marqueeSpace))
          .updating($trackDrop) { value, state, _ in
            state = trackDestination(track.id, y: value.location.y, order: order)
          }.onEnded { value in
            if let drop = trackDestination(track.id, y: value.location.y, order: order) {
              e.change { $0.moveTrack(track.id, to: drop.destination) }
            }
          })
        .contextMenu {
          selectTrack
          Divider()
          Button(L("上移轨道")) { e.change { $0.moveTrack(track.id, to: order[index - 1]) } }
            .disabled(index == 0)
          Button(L("下移轨道")) { e.change { $0.moveTrack(track.id, to: order[index + 1]) } }
            .disabled(index + 1 == order.count)
        }
    } else {
      label.help(L("字幕固定在最上方")).contextMenu { selectTrack }
    }
  }
  private func rulerGesture(left: Double, per: Double) -> some Gesture {
    func frame(_ x: Double) -> Int { bound(Int((left + x / per).rounded()), 0, e.timelineDuration) }
    func anchor(_ point: CGPoint) -> Int? {
      let x = Double(point.x)
      if NSEvent.modifierFlags.contains(.shift) { return frame(x) }
      guard let span = e.timeSelection.range, point.y >= 11 else { return nil }
      let startDistance = abs(x - (Double(span.lowerBound) - left) * per)
      let endDistance = abs(x - (Double(span.upperBound) - left) * per)
      guard min(startDistance, endDistance) <= 6 else { return nil }
      return startDistance <= endDistance ? span.upperBound : span.lowerBound
    }
    func changed(_ drag: DragGesture.Value) {
      if fixedBoundary == nil && !scrubbing {
        finishWorkspaceTextEditing()
        fixedBoundary = anchor(drag.startLocation)
        if fixedBoundary == nil {
          scrubbing = true
          if e.timeSelection.range != nil { e.clearTimeSelection() }
        }
      }
      let target = frame(drag.location.x)
      if let fixedBoundary { draft = .spanning(fixedBoundary, target) }
      e.scrub(target)
    }
    func ended(_ drag: DragGesture.Value) {
      let target = frame(drag.location.x)
      if let fixedBoundary, target != fixedBoundary {
        e.selectTime(.spanning(fixedBoundary, target))
        e.seek(min(fixedBoundary, target))
      } else { e.seek(target) }
      fixedBoundary = nil
      draft = nil
      scrubbing = false
    }
    return DragGesture(minimumDistance: 0).onChanged(changed).onEnded(ended)
  }
  var body: some View {
    GeometryReader { geo in
      let width = max(50, geo.size.width - head - 12)
      let layout = e.timelineLayout
      let total = max(300, Double(layout.duration + 30))
      let per = min(32, max(0.0001, width / total * zoom))
      let seen = width / per
      let limit = max(0, total - seen)
      let left = min(first, limit)
      let lanes = layout.lanes
      let order = layout.movableIDs
      let selected = Set(e.selectedIDs)
      let toolbarHeight = 38.0
      let panHeight = limit > 0.5 ? 18.0 : 0
      VStack(spacing: 0) {
        HStack(spacing: geo.size.width < 1020 ? 5 : 8) {
          PanelTitle(name: L("时间线"), icon: "timeline.selection", tint: UI.coral)
          Divider().frame(height: 15)
          Button(action: e.split) {
            Label(L("分割"), systemImage: "scissors").fixedSize()
          }.buttonStyle(QuietButton()).disabled(e.timelineDuration == 0)
            .help(L("在播放头分割（⌘B）"))
          Tool(symbol: "square.split.2x2", label: L("批量切割（⇧⌘B）"), act: e.batchCut)
            .disabled(!e.canBatchCut)
          Tool(symbol: "link", label: L("编组（⌘G）"), act: e.groupSelection).disabled(!e.canGroup)
          Tool(symbol: "rectangle.on.rectangle.slash", label: L("取消编组（⇧⌘G）"), act: e.ungroupSelection)
            .disabled(!e.canUngroup)
          Tool(
            symbol: "trash", label: e.timeSelection.range != nil ? L("删除时段并保留空档") : e.selectedTransition == nil ? L("删除所选片段") : L("移除所选转场"),
            act: e.remove
          ).disabled(e.clip == nil && e.selectedTransition == nil && e.timeSelection.range == nil)
          Tool(
            symbol: "arrow.right.and.line.vertical.and.arrow.left", label: L("删除所选时段并合拢所有轨道（⇧Delete）"),
            act: e.ripple
          ).disabled(e.clip == nil && e.timeSelection.range == nil)
          TimelineControls(e: e, expanded: geo.size.width > 1020)
          Spacer()
          Tool(symbol: "scope", label: L("放大至选区")) { e.zoomRequest.send(.selection) }
            .disabled(e.timeSelection.range == nil && e.selectedIDs.isEmpty)
          Tool(symbol: "minus.magnifyingglass", label: L("缩小时间线")) { e.zoomRequest.send(.wider) }
          if geo.size.width > 1060 {
            Text(String(format: "%.1f×", zoom)).font(.caption.monospacedDigit()).foregroundStyle(UI.muted)
              .frame(minWidth: 34)
          }
          Tool(symbol: "plus.magnifyingglass", label: L("放大时间线")) { e.zoomRequest.send(.closer) }
          Tool(symbol: "arrow.left.and.right", label: L("适应整个工程")) { e.zoomRequest.send(.fit) }
        }.padding(.horizontal, 13).frame(height: toolbarHeight)
        HStack(spacing: 0) {
          Text(L("分:秒:帧")).font(.caption2).foregroundStyle(UI.muted).frame(width: head)
          ZStack(alignment: .topLeading) {
            SwiftUI.Canvas { ctx, sz in
              let steps = [
                1, 2, 5, 10, 15, 30, 60, 150, 300, 450, 900, 1800, 3600, 9000, 18000, 36000, 108000,
                216000, 432000, 864000,
              ]
              let step = steps.first { Double($0) * per >= 68 } ?? 864000
              let low = Int(left) / step * step
              for f in stride(from: low, through: Int(left + seen) + 1, by: step) {
                let x = (Double(f) - left) * per
                ctx.draw(
                  Text(tc(f)).font(.system(size: 9, design: .monospaced)).foregroundColor(UI.muted),
                  at: CGPoint(x: x + 3, y: 3), anchor: .topLeading)
                var path = Path()
                path.move(to: CGPoint(x: x, y: 14))
                path.addLine(to: CGPoint(x: x, y: 21))
                ctx.stroke(path, with: .color(UI.muted.opacity(0.55)))
              }
            }
            Needle(t: e.transport, first: left, per: per, ruler: true).allowsHitTesting(false)
            TimelineBand(selection: draft ?? e.timeSelection, first: left, per: per, ruler: true)
          }.contentShape(Rectangle()).gesture(rulerGesture(left: left, per: per))
            .help(L("滚轮平移，⌘ + 滚轮缩放，Shift + 拖动选区"))
            .overlay(alignment: .topLeading) {
              ForEach(e.p.timelineMarkers.filter { Double($0.frame) >= left && Double($0.frame) <= left + seen }) { marker in
                Image(systemName: "bookmark.fill").font(.system(size: 10)).foregroundStyle(UI.buttonTint)
                  .frame(width: 13, height: 13).contentShape(Rectangle())
                  .onTapGesture { e.navigate(to: marker.frame) }
                  .contextMenu {
                    Button(L("重命名标记")) { e.renameMarker(marker) }
                    Button(L("移除标记")) { e.change { $0.toggleMarker(at: marker.frame) } }
                  }.help(marker.title).offset(x: (Double(marker.frame) - left) * per - 6)
              }
            }
        }.frame(height: 22).padding(.trailing, 12).background(UI.deep)
        if e.studioMode != nil { StudioStrip(e:e,transport:e.transport,left:left,per:per,head:head) }
        GeometryReader { viewport in
          ScrollView(.vertical) {
            VStack(spacing: 1) {
              ForEach(lanes) { entry in
                let lane = entry.track
                HStack(spacing: 0) {
                  trackHeader(lane, order: order)
                  TimelineLaneContents(
                    e: e, entry: entry, waveforms: waveforms, selected: selected, first: left, per: per,
                    seen: seen, width: width, viewport: viewport.frame(in: .named(DropBandKey.coordinateSpace)),
                    marqueeSpace: marqueeSpace, groupOffset: $groupOffset, showAlignment: alignment.show)
                }.frame(height: ClipLane.rowHeight(lane.kind))
                  .background(UI.color(lane.kind).opacity(0.044))
                  .padding(.trailing, 12)
                  .overlay(alignment: trackDrop?.after == true ? .bottom : .top) {
                    if trackDrop?.destination == lane.id {
                      Rectangle().fill(UI.accent).frame(height: 2).allowsHitTesting(false)
                    }
                  }
              }
              MarqueeBlank(selection: e.timelineMarquee) { e.selected = nil }
                .frame(height: max(0, viewport.size.height - lanes.reduce(0) {
                  $0 + ClipLane.rowHeight($1.track.kind) + 1
                }))
                .padding(.leading, head).padding(.trailing, 12)
            }
          }.overlay {
            MarqueeOverlay(selection: e.timelineMarquee, leftInset: head, rightInset: 12) {
              box, flags in
              let hits = lanes.flatMap { lane -> [UUID] in
                guard let frame = laneFrames[lane.id] else { return [] }
                return lane.marqueeHits(box, in: frame, first: left, per: per)
              }
              e.pickMarquee(hits, modifiers: flags, inLibrary: false)
            }.allowsHitTesting(false)
          }.coordinateSpace(name: marqueeSpace)
            .onPreferenceChange(MarqueeBounds<String>.self) { laneFrames = $0 }
            .overlay {
              TimelineBand(selection: draft ?? e.timeSelection, first: left, per: per)
                .padding(.leading, head).padding(.trailing, 12).allowsHitTesting(false)
            }
            .overlay { AlignmentLine(alignment: alignment, first: left, per: per, inset: head, width: width) }
        }
        if limit > 0.5 {
          HStack {
            Text(L("平移")).font(.caption2).foregroundStyle(UI.muted).frame(width: head)
            Slider(value: Binding(get: { left }, set: { first = $0 }), in: 0...limit).controlSize(
              .mini)
          }.padding(.trailing, 12).frame(height: panHeight)
        }
      }.background(UI.panel)
        .overlay(alignment: .top) {
          if let point = e.timelinePoint {
            VStack(spacing:0) {
              HStack {
                Text(point.title).foregroundStyle(UI.mint)
                Text(L("点击时间轴取点")).foregroundStyle(UI.muted)
                Spacer()
                Button(L("取消") + "  Esc") { e.timelinePoint = nil }.buttonStyle(QuietButton())
              }.padding(.horizontal,13).frame(height: toolbarHeight).background(UI.panel)
              TimelinePointOverlay(editor:e,point:point,left:left,per:per)
                .padding(.leading,head).padding(.trailing,12).padding(.bottom,panHeight)
            }
          }
        }
        .background {
          let trackHeight = lanes.reduce(0.0) { $0 + ClipLane.rowHeight($1.track.kind) + 1 }
          let overflow = trackHeight > geo.size.height - toolbarHeight - 22 - panHeight
          ScrollSurface { event, point in
            let precise = event.hasPreciseScrollingDeltas
            let dx = precise ? event.scrollingDeltaX : event.deltaX
            let dy = precise ? event.scrollingDeltaY : event.deltaY
            if event.modifierFlags.contains(.command), dy != 0 {
              guard event.momentumPhase.isEmpty else { return true }
              let factor = exp(bound(dy * (precise ? 0.008 : 0.2), -0.5, 0.5))
              let next = TimelineWheel.zoomed(zoom, first: first, x: bound(point.x, 0, width),
                                              width: width, total: total, factor: factor)
              zoom = next.zoom
              first = next.first
              return true
            }
            guard limit > 0.5, let delta = TimelineWheel.pan(x: dx, y: dy, precise: precise,
              shift: event.modifierFlags.contains(.shift), verticalOverflow: overflow) else { return false }
            first = bound(min(first, limit) + delta / per, 0, limit)
            return true
          }
          .padding(.leading, head).padding(.trailing, 12)
          .padding(.top, toolbarHeight).padding(.bottom, panHeight)
          .accessibilityHidden(true)
        }
        .background {
          GeometryReader { timeline in
            let rect = timeline.frame(in: .named(DropBandKey.coordinateSpace))
            let target = CGRect(x: rect.minX + head, y: rect.minY + toolbarHeight,
              width: width, height: max(0, rect.height - toolbarHeight - panHeight))
            Color.clear.preference(key: TimelineFileDropKey.self,
              value: TimelineFileDropTarget(bounds: target, first: left, pointsPerFrame: per))
          }
        }
        .onReceive(e.revealFrame) { frame in
          if Double(frame) < left || Double(frame) >= left + seen {
            first = bound(Double(frame) - seen * 0.4, 0, limit)
          }
        }
        .onReceive(e.zoomRequest) { mode in
          zoomTimeline(mode, width: width, total: total, seen: seen, left: left)
        }
        .onReceive(e.transport.$frame) { f in
        if e.transport.playing && (Double(f) < left || Double(f) > left + seen) {
          first = bound(Double(f) - seen * 0.1, 0, limit)
        }
      }
    }
  }
}


private struct TimelineLaneContents: View {
  let e: Editor
  let entry: TimelineLayout.Lane
  let waveforms: WaveformStore
  let selected: Set<UUID>
  let first: Double, per: Double, seen: Double, width: Double
  let viewport: CGRect
  let marqueeSpace: String
  @Binding var groupOffset: SelectionDrag
  let showAlignment: (Int?) -> Void

  private var movedFirst: Double { first - groupOffset.offset / per }
  private var visible: [TimelineLayout.Piece] {
    entry.visible(in: (first - 2 / per)...(first + seen), selected: selected, shift: groupOffset.offset / per, edge: groupOffset.edge)
  }
  private var seams: [Project.Join] {
    entry.joins.filter { join in
      let beforeMoves = selected.contains(join.before.id)
      let afterMoves = selected.contains(join.after.id)
      let origin = beforeMoves && afterMoves ? movedFirst : first
      let range = join.range
      return (groupOffset.offset == 0 || (!beforeMoves && !afterMoves) || (groupOffset.edge == 0 && beforeMoves == afterMoves))
        && Double(range.upperBound) >= origin && Double(range.lowerBound) <= origin + seen
        && (join.active || Double(min(join.before.length, join.after.length)) * per >= 15)
    }
  }

  var body: some View {
    let clips = visible
    ZStack(alignment: .topLeading) {
      Color.white.opacity(0.035)
      ClipLane(
        editor: e, layout: .init(pieces: clips.map(waveformPiece), selection: selected, first: first,
                                 per: per, groupOffset: groupOffset),
        laneClipIDs: { entry.clipIDs }, showAlignment: showAlignment, groupOffset: $groupOffset)
      ForEach(seams) { join in seamMarker(join) }
      if !entry.transitionClips.isEmpty {
        ForEach(clips.filter(shouldShowEdge), id: \.clip.id) { piece in edgeMarkers(piece) }
        TransitionDropHighlight(
          shelf: e.shelf, joins: entry.joins, clips: entry.transitionClips, first: first, per: per, width: width)
      }
      Needle(t: e.transport, first: first, per: per).allowsHitTesting(false)
    }.clipped()
      .background(MarqueeTarget(id: entry.id, space: marqueeSpace))
      .background {
        if !entry.transitionClips.isEmpty {
          DropBandReader(first: first, per: per, joins: entry.joins, clips: entry.transitionClips,
                         viewport: viewport)
        }
      }
  }

  private func waveformPiece(_ piece: TimelineLayout.Piece) -> ClipLane.Piece {
    let wave = piece.clip.asset.flatMap { waveforms.values[$0] }
    return .init(clip: piece.clip, name: piece.name, hasAudio: piece.hasAudio || wave != nil, waveform: wave)
  }

  private func seamMarker(_ join: Project.Join) -> some View {
    let moves = selected.contains(join.before.id) && selected.contains(join.after.id)
    let effect = join.active ? ClipEdgeEffect(style: join.after.transitionStyle, frames: join.after.blend) : nil
    return TransitionMarker(
      editor: e, target: .join(join.id), effect: effect, range: join.active ? join.range : nil, anchor: join.frame,
      title: L("接缝转场 ") + tc(join.frame), first: moves ? movedFirst : first, per: per, width: width)
  }

  private func shouldShowEdge(_ piece: TimelineLayout.Piece) -> Bool {
    let clip = piece.clip
    let origin = selected.contains(clip.id) ? movedFirst : first
    return (clip.startEffect != nil || clip.endEffect != nil) && Double(clip.end) >= origin
  }

  private func edgeMarkers(_ piece: TimelineLayout.Piece) -> some View {
    let clip = piece.clip
    return ForEach(ClipEnd.allCases, id: \.self) { side in
      if let effect = clip.effect(at: side),
        let range = e.timelineLayout.groupTransitionEdges.range(of: clip, at: side)
      {
        TransitionMarker(
          editor: e, target: .edge(EdgeTarget(clipID: clip.id, end: side)),
          effect: effect, range: range, anchor: side == .head ? clip.start : clip.end,
          title: LKey(side.rawValue) + L("转场 ") + piece.name,
          first: selected.contains(clip.id) && groupOffset.edge != (side == .head ? 1 : -1) ? movedFirst : first, per: per, width: width)
      }
    }
  }
}
