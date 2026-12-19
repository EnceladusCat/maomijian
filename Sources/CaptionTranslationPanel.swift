import SwiftUI
#if canImport(Translation)
  import Translation
#endif

struct CaptionTranslationPanel: View {
  private enum Engine { case checking, script, system, unavailable }

  let lines: [SubtitleTranslationLine]
  let close: () -> Void
  let apply: (CaptionTranslationMode, [UUID: String]) -> Bool
  @State private var source: CaptionLanguage
  @State private var target: CaptionLanguage
  @State private var technology: Bool
  @State private var mode = CaptionTranslationMode.bilingual
  @State private var engine = Engine.checking
  @State private var checkedPair: SubtitleTranslationPair?
  @State private var job: UUID?
  @State private var translated: [String]?
  @State private var finished = 0
  @State private var previewIndex = 0
  @State private var longSentences = [CaptionSentence]()
  @State private var sentenceIndex = 0
  @State private var reviewingSentence = false
  @State private var error: String?

  init(
    lines: [SubtitleTranslationLine], source: CaptionLanguage,
    close: @escaping () -> Void, apply: @escaping (CaptionTranslationMode, [UUID: String]) -> Bool
  ) {
    self.lines = lines
    self.close = close
    self.apply = apply
    _technology = State(initialValue: EnglishChineseCaptions.detectsTechnology(lines.map(\.text)))
    _source = State(initialValue: source)
    _target = State(initialValue: source == .english ? .mandarin : .english)
  }

