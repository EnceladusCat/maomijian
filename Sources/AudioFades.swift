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
}
