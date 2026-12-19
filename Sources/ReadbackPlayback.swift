import AVFoundation
import CoreGraphics
import Foundation

/// AVPlayer can starve the composition when a source is slowed below 0.25×.
/// For continuous playback, reuse the original track's decoded samples while
/// composing each timeline frame at the player clock. Timeline dragging uses
/// the same decoder, retaining a short source window for direction changes.
/// Exact paused seeks still use AVFoundation's composition image.
final class ReadbackPlayback {
  private final class Source {
    let asset: AVURLAsset
    let track: AVAssetTrack
    var reader: AVAssetReader?
    var output: AVAssetReaderTrackOutput?
    private var current: CMSampleBuffer?
    private var next: CMSampleBuffer?
    private var image: Picture?
    private var recent: [CMSampleBuffer] = []
    private var recentBytes = 0
    private(set) var displayedBuffer: CVPixelBuffer?

    init?(_ url: URL) {
      asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
      guard let video = asset.tracks(withMediaType: .video).first else { return nil }
      track = video
    }

    deinit { reader?.cancelReading() }

    private func open(near time: CMTime, lead: CMTime) -> Bool {
      reader?.cancelReading()
      reader = nil
      output = nil
      current = nil
      next = nil
      image = nil
      recent.removeAll()
      recentBytes = 0
      guard let reader = try? AVAssetReader(asset: asset) else { return false }
      let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
      ])
      output.alwaysCopiesSampleData = false
      guard reader.canAdd(output) else { return false }
      reader.add(output)
      let bounds = track.timeRange
      let start = CMTimeMaximum(bounds.start, time - lead)
      reader.timeRange = CMTimeRange(start: start, end: bounds.end)
      guard reader.startReading() else { return false }
      self.reader = reader
      self.output = output
      next = output.copyNextSampleBuffer()
      return true
    }

    private func timestamp(_ sample: CMSampleBuffer) -> CMTime {
      CMSampleBufferGetPresentationTimeStamp(sample)
    }

    private func bytes(of sample: CMSampleBuffer) -> Int {
      guard let pixels = CMSampleBufferGetImageBuffer(sample) else { return 0 }
      return CVPixelBufferGetBytesPerRow(pixels) * CVPixelBufferGetHeight(pixels)
    }

    private func remember(_ sample: CMSampleBuffer) {
      let limit = 16 * 1024 * 1024
      let size = bytes(of: sample)
      guard size > 0, size <= limit else { return }
      while let oldest = recent.first, recentBytes + size > limit || recent.count >= 8 {
        recent.removeFirst()
        recentBytes -= bytes(of: oldest)
      }
      recent.append(sample)
      recentBytes += size
    }

    private func advance(to target: CMTime, scrubbing: Bool) {
      while let upcoming = next, timestamp(upcoming) <= target {
        if scrubbing, let current { remember(current) }
        current = upcoming
        image = nil
        next = output?.copyNextSampleBuffer()
      }
    }

    func picture(
      at time: CMTime, map: SourceMap, size: CGSize, scaler: PreviewScaler, scrubbing: Bool
    ) -> Picture? {
      let bounds = track.timeRange
      let lastTick = CMTime(value: 1, timescale: max(600, track.naturalTimeScale))
      let target = CMTimeMaximum(bounds.start, CMTimeMinimum(bounds.end - lastTick, time))
      if scrubbing, let current, target < timestamp(current),
        let sample = recent.last(where: { timestamp($0) <= target }),
        let buffer = CMSampleBufferGetImageBuffer(sample)
      {
        displayedBuffer = buffer
        let scaled = scaler.scaled(buffer, fitting: size, transform: map.transform)
        return videoPicture(scaled, transform: map.transform, opaque: map.opaque)
      }
      if reader == nil || reader?.status == .failed
        || (current.map { target < timestamp($0) || (target - timestamp($0)).seconds > 1 } ?? false)
      {
        // Start near the target for playback too. At 30 fps a half-second
        // preroll otherwise decodes up to 16 frames before playback can move.
        let lead = CMTime(value: 1, timescale: 8)
        guard open(near: target, lead: lead) else { return nil }
      }
      advance(to: target, scrubbing: scrubbing)
      // Sparse or variable frame-rate media may need a wider initial window.
      if current == nil, open(near: target, lead: CMTime(value: 1, timescale: 2)) {
        advance(to: target, scrubbing: scrubbing)
      }
      guard let current, let buffer = CMSampleBufferGetImageBuffer(current) else { return nil }
      displayedBuffer = buffer
      if let image { return image }
      let scaled = scaler.scaled(buffer, fitting: size, transform: map.transform)
      image = videoPicture(scaled, transform: map.transform, opaque: map.opaque)
      return image
    }
  }

  private var video: AVVideoComposition?
  private var sources = [UUID: Source]()
  private let scaler = PreviewScaler()

  func clear() {
    video = nil
    sources.removeAll()
  }

  func image(_ composition: Composition, at frame: Int, scrubbing: Bool = false) -> CGImage? {
    if video !== composition.video {
      clear()
      video = composition.video
    }
    guard let slice = composition.instruction(at: frame) as? Slice else { return nil }
    sources = sources.filter { slice.sources[$0.key] != nil }
    let painter = slice.painter
    struct Input {
      let clip: Clip
      let map: SourceMap
      let source: Source
    }
    var inputs = [Input]()
    var pictures = [UUID: Picture]()
    for clip in slice.compositedClips where clip.kind == .video {
      if let still = slice.stills[clip.id] {
        guard let image = StillImages.image(still, limit: StillImages.previewLimit) else { return nil }
        pictures[clip.id] = Picture(image: image, still: true)
        continue
      }
      guard let map = slice.sources[clip.id], let id = clip.asset,
        let asset = painter.project.asset(id) else { return nil }
      let url = URL(fileURLWithPath: asset.path)
      guard let source = sources[clip.id] ?? Source(url) else { return nil }
      sources[clip.id] = source
      inputs.append(Input(clip: clip, map: map, source: source))
    }
    func decode(_ input: Input) -> Picture? {
      input.source.picture(at: sourceTime(input.map.sourceFrame(of: input.clip, at: frame)),
        map: input.map, size: painter.size, scaler: scaler, scrubbing: scrubbing)
    }
    if scrubbing && (2...4).contains(inputs.count) {
      // Independent source seeks otherwise add up when the pointer jumps.
      // Wait for every layer so the canvas never shows mismatched timestamps.
      let lock = NSLock()
      var rendered = [UUID: Picture]()
      DispatchQueue.concurrentPerform(iterations: inputs.count) { index in
        let input = inputs[index]
        if let picture = decode(input) {
          lock.withLock { rendered[input.clip.id] = picture }
        }
      }
      guard rendered.count == inputs.count else { return nil }
      pictures.merge(rendered) { _, picture in picture }
    } else {
      for input in inputs {
        guard let picture = decode(input) else { return nil }
        pictures[input.clip.id] = picture
      }
    }
    guard let g = bitmap(Int(painter.size.width), Int(painter.size.height)) else { return nil }
    painter.paint(g, frame: frame, active: slice.compositedClips) { id, size in
      // Match the compositor's scaling when a motion-heavy effect uses the
      // smaller preview canvas. Ordinary frames reuse their decoded pictures.
      guard let picture = pictures[id], size != painter.size,
        let source = sources[id], let map = slice.sources[id],
        let buffer = source.displayedBuffer else { return pictures[id] }
      let sized = scaler.scaled(buffer, fitting: size, transform: map.transform)
      return videoPicture(sized, transform: picture.transform, opaque: picture.opaque)
    }
    if !slice.inlineCaptions.isEmpty { painter.paintCaptions(g, frame: frame, active: slice.inlineCaptions) }
    return g.makeImage()
  }
}
