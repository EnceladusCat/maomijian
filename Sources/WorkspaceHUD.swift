import SwiftUI

private enum HUD {
  static let rim = Color(red: 0.30, green: 0.36, blue: 0.50)
}

// A little clapperboard operator. Draw only when the project is empty.
private struct SlateCat: View {
  var body: some View {
    SwiftUI.Canvas { c, size in
      let unit = floor(min(size.width / 42, size.height / 26) * 2) / 2
      c.translateBy(x: (size.width - 42 * unit) / 2, y: (size.height - 26 * unit) / 2)
      c.scaleBy(x: unit, y: unit)
      func rect(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ color: Color) {
        c.fill(Path(CGRect(x: x, y: y, width: w, height: h)), with: .color(color))
      }
      func star(_ x: Int, _ y: Int, _ color: Color) {
        rect(x, y - 2, 1, 5, color)
        rect(x - 2, y, 5, 1, color)
        rect(x, y, 1, 1, .white)
      }
      let fur = UI.accent, shade = Color(red: 0.53, green: 0.43, blue: 0.86)
      star(5, 7, UI.buttonTint)
      star(36, 12, UI.mint)
      rect(33, 3, 1, 1, UI.coral)
      rect(7, 18, 1, 1, UI.accent)
      for y in 0..<6 {
        rect(11, y + 1, y + 2, 1, fur)
        rect(29 - y, y + 1, y + 2, 1, fur)
        if y >= 3 {
          rect(12, y + 1, y - 1, 1, UI.coral)
          rect(31 - y, y + 1, y - 1, 1, UI.coral)
        }
      }
      rect(11, 6, 20, 10, fur)
      rect(10, 9, 22, 6, fur)
      rect(11, 15, 20, 2, shade)
      rect(13, 17, 16, 2, shade)
      rect(19, 6, 1, 2, shade)
      rect(22, 6, 1, 2, shade)
      for x in [15, 25] {
        rect(x, 10, 2, 4, UI.deep)
        rect(x, 10, 1, 1, .white)
      }
      rect(12, 14, 3, 1, UI.coral)
      rect(27, 14, 3, 1, UI.coral)
      rect(20, 13, 2, 1, UI.deep)
      rect(19, 14, 1, 1, UI.deep)
      rect(22, 14, 1, 1, UI.deep)
      rect(9, 17, 24, 8, UI.deep)
      rect(10, 18, 22, 6, UI.well)
      for x in stride(from: 10, to: 31, by: 5) {
        rect(x, 18, 2, 1, .white)
        rect(x + 1, 19, 2, 1, .white)
      }
      rect(14, 21, 14, 1, UI.mint)
      rect(14, 23, 8, 1, UI.muted)
      for x in [8, 30] {
        rect(x, 20, 4, 3, shade)
        rect(x, 20, 4, 2, fur)
      }
    }.frame(width: 105, height: 65).accessibilityHidden(true).allowsHitTesting(false)
  }
}

struct EmptyWorkspaceMenu: View {
  let e: Editor
  @ObservedObject var recent: RecentProjects

  var body: some View {
    ViewThatFits(in: .vertical) {
      menu(compact: false)
      menu(compact: true)
    }
    .frame(maxWidth: 340)
  }

  private func menu(compact: Bool) -> some View {
    let frame = RoundedRectangle(cornerRadius: 16, style: .continuous)
    return VStack(alignment: .leading, spacing: compact ? 7 : 12) {
      if !compact {
        HStack(spacing: 0) {
          VStack(alignment: .leading, spacing: 5) {
            Text(L("开始剪辑")).font(.system(size: 21, weight: .bold, design: .rounded))
            Text(L("也可以把文件拖到窗口中")).font(.system(size: 12)).foregroundStyle(UI.muted)
          }
          Spacer(minLength: 0)
          SlateCat()
        }.padding(.leading, 3)
      }
      Button(action: e.importPanel) {
        HStack(spacing: 7) {
          Label(L("导入素材"), systemImage: "plus")
            .lineLimit(1)
          Spacer(minLength: 3)
          KeyHint(text: "⌘I", tint: UI.deep)
        }
      }.buttonStyle(PrimaryButton(tint: UI.mint))

      HStack(spacing: 6) {
        Button(action: e.open) {
          Label(L("打开工程…"), systemImage: "folder")
            .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
        }.buttonStyle(QuietButton())
        if !recent.urls.isEmpty {
          Menu {
            ForEach(recent.urls, id: \.self) { url in
              Button(recent.title(for: url)) { e.open(url) }
            }
          } label: {
            Label(L("最近使用"), systemImage: "clock")
          }.menuStyle(.borderlessButton).fixedSize()
        } else {
          KeyHint(text: "⌘O", tint: UI.muted)
        }
      }
    }
    .padding(compact ? 10 : 15)
    .background(UI.panel, in: frame)
    .shadow(color: .black.opacity(0.18), radius: 5, y: 3)
    .overlay { frame.strokeBorder(UI.accent.opacity(0.35)).allowsHitTesting(false) }

  }
}

private struct KeyHint: View {
  let text: String
  let tint: Color

