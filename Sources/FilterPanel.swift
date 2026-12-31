import SwiftUI

struct FilterPanel: View {
  let editor: Editor
  @ObservedObject var updates: PanelUpdates

  var body: some View {
    let clips = editor.selectedClips.filter { $0.kind.supportsFilters }
    ScrollView {
      VStack(alignment: .leading, spacing: 8) {
        PanelTitle(name: L("滤镜"), icon: "camera.filters", tint: UI.accent)
        if clips.isEmpty {
          Text(L("在时间线上选择图片、视频或快剪图形。")).foregroundStyle(UI.muted).font(.caption)
        }
        if !clips.isEmpty && editor.selectedIDs.count > 1 {
          Text(L("应用到 \(clips.count) 个片段")).foregroundStyle(UI.muted).font(.caption)
        }
        if clips.contains(where: { !$0.filters.isEmpty }) {
          FilterStackRows(editor: editor, clips: clips)
          Button(L("清空滤镜")) { editor.editSelectedFilters { $0.removeAll() } }
          Divider()
        }
        ForEach(FootageFilter.allCases.filter { $0 != .none }, id: \.self) { filter in
          Button {
            editor.addFilter(filter)
          } label: {
            HStack(spacing: 7) {
              FilterSwatch(filter: filter).frame(width: 47, height: 35)
              Text(LKey(filter.rawValue)).font(.system(size: 12, weight: .medium))
                .fixedSize(horizontal: false, vertical: true).layoutPriority(1)
              Spacer(minLength: 0)
              Image(systemName: "plus").font(.caption).foregroundStyle(UI.accent).accessibilityHidden(true)
            }.padding(5).frame(maxWidth: .infinity, alignment: .leading)
              .background(UI.well, in: RoundedRectangle(cornerRadius: 5))
              .contentShape(Rectangle())
          }.buttonStyle(.plain).disabled(clips.isEmpty).help(L("添加滤镜"))
        }
      }.padding(12)
    }
  }
}

struct FilterStackRows: View {
  let editor: Editor
  let clips: [Clip]

  var body: some View {
    let selection = FilterSelection(clips)
    SectionName(name: L("滤镜堆叠"))
    ForEach(Array(selection.slots.enumerated()), id: \.element) { index, slot in
      if let filters = selection.values[slot], let filter = filters.first {
        VStack(spacing: 4) {
          header(slot, index: index, count: filters.count, selection: selection)
          if filter.look == .backgroundKey {
            backgroundColorControls(filters, slot: slot, color: filter.keyColor)
            NumberRow(label: L("敏感度"), value: filter.sensitivity * 100, range: 0...100, unit: "%",
                      mixed: filters.contains { $0.sensitivity != filter.sensitivity }) { value in
              edit(slot) { $0[$1].keySensitivity = value / 100 }
            }.help(L("提高敏感度会去除更多相近颜色。"))
            let mixed = filters.contains { $0.outsideOnly != filter.outsideOnly }
            Toggle(mixed ? L("仅去除外围 · 值不同") : L("仅去除外围"), isOn: Binding(
              get: { !mixed && filter.outsideOnly },
              set: { value in edit(slot) { $0[$1].keyOutsideOnly = value ? nil : false } }))
              .font(.caption)
              .help(L("去除与素材边缘相连的同色区域，保留闭合外框内的颜色。"))
          } else {
            NumberRow(label: L("强度"), value: filter.amount * 100, range: 0...100, unit: "%",
                      mixed: filters.contains { $0.amount != filter.amount }) { value in
              edit(slot) { $0[$1].amount = value / 100 }
            }
          }
          if filter.look == .bokeh {
            let mixed = filters.contains { ($0.bokehEdgesOnly == true) != (filter.bokehEdgesOnly == true) }
            Toggle(mixed ? L("仅模糊边缘 · 值不同") : L("仅模糊边缘"), isOn: Binding(
              get: { !mixed && filter.bokehEdgesOnly == true },
              set: { value in edit(slot) { $0[$1].bokehEdgesOnly = value ? true : nil } }))
              .font(.caption)
          }
          DisclosureGroup(L("缓入缓出")) {
            VStack(spacing: 6) {
              duration(L("缓入时长"), frames: filters.map(\.entryFrames)) { value in
                edit(slot) { $0[$1].fadeInFrames = value }
              }
              duration(L("缓出时长"), frames: filters.map(\.exitFrames)) { value in
                edit(slot) { $0[$1].fadeOutFrames = value }
              }
            }.padding(.top, 6)
          }.disclosureGroupStyle(SettingsDisclosureStyle()).font(.caption)
        }.padding(7).background(UI.well, in: RoundedRectangle(cornerRadius: 5))
      }
    }
  }

