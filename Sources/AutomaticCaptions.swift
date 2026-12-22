import AVFoundation
import Combine
import Foundation
#if compiler(>=6.2) && canImport(Speech)
  import Speech
#endif

enum CaptionLanguage: String, CaseIterable {
  case mandarin = "zh-CN"
  case traditional = "zh-TW"
  case english = "en-US"
  case cantonese = "yue-HK"
  case japanese = "ja-JP"
  case korean = "ko-KR"

  var label: String {
    switch self {
    case .mandarin: return L("普通话（简体）")
    case .traditional: return L("普通话（繁体）")
    case .english: return L("英语")
    case .cantonese: return L("粤语")
    case .japanese: return L("日语")
    case .korean: return L("韩语")
    }
  }
}

final class CaptionProgress: @unchecked Sendable {
  private let lock = NSLock()
  private let startedAt: TimeInterval
  private var fraction = 0.0
  private var elapsed = 0.0

  init(startedAt: TimeInterval = ProcessInfo.processInfo.systemUptime) {
    self.startedAt = startedAt
  }

  func update(_ value: Double, at uptime: TimeInterval = ProcessInfo.processInfo.systemUptime) {
    guard value.isFinite else { return }
    let next = min(1, value)
    lock.lock()
    defer { lock.unlock() }
    guard next > fraction else { return }
    fraction = next
    elapsed = max(0, uptime - startedAt)
  }

  func snapshot() -> (fraction: Double, remainingSeconds: Int?) {
    lock.lock()
    defer { lock.unlock() }
    guard fraction >= 0.02, elapsed >= 0.5 else { return (fraction, nil) }
    let estimate = min(86_400, (elapsed / fraction) * (1 - fraction))
    guard estimate.isFinite else { return (fraction, nil) }
    return (fraction, Int(estimate.rounded(.up)))
  }
}

final class AutomaticCaptions: ObservableObject {
  enum Stage {
    case preparingAudio(CaptionProgress), preparingModel, recognizing(CaptionProgress), arranging, aligning

    var label: String {
      switch self {
      case .preparingAudio: return L("正在准备音频")
      case .preparingModel: return L("正在准备语言模型")
      case .recognizing: return L("正在识别字幕")
      case .arranging: return L("正在整理字幕")
      case .aligning: return L("正在对齐口播高亮")
      }
    }
  }

  @Published private(set) var stage: Stage?
  private var id: UUID?
  private var task: Task<[Clip], Error>?
  private var audioExport: ExportJob?
  private var transcripts = CaptionTranscriptCache()
  #if compiler(>=6.2) && canImport(Speech)
    // A stored property cannot reference a type introduced after macOS 14.
    private var stagedModel: AnyObject?
    @available(macOS 26, *)
    private var warmup: Warmup? {
      get { stagedModel as? Warmup }
      set { stagedModel = newValue }
    }
  #endif

