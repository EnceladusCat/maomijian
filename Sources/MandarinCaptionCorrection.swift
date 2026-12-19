import Foundation

/// Confusable names in mixed Mandarin/English dictation. Never run on an
/// imported subtitle or on authored text. A user glossary takes precedence.
enum MandarinCaptionCorrection {
  struct Edit {
    let range: Range<Int>
    let value: String
  }

  private static let words = try! NSRegularExpression(pattern: #"[A-Za-z]{4,}"#)
  private static let names = ["Microsoft", "OpenAI", "Anthropic", "Copilot", "ChatGPT", "DeepSeek",
    "Google", "Amazon", "Gemini", "Nvidia", "DeepMind", "Qualcomm", "Broadcom", "ByteDance"]
  private static let phrases: [(NSRegularExpression, String)] = [
    (#"(?<=卖)蒜粒(?=做平台|和芯片|给|的|[，。])|蒜力(?=资源|需求|成本|平台|集群)"#, "算力"),
    (#"自言(?=模型|芯片|技术|系统)"#, "自研"),
    (#"收订月费"#, "收订阅费"),
    (#"意价权"#, "议价权"),
    (#"护成河"#, "护城河"),
    (#"(?<=接)\h*APR(?=吗|接口|的|[，。])"#, "API"),
    (#"(?<![a-z])(?:open\s*ai|openlair?)(?![a-z])"#, "OpenAI"),
    (#"(?<![a-z])(?:an|en|in)(?:thr?|f)l?op(?:ic|it|ik|e)(?![a-z])"#, "Anthropic"),
    (#"(?<![a-z])cop[iay]l(?:ot|at|et|on|ate)(?![a-z])"#, "Copilot"),
    (#"(?<![a-z])麦克\s*so[fct]{2,3}(?![a-z])"#, "Microsoft"),
    (#"(?<![a-z])cloude(?=了|模型|代码|的|和|提供|[，。])"#, "Claude"),
    (#"(?<![a-z])(?:clove|clout)(?=都?接进|提供的|落后|模型|代码)"#, "Claude"),
    (#"(?<![a-z])gpt\s*(?=\d)"#, "GPT-"),
    (#"(?<![a-z])opus\s*(?=\d)"#, "Opus "),
  ].map { (try! NSRegularExpression(pattern: $0.0, options: .caseInsensitive), $0.1) }

  // Private builds can bundle local proper names without putting a creator's
  // vocabulary into the public app. Require corroboration across the transcript.
  private static let localNames: [String:[String]] = {
    guard let url = Bundle.main.url(forResource: "CaptionNames", withExtension: "json"),
      let data = try? Data(contentsOf: url) else { return [:] }
    return (try? JSONDecoder().decode([String:[String]].self, from: data)) ?? [:]
  }()

  // Bounded Levenshtein for short Latin names. Avoid correcting arbitrary
  // dictionary words using a distant or ambiguous nearest neighbour.
  private static func distance(_ a: [UInt8], _ b: [UInt8], limit: Int) -> Int {
    guard abs(a.count - b.count) <= limit else { return limit + 1 }
    var row = Array(0...b.count)
    for (i,c) in a.enumerated() {
      var next = [i + 1]
      for (j,d) in b.enumerated() {
        next.append(min(next[j] + 1, row[j + 1] + 1, row[j] + (c == d ? 0 : 1)))
      }
      if next.min()! > limit { return limit + 1 }
      row = next
    }
    return row[b.count]
  }

  static func edits(in text: String, terms: [String], titles: [String], overrides: [String]) -> [Edit] {
    let context = ([text] + titles + terms).joined(separator: " ").lowercased()
    let signals = ["人工智能", "大模型", "模型", "算力", "数据中心", "芯片", "openai", "gpt", "微软", "microsoft", "英伟达"]
    let tech = signals.filter(context.contains).count >= 2
    let custom = terms.filter { (4...32).contains($0.count) && $0.allSatisfy { $0.isASCII && $0.isLetter } }
    guard tech || !custom.isEmpty || !localNames.isEmpty else { return [] }
    let indices = Array(text.indices) + [text.endIndex]
    let positions = Dictionary(uniqueKeysWithValues: indices.enumerated().map { ($1,$0) })
    let range = NSRange(text.startIndex..., in: text)
    var locked = IndexSet(), edits = [Edit]()
    for literal in overrides + terms where !literal.isEmpty {
      var remainder = text.startIndex..<text.endIndex
      while let r = text.range(of: literal, options: [.caseInsensitive,.literal], range: remainder) {
        guard let a = positions[r.lowerBound], let b = positions[r.upperBound], a < b else { break }
        locked.insert(integersIn: a..<b)
        remainder = r.upperBound..<text.endIndex
      }
    }
    func record(_ r: Range<String.Index>, _ value: String) {
      guard let a = positions[r.lowerBound], let b = positions[r.upperBound], a < b,
        !locked.intersects(integersIn: a..<b), text[r] != value else { return }
      locked.insert(integersIn: a..<b)
      edits.append(Edit(range: a..<b, value: value))
    }
    for (name, aliases) in localNames where !name.isEmpty {
      let heard = aliases.filter { !$0.isEmpty && context.contains($0.lowercased()) }
      guard heard.count >= 2 || context.contains(name.lowercased()) else { continue }
      for alias in heard {
        let pattern = "(?<![a-z])" + NSRegularExpression.escapedPattern(for: alias) + "(?![a-z])"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { continue }
        for match in regex.matches(in: text, range: range) {
          if let r = Range(match.range, in: text) { record(r, name) }
        }
      }
    }
    if tech {
      if context.contains("microsoft") || context.contains("微软") {
        let azure = try! NSRegularExpression(pattern: #"(?i)(?<=通过|跟|部署在)\h*as(?=使用|部署|少盖|云|服务|平台)"#)
        for match in azure.matches(in: text, range: range) {
          if let r = Range(match.range, in: text) { record(r, "Azure") }
        }
      }
      for (pattern, replacement) in phrases {
        for match in pattern.matches(in: text, range: range) {
          if let r = Range(match.range, in: text) { record(r, replacement) }
        }
      }
    }
    var dictionary = [String:String]()
    for name in (tech ? names : []) + custom { dictionary[name.lowercased()] = name }
    let candidates = dictionary.keys.filter { key in
      key.count >= 6 && (context.contains(key) || ["anthropic", "copilot", "openai", "microsoft"].contains(key))
    }
    var memo = [String:String]()
    for match in words.matches(in: text, range: range) {
      guard match.range.length <= 32, let r = Range(match.range, in: text) else { continue }
      let key = text[r].lowercased()
      if let exact = dictionary[key] { record(r, exact); continue }
      guard key.count >= 5 else { continue }
      if memo[key] == nil {
        var closest = "", best = 3
        for word in candidates where word.prefix(2) == key.prefix(2) {
          let limit = word.count >= 9 && (context.contains(word) || custom.contains(dictionary[word]!)) ? 2 : 1
          let d = distance(Array(key.utf8), Array(word.utf8), limit: limit)
          guard d <= limit, d <= best else { continue }
          closest = d < best ? dictionary[word]! : ""
          best = d
        }
        memo[key] = closest
      }
      if let name = memo[key], !name.isEmpty { record(r, name) }
    }
    return edits.sorted { $0.range.lowerBound < $1.range.lowerBound }
  }
}
