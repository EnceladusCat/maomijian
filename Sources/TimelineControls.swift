import SwiftUI

struct TimelineControls: View {
  @ObservedObject var e: Editor
  let expanded: Bool
  var body: some View {
    Divider().frame(height: 15)
    Button { e.snapping.toggle() } label: {
      HStack(spacing: 4) {
        Image(systemName: e.snapping ? "arrow.right.to.line" : "arrow.left.and.right")
        if expanded { Text(L("吸附")).font(.system(size: 11, weight: .semibold)) }
      }.padding(.horizontal, 6).frame(height: 27)
        .foregroundStyle(e.snapping ? UI.mint : UI.muted)
        .background(e.snapping ? UI.mint.opacity(0.14) : UI.deep, in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
    }.buttonStyle(.plain)
      .accessibilityLabel(L("吸附")).accessibilityAddTraits(e.snapping ? .isSelected : [])
      .help(L("吸附到剪辑点和标记，按住 ⌥ 临时关闭"))
    Tool(symbol: "bookmark", label: L("添加或移除标记（M）"), act: e.toggleMarker)
    Menu {
      Button(L("设置入点（I）")) { e.markTime(start: true) }
      Button(L("设置出点（O）")) { e.markTime(start: false) }
      Button(L("点时间轴设入点")) { e.pickMark(true) }
      Button(L("点时间轴设出点")) { e.pickMark(false) }
      Button(L("选取片段所在时段"), action: e.selectClipTime).disabled(e.selectedIDs.isEmpty)
      Button(L("放大至选区")) { e.zoomRequest.send(.selection) }
        .disabled(e.timeSelection.range == nil && e.selectedIDs.isEmpty)
      Toggle(L("循环播放选区"), isOn: $e.loopSelection)
      if let span = e.timeSelection.range {
        Divider()
        Button(L("导出选区 MP4")) { e.exportVideo(span: span) }.disabled(e.progress != nil)
        Button(L("导出选区 M4A")) { e.exportAudio(span: span) }.disabled(e.progress != nil || !e.canExportAudio)
      }
      Divider()
      Button(L("合拢当前空档")) { e.closeGaps(all: false) }
      Button(L("合拢所有空档")) { e.closeGaps(all: true) }
      if !e.p.timelineMarkers.isEmpty {
        Divider()
        ForEach(e.p.timelineMarkers) { marker in
          Button(marker.title) { e.navigate(to: marker.frame) }
        }
      }
    } label: {
      Label(L("选区"), systemImage: "rectangle.dashed")
    }.menuStyle(.borderlessButton).fixedSize().help(L("按住 Shift 在时间尺上拖选"))
    if e.timeSelection != TimelineSelection() {
      if let range = e.timeSelection.range {
        Text(tc(range.count)).font(.system(size: 11, design: .monospaced)).foregroundStyle(UI.mint)
        Tool(symbol: "repeat", label: L("循环播放选区")) { e.loopSelection.toggle() }
          .background(e.loopSelection ? UI.mint.opacity(0.18) : Color.clear, in: RoundedRectangle(cornerRadius: 5))
      }
      Tool(symbol: "xmark", label: L("清除选区（Esc）"), act: e.clearTimeSelection)
    }
  }
}

struct TimelineBand: View {
  let selection: TimelineSelection
  let first: Double, per: Double
  var ruler = false
  var body: some View {
    SwiftUI.Canvas { context, size in
      func x(_ frame: Int) -> Double { (Double(frame) - first) * per }
      if let span = selection.range {
        let left = max(0, x(span.lowerBound)), right = min(size.width, x(span.upperBound))
        if right > left {
          context.fill(Path(CGRect(x: left, y: 0, width: right - left, height: size.height)),
                       with: .color(UI.mint.opacity(ruler ? 0.19 : 0.10)))
        }
      }
      for (frame, color) in [(selection.start, UI.mint), (selection.end, UI.coral)] {
        guard let frame else { continue }
        context.fill(Path(CGRect(x: x(frame) - 1, y: 0, width: 2, height: size.height)), with: .color(color))
        if ruler {
          context.fill(Path(CGRect(x: x(frame) - 4, y: 13, width: 8, height: 9)), with: .color(color))
        }
      }
    }.clipped().allowsHitTesting(false)
  }
}

extension Timeline {
  func zoomTimeline(_ mode: TimelineZoom, width: Double, total: Double, seen: Double, left: Double) {
    var focus = Double(e.transport.frame)
    let fraction = bound((focus - left) / seen, 0.05, 0.95)
    var next = zoom
    switch mode {
    case .fit: zoom = 1; first = 0; return
    case .closer: next *= 2
    case .wider: next /= 2
    case .selection:
      let clips = e.selectedClips
      guard let a = e.timeSelection.range?.lowerBound ?? clips.map(\.start).min(),
        let b = e.timeSelection.range?.upperBound ?? clips.map(\.end).max(), a < b else { return }
      focus = Double(a + b) / 2
      next = total * 0.9 / Double(b - a)
    }
    zoom = bound(next, 1, max(1, 32 * total / width))
    let visible = width / min(32, max(0.0001, width / total * zoom))
    first = bound(focus - visible * (mode == .selection ? 0.5 : fraction), 0, max(0, total - visible))
  }
}

struct TimelineDivider: View {
  @Binding var share: Double
  let available: Double
  @State private var hovering = false
  @State private var start: Double?

  nonisolated static func height(share: Double, available: Double) -> Double {
    bound(available * share, 158, max(158, available - 372))
  }

  private func resize(to value: Double) {
    share = Self.height(share: value / max(1, available), available: available) / max(1, available)
  }

  var body: some View {
    Capsule().fill(hovering || start != nil ? UI.mint : UI.muted.opacity(0.5))
      .frame(width: 50, height: 3).frame(maxWidth: .infinity).frame(height: 7)
      .background(UI.deep).contentShape(Rectangle())
      .onHover { hovering = $0 }
      .onTapGesture(count: 2) { share = 0.35 }
      .simultaneousGesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
        .onChanged { value in
          let base = start ?? Self.height(share: share, available: available)
          start = base
          resize(to: base - value.translation.height)
        }.onEnded { _ in start = nil })
      .help(L("拖动调整时间线高度，双击恢复"))
      .accessibilityLabel(L("时间线"))
      .accessibilityValue("\(Int(Self.height(share: share, available: available))) pt")
      .accessibilityAdjustableAction { direction in
        resize(to: Self.height(share: share, available: available) + (direction == .increment ? 30 : -30))
      }
  }
}
