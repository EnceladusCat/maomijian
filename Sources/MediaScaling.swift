import SwiftUI

extension Clip {
  /// Scale around the visible crop, including its rotated offset from the source center.
  func scaledMedia(to proposed: Double, canvas: CGSize, aspect: Double, centered: Bool = false) -> Clip {
    let box = VisualGeometry(clip: self, canvas: canvas, aspect: aspect).visible
    let shift = CGPoint(x: box.midX, y: box.midY)
      .applying(CGAffineTransform(rotationAngle: angle * .pi / 180))
    let scale = bound(proposed, 0.05, 8)
    let factor = (centered ? 0 : 1) - scale / displayScale
    var next = self
    next.visualScale = scale
    next.x = bound((centered ? 0.5 : x) + shift.x * factor / canvas.width, -4, 5)
    next.y = bound((centered ? 0.5 : y) + shift.y * factor / canvas.height, -4, 5)
    return next
  }

  func fittedMedia(canvas: CGSize, aspect: Double, fill: Bool) -> Clip {
    let box = VisualGeometry(clip: self, canvas: canvas, aspect: aspect).visible
    let radians = angle * .pi / 180
    let c = abs(cos(radians)), s = abs(sin(radians))
    let factor = fill
      ? max((canvas.width * c + canvas.height * s) / box.width,
            (canvas.width * s + canvas.height * c) / box.height)
      : min(canvas.width / (box.width * c + box.height * s),
            canvas.height / (box.width * s + box.height * c))
    return scaledMedia(to: displayScale * factor, canvas: canvas, aspect: aspect, centered: true)
  }
}

/// One drag or burst of wheel events creates just one project edit.
final class MediaScaling: ObservableObject {
  @Published private(set) var draft: Clip?
  private var original: Clip?
  private var pending: DispatchWorkItem?

  func update(_ clip: Clip, scale: Double, editor: Editor, wheel: Bool = false) {
    pending?.cancel()
    original = clip
    let updated = clip.scaledMedia(to: scale, canvas: editor.p.canvas.size(1080), aspect: editor.aspectForScaling(clip))
    draft = updated
    editor.previewCanvas(updated)
    if wheel {
      let work = DispatchWorkItem { [weak self, weak editor] in
        if let editor { self?.finish(editor) }
      }
      pending = work
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
    }
  }

  func finish(_ editor: Editor) {
    pending?.cancel()
    pending = nil
    guard let draft else { return }
    defer { self.draft = nil; original = nil }
    if editor.p.clips.first(where: { $0.id == draft.id }) == original {
      editor.commitCanvas(draft)
    } else if editor.liveCanvas.activeID == draft.id { editor.liveCanvas.clear() }
  }
}

extension Editor {
  func aspectForScaling(_ clip: Clip) -> Double {
    let size = clip.asset.flatMap { mediaSizes[$0] } ?? p.canvas.size(1080)
    return size.width / max(1, size.height)
  }
}

struct MediaScaleControls: View {
  let editor: Editor
  let clip: Clip
  @ObservedObject var scaling: MediaScaling

  private var scale: Double {
    if let draft = scaling.draft, draft.id == clip.id { return draft.displayScale }
    return clip.displayScale
  }

  var body: some View {
    VStack(spacing: 5) {
      NumberRow(label: L("素材缩放"), value: scale * 100, range: 5...800, unit: "%", precision: 1) {
        apply($0 / 100)
      }
      HStack(spacing: 5) {
        Tool(symbol: "minus", label: L("缩小素材")) { apply(scale / 1.1) }
        Slider(value: Binding(get: { log2(scale) }, set: {
          scaling.update(clip, scale: (exp2($0) * 100).rounded() / 100, editor: editor)
        }), in: log2(0.05)...3, onEditingChanged: { editing in
          if !editing { scaling.finish(editor) }
        }).controlSize(.small).accessibilityLabel(L("素材缩放"))
        Tool(symbol: "plus", label: L("放大素材")) { apply(scale * 1.1) }
      }.help(L("在预览区按住 ⌥ 滚动可缩放选中素材"))
      HStack(spacing: 6) {
        Button("100%") { apply(1) }
        Button(L("适应")) { fit(false) }
        Button(L("铺满")) { fit(true) }
      }.controlSize(.small).frame(maxWidth: .infinity, alignment: .leading)
    }
    .onDisappear { if scaling.draft?.id == clip.id { scaling.finish(editor) } }
  }

  private func apply(_ value: Double) {
    editor.commitCanvas(clip.scaledMedia(to: value, canvas: editor.p.canvas.size(1080),
                                       aspect: editor.aspectForScaling(clip)))
  }

  private func fit(_ fill: Bool) {
    editor.commitCanvas(clip.fittedMedia(canvas: editor.p.canvas.size(1080),
                                       aspect: editor.aspectForScaling(clip), fill: fill))
  }
}
