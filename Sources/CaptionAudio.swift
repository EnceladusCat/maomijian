import AVFoundation
import Foundation

// Keep a bounded project-local history for switching between a selected
// recording and the mix. Re-run text correction with the current glossary.
struct CaptionTranscriptCache {
  static let limit = 100_000
  struct Entry {
    let key: CaptionRecognitionKey
    let window: Range<Int>
    let words: [RecognizedSpeech]
  }
  private var entries = [Entry]()

  func match(_ key: CaptionRecognitionKey, window: Range<Int>, aligning: Bool) -> Entry? {
    entries.first { entry in
      entry.key == key && (entry.window == window ||
        (aligning && entry.window.lowerBound <= window.lowerBound && entry.window.upperBound >= window.upperBound))
    }
  }

  mutating func insert(_ entry: Entry) {
    guard !entry.words.isEmpty, entry.words.count <= Self.limit else { return }
    entries.removeAll { $0.window == entry.window && $0.key == entry.key }
    entries.insert(entry, at: 0)
    while entries.count > 4 || entries.reduce(0, { $0 + $1.words.count }) > Self.limit {
      entries.removeLast()
    }
  }
}

struct CaptionRecognitionKey: Equatable {
  private struct FileRevision: Equatable {
    let id: UUID
    let path: String
    let modified: Date
    let size: Int
    let inode: UInt64

    init?(_ media: Media) {
      let path = URL(fileURLWithPath: media.path).resolvingSymlinksInPath().path
      guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
        let date = attributes[.modificationDate] as? Date,
        let size = attributes[.size] as? NSNumber,
        let inode = attributes[.systemFileNumber] as? NSNumber else { return nil }
      id = media.id
      self.path = path
      modified = date
      self.size = size.intValue
      self.inode = inode.uint64Value
    }
  }

  private let clips: [Clip]
  private let revisions: [FileRevision]
  private let language: CaptionLanguage
  private let terms: [String]

  init?(_ project: Project, language: CaptionLanguage, terms: [String]) {
    clips = project.clips.filter { $0.kind.isMedia && $0.volume > 0 }
    let ids = Set(clips.compactMap(\.asset))
    revisions = project.assets.filter { ids.contains($0.id) }.compactMap(FileRevision.init)
    guard !ids.isEmpty, revisions.count == ids.count else { return nil }
    self.language = language
    self.terms = terms
  }

  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.language == rhs.language && lhs.terms == rhs.terms && lhs.revisions == rhs.revisions
      && lhs.clips.elementsEqual(rhs.clips) { $0.sameSource(as: $1) }
  }
}

#if compiler(>=6.2) && canImport(Speech)
import Speech

/// SpeechAnalyzer pulls a buffer at a time. Only the consumer touches the
/// cursor and pending packet. Cancellation can interrupt an AVFoundation read.
@available(macOS 26, *)
final class CaptionAudioReader: @unchecked Sendable {
  enum Failure: Error { case incompatible }
  let direct: Bool
  private let reader: AVAssetReader
  private let output: AVAssetReaderOutput
  private let format: AVAudioFormat
  private let origin: CMTime
  private let rate: CMTimeScale
  private let length: Int
  private var position = 0
  private var pending: CMSampleBuffer?
  private var drained = false
  private(set) var finished = false

  static func directClip(_ project: Project) -> Clip? {
    guard project.clips.count == 1, let c = project.clips.first, c.kind.isMedia,
      c.start == 0, c.volume == 1, c.effectiveRate == 1, c.pitch == 0, c.denoise == 0,
      c.audioLoop == nil, (c.audioFadeInFrames ?? 0) == 0, (c.audioFadeOutFrames ?? 0) == 0
    else { return nil }
    return c
  }

