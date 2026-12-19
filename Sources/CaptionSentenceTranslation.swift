import Foundation
import NaturalLanguage

/// Use complete English sentences as translation requests. Cue IDs and times stay
/// outside the model, so a missing or translated line number cannot shift the result.
struct CaptionSentence {
  let range: Range<Int>
  let source: [String]
  let durations: [Int]

  static func group(_ lines: [SubtitleTranslationLine]) -> [Self] {
    var sentences = [Self]()
    var start = 0
    while start < lines.count {
      var end = start + 1
      var size = lines[start].text.count
      var clause: Int?
      while end < lines.count {
        let last = lines[end - 1], next = lines[end]
        let gap = next.start - last.start - last.length
        let tail = last.text.trimmingCharacters(in: trailing)
        let head = next.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard gap >= 0, gap < fps, !head.hasPrefix("- "), !head.hasPrefix("—"),
          tail.last.map({ !"!?。！？…".contains($0) }) == true,
          !tail.hasSuffix(".") || abbreviations.contains(tail.split(separator: " ").last?.lowercased() ?? "")
        else { break }
        if tail.last.map({ ",;:，；：".contains($0) }) == true || gap >= fps / 2 { clause = end }
        size += 1 + next.text.count
        if size > 480 || end - start >= 14 {
          if let clause, clause > start + 1 { end = clause }
          break
        }
        end += 1
      }
      let range = start..<end
      sentences.append(Self(range: range, source: lines[range].map {
        $0.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
      }, durations: lines[range].map(\.length)))
      start = end
    }
    return sentences
  }

