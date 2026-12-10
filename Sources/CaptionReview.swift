import SwiftUI

struct CaptionReview: View {
  enum Edit {
    case corrections([Clip])
    case replacement([Clip])
  }

  @State private var lines: [Clip]
  @State private var find = ""
  @State private var replacement = ""
  @State private var feedback = ""
  @State private var replacingFile = false
  @State private var readingFile = false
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
    lines.indices.filter { find.isEmpty || lines[$0].text.range(of: find, options: .caseInsensitive) != nil }
  }

  private func replaceAll() {
    guard !find.isEmpty else { return }
    let found = matches
    var count = 0
    for index in found {
      let text = lines[index].text.replacingOccurrences(of: find, with: replacement, options: .caseInsensitive)
      guard text != lines[index].text else { continue }
      lines[index].text = text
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
        lines = captions.sorted { $0.start < $1.start }
        replacingFile = true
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

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        TextField(L("查找字幕"), text: $find)
        TextField(L("替换为"), text: $replacement)
        Button(L("全部替换"), action: replaceAll).disabled(find.isEmpty || matches.isEmpty)
          .buttonStyle(QuietButton())
      }
      HStack {
        Text(L("\(matches.count) / \(lines.count) 条字幕")).foregroundStyle(UI.muted)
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
    }.padding(16).frame(width: 680, height: 476).background(UI.panel)
  }

  private func stamp(_ frame: Int) -> String {
    String(format: "%02d:%02d:%02d", frame / (fps * 60), frame / fps % 60, frame % fps)
  }
}
