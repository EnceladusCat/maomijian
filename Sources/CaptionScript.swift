import Foundation
import NaturalLanguage

/// Project the existing cue boundaries onto the author's words. All offsets
/// used for alignment count letters and digits, never punctuation or spaces.
enum CaptionScript {
  private static func key(_ c: Character) -> Character? {
    guard c.isLetter || c.isNumber else { return nil }
    return c.isASCII ? c.lowercased().first : c
  }

  // Banded edit distance. Store only two rows of costs and one byte of
  // backtracking information per visited cell, including on long recordings.
  private static func align(_ a: [Character], _ b: [Character]) -> [Int]? {
    let n = a.count, m = b.count
    guard n > 0, m > 0, max(n, m) <= 120_000, min(n, m) * 3 >= max(n, m) * 2 else { return nil }
    let radius = min(96, max(n, m)), width = 2 * radius + 1
    func base(_ i: Int) -> Int { i * m / n - radius }
    var path = [UInt8](repeating: 0, count: (n + 1) * width)
    var row = Array(0...radius)
    var previous = 0
    for i in 1...n {
      if i % 256 == 0 && Task.isCancelled { return nil }
      let start = max(0, base(i)), end = min(m, base(i) + width - 1)
      var next = [Int](repeating: n + m, count: end - start + 1)
      for j in start...end {
        let k = j - previous, p = j - start, pos = i * width + j - base(i)
        if j > 0 && k > 0 && k <= row.count {
          next[p] = row[k - 1] + (a[i - 1] == b[j - 1] ? 0 : 1)
        }
        if k < row.count && row[k] + 1 < next[p] {
          next[p] = row[k] + 1
          path[pos] = 1
        }
        if p > 0 && next[p - 1] + 1 < next[p] {
          next[p] = next[p - 1] + 1
          path[pos] = 2
        }
      }
      previous = start
      row = next
    }
    guard row.last! * 3 <= max(n, m) else { return nil }
    var mapping = [Int](repeating: 0, count: n + 1)
    var i = n, j = m, unmatched = 0
    while i > 0 {
      let column = j - base(i)
      guard (0..<width).contains(column) else { return nil }
      unmatched += 1
      switch path[i * width + column] {
      case 2: j -= 1
      case 1: mapping[i] = j; i -= 1
      default:
        guard j > 0 else { return nil }
        mapping[i] = j
        i -= 1
        j -= 1
        if a[i] == b[j] { unmatched = 0 }
      }
      guard unmatched <= 24 else { return nil }
    }
    guard j + unmatched <= 24 else { return nil }
    mapping[n] = m
    return mapping
  }

  static let units = try! NSRegularExpression(pattern:
    #"(?i)(?:[a-z]{3,}\h+AI(?![a-z])|算力|人工智能|血本无归|成本红利|数据中心|技术边界|自研模型|基础模型|最先进)|(?:GPT|Gemini|Opus|Claude|Llama)[\h-]*\d+(?:\.\d+)*(?:\h+(?:Pro|Flash|Neon|Mini|Max))?|[a-z0-9]+(?:[.’'-][a-z0-9]+)*|百分之[零一二三四五六七八九十百点]+|[零一二三四五六七八九十]{1,3}月[零一二三四五六七八九十]{1,3}[号日]|[一二三四五六七八九十百千万]+亿美元"#)

  static func proofread(_ lines: [Clip], script: String) -> [Clip]? {
    guard !lines.isEmpty, script.utf8.count <= 800_000,
      zip(lines, lines.dropFirst()).allSatisfy({ $0.end <= $1.start }) else { return nil }
    let text = script.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    let chars = Array(text)
    let letters = chars.indices.filter { key(chars[$0]) != nil }
    var original = [Character](), ends = [0]
    for line in lines {
      original += line.text.compactMap(key)
      guard original.count > ends.last! else { return nil }
      ends.append(original.count)
    }
    guard let map = align(original, chars.compactMap(key)), letters.count >= lines.count else { return nil }
    let indexes = Array(text.indices) + [text.endIndex]
    let offsets = Dictionary(uniqueKeysWithValues: indexes.enumerated().map { ($1, $0) })
    var blocked = Set<Int>(), words = Set<Int>()
    for match in units.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
      if let range = Range(match.range, in: text), let a = offsets[range.lowerBound], let b = offsets[range.upperBound], a < b {
        blocked.formUnion((a + 1)..<b)
      }
    }
    let tokenizer = NLTokenizer(unit: .word)
    tokenizer.string = text
    tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
      if let position = offsets[range.lowerBound] { words.insert(position) }
      return true
    }
    var result = lines
    var first = 0, cursor = 0
    for i in lines.indices {
      let projected = map[ends[i + 1]]
      var end = letters.count, cut = chars.count
      if i + 1 < lines.count {
        let low = max(first + 1, projected - 8)
        let high = min(letters.count - (lines.count - i - 1), projected + 8)
        guard low <= high else { return nil }
        var best = Int.max
        for k in low...high {
          var p = letters[k]
          guard !blocked.contains(p) else { continue }
          var score = 3 * abs(k - projected) + (words.contains(p) ? 0 : 4)
          while p > 0 && "《「“‘（【(".contains(chars[p - 1]) { p -= 1 }
          if p > 0 && "。？！；，：,.!?;:".contains(chars[p - 1]) { score -= 5 }
          if score < best { best = score; end = k; cut = p }
        }
        guard best < Int.max else { return nil }
      }
      let revised = String(chars[cursor..<cut]).trimmingCharacters(in: .whitespaces)
      guard !revised.isEmpty else { return nil }
      result[i].text = revised
      if let timing = lines[i].alignedCaptionSpeech, revised != lines[i].text {
        // Keep word onsets even when several independent edits invalidate
        // the normal single-edit timing repair.
        let old = lines[i].text
        var position = 0, count = 0, consumed = [0: 0]
        for c in old {
          position += String(c).utf16.count
          if key(c) != nil { count += 1 }
          consumed[position] = count
        }
        var prefixes = [0]
        position = 0
        for c in revised {
          position += String(c).utf16.count
          if key(c) != nil { prefixes.append(position) }
          else { prefixes[prefixes.count - 1] = position }
        }
        var steps = [CaptionSpeechTiming.Step]()
        for step in timing.steps {
          guard let offset = consumed[step.prefix] else { continue }
          let k = min(prefixes.count - 1, max(0, map[ends[i] + offset] - first))
          guard k > 0, prefixes[k] > (steps.last?.prefix ?? 0) else { continue }
          steps.append(.init(frame: step.frame, prefix: prefixes[k]))
        }
        if let last = steps.last {
          steps[steps.count - 1] = .init(frame: last.frame, prefix: position)
          let adjusted = CaptionSpeechTiming(text: revised, steps: steps, trimOffset: timing.trimOffset)
          if adjusted.valid { result[i].captionSpeech = adjusted }
        }
      }
      cursor = cut
      first = end
    }
    return result
  }
}