  // Opening the generator may load an installed model. Never open a media
  // file or request a language download until the user actually starts.
  func prepare(language: CaptionLanguage, terms: [String]) {
    #if compiler(>=6.2) && canImport(Speech)
      if #available(macOS 26, *), stage == nil {
        if let warmup, warmup.language == language, warmup.terms == terms { return }
        discardPreparation()
        let next = Warmup(language: language, terms: terms)
        warmup = next
        DispatchQueue.main.asyncAfter(deadline: .now() + 45) { [weak self, weak next] in
          if let self, let next, self.warmup === next { self.discardPreparation() }
        }
      }
    #endif
  }

  func discardPreparation() {
    #if compiler(>=6.2) && canImport(Speech)
      if #available(macOS 26, *) {
        warmup?.task.cancel()
        warmup = nil
      }
    #endif
  }

  static var available: Bool {
    #if compiler(>=6.2) && canImport(Speech)
      if #available(macOS 26, *) { return true }
    #endif
    return false
  }

  // Some recognizers assign the first word to time zero, even across a
  // leading gap. Start the stream at the first audible clip and restore the
  // absolute offset after recognition. Keep every interior pause intact.
  static func speechWindow(_ project: Project, within request: Range<Int>) -> Range<Int>? {
    let audible = Set(project.assets.filter(\.audio).map(\.id))
    var start = request.upperBound, end = request.lowerBound
    for clip in project.clips where clip.volume > 0 &&
      (clip.kind == .audio || (clip.kind == .video && clip.asset.map(audible.contains) == true)) {
      let lower = max(request.lowerBound, clip.start)
      let upper = min(request.upperBound, clip.end)
      if lower < upper {
        start = min(start, lower)
        end = max(end, upper)
      }
    }
    return start < end ? start..<end : nil
  }

  func start(
    project: Project, offset: Int, language: CaptionLanguage, terms: [String],
    overrides: [String] = [], aligning captions: [Clip]? = nil, audioWindow: Range<Int>? = nil,
    completion: @escaping (Result<[Clip], Error>) -> Void
  ) {
    guard stage == nil else { return }
    #if compiler(>=6.2) && canImport(Speech)
      if #available(macOS 26, *) {
        let id = UUID()
        let export = ExportJob()
        self.id = id
        audioExport = export
        let history = transcripts
        let pending = warmup
        warmup = nil
        let preparation = pending?.language == language && pending?.terms == terms ? pending?.task : nil
        if preparation == nil { pending?.task.cancel() }
        stage = .preparingModel
        let work = Task.detached(priority: .userInitiated) { [weak self] in
          defer { preparation?.cancel() }
          try Task.checkCancellation()
          guard let window = Self.speechWindow(project, within: audioWindow ?? 0..<project.duration)
          else { throw EditError.message(L("时间线上没有可导出的音频。")) }
          let key = CaptionRecognitionKey(project, language: language, terms: terms)
          let speech: [RecognizedSpeech]
          let start: Int
          if let key, let previous = history.match(key, window: window, aligning: captions != nil) {
            preparation?.cancel()
            start = previous.window.lowerBound
            if previous.window == window {
              speech = previous.words
            } else {
              // Don't tokenize an entire recording to align a few selected cues.
              let lower = time(window.lowerBound - start).seconds
              let upper = time(window.upperBound - start).seconds
              speech = previous.words.filter { $0.end > lower && $0.start < upper }
            }
          } else {
            start = window.lowerBound
            let ready: (CaptionProgress) async -> Void = { [weak self] progress in
              await MainActor.run { [weak self] in self?.report(.recognizing(progress), id: id) }
            }
            do {
              let prepared = await withTaskCancellationHandler {
                await preparation?.value
              } onCancel: { preparation?.cancel() }
              try Task.checkCancellation()
              speech = try await Self.transcribe(.timeline(project, window), language: language,
                                                 terms: terms, prepared: prepared, ready: ready)
            } catch is CaptionAudioReader.Failure {
              // Unsupported decoder/format: retain the original file-based path.
              try Task.checkCancellation()
              let audioProgress = CaptionProgress()
              await MainActor.run { [weak self] in self?.report(.preparingAudio(audioProgress), id: id) }
              let audio = try MediaScratch.shared.make(.audio)
              defer { withExtendedLifetime(audio) {} }
              try export.runAudio(project, to: audio.url, frames: window) { audioProgress.update($0) }
              try Task.checkCancellation()
              await MainActor.run { [weak self] in self?.report(.preparingModel, id: id) }
              speech = try await Self.transcribe(.file(audio.url), language: language, terms: terms, ready: ready)
            }
            try Task.checkCancellation()
            if let key, !speech.isEmpty, speech.count <= CaptionTranscriptCache.limit,
              key == CaptionRecognitionKey(project, language: language, terms: terms) {
              let transcript = CaptionTranscriptCache.Entry(key: key, window: window, words: speech)
              await MainActor.run { [weak self] in
                if self?.id == id { self?.transcripts.insert(transcript) }
              }
            }
          }
          try Task.checkCancellation()
          if let captions {
            await MainActor.run { [weak self] in self?.report(.aligning, id: id) }
            return CaptionSpeechAlignment.align(captions, speech: speech, offset: offset + start)
          }
          await MainActor.run { [weak self] in self?.report(.arranging, id: id) }
          return CaptionSegmentation.captions(
            speech, offset: offset + start, duration: window.count, language: language.rawValue, terms: terms,
            titles: project.assets.map(\.name), overrides: overrides)
        }
        task = work
        Task { @MainActor [weak self] in
          let result = await work.result
          guard let self, self.id == id else { return }
          self.stage = nil
          self.id = nil
          self.task = nil
          self.audioExport = nil
          completion(result)
        }
        return
      }
    #endif
    completion(.failure(EditError.message(L("自动字幕需要 macOS 26 或更新版本。"))))
  }

  private func report(_ next: Stage, id: UUID) {
    if self.id == id { stage = next }
  }

  func reset() {
    cancel()
    transcripts = CaptionTranscriptCache()
  }

  func cancel() {
    discardPreparation()
    id = nil
    task?.cancel()
    audioExport?.cancel()
    task = nil
    audioExport = nil
    stage = nil
  }
}

