import Foundation
import NaturalLanguage

struct RecognizedSpeech {
  let start: Double, end: Double
  var text: String
  var hasWordTiming = true
}

enum CaptionSegmentation {
  private struct TimedCharacter {
    let value: Character
    let start: Double, end: Double
    let speechStart: Double?
    var width: Double { value.isWhitespace ? 0.25 : value.isASCII ? 0.55 : 1 }
  }

  private struct Boundary {
    let position: Int, previous: Int
    let reward: Double
    let hard: Bool
  }

  static let maximumEnglishCharacters = 85
  private static let preferredWidth = 15.0
  private static let maximumWidth = 20.0
  private static let maximumSeconds = 5.5

  private static let stops: Set<Character> = ["。", "！", "？", "!", "?", ".", "…"]
  private static let softStops: Set<Character> = ["，", "、", "；", "：", ",", ";", ":"]
  private static let openers: Set<Character> = ["（", "(", "【", "[", "《", "「", "『", "“", "‘", "«"]
  private static let closers: Set<Character> = ["）", ")", "】", "]", "》", "」", "』", "”", "’", "»"]
  private static let clauseStarts = [
    "但是", "不过", "不过呢", "所以", "因此", "那么", "另一方面", "换句话说", "也就是说", "而是",
    "接下来", "先说", "再说", "最后", "总之", "同时", "另外", "以及", "甚至", "如果", "注意", "至于",
    "其实", "当然", "确实", "然而", "可是", "反过来", "相比之下", "事实上", "换言之", "例如", "比如",
    "但", "不再是", "值得注意的是", "问题是", "那又是", "要知道", "总的来说",
    "不過", "那麼", "換句話說", "也就是說", "接下來", "最後", "總之", "同時", "至於",
    "其實", "當然", "確實", "反過來", "換言之", "值得注意的是", "問題是", "總的來說",
  ]
  private static let clausesByInitial = Dictionary(grouping: clauseStarts) { $0.first! }
  private static let commonPhrases = [
    "算力", "自研模型", "基础模型", "人工智能", "技术边界", "成本红利", "资本开支", "数据中心", "订阅费", "护城河", "议价权", "市盈率", "血本无归",
    "什么时候", "什么地方", "怎么回事", "多少时间", "多少钱", "多长时间", "多大程度",
    "有多少", "有多大", "是不是", "能不能", "会不会", "有没有", "可不可以", "能否",
    "不一定", "至少", "不只是", "不仅仅", "主要是", "取决于", "由于", "否则", "也可以",
  ]
  private static let lastWordNeedsObject: Set<Character> = [
    "的", "地", "得", "把", "被", "将", "將", "向", "从", "從", "由", "和", "与", "與",
    "跟", "给", "給", "让", "讓", "是", "有", "能", "要", "会", "會", "到", "至", "为", "為",
    "按", "比", "对", "對", "每",
  ]
  private static let dependentStarts: Set<Character> = [
    "的", "地", "得", "着", "著", "了", "吗", "嗎", "呢", "吧",
  ]
  private static let unfinishedPhrases = Dictionary(grouping: [
    "到了", "达到了", "達到了", "相比于", "相比於", "相当于", "相當於", "关于", "關於", "对于", "對於",
    "基于", "基於", "高于", "高於", "低于", "低於", "包括", "例如", "比如", "分别", "分別",
    "用于", "用於", "为了", "為了", "需要", "应该", "應該", "多出来", "多出來", "录得", "錄得",
  ]) { $0.last! }
  private static let quantityLinks: Set<String> = [
    "到", "到了", "至", "达到", "達到", "涨到", "漲到", "跌到", "涨至", "漲至", "跌至",
    "升到", "升至", "降到", "降至", "增到", "增至", "增长到", "增長到", "减少到", "減少到",
    "上升到", "上升至", "下降到", "下降至", "提升到", "提升至", "—", "–", "-", "~", "～",
  ]
  private static let numbersAndUnits = try! NSRegularExpression(
    pattern: #"(?:第\h*)?(?:[$¥￥€£]\h*)?[+−-]?[0-9０-９]+(?:[,，][0-9０-９]{3})*(?:[.．][0-9０-９]+)?"#
      + #"(?:\h*(?:万亿|萬億|百万|百萬|亿|億|万|萬)(?:美元|人民币|人民幣|港元|元|人|户|戶)?"#
      + #"|\h*(?:个百分点|個百分點|美元|人民币|人民幣|港元|季度|月份|小时|小時|元|年|月|日|天|秒|个|個|次|倍|%|％))?"#
      + #"|(?:第\h*)?[零〇一二两兩三四五六七八九十百千万萬]+\h*(?:成(?:多|左右)?|季度|月份|回事|码事|碼事|倍|个百分点|個百分點)"#)
  private static let metricChange = try! NSRegularExpression(
    pattern: #"^\p{Han}{0,7}(?:率|量|额|額|利润|利潤|营收|營收|收入|价格|價格|人数|人數|成本|开支|開支|现金流|現金流|市值|股价|股價|规模|規模)(?:从|從|由)$"#)
  private static let comparisonPhrase = try! NSRegularExpression(
    pattern: #"(?:和|跟|与|與|像)\h*[\p{L}\p{N}\h]{1,18}?(?:一样|一樣|相同|类似|類似)"#)

  private static let englishUnits = try! NSRegularExpression(
    pattern: #"(?i)\b\d+(?:[.,]\d+)*\h*(?:fps|[kmgt]?hz|[kmgt]?b(?:ps)?|mph|km/h|kg|km|cm|mm|ms|px|dpi|percent|million|billion|trillion|dollars?|times|x)\b|\b(?:Mr|Mrs|Ms|Dr|Prof)\.\h+[A-Za-z]+\b|\b[A-Za-z]+(?:['’-][A-Za-z]+)+\b"#)
  private static let englishGroups = try! NSRegularExpression(
    pattern: #"(?i)\b(?:open ai|deep mind|(?:Gemini|GPT|Claude|Llama)\s+\d+(?:\.\d+)*(?:\s+(?:Pro|Flash|Neon|Mini|Max))?|artificial intelligence|machine learning|(?:large )?language models?|(?:AI|frontier) models?|(?:a lot|kind|sort|one|out|because|instead) of|as (?:well|much) as|going to|have to|[0-9]+ (?:seconds?|minutes?|hours?|days?|weeks?|months?|years?))\b"#)
  static let incompleteEnglish: Set<String> = [
    "a", "an", "the", "of", "in", "to", "and", "with", "my", "our", "your", "their", "his", "her",
    "for", "on", "or", "by", "from", "at", "if", "because", "is", "are", "was", "were", "have", "has",
    "i", "we", "you", "they", "he", "she", "it’s", "it's", "there's", "there’s", "can", "will", "would",
    "should", "could", "than", "every", "very", "just", "don't", "didn't", "that", "but", "into",
    "this", "its", "some", "any", "another", "each", "these", "those", "not", "even", "quite", "pretty",
    "i'm", "i've", "we're", "we've", "they're", "you're", "he's", "she's", "doesn't", "can't", "won't",
  ]
  private static let englishClauses: Set<String> = [
    "and", "but", "or", "when", "where", "which", "because", "while", "although", "if", "then", "so",
  ]

  private static let punctuationWithoutSpace = Set("，。！？；：、,.!?;:）)】]》」』")

  static func captions(
    _ segments: [RecognizedSpeech], offset: Int, duration: Int,
    language: String, terms: [String] = [], titles: [String] = [], overrides: [String] = []
  ) -> [Clip] {
    let english = language.hasPrefix("en")
    var glyphs = timeline(segments, duration: duration, english: english)
    if english || language == "zh-CN" {
      glyphs = corrected(glyphs, english: english, terms: terms, titles: titles, overrides: overrides)
    }
    guard !glyphs.isEmpty else { return [] }
    let text = String(glyphs.map(\.value))
    guard text.count == glyphs.count else { return [] }
    var widths = [0.0]
    for glyph in glyphs { widths.append(widths.last! + glyph.width) }
    let boundaries = boundaries(in: text, glyphs: glyphs, widths: widths, language: language, terms: terms)
    let ranges = cues(in: glyphs, boundaries: boundaries, widths: widths, english: english)
    var entries = [Clip]()
    for range in ranges {
      let first = max(entries.last.map { $0.end - offset } ?? 0, frame(glyphs[range.lowerBound].start, duration))
      let last = min(duration, max(first + 1, frame(glyphs[range.upperBound - 1].end, duration)))
      guard last > first else { continue }
      var text = ""
      var steps = [CaptionSpeechTiming.Step]()
      var prefix = 0
      var timed = true
      for i in range {
        let glyph = glyphs[i]
        if glyph.value.isWhitespace && (i + 1 == range.upperBound
          || punctuationWithoutSpace.contains(glyphs[i + 1].value)) { continue }
        text.append(glyph.value)
        prefix += String(glyph.value).utf16.count
        if glyph.value.isWhitespace { continue }
        guard let onset = glyph.speechStart else { timed = false; continue }
        let tick = max(steps.last?.frame ?? 0, bound(frame(onset, duration) - first, 0, last - first - 1))
        let step = CaptionSpeechTiming.Step(frame: tick, prefix: prefix)
        if steps.last?.frame == tick { steps[steps.count - 1] = step }
        else { steps.append(step) }
      }
      guard text.contains(where: { $0.isLetter || $0.isNumber || $0.isSymbol }) else { continue }
      var caption = Clip.annotation(.caption, at: first + offset)
      caption.length = last - first
      caption.text = text
      if timed && !steps.isEmpty { caption.captionSpeech = CaptionSpeechTiming(text: text, steps: steps) }
      entries.append(caption)
    }
    // Use available silence for brief responses without moving a word onset
    // or covering the next speaker.
    if english {
      for i in entries.indices {
        let limit = i + 1 < entries.count ? entries[i + 1].start : offset + duration
        let current = entries[i].length
        let reading = Int(ceil(Double(entries[i].text.count * fps) / 20))
        let desired = max(fps / 2, min(current + fps / 4, reading))
        if desired > current { entries[i].length = min(desired, limit - entries[i].start) }
      }
    }
    return entries
  }

  private static func corrected(
    _ glyphs: [TimedCharacter], english: Bool, terms: [String], titles: [String], overrides: [String]
  ) -> [TimedCharacter] {
    let source = String(glyphs.map(\.value))
    guard source.count == glyphs.count else { return glyphs }
    let edits: [EnglishCaptionCorrection.Edit]
    if english {
      edits = EnglishCaptionCorrection.edits(in: source, terms: terms, titles: titles, overrides: overrides)
    } else {
      edits = MandarinCaptionCorrection.edits(in: source, terms: terms, titles: titles, overrides: overrides)
        .map { .init(range: $0.range, words: [$0.value]) }
    }
    guard !edits.isEmpty else { return glyphs }
    var result = [TimedCharacter]()
    var cursor = 0
    for edit in edits {
      let selection = glyphs[edit.range]
      guard zip(selection, selection.dropFirst()).allSatisfy({ $1.start - $0.end < 0.45 }) else { continue }
      let spans = english ? selection.split { $0.value.isWhitespace } : [selection]
      guard spans.count == edit.words.count, zip(spans, spans.dropFirst()).allSatisfy({
        $1.first!.start - $0.last!.end < 0.45
      }) else { continue }
      result += glyphs[cursor..<edit.range.lowerBound]
      for (part, word) in zip(spans, edit.words) {
        let start = part.first!.start, span = (part.last!.end - start) / Double(word.count)
        for (index, letter) in word.enumerated() {
          let original = part[part.startIndex + index * part.count / word.count]
          result.append(TimedCharacter(value: letter, start: start + Double(index) * span,
            end: start + Double(index + 1) * span, speechStart: original.speechStart ?? part.first?.speechStart))
        }
      }
      cursor = edit.range.upperBound
    }
    result += glyphs[cursor...]
    return result
  }

  private static func frame(_ seconds: Double, _ duration: Int) -> Int {
    Int(bound(seconds * Double(fps), 0, Double(duration)).rounded())
  }

  private static func timeline(_ segments: [RecognizedSpeech], duration: Int, english: Bool) -> [TimedCharacter] {
    var glyphs = [TimedCharacter]()
    let limit = Double(duration) / Double(fps)
    for piece in segments.sorted(by: { $0.start < $1.start })
      where piece.start.isFinite && piece.end.isFinite && piece.end > piece.start
        && piece.start >= 0 && piece.start < limit && !piece.text.isEmpty
    {
      let letters = Array(piece.text.precomposedStringWithCanonicalMapping)
      if let previous = glyphs.last, let next = letters.first, asciiWordCharacter(next),
        asciiWordCharacter(previous.value) || (english && (
          "!?;,%)]”".contains(previous.value)
          || (previous.value == "." && separatesSentences(glyphs, next: next, piece: piece))
        ))
      {
        glyphs.append(TimedCharacter(value: " ", start: previous.end, end: piece.start, speechStart: nil))
      }
      // Speech runs often include a separator. It must not delay the first spoken letter.
      let leading = english ? letters.prefix(while: { $0.isWhitespace }).count : 0
      let span = (min(limit, piece.end) - piece.start) / Double(max(1, letters.count - leading))
      for (index, value) in letters.enumerated() {
        if value.isWhitespace && (glyphs.last?.value.isWhitespace ?? true) { continue }
        let timed = TimedCharacter(
          value: value.isWhitespace ? " " : value,
          start: piece.start + Double(max(0, index - leading)) * span,
          end: piece.start + Double(max(0, index + 1 - leading)) * span,
          speechStart: piece.hasWordTiming ? piece.start : nil)
        if let previous = glyphs.last, !timed.value.isASCII,
          let joined = joinedGrapheme(previous.value, timed.value)
        {
          glyphs[glyphs.count - 1] = TimedCharacter(value: joined, start: previous.start, end: timed.end,
                                                    speechStart: previous.speechStart)
        } else {
          glyphs.append(timed)
        }
      }
    }
    while glyphs.last?.value.isWhitespace == true { glyphs.removeLast() }
    return glyphs
  }

  // Some recognition runs arrive without the separating space. Preserve
  // decimals and spelled-out initials, including U.S., across run boundaries.
  private static func separatesSentences(
    _ glyphs: [TimedCharacter], next: Character, piece: RecognizedSpeech
  ) -> Bool {
    guard glyphs.count >= 2 else { return true }
    let previous = glyphs[glyphs.count - 2].value
    if next.isNumber && previous.isNumber { return false }
    if previous.isUppercase && piece.text.dropFirst().first == "."
      && (glyphs.count == 2 || !glyphs[glyphs.count - 3].value.isLetter) { return false }
    return previous.isLetter || !piece.hasWordTiming || piece.start - glyphs[glyphs.count - 1].end >= 0.08
  }

  private static func asciiWordCharacter(_ c: Character) -> Bool {
    c.isASCII && (c.isLetter || c.isNumber)
  }

  private static func joinedGrapheme(_ lhs: Character, _ rhs: Character) -> Character? {
    let pair = String(lhs) + String(rhs)
    return pair.count == 1 ? pair.first : nil
  }

  private static func boundaries(
    in text: String, glyphs: [TimedCharacter], widths: [Double], language: String, terms: [String]
  ) -> [Boundary] {
    let indexes = Array(text.indices) + [text.endIndex]
    let positions = Dictionary(uniqueKeysWithValues: indexes.enumerated().map { ($0.element, $0.offset) })
    let chinese = language.hasPrefix("zh") || language.hasPrefix("yue")
    let scriptWithoutSpaces = chinese || language.hasPrefix("ja") || language.hasPrefix("ko")
    var blocked = [Bool](repeating: false, count: glyphs.count)
    var fallback = [Bool](repeating: false, count: glyphs.count)
    func protect(_ word: Range<String.Index>, allowOverflowBreak: Bool = false) {
      guard let first = positions[word.lowerBound], let last = positions[word.upperBound], last > first + 1 else { return }
      let interior = (first + 1)..<last
      if allowOverflowBreak && (widths[last] - widths[first] > maximumWidth
        || glyphs[last - 1].end - glyphs[first].start > maximumSeconds)
      {
        for index in interior { fallback[index] = true }
      } else {
        for index in interior { blocked[index] = true }
      }
    }
    let tokenizer = NLTokenizer(unit: .word)
    tokenizer.string = text
    switch language {
    case "zh-CN": tokenizer.setLanguage(.simplifiedChinese)
    case "zh-TW", "yue-HK": tokenizer.setLanguage(.traditionalChinese)
    case "en-US": tokenizer.setLanguage(.english)
    case "ja-JP": tokenizer.setLanguage(.japanese)
    case "ko-KR": tokenizer.setLanguage(.korean)
    default: break
    }
    tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
      protect(range, allowOverflowBreak: scriptWithoutSpaces)
      return true
    }
    let phrases = chinese ? commonPhrases + clauseStarts + terms : terms
    let transcriptScalars = Set(text.unicodeScalars)
    for term in phrases {
      guard let initial = term.unicodeScalars.first else { continue }
      // Case folding leaves Han characters intact, so a missing initial
      // rules out a match without scanning the entire transcript for the term.
      if (0x3400...0x9FFF).contains(initial.value), !transcriptScalars.contains(initial) { continue }
      var search = text.startIndex..<text.endIndex
      while let match = text.range(of: term, options: [.caseInsensitive, .literal], range: search) {
        protect(match)
        search = match.upperBound..<text.endIndex
      }
    }
    let textRange = NSRange(text.startIndex..., in: text)
    let english = language.hasPrefix("en")
    if english {
      for match in englishGroups.matches(in: text, range: textRange) + englishUnits.matches(in: text, range: textRange) {
        guard let range = Range(match.range, in: text), let a = positions[range.lowerBound],
          let b = positions[range.upperBound],
          !(a+1..<b).contains(where: { glyphs[$0].start - glyphs[$0-1].end >= 0.6
            || (glyphs[$0].value.isWhitespace && glyphs[$0].end - glyphs[$0].start >= 0.6) }) else { continue }
        protect(range, allowOverflowBreak: true)
      }
    }
    let quantities = numbersAndUnits.matches(in: text, range: textRange)
      .compactMap { Range($0.range, in: text) }
    for range in quantities { protect(range) }
    var beforeMetric = Set<Int>()
    if chinese {
      for match in CaptionScript.units.matches(in: text, range: textRange) {
        if let range = Range(match.range, in: text) { protect(range, allowOverflowBreak: true) }
      }
      for match in comparisonPhrase.matches(in: text, range: textRange) {
        if let range = Range(match.range, in: text) { protect(range, allowOverflowBreak: true) }
      }
      for (left, right) in zip(quantities, quantities.dropFirst()) {
        guard let end = positions[left.upperBound], let start = positions[right.lowerBound],
          end < start, start - end <= 12 else { continue }
        let link = text[left.upperBound..<right.lowerBound].filter { !$0.isWhitespace }
        if quantityLinks.contains(link) {
          protect(left.lowerBound..<right.upperBound, allowOverflowBreak: true)
        } else if metricChange.firstMatch(in: link, range: NSRange(link.startIndex..., in: link)) != nil,
          let subject = (end..<start).first(where: { !glyphs[$0].value.isWhitespace })
        {
          // A new metric owns the comparison that follows it. Keep the
          // subject with that comparison when choosing where to wrap.
          beforeMetric.insert(subject)
          for index in (subject + 1)...start { fallback[index] = true }
        }
      }
    }
    var result = [Boundary(position: 0, previous: 0, reward: 0, hard: true)]
    var previous = 0
    for i in glyphs.indices.dropFirst() {
      if !glyphs[i - 1].value.isWhitespace { previous = i - 1 }
      let left = glyphs[previous].value
      let right = glyphs[i].value
      if blocked[i] || right.isWhitespace || stops.contains(right) || softStops.contains(right)
        || closers.contains(right) || openers.contains(left) { continue }
      if i == previous + 1, chinese, left == right, !right.isASCII, right.isLetter,
        glyphs[i].start - glyphs[previous].end < 0.18
      { continue }
      var punctuation = previous
      while punctuation > 0, closers.contains(glyphs[punctuation].value) { punctuation -= 1 }
      let mark = glyphs[punctuation].value
      let internalPeriod = mark == "." && punctuation + 1 == i && punctuation > 0
        && asciiWordCharacter(glyphs[punctuation - 1].value) && asciiWordCharacter(right)
      let sentence = stops.contains(mark) && !internalPeriod
      let pause = max(0, glyphs[i].start - glyphs[previous].end)
      if english && i == previous + 1 && !sentence && pause < 1.15 { continue }
      let phraseContinues = chinese && !sentence && !softStops.contains(mark) && pause < 0.6
        && (lastWordNeedsObject.contains(left) || dependentStarts.contains(right)
          || unfinishedPhrases[left]?.contains { text[..<indexes[previous + 1]].hasSuffix($0) } == true)
      let nextClause = chinese && !phraseContinues
        && clausesByInitial[right]?.contains { text[indexes[i]...].hasPrefix($0) } == true
      var englishReward = 0.0
      if english && !sentence && pause < 0.6 && i > previous + 1 {
        let before = String(text[..<indexes[previous + 1]].reversed()
          .prefix(while: { $0.isLetter || $0 == "'" || $0 == "’" }).reversed()).lowercased()
        let after = text[indexes[i]...].prefix(while: { $0.isLetter }).lowercased()
        if incompleteEnglish.contains(before.replacingOccurrences(of: "’", with: "'")) { englishReward -= 5.8 }
        if englishClauses.contains(after) && !softStops.contains(mark) { englishReward += 2.4 }
      }
      let reward = englishReward + (softStops.contains(mark) ? 3.4 : 0)
        + min(pause * 9, 4.5) + (nextClause ? 4.4 : 0)
        + (beforeMetric.contains(i) ? 5.2 : 0)
        - (phraseContinues ? 7.5 : 0)
        - (fallback[i] ? 7.0 : 0)
      result.append(Boundary(position: i, previous: previous, reward: reward, hard: sentence || pause >= 1.15))
    }
    result.append(Boundary(position: glyphs.count, previous: glyphs.count - 1, reward: 0, hard: true))
    return result
  }

  private static func cues(
    in glyphs: [TimedCharacter], boundaries: [Boundary], widths: [Double], english: Bool
  ) -> [Range<Int>] {
    var cost = [Double](repeating: .infinity, count: boundaries.count)
    var prev = [Int](repeating: 0, count: boundaries.count)
    cost[0] = 0
    var sentenceStart = 0
    for i in boundaries.indices.dropFirst() {
      let end = boundaries[i]
      for j in stride(from: i - 1, through: sentenceStart, by: -1) {
        let start = boundaries[j].position
        let units = widths[end.previous + 1] - widths[start]
        let seconds = glyphs[end.previous].end - glyphs[start].start
        if english {
          let count = end.previous + 1 - start
          if j < i - 1 && (count > maximumEnglishCharacters || seconds > 9) { break }
          // Speech sometimes assigns the leading silence to a single word.
          // Discount that excess for scoring only, never shift word times.
          var readingSeconds = seconds
          if seconds > maximumSeconds, j < i - 1 {
            let firstEnd = boundaries[j + 1].previous
            let firstDuration = glyphs[firstEnd].end - glyphs[start].start
            guard firstDuration > 2, firstEnd - start < 12,
              glyphs[start].speechStart != nil, glyphs[firstEnd].speechStart == glyphs[start].speechStart,
              glyphs[boundaries[j + 1].position].speechStart != glyphs[start].speechStart else { continue }
            readingSeconds -= firstDuration - 0.75
            if readingSeconds > maximumSeconds { continue }
          }
          let short = pow(max(0, 1.85 - seconds), 2) * 4 + (count < 12 ? 2 : 0)
          let fast = max(0, Double(count) - 20 * seconds)
          let pace = fast * fast / (100 * max(0.5, seconds))
          let length = pow(max(0, readingSeconds - 3.9), 2) + pow(Double(count - 49) / 32, 2)
          let total = cost[j] + 5.2 + short + pace + length - end.reward
          if total < cost[i] {
            cost[i] = total
            prev[i] = j
          }
          continue
        }
        // Keeping an indivisible word or protected term intact can exceed the limit.
        if j < i - 1 && (units > maximumWidth + 1e-8 || seconds > maximumSeconds) { break }
        let widthPenalty = pow((units - preferredWidth) / (units < preferredWidth ? 11 : 7), 2)
        let timePenalty = pow(max(0, seconds - 3.6) * 1.1, 2)
        let short = units < 6 || seconds < 0.8 ? 4.0 : 0
        let total = cost[j] + widthPenalty + timePenalty + short + 2.5 - end.reward
        if total < cost[i] {
          cost[i] = total
          prev[i] = j
        }
      }
      if end.hard { sentenceStart = i }
    }
    var ranges = [Range<Int>]()
    var i = boundaries.count - 1
    while i > 0 {
      let j = prev[i]
      ranges.append(boundaries[j].position..<boundaries[i].previous + 1)
      i = j
    }
    return ranges.reversed()
  }
}