  private static let trailing = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"’”)]"))
  private static let abbreviations: Set<String> = ["mr.", "mrs.", "dr.", "prof.", "e.g.", "i.e."]
  private static let quantities = try! NSRegularExpression(pattern: #"[0-9]+(?:[.,][0-9]+)*"#)
  private static let protected = try! NSRegularExpression(
    pattern: #"(?-i:[A-Z][A-Za-z]+(?:\s+[A-Z][A-Za-z]+){1,3})|(?i)智能体|算力|上下文(?:压缩|窗口)?|大语言模型|语言模型|前沿模型|英伟达|人工智能|系统提示词|意识到|注意到|没想到|也就是说|"#
      + #"不(?:应该|需要|知道|可以|能|会|用|要|让)|(?:重新|自动)(?:设计|生成|翻译|识别|启动)|(?:一|两|三|这|那|每|另一)(?:个|种|些|点|次|位|条)|"#
      + #"(?i)(?:Gemini|GPT|Claude|Llama|iPhone|Windows)\s*\d+(?:\.\d+)*(?:\s+(?:Pro|Max|Neon|Hydrogen|Flash|Mini))?|"#
      + #"[$€£¥]?\d+(?:[.,]\d+)*(?:\s*(?:%|％|美元|万元|亿元|小时|分钟|个月|年|天|周|次|倍|秒))?|[A-Za-z0-9]+(?:[._+/-][A-Za-z0-9]+)*"#)
  private static let entities = try! NSRegularExpression(pattern: #"[A-Za-z]{3,}|智能体|模型|英伟达|人工智能|谷歌"#)
  private static let aliases = ["智能体": "agent", "模型": "model", "英伟达": "nvidia", "人工智能": "ai", "谷歌": "google"]
  private static let stops = Set("，。、：；！？,.!?;:…")
  private static let badEnd = Set("和与與的在为為将將把被对對比向从從或到让讓这這那每很更最第不《“")
  private static let badStart = Set("的了着著过過吗嗎吧呢地得）】”")

  private static func numbers(_ text: String) -> [String] {
    quantities.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
      Range(match.range, in: text).map { String(text[$0]).replacingOccurrences(of: ",", with: "") }
    }
  }

  // Assign whole target words to cues in order. Punctuation and shared numbers
  // anchor the split. Never throw away text to make it fit the original timings.
  func distribute(_ translation: String) -> [String]? {
    let text = translation.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty, !source.isEmpty, durations.count == source.count else { return nil }
    if source.count == 1 { return [text] }
    let indexes = Array(text.indices) + [text.endIndex]
    let n = indexes.count - 1
    let total = max(1, source.reduce(0) { $0 + $1.count })
    guard n >= source.count, n <= 800, n * 9 >= total, n <= total * 2 + 12 else { return nil }
    let frames = max(durations.reduce(0, +), 1)
    let offsets = Dictionary(uniqueKeysWithValues: indexes.enumerated().map { ($1, $0) })
    let inputNumbers = source.map(Self.numbers)
    let outputNumbers = Self.numbers(text)
    let expected = inputNumbers.flatMap { $0 }
    // A lost decimal, version or large number is unsafe to silently redistribute.
    guard expected.filter({ $0.count > 1 }).sorted() == outputNumbers.filter({ $0.count > 1 }).sorted()
    else { return nil }
    var blocked = Set<Int>()
    for match in Self.protected.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
      if let range = Range(match.range, in: text), let a = offsets[range.lowerBound], let b = offsets[range.upperBound] {
        blocked.formUnion((a + 1)..<b)
      }
    }
    // Reward temporal agreement for named entities that survive translation.
    // It remains a soft constraint because Chinese often reverses clause order.
    var anchors = [(cue: Int, end: Int)]()
    for match in Self.entities.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
      guard let r = Range(match.range, in: text), let end = offsets[r.upperBound] else { continue }
      let term = String(text[r]).lowercased()
      let word = Self.aliases[term] ?? term
      let cues = source.indices.filter {
        source[$0].lowercased().replacingOccurrences(of: "open ai", with: "openai")
          .split(whereSeparator: { !$0.isLetter }).contains { $0 == word || $0 == word + "s" }
      }
      if cues.count == 1 { anchors.append((cues[0], end)) }
    }
    let tokenizer = NLTokenizer(unit: .word)
    tokenizer.setLanguage(.simplifiedChinese)
    tokenizer.string = text
    var boundaries = [0]
    tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
      if let i = offsets[range.lowerBound], i > 0, !blocked.contains(i),
        !Self.stops.contains(text[indexes[i]]) { boundaries.append(i) }
      return true
    }
    boundaries.append(n)
    guard boundaries.count > source.count else { return nil }
    var numberCount = [Int](repeating: 0, count: n + 1)
    for match in Self.quantities.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
      if let r = Range(match.range, in: text), let end = offsets[r.upperBound] { numberCount[end] += 1 }
    }
    for i in 1...n { numberCount[i] += numberCount[i - 1] }
    var previous = [[Int]]()
    var cost = [Double](repeating: .infinity, count: n + 1)
    cost[0] = 0
    var consumed = 0.0, digits = 0
    for i in source.indices {
      let fraction = 0.8 * Double(source[i].count) / Double(total) + 0.2 * Double(durations[i]) / Double(frames)
      let length = Double(n) * fraction
      consumed += length
      digits += inputNumbers[i].count
      let ideal = consumed
      let pause = source[i].last.map(Self.stops.contains) == true
      var next = [Double](repeating: .infinity, count: n + 1)
      var back = [Int](repeating: -1, count: n + 1)
      for end in boundaries.dropFirst() where (end == n) == (i == source.count - 1) {
        var penalty = pow((Double(end) - ideal) / max(4, length * 0.65), 2)
        if expected == outputNumbers { penalty += 8 * Double(abs(numberCount[end] - digits)) }
        for anchor in anchors where (anchor.cue <= i) != (anchor.end <= end) { penalty += 4 }
        if end < n {
          let left = text[indexes[end - 1]], right = text[indexes[end]]
          if Self.stops.contains(left) { penalty -= pause ? 5 : 1.4 }
          else if pause { penalty += 1.5 }
          if Self.badEnd.contains(left) || Self.badStart.contains(right) { penalty += 3 }
        }
        for start in boundaries where start < end && cost[start].isFinite {
          let width = Double(end - start)
          let score = cost[start] + penalty + pow((width - length) / max(3, length * 0.55), 2)
            + (width < 3 && length > 4 ? 5 : 0) + pow(max(0, width - 21) / 4, 2)
          if score < next[end] { next[end] = score; back[end] = start }
        }
      }
      previous.append(back)
      cost = next
    }
    guard cost[n].isFinite else { return nil }
    var parts = [String]()
    var end = n
    for back in previous.reversed() {
      let start = back[end]
      let part = text[indexes[start]..<indexes[end]].trimmingCharacters(in: .whitespacesAndNewlines)
      guard part.contains(where: { $0.isLetter || $0.isNumber || $0.isSymbol }) else { return nil }
      parts.append(part)
      end = start
    }
    return parts.reversed()
  }
}

