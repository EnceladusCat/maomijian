import AVFoundation
import Foundation
import VideoToolbox

enum ExportCodec: String, CaseIterable, Codable {
  case h264 = "H.264"
  case hevc = "HEVC (H.265)"
  var format: AVVideoCodecType { self == .hevc ? .hevc : .h264 }
}
enum ExportQuality: String, CaseIterable, Codable {
  case balanced = "均衡"
  case screen = "录屏压缩"
  case high = "高质量"
  case near = "近无损"

  static func available(for codec: ExportCodec) -> [Self] {
    #if arch(arm64)
    if codec == .hevc { return allCases }
    #endif
    return [.balanced, .high, .near]
  }
}
struct ExportSettings: Equatable, Codable {
  var short = 1080
  var codec = ExportCodec.hevc
  var quality = ExportQuality.balanced
  var customMbps: Double?
  static let bitrateRange = 0.5...120.0
  static let audioBitrate = 256_000
  var screenCompression: Bool { quality == .screen && codec == .hevc && customMbps == nil }
  var keyframeInterval: Int { (screenCompression ? 6 : 2) * fps }
  // Give rate control a second GOP to settle. Screen mode already uses long GOPs.
  private var sampleLength: Int { keyframeInterval * (screenCompression ? 1 : 2) }
  var fullSampleLimit: Int { 3 * sampleLength }

  func sampleRanges(frames: Int) -> [Range<Int>] {
    guard frames > 0 else { return [] }
    if frames <= fullSampleLimit { return [0..<frames] }
    let count = frames >= 120 * fps ? 5 : 3
    return (0..<count).map { index in
      let start = (frames * (2 * index + 1) / count - sampleLength) / 2
      return start..<(start + sampleLength)
    }
  }

  func videoMbps(canvas: Canvas) -> Double {
    if let customMbps {
      return bound(customMbps, Self.bitrateRange.lowerBound, Self.bitrateRange.upperBound)
    }
    let bitsPerPixel: Double
    switch quality {
    case .balanced: return 2
    case .high: return 6
    case .screen: bitsPerPixel = 0.12
    case .near: bitsPerPixel = 0.76
    }
    let size = canvas.size(short)
    let efficiency = codec == .hevc ? 0.78 : 1.0
    let target = size.width * size.height * Double(fps) * bitsPerPixel * efficiency
    return max(0.5, (target / 100_000).rounded() / 10)
  }
  // The writer mixes overlapping sources to a single AAC track.
  func audioBytes(for project: Project, span: Range<Int>? = nil) -> Int64 {
    let audible = Set(project.assets.filter(\.audio).map(\.id))
    guard !audible.isEmpty else { return 0 }
    var end = span?.lowerBound ?? 0, frames = 0
    for clip in project.clips.sorted(by: { $0.start < $1.start }) where clip.kind.isMedia && clip.volume > 0 {
      guard let id = clip.asset, audible.contains(id) else { continue }
      frames += max(0, min(clip.end, span?.upperBound ?? clip.end) - max(end, clip.start))
      end = max(end, clip.end)
    }
    return Int64(frames) * Int64(Self.audioBitrate) / Int64(8 * fps)
  }

  func estimatedBytes(for project: Project, span: Range<Int>? = nil) -> Int64 {
    let count = span?.count ?? project.duration
    guard count > 0 else { return 0 }
    let seconds = Double(count) / Double(fps)
    let video = seconds * videoMbps(canvas: project.canvas) * 1_000_000 / 8
    return Int64(((video + Double(audioBytes(for: project, span: span))) * 1.01 + 32_768).rounded())
  }
}

/// Split substantial stretches of plain canvas from the visual content.
/// This is only a sampling plan. It never removes clips or changes export time.
struct ExportCoverage {
  let duration: Int
  let gaps: [Range<Int>]
  let emptyFrames: Int
  var longestGap: Range<Int>? { gaps.max { $0.count < $1.count } }

  init(_ project: Project, span: Range<Int>? = nil) {
    duration = span?.count ?? project.duration
    let offset = span?.lowerBound ?? 0
    var end = 0
    var spaces = [Range<Int>]()
    for clip in project.clips.filter({ $0.kind != .audio }).sorted(by: { $0.start < $1.start }) {
      if clip.start >= duration + offset { break }
      if clip.end <= offset { continue }
      let start = max(0, clip.start - offset)
      if start - end >= 5 * fps { spaces.append(end..<start) }
      end = max(end, min(clip.end - offset, duration))
    }
    if duration - end >= 5 * fps { spaces.append(end..<duration) }
    gaps = spaces
    emptyFrames = spaces.reduce(0) { $0 + $1.count }
  }