#if compiler(>=6.2) && canImport(Speech)
  @available(macOS 26, *)
  extension AutomaticCaptions {
    // Make the format available as soon as possible. On an immediate
    // click, opening the audio reader can overlap the rest of model loading.
    private final class Prepared {
      let module: SpeechTranscriber
      let analyzer: SpeechAnalyzer
      let format: AVAudioFormat
      let loading: Task<Void, Error>

      init(module: SpeechTranscriber, analyzer: SpeechAnalyzer, format: AVAudioFormat) {
        self.module = module
        self.analyzer = analyzer
        self.format = format
        loading = Task {
          try Task.checkCancellation()
          try await analyzer.prepareToAnalyze(in: format)
        }
      }

      deinit { loading.cancel() }
    }

    private struct PreparationFailed: Error {}

    private final class Warmup {
      let language: CaptionLanguage
      let terms: [String]
      let task: Task<Prepared?, Never>

      init(language: CaptionLanguage, terms: [String]) {
        self.language = language
        self.terms = terms
        task = Task.detached(priority: .userInitiated) {
          do {
            guard SpeechTranscriber.isAvailable,
              let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: language.rawValue)),
              await SpeechTranscriber.installedLocales.contains(locale) else { return nil }
            try Task.checkCancellation()
            let module = makeTranscriber(locale)
            let modules = [module]
            guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: modules)
            else { return nil }
            let analyzer = try await makeAnalyzer(modules, terms: terms)
            try Task.checkCancellation()
            return Prepared(module: module, analyzer: analyzer, format: format)
          } catch { return nil }
        }
      }
    }

    private static func makeTranscriber(_ locale: Locale) -> SpeechTranscriber {
      SpeechTranscriber(locale: locale, transcriptionOptions: [],
        reportingOptions: [], attributeOptions: [.audioTimeRange])
    }

    private static func makeAnalyzer(_ modules: [any SpeechModule], terms: [String]) async throws -> SpeechAnalyzer {
      let context = AnalysisContext()
      context.contextualStrings = [.general: terms]
      let analyzer = SpeechAnalyzer(modules: modules)
      try await analyzer.setContext(context)
      return analyzer
    }

    private enum Input {
      case timeline(Project, Range<Int>)
      case file(URL)
    }

    private static func transcribe(
      _ audio: Input, language: CaptionLanguage, terms: [String], prepared: Prepared? = nil,
      ready: @escaping (CaptionProgress) async -> Void
    ) async throws -> [RecognizedSpeech] {
      let requested = Locale(identifier: language.rawValue)
      let transcriber: SpeechTranscriber?
      if let prepared { transcriber = prepared.module }
      else if SpeechTranscriber.isAvailable,
        let locale = await SpeechTranscriber.supportedLocale(equivalentTo: requested) {
        transcriber = makeTranscriber(locale)
      } else { transcriber = nil }
      if let recognizer = transcriber {
        do {
          return try await recognize(audio, module: recognizer, results: recognizer.results, terms: terms,
                                     prepared: prepared, ready: ready) {
            $0.isFinal ? words($0.text, fallback: $0.range) : []
          }
        } catch is PreparationFailed {
          // A speculative load must never bypass the normal installation path.
          try Task.checkCancellation()
          return try await transcribe(audio, language: language, terms: terms, ready: ready)
        }
      }
      if let locale = await DictationTranscriber.supportedLocale(equivalentTo: requested) {
        let recognizer = DictationTranscriber(locale: locale, preset: .timeIndexedLongDictation)
        return try await recognize(audio, module: recognizer, results: recognizer.results, terms: terms, ready: ready) {
          $0.isFinal ? words($0.text, fallback: $0.range) : []
        }
      }
      throw EditError.message(L("这台 Mac 的本地语音模型不支持「\(language.label)」。"))
    }

    private static func words(_ text: AttributedString, fallback: CMTimeRange) -> [RecognizedSpeech] {
      var spans = [RecognizedSpeech]()
      var leading = ""
      for run in text.runs {
        let token = String(text[run.range].characters)
        if let range = run.audioTimeRange, range.start.isNumeric, range.end.isNumeric, range.duration > .zero {
          spans.append(RecognizedSpeech(start: range.start.seconds, end: range.end.seconds, text: leading + token))
          leading = ""
        } else if let last = spans.indices.last {
          spans[last].text += token
        } else {
          leading += token
        }
      }
      return spans.isEmpty
        ? [RecognizedSpeech(start: fallback.start.seconds, end: fallback.end.seconds,
                            text: String(text.characters), hasWordTiming: false)]
        : spans
    }

    private static func recognize<Results: AsyncSequence & Sendable>(
      _ audio: Input, module: any SpeechModule, results: Results, terms: [String],
      prepared: Prepared? = nil, ready: @escaping (CaptionProgress) async -> Void, extract: @escaping (Results.Element) -> [RecognizedSpeech]
    ) async throws -> [RecognizedSpeech] {
      let modules = [module]
      let analyzer: SpeechAnalyzer
      if let prepared {
        analyzer = prepared.analyzer
      } else {
        if let install = try await AssetInventory.assetInstallationRequest(supporting: modules) {
          try await install.downloadAndInstall()
        }
        try Task.checkCancellation()
        analyzer = try await makeAnalyzer(modules, terms: terms)
      }
      let stream: CaptionAudioReader?
      let file: AVAudioFile?
      let audioDuration: Double
      switch audio {
      case .timeline(let project, let window):
        let format: AVAudioFormat
        if let prepared { format = prepared.format }
        else if let compatible = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: modules) {
          format = compatible
        } else { throw CaptionAudioReader.Failure.incompatible }
        // Open and prime the PCM reader while Speech loads the model.
        async let loading: Void = prepared == nil ? analyzer.prepareToAnalyze(in: format) : ()
        let reader = try CaptionAudioReader(project, window: window, format: format)
        try await withTaskCancellationHandler {
          try reader.prime()
        } onCancel: { reader.cancel() }
        try await loading
        if let prepared {
          do {
            try await withTaskCancellationHandler {
              try await prepared.loading.value
            } onCancel: { prepared.loading.cancel() }
          } catch {
            reader.cancel()
            throw PreparationFailed()
          }
        }
        stream = reader
        file = nil
        audioDuration = time(window.count).seconds
      case .file(let url):
        let input = try AVAudioFile(forReading: url)
        file = input
        stream = nil
        audioDuration = Double(input.length) / input.processingFormat.sampleRate
      }
      defer { stream?.cancel() }
      let gather = Task<[RecognizedSpeech], Error> {
        var spans = [RecognizedSpeech]()
        for try await result in results {
          try Task.checkCancellation()
          spans += extract(result)
        }
        return spans
      }
      let progress = CaptionProgress()
      if audioDuration.isFinite && audioDuration > 0 {
        await analyzer.setVolatileRangeChangedHandler { range, changedStart, _ in
          if changedStart { progress.update(range.start.seconds / audioDuration) }
        }
      }
      await ready(progress)
      return try await withTaskCancellationHandler {
        do {
          let end: CMTime?
          if let stream {
            let inputs = AsyncThrowingStream<AnalyzerInput, Error>(unfolding: { try stream.next() })
            do {
              end = try await analyzer.analyzeSequence(inputs)
              try Task.checkCancellation()
              guard stream.finished else { throw CaptionAudioReader.Failure.incompatible }
            } catch {
              try Task.checkCancellation()
              throw CaptionAudioReader.Failure.incompatible
            }
          } else if let file {
            end = try await analyzer.analyzeSequence(from: file)
          } else { throw CaptionAudioReader.Failure.incompatible }
          if let end {
            try await analyzer.finalizeAndFinish(through: end)
          } else {
            await analyzer.cancelAndFinishNow()
          }
          return try await gather.value
        } catch {
          await analyzer.cancelAndFinishNow()
          gather.cancel()
          throw error
        }
      } onCancel: {
        stream?.cancel()
        gather.cancel()
        Task { await analyzer.cancelAndFinishNow() }
      }
    }
  }
#endif
