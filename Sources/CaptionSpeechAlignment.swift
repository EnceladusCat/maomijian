import Foundation
import NaturalLanguage

enum CaptionSpeechAlignment {
  private struct Sound {
    let letter: String
    let start: Double, end: Double
  }

  static func align(_ captions: [Clip], speech: [RecognizedSpeech], offset: Int) -> [Clip] {
    let folder = LetterFolder()
    let timed = speech.filter { $0.hasWordTiming && $0.start.isFinite && $0.end.isFinite && $0.start < $0.end }
    let voice: [Sound] = timed.sorted { $0.start < $1.start }.flatMap { run in
      return folder.letters(in: run.text).map {
        Sound(letter: $0, start: Double(offset) + run.start * Double(fps),
              end: Double(offset) + run.end * Double(fps))
      }
    }
    let tokenizer = NLTokenizer(unit: .word)
    return captions.compactMap { clip in
      guard !Task.isCancelled else { return nil }
      let start = Double(clip.start), end = Double(clip.end)
      let context = voice[lowerBound(voice, start - 0.4 * Double(fps))..<lowerBound(voice, end + 0.4 * Double(fps))]
      guard let timing = align(clip, voice: context, tokenizer: tokenizer, folder: folder) else { return nil }
      var result = clip
      result.captionSpeech = timing
      return result
    }
  }

  // Recheck each result independently. A stale or malformed cue must not
  // invalidate the rest of the batch or overwrite an earlier good alignment.
  static func updates(for clips: [Clip], from aligned: [Clip]) -> [UUID: CaptionSpeechTiming] {
    let matches = Dictionary(uniqueKeysWithValues: aligned.map { ($0.id, $0) })
    var updates = [UUID: CaptionSpeechTiming]()
    for clip in clips where clip.kind == .caption {
      guard let match = matches[clip.id], clip.start == match.start, clip.length == match.length,
        let timing = match.alignedCaptionSpeech, timing.valid,
        timing.text.utf16.elementsEqual(clip.text.utf16) else { continue }
      updates[clip.id] = timing
    }
    return updates
  }

  // Share the same normalization across the recognition and caption passes.
  // Cache only single scalars so composed and decomposed input never alias.
  private final class LetterFolder {
    private var folded = [Unicode.Scalar: String]()

    func letters(in text: some StringProtocol) -> [String] {
      text.compactMap { letter in
        guard letter.isLetter || letter.isNumber else { return nil }
        let scalars = letter.unicodeScalars
        let key = scalars.count == 1 ? scalars.first : nil
        if let key, let value = folded[key] { return value }
        let value = String(letter).folding(
          options: [.caseInsensitive, .widthInsensitive, .diacriticInsensitive], locale: nil)
        if let key { folded[key] = value }
        return value
      }
    }
  }

  private static func lowerBound(_ voice: [Sound], _ frame: Double) -> Int {
    var low = 0, high = voice.count
    while low < high {
      let mid = (low + high) / 2
      if voice[mid].start < frame { low = mid + 1 } else { high = mid }
    }
    return low
  }