  /// Pick windows on a compacted time axis, then map them back to the original
  /// frame numbers. Keep the number of seeks bounded on very fragmented edits.
  func contentSamples(_ settings: ExportSettings) -> [Range<Int>] {
    let count = duration - emptyFrames
    guard count > 0 else { return [] }
    let windows = settings.sampleRanges(frames: count)
    var samples = [Range<Int>]()
    var start = 0, skipped = 0
    for gap in gaps + [duration..<duration] {
      for window in windows {
        let lower = max(start, window.lowerBound + skipped)
        let upper = min(gap.lowerBound, window.upperBound + skipped)
        if lower < upper { samples.append(lower..<upper) }
      }
      skipped += gap.count
      start = gap.upperBound
    }
    if samples.count <= 10 { return samples }
    return (0..<10).map { samples[(2 * $0 + 1) * samples.count / 20] }
  }
}

/// Keep the original audio timeline. Only compact a wholly empty interval
/// in a private video render, leaving several closed GOPs of real canvas.
struct BlankRun {
  let gap: Range<Int>
  let skipped: Int
  let compact: Project

  init?(_ project: Project, settings: ExportSettings) {
    guard !settings.screenCompression, let gap = ExportCoverage(project).longestGap,
      gap.upperBound < project.duration,
      !project.clips.contains(where: {
        $0.kind == .audio && ($0.start..<$0.end).overlaps(gap)
          || $0.start >= gap.upperBound && $0.kind != .caption
      })
    else { return nil }
    // Closed two-second GOPs on Apple encoders commonly contain 57 or
    // 60 frames. Save multiples of both, then verify the actual sync points.
    let block = 1140
    let skipped = (gap.count - 4 * settings.keyframeInterval) / block * block
    guard skipped > 0, skipped >= project.duration / 3 else { return nil }
    var compact = project
    for i in compact.clips.indices where compact.clips[i].start >= gap.upperBound {
      compact.clips[i].start -= skipped
    }
    guard compact.duration + skipped == project.duration else { return nil }
    self.compact = compact
    self.skipped = skipped
    self.gap = gap.lowerBound..<(gap.upperBound - skipped)
  }
}

enum FrameExportSize: Int, CaseIterable {
  case hd = 1080, qhd = 1440, ultraHD = 2160

  func label(on canvas: Canvas) -> String {
    let dimensions = canvas.size(rawValue)
    let title = self == .ultraHD ? "4K" : "\(rawValue)p"
    return "\(title)  ·  \(Int(dimensions.width)) × \(Int(dimensions.height))"
  }
}

final class ExportJob {
  static let audioSampleRate: CMTimeScale = 48_000
  private let lock = NSLock()
  private var stopped = false
  private var stopReading: (() -> Void)?
  var cancelled: Bool {
    lock.lock()
    defer { lock.unlock() }
    return stopped
  }
  func cancel() {
    lock.lock()
    stopped = true
    let cancelRead = stopReading
    lock.unlock()
    if let cancelRead { DispatchQueue.global(qos: .utility).async { cancelRead() } }
  }
  private func check() throws {
    if cancelled { throw EditError.message(L("已取消导出。")) }
  }

  func run(_ p: Project, to url: URL, short: Int, progress: @escaping (Double) -> Void) throws {
    try run(p, to: url, settings: ExportSettings(short: short), progress: progress)
  }

  // Stage next to the destination. A failure or cancellation leaves any previous file intact.
  func run(
    _ p: Project, to url: URL, settings: ExportSettings, span: Range<Int>? = nil,
    progress: @escaping (Double) -> Void
  ) throws {
    try check()
    guard p.duration > 0 else { throw EditError.message(L("时间线上还没有片段。")) }
    try Self.checkDestination(url, project: p)
    let staged = try MediaScratch.shared.make(.video, beside: url.deletingLastPathComponent())
    defer { withExtendedLifetime(staged) {} }

    let frames = span ?? 0..<p.duration
    guard !frames.isEmpty, frames.lowerBound >= 0, frames.upperBound <= p.duration else {
      throw EditError.message(L("选区超出工程范围。"))
    }
    var accelerated = false
    if span == nil, let run = BlankRun(p, settings: settings) {
      do {
        let result = try MediaScratch.shared.make(.video, beside: url.deletingLastPathComponent())
        defer { withExtendedLifetime(result) {} }
        try encodeBlankRun(run, original: p, settings: settings, to: result.url, progress: progress)
        try check()
        try FileManager.default.moveItem(at: result.url, to: staged.url)
        accelerated = true
      } catch {
        // Unsupported encoders and containers must still export normally.
        try check()
      }
    }
    if !accelerated {
      let built = try buildComposition(p, short: settings.short, cancelled: { self.cancelled })
      try encode(
        built, to: staged.url, canvas: p.canvas, settings: settings,
        frames: frames, progress: progress)
    }
    try finish { try Self.commit(staged.url, url) }
    progress(1)
  }

  private enum BlankRunError: Error { case unsupported }

