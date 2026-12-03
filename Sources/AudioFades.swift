import AVFoundation

struct AudioFades {
  let start: Int
  let end: Int
  let fadeIn: Double
  let fadeOut: Double

  init(_ clip: Clip) {
    start = clip.start
    end = clip.end
    let entry = Double(clip.audioFadeInFrames ?? 0)
    let exit = Double(clip.audioFadeOutFrames ?? 0)
    let fit = entry + exit > Double(clip.length) ? Double(clip.length) / (entry + exit) : 1
    fadeIn = entry * fit
    fadeOut = exit * fit
  }

  // Audio continues through subframe samples, up to the end of the last frame.
  func gain(at frame: Double) -> Double {
    guard Double(start) <= frame, frame <= Double(end) else { return 0 }
    let up = fadeIn == 0 ? 1 : (frame - Double(start)) / fadeIn
    let down = fadeOut == 0 ? 1 : (Double(end) - frame) / fadeOut
    return bound(min(up, down), 0, 1)
  }

  func apply(volume: Float, to mix: AVMutableAudioMixInputParameters) {
    let first = time(start)
    let last = time(end)
    let entryEnd = sourceTime(Double(start) + fadeIn)
    let exitStart = sourceTime(max(Double(start) + fadeIn, Double(end) - fadeOut))
    if entryEnd > first {
      mix.setVolumeRamp(fromStartVolume: 0, toEndVolume: volume,
                        timeRange: CMTimeRange(start: first, end: entryEnd))
    } else if exitStart > first {
      mix.setVolume(volume, at: first)
    }
    if exitStart < last {
      mix.setVolumeRamp(fromStartVolume: volume, toEndVolume: 0,
                        timeRange: CMTimeRange(start: exitStart, end: last))
    }
  }

  func applyLoopLap(
    volume: Double, to mix: AVMutableAudioMixInputParameters, visible: Range<Double>,
    lapStart: Double, lapEnd: Double, overlap: Double, hasPrevious: Bool, precedingGap: CMTime?
  ) {
    let tailStart = lapEnd - overlap
    // Four ramps approximate the equal-power curve within 0.17 dB and limit
    // the number of automation points on long timelines.
    let steps = 4
    var points = [visible.lowerBound, visible.upperBound]
    points += [Double(start) + fadeIn, Double(end) - fadeOut].filter { visible.contains($0) }
    let curveStarts = hasPrevious ? [lapStart, tailStart] : [tailStart]
    for curveStart in curveStarts {
      for index in 0...steps {
        let frame = curveStart + overlap * Double(index) / Double(steps)
        if visible.contains(frame) { points.append(frame) }
      }
    }
    func level(at frame: Double) -> Float {
      let head = hasPrevious ? bound((frame - lapStart) / overlap, 0, 1) : 1
      let tail = bound((lapEnd - frame) / overlap, 0, 1)
      return Float(volume * gain(at: frame) * sin(min(head, tail) * .pi / 2))
    }
    // Prime the gain during silence so the first sample starts at the curve's
    // level instead of slewing down from AVFoundation's default volume.
    if let precedingGap {
      mix.setVolume(level(at: visible.lowerBound), at: precedingGap)
    }
    let sorted = points.sorted()
    for (a, b) in zip(sorted, sorted.dropFirst()) {
      let first = sourceTime(a)
      let last = sourceTime(b)
      guard last > first else { continue }
      mix.setVolumeRamp(fromStartVolume: level(at: a), toEndVolume: level(at: b),
                        timeRange: CMTimeRange(start: first, end: last))
    }
  }
}