  init(_ project: Project, window: Range<Int>, format: AVAudioFormat) throws {
    guard window.lowerBound >= 0, !window.isEmpty, window.upperBound <= project.duration,
      format.channelCount == 1, format.sampleRate > 0 else { throw Failure.incompatible }
    self.format = format
    rate = CMTimeScale(format.sampleRate)
    let duration = time(window.count)
    length = Int(CMTimeConvertScale(duration, timescale: rate, method: .default).value)
    let settings = format.settings
    if let clip = Self.directClip(project), let media = project.asset(clip.asset) {
      let asset = AVURLAsset(url: URL(fileURLWithPath: media.path),
                             options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
      guard let track = asset.tracks(withMediaType: .audio).first else { throw Failure.incompatible }
      origin = sourceTime(clip.sourceFrame(at: window.lowerBound))
      reader = try AVAssetReader(asset: asset)
      output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
      direct = true
    } else {
      let graph = try buildMediaGraph(project, includeVideo: false, cancelled: { Task.isCancelled })
      let tracks = graph.asset.tracks(withMediaType: .audio)
      guard !tracks.isEmpty else { throw EditError.message(L("时间线上没有可导出的音频。")) }
      origin = time(window.lowerBound)
      reader = try AVAssetReader(asset: graph.asset)
      graph.retainAudio(on: reader)
      let mix = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: settings)
      mix.audioMix = graph.audio
      mix.audioTimePitchAlgorithm = .spectral
      output = mix
      direct = false
    }
    try Task.checkCancellation()
    output.alwaysCopiesSampleData = false
    guard reader.canAdd(output) else { throw Failure.incompatible }
    reader.add(output)
    reader.timeRange = CMTimeRange(start: origin, duration: duration)
    guard reader.startReading() else { throw Failure.incompatible }
  }

  func prime() throws {
    try Task.checkCancellation()
    pending = output.copyNextSampleBuffer()
    try Task.checkCancellation()
    guard pending != nil else { throw Failure.incompatible }
  }

  func cancel() {
    if reader.status == .reading { reader.cancelReading() }
  }

  func next() throws -> AnalyzerInput? {
    try autoreleasepool {
      while position < length {
        try Task.checkCancellation()
        if pending == nil && !drained {
          pending = output.copyNextSampleBuffer()
          if pending == nil {
            try Task.checkCancellation()
            guard reader.status == .completed else { throw Failure.incompatible }
            drained = true
          }
        }
        var start = length
        if let packet = pending {
          guard packet.numSamples > 0 else { pending = nil; continue }
          guard packet.presentationTimeStamp.isNumeric, CMSampleBufferDataIsReady(packet),
            let description = packet.formatDescription,
            let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee,
            asbd.mFormatID == kAudioFormatLinearPCM, asbd.mSampleRate == format.sampleRate,
            asbd.mChannelsPerFrame == 1, asbd.mBitsPerChannel == format.streamDescription.pointee.mBitsPerChannel,
            (asbd.mFormatFlags & kAudioFormatFlagIsFloat) == (format.streamDescription.pointee.mFormatFlags & kAudioFormatFlagIsFloat)
          else { throw Failure.incompatible }
          start = Int(CMTimeConvertScale(packet.presentationTimeStamp - origin,
                                         timescale: rate, method: .default).value)
        }
        // Keep real gaps on the timeline. Round absolute timestamps, never
        // accumulate per-packet rounding error on long recordings.
        let silence = start > position
        let count: Int
        let skip = max(0, position - start)
        if silence {
          count = min(start - position, length - position, Int(rate) / 2)
        } else if let packet = pending {
          count = min(packet.numSamples - skip, length - position)
          if count <= 0 { pending = nil; continue }
        } else { throw Failure.incompatible }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))
        else { throw Failure.incompatible }
        buffer.frameLength = AVAudioFrameCount(count)
        if silence {
          let data = buffer.mutableAudioBufferList.pointee.mBuffers
          guard let address = data.mData else { throw Failure.incompatible }
          memset(address, 0, Int(data.mDataByteSize))
        } else if let packet = pending {
          guard CMSampleBufferCopyPCMDataIntoAudioBufferList(packet, at: Int32(skip),
            frameCount: Int32(count), into: buffer.mutableAudioBufferList) == noErr else { throw Failure.incompatible }
          pending = nil
        }
        let timestamp = CMTime(value: Int64(position), timescale: rate)
        position += count
        return AnalyzerInput(buffer: buffer, bufferStartTime: timestamp)
      }
      finished = true
      return nil
    }
  }
}
#endif