  private func encodeBlankRun(
    _ run: BlankRun, original: Project, settings: ExportSettings, to url: URL,
    progress: @escaping (Double) -> Void
  ) throws {
    let failure = BlankRunError.unsupported
    let temporary = try MediaScratch.shared.make(.video)
    defer { withExtendedLifetime(temporary) {} }
    let graph = try buildMediaGraph(run.compact, includeAudio: false, cancelled: { self.cancelled })
    let built = try buildComposition(run.compact, short: settings.short, reusing: graph, cancelled: { self.cancelled })
    try encode(built, to: temporary.url, canvas: original.canvas, settings: settings,
               frames: 0..<run.compact.duration, closedGOP: true) { progress(0.85 * $0) }
    try check()
    let movie = AVURLAsset(url: temporary.url)
    // A sample cursor uses media time. The reader applies MP4 edit lists,
    // including the initial decode lead-in used by some H.264 encoders.
    guard let source = movie.tracks(withMediaType: .video).first,
      let origin = source.makeSampleCursor(presentationTimeStamp: .zero)?.presentationTimeStamp,
      let cursor = source.makeSampleCursor(presentationTimeStamp: origin + time(run.gap.lowerBound))
    else { throw failure }
    var sync = [Int]()
    // Avoid the first and last frame of the blank interval. Never splice
    // across an open prediction chain or change the output frame cadence.
    while cursor.presentationTimeStamp - origin < time(run.gap.upperBound - 1) {
      let pts = cursor.presentationTimeStamp - origin
      if cursor.currentSampleSyncInfo.sampleIsFullSync.boolValue,
        let frame = playbackFrame(pts), frame > run.gap.lowerBound, time(frame) == pts {
        sync.append(frame)
        if sync.count == 2 { break }
      }
      if cursor.stepInDecodeOrder(byCount: 1) != 1 { break }
    }
    guard sync.count == 2, sync[1] > sync[0], run.skipped.isMultiple(of: sync[1] - sync[0]) else { throw failure }
    guard let descriptions = source.formatDescriptions as? [CMFormatDescription],
      let description = descriptions.first else { throw failure }
    let pictureReader = try AVAssetReader(asset: movie)
    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    writer.shouldOptimizeForNetworkUse = true
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: nil,
                                   sourceFormatHint: description)
    let output = AVAssetReaderTrackOutput(track: source, outputSettings: nil)
    guard pictureReader.canAdd(output), writer.canAdd(input) else { throw failure }
    pictureReader.add(output)
    writer.add(input)
    var video = ExportStream(input: input, output: output)
    video.blank = BlankPackets(range: sync[0]..<sync[1], skipped: run.skipped)

