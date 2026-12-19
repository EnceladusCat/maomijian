import Foundation

struct CaptionSpeechCue: Hashable {
  let span: Range<Int>
  let text: String

  init(_ caption: Clip) {
    span = caption.start..<caption.end
    text = caption.text
  }
}

struct CaptionSpeechHighlight: Equatable {
  var prefix = 0
  var liftedRange: Range<Int>?
  var lift = 0.0
}

struct CaptionSpeechTiming: Codable, Equatable {
  struct Step: Codable, Equatable {
    let frame: Int
    let prefix: Int  // UTF-16 length in the original subtitle text.
  }

  let text: String
  let steps: [Step]
  var trimOffset: Int?

  var valid: Bool {
    guard let first = steps.first, let last = steps.last,
      (0..<maxFrames).contains(first.frame), last.frame < maxFrames,
      first.prefix > 0, last.prefix <= text.utf16.count,
      (-maxFrames...maxFrames).contains(trimOffset ?? 0) else { return false }
    return zip(steps, steps.dropFirst()).allSatisfy {
      $0.frame < $1.frame && $0.prefix < $1.prefix
    }
  }

  func prefix(at localFrame: Int) -> Int {
    stepIndex(at: localFrame + (trimOffset ?? 0)).map { steps[$0].prefix } ?? 0
  }

  func highlight(at localFrame: Int, duration: Int) -> CaptionSpeechHighlight {
    let shift = trimOffset ?? 0
    let frame = localFrame + shift
    guard let index = stepIndex(at: frame) else { return CaptionSpeechHighlight() }
    let step = steps[index]
    var highlight = CaptionSpeechHighlight(prefix: step.prefix)
    let next = index + 1 < steps.count ? steps[index + 1].frame : duration + shift
    let length = min(9, min(next, duration + shift) - step.frame)
    let elapsed = frame - step.frame
    guard elapsed < length else { return highlight }
    let ramp = min(3, (length + 1) / 2)
    let fraction = Double(min(elapsed + 1, length - elapsed, ramp)) / Double(ramp)
    highlight.liftedRange = (index == 0 ? 0 : steps[index - 1].prefix)..<step.prefix
    highlight.lift = fraction * fraction * (3 - 2 * fraction)
    return highlight
  }

  private func stepIndex(at frame: Int) -> Int? {
    var lower = 0, upper = steps.count
    while lower < upper {
      let mid = (lower + upper) / 2
      if steps[mid].frame <= frame { lower = mid + 1 } else { upper = mid }
    }
    return lower == 0 ? nil : lower - 1
  }

  // Keep the original reading phase when the clip's left edge is trimmed.
  mutating func trim(by frames: Int) {
    let next = bound((trimOffset ?? 0) + frames, -maxFrames, maxFrames)
    trimOffset = next == 0 ? nil : next
  }

  func revising(_ updated: String) -> Self? {
    let before = Array(text), after = Array(updated)
    let leading = zip(before, after).prefix(while: { $0 == $1 }).count
    let trailing = zip(before.dropFirst(leading).reversed(), after.dropFirst(leading).reversed())
      .prefix(while: { $0 == $1 }).count
    // Keep an anchored correction with the time of the recognized text it replaced.
    guard !after.isEmpty, (leading + trailing) * 2 >= before.count else { return nil }
    let oldEnd = before.count - trailing, newEnd = after.count - trailing
    func offsets(_ characters: [Character]) -> [Int] {
      characters.reduce(into: [0]) { $0.append($0.last! + String($1).utf16.count) }
    }
    let oldPositions = Dictionary(uniqueKeysWithValues: offsets(before).enumerated().map { ($0.element, $0.offset) })
    let newPositions = offsets(after)
    var revised = [Step]()
    for step in steps {
      guard let index = oldPositions[step.prefix] else { return nil }
      let destination: Int
      if index <= leading || newEnd == oldEnd { destination = index }
      else if index <= oldEnd { destination = newEnd }
      else { destination = index + newEnd - oldEnd }
      let prefix = newPositions[destination]
      if prefix > (revised.last?.prefix ?? 0) { revised.append(Step(frame: step.frame, prefix: prefix)) }
    }
    return revised.isEmpty ? nil : Self(text: updated, steps: revised, trimOffset: trimOffset)
  }

  func appending(_ next: Self, firstLength: Int, nextStart: Int, text joined: String) -> Self? {
    let prefixShift = joined.utf16.count - next.text.utf16.count
    guard joined.hasPrefix(text), joined.hasSuffix(next.text) else { return nil }
    var combined = [Step]()
    func append(_ timing: Self, shift: Int, prefix: Int, limit: Int) {
      for step in timing.steps {
        let frame = max(0, step.frame - (timing.trimOffset ?? 0))
        guard frame < limit else { break }
        let entry = Step(frame: shift + frame, prefix: prefix + step.prefix)
        if combined.last?.frame == entry.frame { combined[combined.count - 1] = entry }
        else { combined.append(entry) }
      }
    }
    append(self, shift: 0, prefix: 0, limit: firstLength)
    append(next, shift: nextStart, prefix: prefixShift, limit: maxFrames - nextStart)
    return combined.isEmpty ? nil : Self(text: joined, steps: combined)
  }
}

extension Clip {
  var alignedCaptionSpeech: CaptionSpeechTiming? {
    guard kind == .caption, let captionSpeech, captionSpeech.text.utf16.elementsEqual(text.utf16) else { return nil }
    return captionSpeech
  }

  func spokenPrefix(at localFrame: Int) -> Int {
    alignedCaptionSpeech?.prefix(at: localFrame) ?? 0
  }

  func captionHighlight(at localFrame: Int, style: CaptionStyle?) -> CaptionSpeechHighlight {
    guard let style, style.highlightsSpeech else { return CaptionSpeechHighlight() }
    if style.liftsSpokenWord, let timing = alignedCaptionSpeech {
      return timing.highlight(at: localFrame, duration: length)
    }
    return CaptionSpeechHighlight(prefix: spokenPrefix(at: localFrame))
  }
}
