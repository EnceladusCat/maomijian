import SwiftUI

struct ActionFinder: View {
  let e: Editor
  let recordScreen: () -> Void
  @State private var showing = false

  var body: some View {
    Button {
      finishWorkspaceTextEditing()
      showing.toggle()
    } label: {
      HStack(spacing: 5) {
        Image(systemName: "magnifyingglass")
        Text("⌘K").font(.system(size: 11, weight: .semibold))
      }
    }
    .buttonStyle(QuietButton()).keyboardShortcut("k", modifiers: .command)
    .accessibilityIdentifier("workspace.find")
    .help(L("查找工具或素材（⌘K）")).accessibilityLabel(L("查找工具或素材"))
    .popover(isPresented: $showing, arrowEdge: .bottom) {
      ActionList(e: e, recordScreen: recordScreen, close: { showing = false })
    }
  }
}

enum WorkspaceActions {
  struct Entry {
    let title: String, icon: String, tint: Color, hint: String
    let run: () -> Void
    init(_ title: String, _ icon: String, _ tint: Color, _ hint: String, _ run: @escaping () -> Void) {
      self.title = title
      self.icon = icon
      self.tint = tint
      self.hint = hint
      self.run = run
    }
  }

  static func matches(_ query: String, editor e: Editor, recordScreen: @escaping () -> Void) -> [Entry] {
    var items = [
      Entry(L("导入素材"), "square.and.arrow.down", UI.mint, "⌘I", e.importPanel),
      Entry(L("打开工程…"), "folder", UI.mint, "⌘O", e.open),
      Entry(L("录制屏幕…"), "record.circle", UI.coral, "", recordScreen),
      Entry(L("导入 SRT"), "captions.bubble", UI.buttonTint, "", e.subtitleImport)
    ]
    if e.timelineDuration > 0 {
      items.append(Entry(L("在播放头分割"), "scissors", UI.mint, "⌘B", e.split))
      items.append(Entry(L("跳转到时间"), "clock", UI.mint, "", e.goToTime))
      items.append(Entry(L("添加或移除标记（M）"), "bookmark", UI.buttonTint, "", e.toggleMarker))
      if e.progress == nil {
        items.append(Entry(L("导出当前帧（PNG）…"), "photo", UI.buttonTint, "", e.exportFrame))
        items.append(Entry(L("导出视频（MP4）…"), "film", UI.buttonTint, "") { e.export() })
      }
    }
    if e.canBatchCut {
      items.append(Entry(L("批量切割（⇧⌘B）"), "square.split.2x2", UI.mint, "", e.batchCut))
    }
    for tab in ToolTab.allCases {
      items.append(Entry(LKey(tab.rawValue), tab.symbol, tab.tint, L("面板")) { e.openTab(tab) })
    }
    for kind in [Kind.text, .timer, .arrow, .rectangle, .ellipse, .highlight, .zoom, .caption] {
      items.append(Entry(kind.title, kind.icon, UI.color(kind), L("标注")) {
        e.openTab(.annotations)
        e.add(kind)
      })
    }
    let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !term.isEmpty else { return items }
    if !e.selectedIDs.isEmpty || e.selectedTransition != nil {
      let clips = e.selectedClips
      if clips.contains(where: { $0.kind.supportsFilters }) {
        for filter in FootageFilter.allCases where filter != .none {
          items.append(Entry(LKey(filter.rawValue), "camera.filters", UI.accent, L("添加滤镜")) {
            e.openTab(.filters)
            e.addFilter(filter)
          })
        }
      }
      if e.selectedTransition != nil || !TransitionTarget.cardTargets(for: clips).isEmpty {
        for style in TransitionLook.allCases {
          items.append(Entry(LKey(style.rawValue), "rectangle.2.swap", UI.accent, L("转场")) {
            e.openTab(.transitions)
            e.applyTransitionCard(style)
          })
        }
      }
    }
    items = items.filter { $0.title.localizedStandardContains(term) }
    // Return inserts the file at the playhead. Keep that action explicit in the list.
    for media in e.p.assets where media.name.localizedStandardContains(term) {
      items.append(Entry(media.name, media.isStill ? "photo" : media.video ? "film" : "waveform",
                         UI.color(media.video ? .video : .audio), L("在播放头插入")) {
        guard let current = e.p.asset(media.id) else { return }
        e.append(current, at: e.transport.frame)
      })
    }
    // Rank exact names above partial matches without changing the order of duplicates.
    return items.filter { $0.title.localizedCaseInsensitiveCompare(term) == .orderedSame }
      + items.filter { $0.title.localizedCaseInsensitiveCompare(term) != .orderedSame }
  }
}

private struct ActionList: View {
  let e: Editor
  let recordScreen: () -> Void
  let close: () -> Void
  @State private var query = ""

  private func perform(_ entry: WorkspaceActions.Entry) {
    close()
    DispatchQueue.main.async {
      guard e.workspaceWindow?.attachedSheet == nil else { return }
      entry.run()
    }
  }

  var body: some View {
    let items = WorkspaceActions.matches(query, editor: e, recordScreen: recordScreen)
    ActionResults(results: items, query: $query, close: close, perform: perform)
  }
}

private struct ActionResults: View {
  let results: [WorkspaceActions.Entry]
  @Binding var query: String
  let close: () -> Void
  let perform: (WorkspaceActions.Entry) -> Void
  @State private var index = 0
  @FocusState private var focused: Bool

  var body: some View {
    VStack(spacing: 6) {
      HStack {
        Image(systemName: "magnifyingglass").foregroundStyle(UI.mint)
        TextField(L("查找工具或素材"), text: $query).focused($focused)
          .textFieldStyle(.plain)
          .onSubmit { if results.indices.contains(index) { perform(results[index]) } }
          .onKeyPress(.downArrow) { index = min(index + 1, max(0, results.count - 1)); return .handled }
          .onKeyPress(.upArrow) { index = max(0, index - 1); return .handled }
        Tool(symbol: "xmark.circle.fill", label: L("关闭"), act: close)
      }.padding(.horizontal, 7).frame(height: 32)
      Divider()
      if results.isEmpty {
        Text(L("没有匹配的工具或素材")).foregroundStyle(UI.muted).padding()
      } else {
        ScrollViewReader { reader in
          ScrollView {
            LazyVStack(spacing: 2) {
              ForEach(results.indices, id: \.self) { i in
                let item = results[i]
                Button { perform(item) } label: {
                  HStack(spacing: 9) {
                    Image(systemName: item.icon).frame(width: 20).foregroundStyle(item.tint)
                    Text(item.title).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text(item.hint).font(.caption).foregroundStyle(UI.muted).fixedSize()
                    Image(systemName: "return").opacity(i == index ? 1 : 0).font(.caption)
                  }.padding(.horizontal, 8).frame(height: 33)
                    .background(i == index ? UI.well : .clear, in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).id(i)
                  .onHover { if $0 { index = i } }
                  .accessibilityAddTraits(i == index ? .isSelected : [])
              }
            }
          }.onChange(of: index) { _ in reader.scrollTo(index) }
            .onChange(of: query) { _ in if !results.isEmpty { reader.scrollTo(0, anchor: .top) } }
        }
      }
      Spacer(minLength: 0)
    }.onChange(of: query) { _ in index = 0 }
      .padding(10).frame(width: 368, height: 330).background(UI.panel)
      .preferredColorScheme(.dark).onAppear { focused = true }
      .onExitCommand(perform: close)
  }
}