    // Mix AAC once, directly from original timeline samples. Rewrapping an
    // intermediate AAC track can round priming and end trim to movie ticks.
    let sound = try buildMediaGraph(original, includeVideo: false, cancelled: { self.cancelled })
    let hasAudio = !sound.asset.tracks(withMediaType: .audio).isEmpty
    let reader = try hasAudio ? AVAssetReader(asset: sound.asset) : pictureReader
    sound.retainAudio(on: reader)
    let audio = try audioStream(sound, reader: reader, writer: writer)
    if hasAudio && !pictureReader.startReading() { throw failure }
    defer { if pictureReader.status == .reading { pictureReader.cancelReading() } }
    try write(reader, writer, range: CMTimeRange(start: .zero, duration: time(original.duration)),
              video: video, audio: audio, progress: { progress(0.85 + 0.15 * $0) })
    if pictureReader.status == .failed { throw failure }
  }

  func runAudio(_ p: Project, to url: URL, frames: Range<Int>? = nil, progress: (Double) -> Void) throws {
    try Self.checkDestination(url, project: p)
    try check()
    let staged = try MediaScratch.shared.make(.audio, beside: url.deletingLastPathComponent())
    defer { withExtendedLifetime(staged) {} }
    try encodeAudio(p, to: staged.url, frames: frames, progress: progress)
    try finish { try Self.commit(staged.url, url) }
    progress(1)
  }

  func runFrame(
    _ p: Project, at position: Int, size: FrameExportSize, to url: URL,
    scratch: MediaScratch = .shared, progress: (Double) -> Void
  ) throws {
    try check()
    guard p.duration > 0 else { throw EditError.message(L("时间线上还没有片段。")) }
    try Self.checkDestination(url, project: p)
    let staged = try scratch.make(.png, beside: url.deletingLastPathComponent())
    defer { withExtendedLifetime(staged) {} }

    let frame = bound(position, 0, p.duration - 1)
    let visible = p.videoVisibility
    let videoIDs = Set(p.clips.filter {
      $0.kind == .video && (visible[$0.id] ?? ($0.start..<$0.end)).contains(frame)
    }.map(\.id))
    let graph = try buildMediaGraph(p, includeAudio: false, videoIDs: videoIDs, cancelled: { self.cancelled })
    let built = try buildComposition(p, short: size.rawValue, reusing: graph, cancelled: { self.cancelled })
    let image: CGImage
    if graph.sources.isEmpty {
      guard let slice = built.instruction(at: frame) as? Slice,
        let context = bitmap(Int(built.video.renderSize.width), Int(built.video.renderSize.height))
      else { throw EditError.message(L("无法导出当前帧。")) }
      var unreadable: URL?
      slice.painter.paint(context, frame: frame, active: slice.compositedClips) { id in
        guard let still = graph.stills[id] else { return nil }
        guard let image = StillImages.image(still, limit: 4096) else {
          unreadable = still
          return nil
        }
        return Picture(image: image, still: true)
      }
      if let unreadable { throw EditError.message(L("无法读取图片「\(unreadable.lastPathComponent)」。")) }
      guard let painted = context.makeImage() else {
        throw EditError.message(L("无法导出当前帧。"))
      }
      image = painted
    } else {
      image = try readFrame(built, at: frame)
    }
    try check()
    progress(0.8)
    try StillImages.writePNG(image, to: staged.url)
    try finish { try Self.commit(staged.url, url) }
    progress(1)
  }

  private func readFrame(_ built: Composition, at frame: Int) throws -> CGImage {
    let reader = try AVAssetReader(asset: built.asset)
    let output = AVAssetReaderVideoCompositionOutput(
      videoTracks: built.asset.tracks(withMediaType: .video),
      videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    output.videoComposition = built.video
    output.alwaysCopiesSampleData = false
    guard reader.canAdd(output) else { throw EditError.message(L("无法读取合成后的画面。")) }
    reader.add(output)
    reader.timeRange = CMTimeRange(start: time(frame), duration: time(1))
    let cancelRead = { if reader.status == .reading { reader.cancelReading() } }
    lock.withLock { stopReading = cancelRead }
    defer {
      lock.withLock { stopReading = nil }
      cancelRead()
    }
    try check()
    guard reader.startReading(), let sample = output.copyNextSampleBuffer(),
      playbackFrame(CMSampleBufferGetPresentationTimeStamp(sample)) == frame,
      let pixels = CMSampleBufferGetImageBuffer(sample)
    else { throw reader.error ?? EditError.message(L("无法导出当前帧。")) }
    var image: CGImage?
    guard VTCreateCGImageFromCVPixelBuffer(pixels, options: nil, imageOut: &image) == noErr,
      let image else { throw EditError.message(L("无法导出当前帧。")) }
    return image
  }

  func runAudioAndSubtitles(
    _ p: Project, in folder: URL, name: String, progress: (Double) -> Void
  ) throws -> [URL] {
    try check()
    let audio = try MediaScratch.shared.make(.audio, beside: folder)
    let subtitles = try MediaScratch.shared.make(.subtitles, beside: folder)
    let files = FileManager.default
    defer { withExtendedLifetime((audio, subtitles)) {} }
    try Self.writeSubtitles(p, to: subtitles.url)
    try encodeAudio(p, to: audio.url, progress: progress)
    let destinations = try finish {
      var suffix = 1
      while true {
        let base = folder.appendingPathComponent(suffix == 1 ? name : "\(name)-\(suffix)")
        let audioURL = base.appendingPathExtension("m4a")
        let subtitleURL = base.appendingPathExtension("srt")
        if files.fileExists(atPath: audioURL.path) || files.fileExists(atPath: subtitleURL.path) {
          suffix += 1
          continue
        }
        try files.moveItem(at: audio.url, to: audioURL)
        do { try files.moveItem(at: subtitles.url, to: subtitleURL) } catch {
          try? files.removeItem(at: audioURL)
          throw error
        }
        return [audioURL, subtitleURL]
      }
    }
    progress(1)
    return destinations
  }

  static func writeSubtitles(_ p: Project, to url: URL) throws {
    let subtitles = SRT.write(p.clips)
    guard !subtitles.isEmpty else { throw EditError.message(L("时间线上还没有字幕。")) }
    try checkDestination(url, project: p)
    try subtitles.write(to: url, atomically: true, encoding: .utf8)
  }

  static func checkDestination(_ url: URL, project: Project) throws {
    let destination = url.resolvingSymlinksInPath().standardizedFileURL
    guard !project.assets.contains(where: {
      URL(fileURLWithPath: $0.path).resolvingSymlinksInPath().standardizedFileURL == destination
    }) else { throw EditError.message(L("导出文件不能覆盖原素材。")) }
  }

  // Serialize final replacement with a cancellation requested close to completion.
  private func finish<T>(_ commit: () throws -> T) throws -> T {
    lock.lock()
    defer { lock.unlock() }
    guard !stopped else { throw EditError.message(L("已取消导出。")) }
    return try commit()
  }

  func sampleSize(_ project: Project, settings: ExportSettings, span: Range<Int>? = nil) throws -> Int64 {
    try check()
    let frames = span?.count ?? project.duration
    let offset = span?.lowerBound ?? 0
    func absolute(_ range: Range<Int>) -> Range<Int> {
      (range.lowerBound + offset)..<(range.upperBound + offset)
    }
    guard frames > 0 else { return 0 }
    if frames <= settings.fullSampleLimit {
      let built = try buildComposition(project, short: settings.short, cancelled: { self.cancelled })
      let staged = try MediaScratch.shared.make(.video)
      defer { withExtendedLifetime(staged) {} }
      try encode(built, to: staged.url, canvas: project.canvas, settings: settings, frames: absolute(0..<frames)) { _ in }
      try check()
      guard let size = try staged.url.resourceValues(forKeys: [.fileSizeKey]).fileSize else {
        throw EditError.message(L("无法读取抽样文件大小。"))
      }
      return Int64(size)
    }

    let coverage = ExportCoverage(project, span: span)
    let content = coverage.contentSamples(settings).map(absolute)
    let background = coverage.longestGap.map { gap -> Range<Int> in
      let length = min(gap.count, 2 * settings.keyframeInterval)
      let start = gap.lowerBound + (gap.count - length) / 2
      return absolute(start..<(start + length))
    }
    let windows = content + [background].compactMap { $0 }
    let graph = try buildMediaGraph(project, includeAudio: false,
      clockCuts: windows.flatMap { [$0.lowerBound, $0.upperBound] }, cancelled: { self.cancelled })
    let built = try buildComposition(project, short: settings.short, reusing: graph, cancelled: { self.cancelled })
    var header: Int64 = 0
    func videoBytes(_ ranges: [Range<Int>], representing total: Int) throws -> Int64 {
      guard total > 0 else { return 0 }
      let sampled = Int64(ranges.reduce(0) { $0 + $1.count })
      guard sampled > 0 else { throw EditError.message(L("无法读取抽样文件大小。")) }
      try check()
      let staged = try MediaScratch.shared.make(.video)
      defer { withExtendedLifetime(staged) {} }
      try sampleVideo(built, to: staged.url, canvas: project.canvas, settings: settings, ranges: ranges)
      try check()
      guard let size = try staged.url.resourceValues(forKeys: [.fileSizeKey]).fileSize else {
        throw EditError.message(L("无法读取抽样文件大小。"))
      }
      let payload = AVURLAsset(url: staged.url).tracks(withMediaType: .video).first?.totalSampleDataLength ?? 0
      let fixed = payload > 0 ? min(max(0, Int64(size) - payload), 1280) : 0
      header = max(header, fixed)
      return ((Int64(size) - fixed) * Int64(total) + sampled / 2) / sampled
    }
    var video = try videoBytes(content, representing: frames - coverage.emptyFrames)
    if let background {
      video += try videoBytes([background], representing: coverage.emptyFrames)
    }
    return header + video + settings.audioBytes(for: project, span: span)
  }

  // A single encoder carries rate-control history between quiet and busy
  // windows. Read at project time, then feed the frames with consecutive PTS.
  private func sampleVideo(
    _ built: Composition, to url: URL, canvas: Canvas, settings: ExportSettings, ranges: [Range<Int>]
  ) throws {
    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let input = try videoInput(writer, settings: settings, canvas: canvas)
    writer.add(input)
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
    let failure = EditError.message(L("无法读取抽样文件大小。"))
    guard writer.startWriting() else { throw writer.error ?? failure }
    defer { if writer.status == .writing { writer.cancelWriting() } }
    writer.startSession(atSourceTime: .zero)
    var cursor = 0
    for frames in ranges {
      try check()
      let reader = try AVAssetReader(asset: built.asset)
      let output = try videoOutput(built, reader: reader)
      reader.timeRange = CMTimeRange(start: time(frames.lowerBound), duration: time(frames.count))
      // Let the estimator process own the timeout. Keep reader shutdown
      // on this thread and give the encoder an independent sample lifetime.
      output.alwaysCopiesSampleData = true
      defer { if reader.status == .reading { reader.cancelReading() } }
      guard reader.startReading() else { throw reader.error ?? failure }
      for _ in frames {
        try check()
        try autoreleasepool {
          guard let frame = output.copyNextSampleBuffer(), let buffer = frame.imageBuffer else {
            throw reader.error ?? failure
          }
          let deadline = DispatchTime.now() + 10
          while !input.isReadyForMoreMediaData {
            try check()
            guard writer.status == .writing, DispatchTime.now() < deadline else { throw writer.error ?? failure }
            Thread.sleep(forTimeInterval: 0.004)
          }
          guard adaptor.append(buffer, withPresentationTime: time(cursor)) else { throw writer.error ?? failure }
          cursor += 1
        }
      }
    }
    input.markAsFinished()
    writer.endSession(atSourceTime: time(cursor))
    let gate = DispatchSemaphore(value: 0)
    writer.finishWriting { gate.signal() }
    while gate.wait(timeout: .now() + 0.15) == .timedOut { try check() }
    guard writer.status == .completed else { throw writer.error ?? failure }
  }

  private func videoOutput(_ built: Composition, reader: AVAssetReader) throws -> AVAssetReaderVideoCompositionOutput {
    let videoOut = AVAssetReaderVideoCompositionOutput(
      videoTracks: built.asset.tracks(withMediaType: .video),
      videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    videoOut.videoComposition = built.video
    videoOut.alwaysCopiesSampleData = false
    guard reader.canAdd(videoOut) else { throw EditError.message(L("无法读取合成后的画面。")) }
    reader.add(videoOut)
    return videoOut
  }

  private func encode(
    _ built: Composition, to tmp: URL, canvas: Canvas, settings: ExportSettings,
    frames: Range<Int>, closedGOP: Bool = false, progress: (Double) -> Void
  ) throws {
    try check()
    let reader = try AVAssetReader(asset: built.asset)
    let writer = try AVAssetWriter(outputURL: tmp, fileType: .mp4)
    built.graph.retainAudio(on: reader)
    writer.shouldOptimizeForNetworkUse = true
    let range = CMTimeRange(start: time(frames.lowerBound), duration: time(frames.count))
    let videoOut = try videoOutput(built, reader: reader)
    let videoIn = try videoInput(writer, settings: settings, canvas: canvas, closedGOP: closedGOP)
    writer.add(videoIn)
    let audio = try audioStream(built.graph, reader: reader, writer: writer)
    try write(reader, writer, range: range, video: ExportStream(input: videoIn, output: videoOut),
              audio: audio, progress: progress)
  }

  private func encodeAudio(_ p: Project, to url: URL, frames: Range<Int>? = nil, progress: (Double) -> Void) throws {
    try check()
    let window = frames ?? 0..<p.duration
    guard window.lowerBound >= 0, window.upperBound <= p.duration, !window.isEmpty else {
      throw EditError.message(L("时间线上没有可导出的音频。"))
    }
    let graph = try buildMediaGraph(p, includeVideo: false, cancelled: { self.cancelled })
    guard !graph.audio.inputParameters.isEmpty else {
      throw EditError.message(L("时间线上没有可导出的音频。"))
    }
    let reader = try AVAssetReader(asset: graph.asset)
    let writer = try AVAssetWriter(outputURL: url, fileType: .m4a)
    graph.retainAudio(on: reader)
    guard var audio = try audioStream(graph, reader: reader, writer: writer) else {
      throw EditError.message(L("时间线上没有可导出的音频。"))
    }
    audio.padsAudioToEnd = true
    let range = CMTimeRange(start: time(window.lowerBound), duration: time(window.count))
    try write(reader, writer, range: range, video: nil, audio: audio, progress: progress)
  }

  private func audioStream(
    _ graph: MediaGraph, reader: AVAssetReader, writer: AVAssetWriter
  ) throws -> ExportStream? {
    let tracks = graph.asset.tracks(withMediaType: .audio)
    guard !tracks.isEmpty else { return nil }
    // Mixing 44.1 kHz AAC straight to 48 kHz can intermittently zero samples
    // around packet boundaries. Resample once, at the writer, after mixing.
    let nativeMix = tracks.allSatisfy { track in
      guard let formats = track.formatDescriptions as? [CMAudioFormatDescription],
        !formats.isEmpty else { return false }
      return formats.allSatisfy {
        CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee.mSampleRate == 44_100
      }
    }
    let mixRate: CMTimeScale = nativeMix ? 44_100 : Self.audioSampleRate
    // Keep mixer output in float until AAC encoding. Converting gain ramps
    // to Int16 here can round the same near-half sample in either direction.
    let audioOut = AVAssetReaderAudioMixOutput(
      audioTracks: tracks,
      audioSettings: [
        AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: mixRate, AVNumberOfChannelsKey: 2,
        AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
        AVLinearPCMIsNonInterleaved: false,
      ])
    audioOut.audioMix = graph.audio
    audioOut.audioTimePitchAlgorithm = .spectral
    audioOut.alwaysCopiesSampleData = false
    let audioIn = AVAssetWriterInput(
      mediaType: .audio,
      outputSettings: [
        AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: Self.audioSampleRate, AVNumberOfChannelsKey: 2,
        AVEncoderBitRateKey: ExportSettings.audioBitrate,
      ])
    guard reader.canAdd(audioOut), writer.canAdd(audioIn) else {
      throw EditError.message(L("无法建立导出的音轨。"))
    }
    reader.add(audioOut)
    writer.add(audioIn)
    return ExportStream(input: audioIn, output: audioOut, pcmRate: mixRate)
  }

  private func write(
    _ reader: AVAssetReader, _ writer: AVAssetWriter, range: CMTimeRange,
    video: ExportStream?, audio: ExportStream?, progress: (Double) -> Void
  ) throws {
    reader.timeRange = range
    let cancelRead = { if reader.status == .reading { reader.cancelReading() } }
    lock.lock()
    stopReading = cancelRead
    lock.unlock()
    defer {
      lock.lock()
      stopReading = nil
      lock.unlock()
      cancelRead()
      if writer.status == .writing { writer.cancelWriting() }
    }
    try check()
    guard writer.startWriting() else {
      throw writer.error ?? EditError.message(L("无法启动编码器。"))
    }
    guard reader.startReading() else {
      throw reader.error ?? EditError.message(L("无法读取时间线。"))
    }
    writer.startSession(atSourceTime: range.start)
    var video = video
    var audio = audio
    var lastProgress = 0.0
    var idleDelay = 0.0005
    while video?.done == false || audio?.done == false {
      try check()
      try verifyIO(reader: reader, writer: writer)
      let advanced = try autoreleasepool {
        let videoTime = try video?.step(until: range.end, writer: writer)
        let audioTime = try audio?.step(until: range.end, writer: writer)
        if let timestamp = video == nil ? audioTime : videoTime {
          let fraction = bound((timestamp - range.start).seconds / range.duration.seconds, 0, 0.995)
          if fraction - lastProgress >= 0.005 {
            lastProgress = fraction
            progress(fraction)
          }
        }
        return videoTime != nil || audioTime != nil
      }
      if advanced {
        idleDelay = 0.0005
      } else if video?.done == false || audio?.done == false {
        // React promptly to short encoder stalls without spinning on slow I/O.
        Thread.sleep(forTimeInterval: idleDelay)
        idleDelay = min(0.004, idleDelay * 2)
      }
    }
    try check()
    try verifyIO(reader: reader, writer: writer)
    guard ((video ?? audio)?.samples ?? 0) > 0 else {
      throw EditError.message(video == nil ? L("导出没有收到音频采样。") : L("导出没有收到视频帧。"))
    }
    if let video, video.blank != nil,
      time(video.samples) != range.duration { throw BlankRunError.unsupported }
    writer.endSession(atSourceTime: range.end)
    let gate = DispatchSemaphore(value: 0)
    writer.finishWriting { gate.signal() }
    while gate.wait(timeout: .now() + 0.15) == .timedOut { try check() }
    try check()
    guard writer.status == .completed else {
      throw writer.error ?? EditError.message(L("系统编码器没有完成导出。"))
    }
  }

  private func videoInput(_ writer: AVAssetWriter, settings: ExportSettings, canvas: Canvas, closedGOP: Bool = false) throws
    -> AVAssetWriterInput
  {
    let size = canvas.size(settings.short)
    var compression: [String: Any] = [
      AVVideoExpectedSourceFrameRateKey: fps,
      AVVideoMaxKeyFrameIntervalKey: settings.keyframeInterval,
    ]
    if closedGOP { compression[kVTCompressionPropertyKey_AllowOpenGOP as String] = false }
    if settings.screenCompression {
      compression[kVTCompressionPropertyKey_Quality as String] = 0.75
    } else {
      compression[AVVideoAverageBitRateKey] =
        Int((settings.videoMbps(canvas: canvas) * 1_000_000).rounded())
    }
    if settings.codec == .h264 {
      compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
    }
    let output: [String: Any] = [
      AVVideoCodecKey: settings.codec.format,
      AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
      AVVideoCompressionPropertiesKey: compression,
      AVVideoColorPropertiesKey: [
        AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
      ],
    ]
    guard writer.canApply(outputSettings: output, forMediaType: .video) else {
      if settings.screenCompression {
        throw EditError.message(L("当前 HEVC 编码器无法使用录屏压缩。请改用均衡档。"))
      }
      throw EditError.message(L("当前编码器不支持这组导出设置。请调低码率或改用另一种编码。"))
    }
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: output)
    guard writer.canAdd(input) else { throw EditError.message(L("无法建立导出的视频轨。")) }
    return input
  }

  private func verifyIO(reader: AVAssetReader, writer: AVAssetWriter) throws {
    if reader.status == .failed {
      throw reader.error ?? EditError.message(L("读取导出帧失败。"))
    }
    if writer.status == .failed {
      throw writer.error ?? EditError.message(L("写入导出帧失败。"))
    }
  }

  static func commit(_ temp: URL, _ url: URL) throws {
    if FileManager.default.fileExists(atPath: url.path) {
      _ = try FileManager.default.replaceItemAt(url, withItemAt: temp)
    } else {
      try FileManager.default.moveItem(at: temp, to: url)
    }
  }
}

