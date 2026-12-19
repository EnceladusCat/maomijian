import SwiftUI

struct CaptionReview: View {
  enum Edit {
    case corrections([Clip])
    case replacement([Clip])
  }

  @State private var lines: [Clip]
  @State private var find = ""
  @State private var replacement = ""
  @State private var searchTranslation = false
  @State private var correcting = false
  @State private var feedback = ""
  @State private var replacingFile = false
  @State private var readingFile = false
  @State private var script = ""
  @State private var enteringScript = false
  @State private var scriptError = ""
  @State private var beforeProof: [Clip]?
  let seek: (Int) -> Void
  let cancel: () -> Void
  let loadSRT: (@escaping (Result<[Clip], Error>?) -> Void) -> Void
  let apply: (Edit) -> Void

  init(
    captions: [Clip], seek: @escaping (Int) -> Void, cancel: @escaping () -> Void,
    loadSRT: @escaping (@escaping (Result<[Clip], Error>?) -> Void) -> Void,
    apply: @escaping (Edit) -> Void
  ) {
    _lines = State(initialValue: captions.sorted { $0.start < $1.start })
    self.seek = seek
    self.cancel = cancel
    self.loadSRT = loadSRT
    self.apply = apply
  }

  private var bilingual: Bool { lines.contains { $0.captionTranslation != nil } }

  private var matches: [Int] {
    lines.indices.filter { find.isEmpty || searchableText($0).range(of: find, options: .caseInsensitive) != nil }
  }

  private func searchableText(_ index: Int) -> String {
    searchTranslation ? lines[index].captionTranslation ?? "" : lines[index].text
  }

  private func refineTranslations(traditional: Bool) {
    let snapshot = lines
    correcting = true
    Task {
      let changes = await Task.detached(priority: .userInitiated) {
        EnglishChineseCaptions(technology: true).corrections(in: snapshot, traditional: traditional)
      }.value
      for (index, text) in changes { lines[index].captionTranslation = text }
      feedback = L("已修改 \(changes.count) 条字幕")
      find = ""
      searchTranslation = true
      correcting = false
    }
  }

  private func replaceAll() {
    guard !find.isEmpty else { return }
    let found = matches
    var count = 0
    for index in found {
      let text = searchableText(index).replacingOccurrences(of: find, with: replacement, options: .caseInsensitive)
      guard text != searchableText(index) else { continue }
      if searchTranslation { lines[index].captionTranslation = text.isEmpty ? nil : text }
      else { lines[index].text = text }
      count += 1
    }
    feedback = L("已修改 \(count) 条字幕")
    find = ""
  }

  private func replaceFromSRT() {
    readingFile = true
    loadSRT { result in
      readingFile = false
      switch result {
      case .success(let captions):
        beforeProof = nil
        lines = captions.sorted { $0.start < $1.start }
        replacingFile = true
        searchTranslation = false
        find = ""
        replacement = ""
        feedback = ""
      case .failure(let error):
        feedback = error.localizedDescription
      case nil:
        break
      }
    }
  }

  private func proofread() {
    let source = lines, draft = script
    correcting = true
    Task {
      let result = await Task.detached(priority: .userInitiated) {
        CaptionScript.proofread(source, script: draft)
      }.value
      correcting = false
      guard let result else {
        scriptError = L("未能对齐。请检查是否粘贴了对应的完整口播，或存在重叠字幕。")
        return
      }
      beforeProof = source
      lines = result
      find = ""
      searchTranslation = false
      enteringScript = false
      let count = zip(result, source).filter { $0.text != $1.text }.count
      feedback = L("已修改 \(count) 条字幕")
    }
  }

  private var scriptEditor: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(L("按口播稿校对")).font(.headline)
      Text(L("粘贴整篇口播正文，无需时间码。请略去标题和备注。校对只更新正文，保留时间码和已有译文。"))
        .font(.callout).foregroundStyle(UI.muted).fixedSize(horizontal: false, vertical: true)
      TextEditor(text: $script).font(.body).scrollContentBackground(.hidden)
        .padding(10).background(UI.deep, in: RoundedRectangle(cornerRadius: 8))
        .accessibilityLabel(L("口播稿"))
      if !scriptError.isEmpty { Text(scriptError).foregroundStyle(UI.coral).font(.caption) }
      HStack {
        if correcting { ProgressView().controlSize(.small) }
        Spacer()
        Button(L("返回")) { enteringScript = false }.buttonStyle(QuietButton()).keyboardShortcut(.cancelAction)
        Button(L("预览校对"), action: proofread).buttonStyle(PrimaryButton(tint: UI.mint))
          .disabled(script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
    }.padding(16).frame(width: 680, height: 476).background(UI.panel).disabled(correcting)
  }