  var body: some View {
    Text(text).font(.system(size: 9, weight: .semibold, design: .monospaced))
      .lineLimit(1).padding(.horizontal, 4).padding(.vertical, 2)
      .foregroundStyle(tint)
      .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 3))
      .overlay {
        RoundedRectangle(cornerRadius: 3).strokeBorder(tint.opacity(0.30))
          .allowsHitTesting(false)
      }.accessibilityHidden(true)
  }
}

struct TransportBar: View {
  @ObservedObject var t: Transport
  let e: Editor
  let duration: Int

  nonisolated static func scrubFrame(_ x: Double, width: Double, duration: Int) -> Int {
    Int((bound(x / max(1, width), 0, 1) * Double(duration)).rounded())
  }

  private var fraction: Double {
    duration > 0 ? bound(Double(t.frame) / Double(duration), 0, 1) : 0
  }

  var body: some View {
    HStack(spacing: 9) {
      VStack(alignment: .leading, spacing: 0) {
        ViewThatFits(in: .horizontal) {
          clock(showLength: true)
          clock(showLength: false)
        }
        GeometryReader { geo in
          let width = geo.size.width
          ZStack(alignment: .leading) {
            Capsule().fill(HUD.rim.opacity(0.55)).frame(height: 3)
            Capsule().fill(t.playing ? UI.mint : UI.coral)
              .frame(width: width * fraction, height: 3)
            Circle().fill(t.playing ? UI.mint : UI.coral).frame(width: 7, height: 7)
              .offset(x: max(0, width - 7) * fraction)
          }
          .frame(maxHeight: .infinity).contentShape(Rectangle())
          .gesture(DragGesture(minimumDistance: 0)
            .onChanged { value in
              guard duration > 0 else { return }
              e.scrub(Self.scrubFrame(value.location.x, width: width, duration: duration))
            }.onEnded { value in
              guard duration > 0 else { return }
              e.navigate(to: Self.scrubFrame(value.location.x, width: width, duration: duration))
            })
          .help(L("拖动定位播放头"))
        }.frame(height: 12).accessibilityHidden(true)
      }
      .frame(maxWidth: 210, alignment: .leading).layoutPriority(1)
      Spacer(minLength: 0)
      ViewThatFits(in: .horizontal) {
        controls(steps: true)
        controls(steps: false)
      }
      .disabled(duration == 0)
      ViewThatFits(in: .horizontal) {
        KeyHint(text: L("空格"), tint: UI.muted)
        Color.clear.frame(width: 0, height: 0)
      }
    }
    .padding(.horizontal, 12).frame(height: 44)
    .background(UI.panel)
  }

  private func controls(steps: Bool) -> some View {
    HStack(spacing: 4) {
        HUDButton(symbol: "backward.end.fill", label: L("回到开头"), tint: UI.muted, action: { e.navigate(to: 0) })
        if steps {
          HUDButton(symbol: "chevron.left", label: L("上一帧（←）"), tint: UI.muted,
                    action: { e.navigate(to: t.frame - 1) })
        }
        HUDButton(
          symbol: t.playing ? "pause.fill" : "play.fill", label: L("播放 / 暂停（空格）"),
          tint: UI.mint, prominent: true, action: e.play
        )
        if steps {
          HUDButton(symbol: "chevron.right", label: L("下一帧（→）"), tint: UI.muted,
                    action: { e.navigate(to: t.frame + 1) })
        }
        HUDButton(
          symbol: "forward.end.fill", label: L("跳到结尾"), tint: UI.muted,
          action: { e.navigate(to: duration) }
        )
    }.fixedSize()
  }

  private func clock(showLength: Bool) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 5) {
      Text(tc(t.frame))
        .font(.system(size: 15, weight: .semibold, design: .monospaced))
        .foregroundStyle(t.playing ? UI.mint : .white)
        .onTapGesture { e.goToTime() }.help(L("跳转到时间"))
      if showLength {
        Text("/ " + tc(duration)).font(.system(size: 10, design: .monospaced))
          .foregroundStyle(UI.muted)
      }
    }.fixedSize(horizontal: true, vertical: false)
  }
}

private struct HUDButton: View {
  let symbol: String
  let label: String
  let tint: Color
  var prominent = false
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Image(systemName: symbol)
        .font(.system(size: prominent ? 13 : 11, weight: .semibold))
        .frame(width: prominent ? 45 : 28, height: 29)
        .contentShape(Rectangle())
    }
    .buttonStyle(ConsoleKey(tint: tint, prominent: prominent))
    .accessibilityLabel(label).help(label)
  }
}

private struct ConsoleKey: ButtonStyle {
  let tint: Color
  let prominent: Bool
  @Environment(\.isEnabled) private var enabled
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var hovered = false

  func makeBody(configuration: Configuration) -> some View {
    let pressed = configuration.isPressed
    let shape = RoundedRectangle(cornerRadius: prominent ? 13 : 7)
    return configuration.label
      .foregroundStyle(prominent ? UI.deep : tint)
      .background(
        tint.opacity(prominent ? (pressed ? 0.72 : 1) : (pressed ? 0.25 : hovered ? 0.16 : 0.03)),
        in: shape
      )
      .overlay { shape.strokeBorder(tint.opacity(hovered ? 0.6 : 0.04)).allowsHitTesting(false) }
      .opacity(enabled ? 1 : 0.38)
      .offset(y: pressed && !reduceMotion ? 1 : 0)
      .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: pressed)
      .onHover { hovered = $0 }
  }
}
