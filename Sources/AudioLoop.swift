import Foundation

struct AudioLoop: Codable, Equatable {
  let start: Double
  let span: Double
  var crossfadeSpan: Double?
  var continues: Bool?
  var end: Double { start + span }
  var overlap: Double { crossfadeSpan ?? 0 }
  var period: Double { span - overlap }

  func containsSource(_ frame: Double, through assetEnd: Double) -> Bool {
    start.isFinite && span.isFinite && start >= 0 && span >= 0.0001
      && (0...span / 2).contains(overlap)
      && end <= assetEnd + 1e-7 && start <= frame && frame < start + period
  }

  func wrap(_ frame: Double) -> Double {
    let offset = (frame - start).truncatingRemainder(dividingBy: period)
    if offset == 0 { return start }
    let wrapped = start + (offset < 0 ? offset + period : offset)
    return wrapped >= start + period ? start : wrapped
  }

  func hasOverlap(in clip: Clip) -> Bool {
    overlap > 0 && ((continues == true && clip.sourceIn - start < overlap)
      || clip.sourceLength > period - (clip.sourceIn - start))
  }
}

extension Clip {
  var requiredSourceEnd: Double { audioLoop?.end ?? sourceEnd }
  var loopCrossfadeSeconds: Double { (audioLoop?.overlap ?? 0) / effectiveRate / Double(fps) }

  mutating func setLoopCrossfade(seconds: Double) {
    guard var loop = audioLoop else { return }
    let amount = bound(seconds * Double(fps) * effectiveRate, 0, loop.span / 2)
    guard amount != loop.overlap else { return }
    loop.crossfadeSpan = amount > 0 ? amount : nil
    let position = sourceIn
    let span = sourceLength
    if position >= loop.start + loop.period { loop.continues = true }
    audioLoop = loop
    let first = loop.wrap(position)
    setSource(first, first + span)
  }

  mutating func setAudioLoop(_ enabled: Bool) {
    guard kind == .audio else { return }
    if enabled {
      if audioLoop == nil { audioLoop = AudioLoop(start: sourceIn, span: sourceLength) }
    } else if let loop = audioLoop {
      let first = sourceIn
      let rate = effectiveRate
      let span = min(sourceLength, loop.end - first)
      length = min(length, max(1, Int(floor(span / rate + 1e-8))))
      audioLoop = nil
      setSource(first, first + min(span, Double(length) * rate))
    }
  }

  mutating func trimSource(from original: Clip) {
    let first = original.sourceFrame(at: start)
    let last = original.sourceFrame(at: end)
    if var loop = original.audioLoop {
      if first < loop.start || first >= loop.start + loop.period { loop.continues = true }
      audioLoop = loop
      let wrapped = loop.wrap(first)
      setSource(wrapped, wrapped + (last - first))
    } else {
      setSource(first, last)
    }
  }
}

extension AudioWaveform {
  func peak(for clip: Clip, from lower: Double, to upper: Double) -> Double {
    let first = clip.sourceIn + lower * clip.effectiveRate
    let span = (upper - lower) * clip.effectiveRate
    guard span > 0 else { return 0 }
    guard let loop = clip.audioLoop else { return peak(from: first, to: first + span) }
    if span >= loop.period { return peak(from: loop.start, to: loop.end) }
    let start = loop.wrap(first)
    let end = start + span
    let boundary = loop.start + loop.period
    func lap(_ a: Double, _ b: Double, withTail: Bool) -> Double {
      let head = peak(from: a, to: b)
      let tailEnd = min(b, loop.start + loop.overlap)
      guard withTail, tailEnd > a else { return head }
      return max(head, peak(from: a + loop.period, to: tailEnd + loop.period))
    }
    let head = lap(start, min(end, boundary),
                   withTail: loop.continues == true || first < loop.start || first >= boundary)
    return end <= boundary ? head : max(head, lap(loop.start, loop.start + end - boundary, withTail: true))
  }
}