  var body: some View {
    if enteringScript { scriptEditor } else { review }
  }

  private var review: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        if bilingual || searchTranslation {
          Picker("", selection: $searchTranslation) {
            Text(L("正文")).tag(false)
            Text(L("译文")).tag(true)
          }.labelsHidden().pickerStyle(.segmented).frame(width: 112)
        }
        TextField(L("查找字幕"), text: $find)
        TextField(L("替换为"), text: $replacement)
        Button(L("全部替换"), action: replaceAll).disabled(find.isEmpty || matches.isEmpty)
          .buttonStyle(QuietButton())
      }
      HStack {
        Text(L("\(matches.count) / \(lines.count) 条字幕")).foregroundStyle(UI.muted)
        if let beforeProof {
          Button(L("撤回校对")) {
            lines = beforeProof
            self.beforeProof = nil
            feedback = ""
          }.buttonStyle(.borderless)
        }
        Spacer()
        if !feedback.isEmpty { Text(feedback).foregroundStyle(UI.accent) }
      }.font(.caption)
      List {
        ForEach(matches, id: \.self) { index in
          HStack(alignment: .top, spacing: 12) {
            let frame = lines[index].start
            Button(stamp(frame)) { seek(frame) }
              .buttonStyle(.borderless).font(.system(.body, design: .monospaced))
              .foregroundStyle(UI.accent).help(L("跳到这条字幕"))
            VStack(alignment: .leading, spacing: 4) {
              if let beforeProof, beforeProof[index].text != lines[index].text {
                Text(beforeProof[index].text).font(.caption).foregroundStyle(UI.muted)
              }
              TextField(L("字幕文本"), text: $lines[index].text, axis: .vertical)
                .lineLimit(1...4)
              if bilingual {
                TextField(L("译文"), text: Binding(
                  get: { lines[index].captionTranslation ?? "" },
                  set: { lines[index].captionTranslation = $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
                ), axis: .vertical).lineLimit(1...4)
              }
            }
          }.padding(.vertical, 2)
        }
      }.id(lines.first?.id).scrollContentBackground(.hidden).background(UI.deep)
      HStack {
        Button(action: replaceFromSRT) {
          Label(L("替换 SRT…"), systemImage: "doc.badge.arrow.up")
        }.buttonStyle(QuietButton()).disabled(readingFile)
        Button(L("按稿校对…")) {
          scriptError = ""
          enteringScript = true
        }.buttonStyle(QuietButton()).disabled(readingFile || lines.isEmpty)
        if bilingual {
          Menu {
            Button(L("简体中文")) { refineTranslations(traditional: false) }
            Button(L("繁体中文")) { refineTranslations(traditional: true) }
          } label: {
            Text(L("校正 AI 术语"))
          }.fixedSize().disabled(readingFile)
            .help(L("按英文原文校正中文译文中的 AI 术语并统一简繁，应用校对前可取消。"))
        }
        if correcting { ProgressView().controlSize(.small) }
        Spacer()
        Button(L("取消"), action: cancel).buttonStyle(QuietButton()).keyboardShortcut(.cancelAction)
        Button(replacingFile ? L("应用替换") : L("应用校对")) {
          guard !lines.contains(where: { $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
            feedback = L("请补全空白字幕后再应用")
            return
          }
          apply(replacingFile ? .replacement(lines) : .corrections(lines))
        }.buttonStyle(PrimaryButton(tint: UI.mint)).keyboardShortcut(.defaultAction)
          .disabled(readingFile)
      }
      if readingFile || replacingFile {
        Text(readingFile ? L("正在读取字幕…") : L("应用后，将按 SRT 的正文和时间码替换工程中的全部字幕。"))
          .font(.caption).foregroundStyle(UI.muted)
      }
    }.padding(16).frame(width: 680, height: 476).background(UI.panel).disabled(correcting)
  }

  private func stamp(_ frame: Int) -> String {
    String(format: "%02d:%02d:%02d", frame / (fps * 60), frame / fps % 60, frame % fps)
  }
}