  private var pair: SubtitleTranslationPair { .init(source: source, target: target) }
  private var englishToChinese: Bool {
    source == .english && (target == .mandarin || target == .traditional)
  }
  private var canStart: Bool { checkedPair == pair && (engine == .script || engine == .system) }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(alignment: .center) {
        Text(L("翻译 \(lines.count) 条字幕")).font(.system(size: 18, weight: .semibold))
        Spacer()
        Label(L("本机翻译"), systemImage: "lock")
          .font(.caption.weight(.medium)).foregroundStyle(UI.mint)
      }
      HStack(alignment: .bottom, spacing: 14) {
        languagePicker(L("原字幕语言"), selected: source) { choice in
          if target == choice { target = source }
          source = choice
        }
        Image(systemName: "arrow.right").font(.system(size: 12, weight: .medium))
          .foregroundStyle(UI.muted).frame(height: 27).accessibilityHidden(true)
        languagePicker(L("翻译成"), selected: target) { choice in
          if source == choice { source = target }
          target = choice
        }
      }.disabled(job != nil)
      PanelSegments(title: L("字幕模式"), options: CaptionTranslationMode.allCases,
        selection: $mode, tint: UI.mint) { $0.title }
      if englishToChinese {
        HStack {
          if translated != nil && !longSentences.isEmpty {
            Button {
              sentenceIndex = longSentences.firstIndex { $0.range.upperBound > previewIndex } ?? 0
              reviewingSentence = true
            } label: {
              Label(L("长句校对"), systemImage: "text.alignleft").foregroundStyle(UI.mint)
            }.buttonStyle(.borderless)
              .popover(isPresented: $reviewingSentence) { sentenceReview }
          } else {
            Label(L("按整句翻译"), systemImage: "text.alignleft").foregroundStyle(UI.mint)
          }
          Spacer()
          Toggle(L("AI 技术术语"), isOn: $technology).disabled(job != nil || translated != nil)
        }.font(.caption)
      }
      preview
      footer
    }
    .padding(18).frame(width: 478, height: 428).background(UI.panel)
    .background { nativeTranslation }
    .task(id: pair) { await chooseEngine(for: pair) }
  }

  @ViewBuilder private var sentenceReview: some View {
    if longSentences.indices.contains(sentenceIndex) {
      let sentence = longSentences[sentenceIndex]
      VStack(alignment: .leading, spacing: 12) {
        HStack {
          Text(L("长句校对")).font(.headline)
          Spacer()
          Button { sentenceIndex -= 1 } label: {
            Image(systemName: "chevron.left").frame(width: 24, height: 20)
          }.disabled(sentenceIndex == 0).accessibilityLabel(L("上一句"))
          Text("\(sentenceIndex + 1) / \(longSentences.count)").monospacedDigit().foregroundStyle(UI.muted)
          Button { sentenceIndex += 1 } label: {
            Image(systemName: "chevron.right").frame(width: 24, height: 20)
          }.disabled(sentenceIndex + 1 == longSentences.count).accessibilityLabel(L("下一句"))
          Button(L("完成")) { reviewingSentence = false }.buttonStyle(QuietButton())
        }
        ScrollView {
          VStack(alignment: .leading, spacing: 10) {
            Text(sentence.source.joined(separator: " ")).font(.body).fixedSize(horizontal: false, vertical: true)
            Divider()
            ForEach(sentence.range, id: \.self) { index in
              VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                  Text(tc(lines[index].start)).monospacedDigit()
                  Text(lines[index].text).fixedSize(horizontal: false, vertical: true)
                }.font(.caption).foregroundStyle(UI.muted)
                TextField(L("编辑译文"), text: Binding(
                  get: { translated?[index] ?? "" },
                  set: { translated?[index] = $0; previewIndex = index }
                ), axis: .vertical).lineLimit(1...4).foregroundStyle(UI.mint)
              }
            }
          }.frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 6)
        }.id(sentenceIndex)
      }.padding(16).frame(width: 460, height: 380).background(UI.panel)
    }
  }

  private func languagePicker(
    _ title: String, selected: CaptionLanguage, choose: @escaping (CaptionLanguage) -> Void
  ) -> some View {
    let options = CaptionLanguage.allCases
    return VStack(alignment: .leading, spacing: 4) {
      Text(title).font(.caption.weight(.medium)).foregroundStyle(UI.muted)
      MenuField(title: title, choices: options.map(\.translationLabel),
        selectedIndex: options.firstIndex(of: selected) ?? 0) { index in
        choose(options[index])
      }.frame(maxWidth: .infinity).frame(height: 27)
    }
  }

  private var preview: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 6) {
        Text(tc(lines[previewIndex].start)).font(.system(.caption, design: .monospaced))
          .foregroundStyle(UI.muted)
        Spacer()
        if translated != nil && lines.count > 1 {
          Button { previewIndex -= 1 } label: {
            Image(systemName: "chevron.left").frame(width: 20, height: 18)
          }.disabled(previewIndex == 0).accessibilityLabel(L("上一条"))
          Text("\(previewIndex + 1) / \(lines.count)").monospacedDigit()
          Button { previewIndex += 1 } label: {
            Image(systemName: "chevron.right").frame(width: 20, height: 18)
          }.disabled(previewIndex + 1 >= lines.count).accessibilityLabel(L("下一条"))
        }
      }.buttonStyle(.borderless).font(.caption).foregroundStyle(UI.muted)
      Spacer(minLength: 1)
      if mode == .bilingual || translated == nil {
        Text(lines[previewIndex].text).font(.system(size: 14, weight: .semibold))
          .lineLimit(2).frame(maxWidth: .infinity, alignment: .center)
          .foregroundStyle(.white)
      }
      if translated != nil {
        TextField(L("编辑译文"), text: Binding(
          get: { translated?[previewIndex] ?? "" },
          set: { translated?[previewIndex] = $0 }
        ), axis: .vertical)
          .font(.system(size: 13, weight: .medium))
          .lineLimit(1...3)
          .foregroundStyle(UI.mint)
          .accessibilityLabel(L("编辑译文"))
      } else if job != nil {
        VStack(spacing: 4) {
          ProgressView(value: Double(finished), total: Double(lines.count)).controlSize(.small)
          Text(L("已翻译 \(finished) / \(lines.count) 条")).font(.caption.monospacedDigit())
        }.frame(maxWidth: 208).frame(maxWidth: .infinity)
      }
      Spacer(minLength: 1)
    }.padding(11).frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(UI.deep, in: RoundedRectangle(cornerRadius: 9))
  }

  private var footer: some View {
    VStack(alignment: .leading, spacing: 9) {
      Text(error ?? guidance).font(.caption)
        .foregroundStyle(error == nil ? UI.muted : UI.coral)
        .fixedSize(horizontal: false, vertical: true)
      HStack {
        Spacer()
        Button(L("取消"), action: close).buttonStyle(QuietButton()).keyboardShortcut(.cancelAction)
        if let translated {
          Button(L("应用译文")) { applyTranslation(translated) }
            .buttonStyle(PrimaryButton(tint: UI.mint)).keyboardShortcut(.defaultAction)
        } else {
          Button(L("开始翻译"), action: start).buttonStyle(PrimaryButton(tint: UI.mint))
            .keyboardShortcut(.defaultAction).disabled(job != nil || !canStart)
        }
      }
    }
  }

  private var guidance: String {
    if translated != nil {
      return mode == .bilingual ? L("原文在上，译文在下，共用时间码和样式。")
        : L("应用后会替换字幕文字，可一次撤销。")
    }
    if job != nil && finished == 0 && engine == .system { return L("正在准备本机翻译…") }
    switch engine {
    case .checking: return L("正在检查本机支持的语言…")
    case .script: return L("简繁转换在本机完成。")
    case .system: return L("在本机翻译。首次使用可能需要下载语言模型。")
    case .unavailable: return L("这台 Mac 无法自动翻译这组语言。可以在字幕片段的属性中填写译文。")
    }
  }

  @ViewBuilder private var nativeTranslation: some View {
    #if canImport(Translation)
      if #available(macOS 15, *), engine == .system, let job {
        NativeCaptionTranslation(pair: pair) { session in
          await translate(with: session, pair: pair, id: job)
        }.id(job)
      }
    #endif
  }

  @MainActor private func chooseEngine(for pair: SubtitleTranslationPair) async {
    translated = nil
    longSentences = []
    error = nil
    previewIndex = 0
    engine = .checking
    checkedPair = pair
    if pair.isChineseScriptConversion { engine = .script; return }
    #if canImport(Translation)
      if #available(macOS 15, *) {
        let available = LanguageAvailability()
        if pair.source == .cantonese || pair.target == .cantonese {
          let languages = await available.supportedLanguages
          guard !Task.isCancelled else { return }
          guard languages.contains(where: { $0.languageCode?.identifier == "yue" }) else {
            engine = .unavailable
            return
          }
        }
        let status = await available.status(from: pair.appleSource, to: pair.appleTarget)
        guard !Task.isCancelled else { return }
        if status == .supported || status == .installed { engine = .system; return }
      }
    #endif
    engine = .unavailable
  }

  private func start() {
    guard canStart, job == nil else { return }
    error = nil
    if engine == .script {
      do { translated = try SubtitleTranslator.convertScript(lines.map(\.text), pair: pair) }
      catch { self.error = error.localizedDescription }
    } else {
      finished = 0
      job = UUID()
    }
  }

  private func applyTranslation(_ result: [String]) {
    do {
      if !apply(mode, try SubtitleTranslationLine.replacements(for: lines, translated: result)) {
        error = L("字幕已更改，请关闭窗口后重新翻译。")
      }
    } catch { self.error = error.localizedDescription }
  }

  #if canImport(Translation)
    @available(macOS 15, *)
    @MainActor private func translate(
      with session: TranslationSession, pair: SubtitleTranslationPair, id: UUID
    ) async {
      guard job == id else { return }
      defer { if job == id { job = nil } }
      do {
        let source = try pair.source == .traditional
          ? SubtitleTranslator.convertScript(
              lines.map(\.text), pair: .init(source: .traditional, target: .mandarin))
          : lines.map(\.text)
        var result: [String]
        if englishToChinese {
          result = try await EnglishChineseCaptions(technology: technology).translate(lines, session: session) { count in
            if job == id { finished = count }
          }
          guard job == id, !Task.isCancelled else { return }
        } else {
          let passages = CaptionTranslationPassage.make(from: lines, source: source)
          result = [String](repeating: "", count: lines.count)
          for start in stride(from: 0, to: passages.count, by: 12) {
            try Task.checkCancellation()
            let batch = passages[start..<min(start + 12, passages.count)]
            let contextual = batch.enumerated().compactMap { offset, passage -> TranslationSession.Request? in
              guard let text = passage.taggedSource else { return nil }
              return .init(sourceText: text, clientIdentifier: String(start + offset))
            }
            if !contextual.isEmpty {
              for response in try await session.translations(from: contextual) {
                guard let index = response.clientIdentifier.flatMap(Int.init), batch.indices.contains(index),
                  let parts = passages[index].unpack(response.targetText) else { continue }
                for (cue, text) in zip(passages[index].indices, parts) { result[cue] = text }
              }
            }
            let missing = batch.flatMap { $0.indices }.filter { result[$0].isEmpty }
            if !missing.isEmpty {
              let requests = missing.map { TranslationSession.Request(
                sourceText: source[$0], clientIdentifier: String($0)) }
              for response in try await session.translations(from: requests) {
                if let index = response.clientIdentifier.flatMap(Int.init), result.indices.contains(index) {
                  result[index] = response.targetText
                }
              }
            }
            guard job == id, !Task.isCancelled else { return }
            finished = batch.last?.indices.upperBound ?? finished
          }
          if pair.target == .english, pair.source == .mandarin || pair.source == .traditional {
            for passage in passages {
              let context = source[passage.indices].joined(separator: " ")
              for index in passage.indices {
                result[index] = CaptionTranslationPassage.refineEnglish(
                  result[index], original: source[index], context: context)
              }
            }
          }
        }
        if pair.target == .traditional {
          result = try SubtitleTranslator.convertScript(result, pair: .init(source: .mandarin, target: .traditional))
        }
        _ = try SubtitleTranslationLine.replacements(for: lines, translated: result)
        if englishToChinese { longSentences = CaptionSentence.group(lines).filter { $0.range.count >= 3 } }
        translated = result
      } catch {
        if job == id, !Task.isCancelled { self.error = error.localizedDescription }
      }
    }
  #endif
}

#if canImport(Translation)
  @available(macOS 15, *)
  private extension SubtitleTranslationPair {
    var appleSource: Locale.Language { appleLanguage(source) }
    var appleTarget: Locale.Language { appleLanguage(target) }

    private func appleLanguage(_ language: CaptionLanguage) -> Locale.Language {
      switch language {
      case .traditional: return .init(identifier: CaptionLanguage.mandarin.translationCode)
      case .cantonese: return .init(identifier: "yue-Hant-HK")
      default: return .init(identifier: language.translationCode)
      }
    }
  }

  @available(macOS 15, *)
  private struct NativeCaptionTranslation: View {
    let pair: SubtitleTranslationPair
    let translate: (TranslationSession) async -> Void

    var body: some View {
      Color.clear.translationTask(source: pair.appleSource, target: pair.appleTarget, action: translate)
    }
  }
#endif