// Retain just one closed group of compressed video samples. Their decode
// order may differ from presentation order, so shift both timestamps.
private final class BlankPackets {
  let range: Range<Int>
  let skipped: Int
  private var packets = [CMSampleBuffer]()
  private var inserted = 0

  init(range: Range<Int>, skipped: Int) {
    self.range = range
    self.skipped = skipped
  }

  func next(_ output: AVAssetReaderOutput) throws -> CMSampleBuffer? {
    let packet: CMSampleBuffer
    let shift: Int
    if packets.count == range.count && inserted < skipped {
      packet = packets[inserted % range.count]
      shift = (inserted / range.count + 1) * range.count
      inserted += 1
    } else {
      guard let next = output.copyNextSampleBuffer() else { return nil }
      if next.numSamples == 0 { return next }
      if inserted == 0 {
        guard let frame = playbackFrame(next.presentationTimeStamp), time(frame) == next.presentationTimeStamp,
          next.numSamples == 1, frame < range.upperBound, packets.isEmpty || range.contains(frame)
        else { throw EditError.message(L("无法读取合成后的画面。")) }
        if range.contains(frame) {
          if packets.isEmpty {
            let info = CMSampleBufferGetSampleAttachmentsArray(next, createIfNecessary: false)
              as? [[String: Any]]
            guard frame == range.lowerBound, info?.first?[kCMSampleAttachmentKey_NotSync as String] as? Bool != true
            else { throw EditError.message(L("无法读取合成后的画面。")) }
          }
          packets.append(next)
        }
        return next
      }
      packet = next
      shift = skipped
    }
    var timing = CMSampleTimingInfo()
    guard CMSampleBufferGetSampleTimingInfo(packet, at: 0, timingInfoOut: &timing) == noErr else {
      throw EditError.message(L("无法读取合成后的画面。"))
    }
    timing.presentationTimeStamp = timing.presentationTimeStamp + time(shift)
    if timing.decodeTimeStamp.isNumeric { timing.decodeTimeStamp = timing.decodeTimeStamp + time(shift) }
    var result: CMSampleBuffer?
    guard CMSampleBufferCreateCopyWithNewTiming(allocator: kCFAllocatorDefault, sampleBuffer: packet,
      sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleBufferOut: &result) == noErr,
      let result else { throw EditError.message(L("无法读取合成后的画面。")) }
    return result
  }
}