  private static func align(
    _ clip: Clip, voice: ArraySlice<Sound>, tokenizer: NLTokenizer, folder: LetterFolder
  ) -> CaptionSpeechTiming? {
    guard !voice.isEmpty, voice.count < 1500 else { return nil }
    let heard = Array(voice)
    func overlapsCue(_ sound: Sound) -> Bool {
      sound.start < Double(clip.end) && sound.end > Double(clip.start)
    }
    guard let firstSound = heard.firstIndex(where: overlapsCue),
      let lastSound = heard.lastIndex(where: overlapsCue) else { return nil }
    let text = clip.text
    tokenizer.string = text
    var target = [String]()
    var words = [(first: Int, prefix: Int)]()
    var consumed = text.startIndex
    tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
      // NLTokenizer can emit "15.3" followed by the nested "3". Reusing
      // that suffix duplicates both the match target and the UTF-16 endpoint.
      let start = max(consumed, range.lowerBound)
      guard start < range.upperBound else { return true }
      consumed = range.upperBound
      let word = folder.letters(in: text[start..<consumed])
      if !word.isEmpty {
        words.append((target.count, range.upperBound.utf16Offset(in: text)))
        target += word
      }
      return true
    }
    guard !target.isEmpty, target.count <= 200_000 / (voice.count + 1) else { return nil }
    let count = heard.count + 1
    // Allow extra audio at either end of the window. Internally, prefer
    // continuous matches near the subtitle's authored time.
    var scores = [Double](repeating: 0, count: (target.count + 1) * count)
    var path = [UInt8](repeating: 0, count: scores.count)
    for i in 1...target.count {
      let row = i * count
      scores[row] = -Double(i) * 0.7
      path[row] = 1
      let expected = Double(clip.start) + (Double(i) - 0.5) * Double(clip.length) / Double(target.count)
      for j in 1...heard.count {
        let index = row + j
        let omit = scores[index - count] - 0.7
        let skip = scores[index - 1] - 0.28
        var best = max(omit, skip)
        path[index] = omit >= skip ? 1 : 2
        let sound = heard[j - 1]
        if target[i - 1] == sound.letter {
          let distance = abs(sound.start - expected) / Double(clip.length)
          let match = scores[index - count - 1] + 2.5 - min(1.6, distance * 1.5)
          if match > best { best = match; path[index] = 3 }
        }
        scores[index] = best
      }
    }
    var i = target.count
    let lastRow = i * count
    var j = (0..<count).max { scores[lastRow + $0] < scores[lastRow + $1] } ?? 0
    var matches = [(index: Int, sound: Int)]()
    var withinCue = 0
    while i > 0 {
      switch path[i * count + j] {
      case 3:
        matches.append((i - 1, j - 1))
        if overlapsCue(heard[j - 1]) { withinCue += 1 }
        i -= 1
        j -= 1
      case 2: j -= 1
      default: i -= 1
      }
    }
    guard withinCue * 5 >= target.count * 3 else { return nil }
    let ordered = Array(matches.reversed())
    let anchors = [(-1, min(firstSound, ordered[0].sound) - 1)] + ordered
      + [(target.count, max(lastSound, ordered.last!.sound) + 1)]
    var cursor = 0
    var steps = [CaptionSpeechTiming.Step]()
    for (index, word) in words.enumerated() {
      while anchors[cursor + 1].0 <= word.first { cursor += 1 }
      let (left, previous) = anchors[cursor]
      let (right, following) = anchors[cursor + 1]
      let wordEnd = index + 1 < words.count ? words[index + 1].first : target.count
      let time: Double
      if left == word.first {
        time = heard[previous].start
      } else if right < wordEnd {
        time = heard[following].start
      } else if previous + 1 < following {
        let relative = Double(word.first - left - 1) / Double(right - left - 1)
        let heardIndex = previous + 1 + Int(relative * Double(following - previous - 1))
        time = heard[min(following - 1, heardIndex)].start
      } else {
        let from = left >= 0 ? heard[previous].start : heard[firstSound].start
        let to = right < target.count ? heard[following].start : heard[lastSound].end
        time = from + (to - from) * Double(word.first - left) / Double(right - left)
      }
      let local = bound(time - Double(clip.start), 0, Double(clip.length - 1))
      let frame = max(steps.last?.frame ?? 0, Int(local.rounded()))
      let prefix = index == words.count - 1 ? text.utf16.count : word.prefix
      let step = CaptionSpeechTiming.Step(frame: frame, prefix: prefix)
      if steps.last?.frame == frame { steps[steps.count - 1] = step }
      else { steps.append(step) }
    }
    return CaptionSpeechTiming(text: text, steps: steps)
  }
}