  private func header(_ slot: FilterSlot, index: Int, count: Int, selection: FilterSelection) -> some View {
    let name = LKey(slot.look.rawValue)
    return HStack(spacing: 5) {
      VStack(alignment: .leading, spacing: 2) {
        Text(slot.occurrence == 0 ? name : "\(name) · \(slot.occurrence + 1)").font(.caption.weight(.medium))
          .fixedSize(horizontal: false, vertical: true).layoutPriority(1)
        if count < clips.count {
          Text(L("已应用 \(count) / \(clips.count)")).font(.caption2).foregroundStyle(UI.muted)
        }
      }
      Spacer(minLength: 0)
      if selection.canReorder {
        Tool(symbol: "chevron.up", label: L("上移滤镜 \(index + 1)"), size: 20) { move(slot, by: -1) }
          .disabled(index == 0)
        Tool(symbol: "chevron.down", label: L("下移滤镜 \(index + 1)"), size: 20) { move(slot, by: 1) }
          .disabled(index == selection.slots.count - 1)
      }
      Tool(symbol: "xmark", label: L("移除滤镜 \(index + 1)"), size: 20) {
        edit(slot) { $0.remove(at: $1) }
      }
    }
  }

  @ViewBuilder private func backgroundColorControls(_ filters: [ClipFilter], slot: FilterSlot, color: UInt32?) -> some View {
    if let clip = clips.first, editor.selectedIDs == [clip.id], let index = slot.index(in: clip.filters) {
      Button {
        editor.beginBackgroundColorPick(clipID: clip.id, filterIndex: index)
      } label: {
        Label(L("吸管取色"), systemImage: "eyedropper").frame(maxWidth: .infinity, alignment: .leading)
      }.buttonStyle(QuietButton()).help(L("在预览中点击要去除的颜色。"))
    } else {
      ProjectColorPicker(title: L("抠色"), hex: BackgroundKey.hex(color ?? 0x00FF00)) { hex in
        guard let value = UInt32(hex.dropFirst(), radix: 16) else { return }
        edit(slot) { $0[$1].keyColor = value }
      }.font(.caption)
    }
    let mixed = filters.contains { $0.keyColor != color }
    if mixed || color != nil {
      HStack(spacing: 5) {
        Text(mixed ? L("值不同") : color.map(BackgroundKey.hex) ?? "")
          .monospaced().foregroundStyle(UI.muted).lineLimit(1)
        Spacer(minLength: 0)
        Tool(symbol: "arrow.counterclockwise", label: L("恢复自动取色"), size: 20) {
          edit(slot) { $0[$1].keyColor = nil }
        }
      }.font(.caption)
    } else {
      Text(L("自动取色")).font(.caption).foregroundStyle(UI.muted)
    }
  }