private struct ExportStream {
  var blank: BlankPackets?
  let input: AVAssetWriterInput
  let output: AVAssetReaderOutput
  var done = false
  var samples = 0
  var padsAudioToEnd = false
  private var audioTail: (next: CMTime, format: CMFormatDescription)?
  private var drained = false

  private let pcmRate: CMTimeScale

  init(input: AVAssetWriterInput, output: AVAssetReaderOutput, pcmRate: CMTimeScale = ExportJob.audioSampleRate) {
    self.pcmRate = pcmRate
    self.input = input
    self.output = output
  }

  mutating func step(until end: CMTime, writer: AVAssetWriter) throws -> CMTime? {
    guard !done, input.isReadyForMoreMediaData else { return nil }
    if !drained {
      while let sample = try nextSample() {
        let pts = sample.presentationTimeStamp
        if pts >= end { break }
        if !CMSampleBufferDataIsReady(sample) || sample.numSamples == 0 { continue }
        try append(sample, writer: writer)
        if padsAudioToEnd, let format = sample.formatDescription {
          audioTail = (
            pts + CMTime(value: Int64(sample.numSamples), timescale: pcmRate),
            format)
        }
        return pts
      }
      drained = true
    }
    if let tail = audioTail, let silence = try silence(from: tail.next, until: end, format: tail.format) {
      try append(silence, writer: writer)
      audioTail?.next = tail.next + CMTime(value: Int64(silence.numSamples), timescale: pcmRate)
      return tail.next
    }
    if writer.status == .writing { input.markAsFinished() }
    done = true
    return nil
  }

