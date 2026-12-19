import Foundation

/// Only automatic English generation uses these replacements. Keep the original
/// time span for each word, including both halves of a joined name.
enum EnglishCaptionCorrection {
  struct Edit {
    let range: Range<Int>  // Character offsets, not UTF-16
    let words: [String]
  }

  private static let candidates = try! NSRegularExpression(
    pattern: #"(?i)\b(?:opening (?:eye|i)|open ai|chat gpt|deep mind|[a-z]+|[0-9]+ x)\b"#)
  private static let uncertain = try! NSRegularExpression(
    pattern: #"(?i)\b(?:open(?:ing (?:eye|i)| ai)|clawed|astro|gpd (?=\d)|\d{2} (?=astra\b))\b"#)

  static func needsReview(_ text: String) -> Bool {
    uncertain.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
  }

  static func edits(in text: String, terms: [String], titles: [String], overrides: [String]) -> [Edit] {
    let tokens = text.split { !$0.isLetter && !$0.isNumber }
    var counts = [String: Int]()
    var names = [String: String]()
    // Learn distinctive casing (e.g. MacBook), never infer spelling from
    // ordinary sentence-initial capitals or a title alone.
    for token in tokens {
      let word = String(token)
      counts[word, default: 0] += 1
      if counts[word] == 2, distinctive(word) { names[word.lowercased()] = word }
    }
    for word in titles.joined(separator: " ").split(whereSeparator: { !$0.isLetter }).map(String.init)
      where distinctive(word) { names[word.lowercased()] = word }
    for term in terms where distinctive(term) { names[term.lowercased()] = term }
    let lower = text.lowercased()
    let explicitOpenAI = names["openai"] != nil || counts["OpenAI"] != nil
    let technology = explicitOpenAI || EnglishChineseCaptions.detectsTechnology([text] + titles + terms)
    let openAI = explicitOpenAI || (technology && lower.contains("open ai"))
    let anthropic = lower.contains("anthropic")
    let astra = technology && (counts["Astra", default: 0] >= 2 || terms.contains("Astra"))
    let blocked = Set(overrides.flatMap { $0.lowercased().split(separator: " ").map(String.init) })
    let preferred = Set(terms.map { $0.lowercased() })
    guard technology || !names.isEmpty || lower.contains(" x ") else { return [] }
    let characters = Array(text)
    var offsets = [Int](repeating: -1, count: text.utf16.count + 1)
    var offset = 0
    for (i, c) in characters.enumerated() {
      offsets[offset] = i
      offset += c.utf16.count
    }
    offsets[offset] = characters.count
    var edits = [Edit]()
    candidates.enumerateMatches(in: text, range: NSRange(text.startIndex..., in: text)) { match, _, _ in
      guard let match else { return }
      let a = offsets[match.range.location], b = offsets[NSMaxRange(match.range)]
      guard a >= 0, b > a else { return }
      let original = String(characters[a..<b])
      let key = original.lowercased()
      let words = key.split(separator: " ").map(String.init)
      guard !words.contains(where: blocked.contains),
        !preferred.contains(key) || names[key] != nil else { return }
      var replacement: [String]?
      switch key {
      case "open ai" where openAI: replacement = ["Open", "AI"]
      case "opening i", "opening eye":
        let after = String(characters[b..<min(b + 16, characters.count)]).lowercased()
        if openAI && [" is ", " was ", " still ", " has ", " model", "'s ", "’s "].contains(where: after.hasPrefix) {
          replacement = ["Open", "AI"]
        }
      case "chat gpt" where technology: replacement = ["Chat", "GPT"]
      case "deep mind" where technology && names["deepmind"] != nil: replacement = ["Deep", "Mind"]
      case "clawed" where technology:
        let before = String(characters[max(0, a - 18)..<a]).lowercased()
        let after = String(characters[b..<min(b + 24, characters.count)]).lowercased()
        if after.hasPrefix(" code ") || after.hasPrefix(" sonnet") || after.hasPrefix(" opus")
          || (before.hasSuffix("for ") && after.hasPrefix(" and ") && anthropic) {
          replacement = ["Claude"]
        }
      case "astro" where astra:
        let before = String(characters[max(0, a - 18)..<a]).lowercased()
        let after = String(characters[b..<min(b + 28, characters.count)]).lowercased()
        if before.dropLast().last?.isNumber == true
          || [" said ", " tapped out", " scored", " model", " was willing", " generated", " outperformed"].contains(where: after.hasPrefix) {
          replacement = ["Astra"]
        }
      case "anthropic" where technology && counts["Anthropic"] != nil: replacement = ["Anthropic"]
      default:
        if let name = names[key] { replacement = [name] }
        else if words.count == 2, words[1] == "x", words[0].allSatisfy(\.isNumber) {
          let after = String(characters[b..<min(b + 16, characters.count)]).lowercased()
          if [" the ", " faster", " slower", " more", " as ", " speed"].contains(where: after.hasPrefix) {
            replacement = [words[0], "x"]
          }
        }
      }
      if let replacement, replacement.joined() != original {
        edits.append(Edit(range: a..<b, words: replacement))
      }
    }
    return edits
  }

  private static func distinctive(_ word: String) -> Bool {
    word.count >= 4 && word.allSatisfy { $0.isASCII && $0.isLetter }
      && word.contains(where: \.isLowercase) && word.dropFirst().contains(where: \.isUppercase)
  }
}