  private func edit(_ slot: FilterSlot, _ body: (inout [ClipFilter], Int) -> Void) {
    editor.editFilterStacks(Set(clips.map(\.id))) { filters in
      guard let index = slot.index(in: filters) else { return }
      body(&filters, index)
    }
  }
  private func move(_ slot: FilterSlot, by delta: Int) {
    edit(slot) { filters, index in
      if filters.indices.contains(index + delta) { filters.swapAt(index, index + delta) }
    }
  }
  private func duration(_ label: String, frames: [Int], apply: @escaping (Int) -> Void) -> some View {
    let first = frames.first ?? 0
    let limit = max(clips.map(\.length).max() ?? 1, frames.max() ?? 0)
    return NumberRow(label: label, value: Double(first) / Double(fps),
                     range: 0...Double(limit) / Double(fps), unit: L("秒"), precision: 2,
                     mixed: frames.contains { $0 != first }) {
      apply(Int(($0 * Double(fps)).rounded()))
    }
  }
}
private struct FilterSwatch: View {
  let filter: FootageFilter
  var body: some View {
    SwiftUI.Canvas { context, size in
      let rect = CGRect(origin: .zero, size: size)
      context.fill(Path(rect), with: .color(UI.deep))
      switch filter {
      case .camera:
        var mark = Path()
        for (x, dx) in [(5.0, 1.0), (size.width - 5, -1)] {
          for (y, dy) in [(5.0, 1.0), (size.height - 5, -1)] {
            mark.move(to: CGPoint(x: x + dx * 6, y: y))
            mark.addLine(to: CGPoint(x: x, y: y))
            mark.addLine(to: CGPoint(x: x, y: y + dy * 5))
          }
        }
        context.stroke(mark, with: .color(.white), lineWidth: 1)
        context.fill(
          Path(ellipseIn: CGRect(x: 11, y: 10, width: 5, height: 5)),
          with: .color(Color(red: 0.95, green: 0.41, blue: 0.47)))
        context.draw(
          Text("REC").font(.system(size: 7, weight: .semibold, design: .monospaced)),
          at: CGPoint(x: 19, y: 12), anchor: .leading)
      case .vhs:
        let bars: [Color] = [.indigo, .purple, .pink, .orange, .green, .cyan]
        for (index, color) in bars.enumerated() {
          let width = size.width / CGFloat(bars.count)
          context.fill(
            Path(
              CGRect(
                x: width * CGFloat(index), y: 0, width: width + 1,
                height: size.height)), with: .color(color.opacity(0.65)))
        }
        for y in stride(from: 1.0, to: size.height, by: 3) {
          context.fill(
            Path(CGRect(x: 0, y: y, width: size.width, height: 1)),
            with: .color(.black.opacity(0.42)))
        }
      case .neon:
        for (delta, color) in [(2.0, Color.cyan), (-2, Color.pink)] {
          var glyph = Path()
          glyph.move(to: CGPoint(x: 11 + delta, y: 25))
          glyph.addLine(to: CGPoint(x: 28 + delta, y: 8))
          glyph.addLine(to: CGPoint(x: 42 + delta, y: 25))
          context.stroke(glyph, with: .color(color.opacity(0.35)), lineWidth: 6)
          context.stroke(glyph, with: .color(color), lineWidth: 1.5)
        }
      case .prism:
        for (offset, color) in [(-2.0, Color.cyan), (2, Color.pink)] {
          let r = CGRect(x: 14 + offset, y: 7 + offset, width: 26, height: 21)
          context.stroke(Path(ellipseIn: r), with: .color(color), lineWidth: 2)
        }
      case .bokeh:
        context.drawLayer { layer in
          layer.addFilter(.blur(radius: 0.9))
          for (disk, color) in [(CGRect(x: 3, y: 5, width: 18, height: 18), Color.cyan),
                                (CGRect(x: 18, y: 13, width: 19, height: 19), Color.pink),
                                (CGRect(x: 29, y: 2, width: 13, height: 13), Color.orange)] {
            layer.fill(Path(ellipseIn: disk), with: .color(color.opacity(0.64)))
            layer.stroke(Path(ellipseIn: disk), with: .color(color), lineWidth: 1.5)
          }
        }
      case .edgeBlur:
        let center = CGPoint(x: rect.midX, y: rect.midY)
        context.drawLayer { layer in
          layer.addFilter(.blur(radius: 1.9))
          for x in [rect.minX - 2, rect.maxX - 11] {
            for y in [-7.0, 0, 7] {
              let stripe = CGRect(x: x, y: center.y + y - 1, width: 13, height: 2)
              layer.fill(Path(stripe), with: .color(UI.muted))
            }
          }
        }
        let focus = CGRect(x: center.x - 7, y: center.y - 8, width: 14, height: 16)
        context.stroke(Path(roundedRect: focus, cornerRadius: 3), with: .color(UI.muted), lineWidth: 1)
      case .backgroundKey:
        for row in 0..<5 {
          for column in 0..<7 where (row + column).isMultiple(of: 2) {
            context.fill(Path(CGRect(x: column * 7, y: row * 7, width: 7, height: 7)),
                         with: .color(UI.muted.opacity(0.24)))
          }
        }
        let center = rect.midX
        context.fill(Path(ellipseIn: CGRect(x: center - 5, y: 7, width: 10, height: 10)), with: .color(UI.mint))
        context.fill(Path(roundedRect: CGRect(x: center - 10, y: 19, width: 20, height: 10), cornerRadius: 5),
                     with: .color(UI.mint))
      case .none: break
      }
    }.clipShape(RoundedRectangle(cornerRadius: 3)).accessibilityHidden(true)
  }
}