  private func nextSample() throws -> CMSampleBuffer? {
    if let blank { return try blank.next(output) }
    return output.copyNextSampleBuffer()
  }

  private mutating func append(_ sample: CMSampleBuffer, writer: AVAssetWriter) throws {
    guard input.append(sample) else {
      throw writer.error ?? EditError.message(L("系统编码器拒绝了时间线采样。"))
    }
    samples += 1
  }

  private func silence(from start: CMTime, until end: CMTime, format: CMFormatDescription) throws -> CMSampleBuffer? {
    // Pad in the mix format, before the writer converts to the AAC output rate.
    let remaining = (end - start).convertScale(pcmRate, method: .roundTowardZero).value
    guard remaining > 0 else { return nil }
    let count = Int(min(8192, remaining))
    guard let stride = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee.mBytesPerFrame,
      stride > 0 else { throw EditError.message(L("无法补齐音频结尾的静音。")) }
    let bytes = count * Int(stride)
    var block: CMBlockBuffer?
    var sample: CMSampleBuffer?
    guard CMBlockBufferCreateWithMemoryBlock(
      allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: bytes,
      blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0,
      dataLength: bytes, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block) == noErr,
      let block, CMBlockBufferFillDataBytes(with: 0, blockBuffer: block, offsetIntoDestination: 0,
                                          dataLength: bytes) == noErr,
      CMAudioSampleBufferCreateReadyWithPacketDescriptions(
        allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format,
        sampleCount: count, presentationTimeStamp: start, packetDescriptions: nil,
        sampleBufferOut: &sample) == noErr, let sample
    else { throw EditError.message(L("无法补齐音频结尾的静音。")) }
    return sample
  }
}