struct EnglishChineseCaptions {
  let technology: Bool

  static func detectsTechnology(_ lines: [String]) -> Bool {
    let words = Set(lines.joined(separator: " ").lowercased().split { !$0.isLetter }.map(String.init))
    let names = words.intersection(["openai", "anthropic", "chatgpt", "gpt", "codex", "llm", "gemini", "claude", "deepseek"])
    let terms = words.intersection(["ai", "tokens", "token", "models", "model", "agents", "agent", "prompt", "inference"])
    return (!names.isEmpty && terms.count >= 2) || names.count >= 3
  }

  // Expand speech idioms in the request only. Do not rewrite quoted strings
  // or change the transcript used for display, export and word highlighting.
  private static let spokenEnglish: [(NSRegularExpression, String)] = [
    (#"\bquote[ ,‐-]+unquote\b"#, "in quotation marks"),
    (#"\b(?:far |way )?(?:above|outside of|beyond) my pay grade\b"#, "beyond my expertise"),
    (#"\b(?:didn't|didn’t|did not) think you had it in you\b"#, "never thought you could do it"),
    (#"\bat this point(?=\s*[.,!?]|$)"#, "by now"),
    (#"\b(?:like,\s*){2,}"#, "like, ")
  ].map { (try! NSRegularExpression(pattern: $0.0, options: .caseInsensitive), $0.1) }

  func prepare(_ text: String) -> String {
    var request = text
    if !text.contains("\"") && !text.contains("“") {
      for (expression, phrase) in Self.spokenEnglish {
        request = expression.stringByReplacingMatches(in: request, range: NSRange(request.startIndex..., in: request),
                                                       withTemplate: phrase)
      }
    }
    guard technology else { return request }
    return request.replacingOccurrences(of: #"(?i)\bopen\s+ai\b"#, with: "OpenAI", options: .regularExpression)
      .replacingOccurrences(of: #"(?i)\bdeep\s+mind\b"#, with: "DeepMind", options: .regularExpression)
      .replacingOccurrences(of: #"(?i)\b(OpenAI|Anthropic|Google|Gemini|Claude) killing it\b"#,
                            with: "$1 performing extremely well", options: .regularExpression)
      .replacingOccurrences(of: #"(?i)\bI fired off,\s*(?=I (?:told|asked) it\b)"#,
                            with: "I sent a request, ", options: .regularExpression)
  }

  private static let terms: [(NSRegularExpression, NSRegularExpression, String)] = [
    (#"models?"#, "模特儿?|型号", "模型"),
    (#"(?:sub)?agents?"#, "经纪人|特工|代理(?:人|商)?(?!服务器|服务|地址|协议|端口|网络)", "智能体"),
    (#"tokens?"#, "代币|令牌", "Token"),
    ("gemini", "双子座", "Gemini"),
    ("neon", "霓虹灯?", "Neon"),
    ("gemini\\s+[0-9.]+\\s+hydrogen", "氢(?=[。，！？]|$)", "Hydrogen"),
    ("claude", "克劳德", "Claude"),
    ("anthropics?", "人类学|人类主义|人(?:为|类)(?=模型)", "Anthropic"),
    ("open\\s*ai", "(?:打开|开放)的?\\s*(?:人工智能|AI)", "OpenAI"),
    ("codex", "手抄解码|法典", "Codex"),
    ("deep\\s*mind", "深度思维|Deep Mind", "DeepMind"),
    ("compaction", "压实", "上下文压缩"),
    ("compute", "计算(?=的?瓶颈|资源|能力|成本)", "算力"),
    ("quote[ ,‐-]+unquote", "引用取消引用|在引号中|用引号括起来", "打个引号"),
    ("system prompt", "系统提示(?!词)", "系统提示词")
  ].map { (try! NSRegularExpression(pattern: "\\b" + $0.0 + "\\b", options: .caseInsensitive),
           try! NSRegularExpression(pattern: $0.1), $0.2) }
  private static let otherTopic = try! NSRegularExpression(
    pattern: #"(?i)\b(fashion|runway|supermodel|model number|car model|real estate|travel agent|secret agent|insurance|talent agent|proxy|crypto|blockchain|bitcoin|nft|zodiac|horoscope|constellation|neon (?:lights?|signs?|colors?)|anthropology)\b"#)

  func refine(_ value: String, original: String) -> String {
    guard technology else { return value }
    let range = NSRange(original.startIndex..., in: original)
    guard Self.otherTopic.firstMatch(in: original, range: range) == nil else { return value }
    var result = value
    for (source, target, replacement) in Self.terms where source.firstMatch(in: original, range: range) != nil {
      result = target.stringByReplacingMatches(in: result, range: NSRange(result.startIndex..., in: result),
                                               withTemplate: replacement)
    }
    if result.contains("Gemini") {
      result = result.replacingOccurrences(of: #"Gemini\s*(\d+(?:\.\d+)?)\s*(Neon|Pro|Flash|Hydrogen)(?![A-Za-z])"#,
        with: "Gemini $1 $2", options: .regularExpression)
    }
    if original.range(of: #"(?i)\bcodex\b"#, options: .regularExpression) != nil {
      result = result.replacingOccurrences(of: #"(?i)(?<![a-z])codex(?![a-z])"#, with: "Codex", options: .regularExpression)
    }
    return result
  }
}

#if canImport(Translation)
import Translation

@available(macOS 15, *)
extension EnglishChineseCaptions {
  func translate(_ lines: [SubtitleTranslationLine], session: TranslationSession,
                 progress: @escaping @MainActor (Int) -> Void) async throws -> [String] {
    let sentences = CaptionSentence.group(lines)
    var result = Array(repeating: "", count: lines.count)
    for start in stride(from: 0, to: sentences.count, by: 12) {
      try Task.checkCancellation()
      let batch = sentences[start..<min(start + 12, sentences.count)]
      // If a translation loses a number or cannot be split safely, retry
      // smaller clauses first. Only irreducible fragments use a single cue.
      var pending = Array(batch)
      while !pending.isEmpty {
        try Task.checkCancellation()
        let requests = pending.indices.map { i in
          TranslationSession.Request(sourceText: prepare(pending[i].source.joined(separator: " ")), clientIdentifier: String(i))
        }
        for response in try await session.translations(from: requests) {
          guard let i = response.clientIdentifier.flatMap(Int.init), pending.indices.contains(i) else { continue }
          let sentence = pending[i]
          let simplified = Self.simplify(response.targetText)
          let translated = refine(simplified, original: sentence.source.joined(separator: " "))
          if let parts = sentence.distribute(translated) {
            for (cue, part) in zip(sentence.range, parts) { result[cue] = part }
          }
        }
        var retry = [CaptionSentence]()
        for sentence in pending where result[sentence.range.lowerBound].isEmpty && sentence.source.count > 1 {
          let mid = sentence.source.count / 2
          let split = (1..<sentence.source.count).min { a, b in
            func cost(_ i: Int) -> Int {
              let pause = sentence.source[i - 1].last.map { ",;:".contains($0) } == true
              return abs(mid - i) + (pause ? 0 : 2)
            }
            return cost(a) < cost(b)
          } ?? mid
          let cut = sentence.range.lowerBound + split
          retry.append(.init(range: sentence.range.lowerBound..<cut, source: Array(sentence.source.prefix(split)),
                             durations: Array(sentence.durations.prefix(split))))
          retry.append(.init(range: cut..<sentence.range.upperBound, source: Array(sentence.source.dropFirst(split)),
                             durations: Array(sentence.durations.dropFirst(split))))
        }
        pending = retry
      }
      try Task.checkCancellation()
      await progress(batch.last!.range.upperBound)
    }
    return result
  }
}
#endif

extension EnglishChineseCaptions {
  static func simplify(_ text: String) -> String {
    text.applyingTransform(StringTransform("Hans-Hant"), reverse: true) ?? text
  }
}
