import AVFoundation
import AudioToolbox

/// A temporary PCM clip with optional noise reduction and a transposed sample
/// rate. AVFoundation fits it to the authored duration in the shared audio mix.
final class ProcessedAudio {
  private let storage: MediaScratch.File
  let readable: AVURLAsset
  private init(storage: MediaScratch.File) {
    self.storage = storage
    readable = AVURLAsset(url: storage.url)
  }
  static let cacheLimit: Int64 = 160 * 1024 * 1024
  private static let cacheLock = NSLock()
  private static var cache = [String: (audio: ProcessedAudio, size: Int64, use: UInt64)]()
  private static var cacheBytes: Int64 = 0
  private static var usage: UInt64 = 0

  static func clearCache() {
    cacheLock.withLock {
      cache.removeAll()
      cacheBytes = 0
    }
  }

  private static func hit(_ key: String) -> ProcessedAudio? {
    cacheLock.withLock {
      guard var found = cache[key] else { return nil }
      usage += 1
      found.use = usage
      cache[key] = found
      return found.audio
    }
  }

  private static func remember(_ audio: ProcessedAudio, as key: String, size: Int64) -> ProcessedAudio {
    guard size <= cacheLimit else { return audio }
    return cacheLock.withLock {
      if let previous = cache[key]?.audio { return previous }
      while cacheBytes + size > cacheLimit, let oldest = cache.min(by: { $0.value.use < $1.value.use }) {
        cacheBytes -= oldest.value.size
        cache.removeValue(forKey: oldest.key)
      }
      usage += 1
      cache[key] = (audio, size, usage)
      cacheBytes += size
      return audio
    }
  }
  static func make(
    _ asset: AVURLAsset, track: AVAssetTrack, range: CMTimeRange, semitones: Double,
    denoise: Double, tempo: Double, cancelled: () -> Bool
  ) throws -> ProcessedAudio {
    let props = try asset.url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
    let key =
      "\(asset.url.standardizedFileURL.path)|\(props.fileSize ?? 0)|\(props.contentModificationDate?.timeIntervalSince1970 ?? 0)|\(track.trackID)|\(range.start.seconds.bitPattern)|\(range.duration.seconds.bitPattern)|\(semitones.bitPattern)|\(denoise.bitPattern)|\(tempo)"
    if let cached = hit(key) { return cached }
    let needsFilter = denoise > 0 || tempo > 1
    let storage = try MediaScratch.shared.make(.caf)
    defer { withExtendedLifetime(storage) {} }
    let destination = storage.url
    let reader = try AVAssetReader(asset: asset)
    reader.timeRange = range
    guard let description = track.formatDescriptions.first,
      let original = CMAudioFormatDescriptionGetStreamBasicDescription(
        description as! CMFormatDescription)?.pointee
    else {
      throw EditError.message(L("无法读取音频格式。"))
    }
    let rawPCM =
      !needsFilter && original.mFormatID == kAudioFormatLinearPCM && original.mBytesPerFrame > 0
      && (original.mFormatFlags & kAudioFormatFlagIsNonInterleaved) == 0
    let settings: [String: Any] = [
      AVSampleRateKey: original.mSampleRate, AVNumberOfChannelsKey: Int(original.mChannelsPerFrame),
      AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16,
      AVLinearPCMIsFloatKey: false,
      AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
    ]
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: rawPCM ? nil : settings)
    output.alwaysCopiesSampleData = false
    guard reader.canAdd(output) else { throw EditError.message(L("无法读取变调音频。")) }
    reader.add(output)
    guard reader.startReading() else {
      throw EditError.message(L("无法启动音频解码。") + (reader.error?.localizedDescription ?? ""))
    }
    var file: AudioFileID?
    var position: Int64 = 0
    var sampleRate = original.mSampleRate
    defer { if let file { AudioFileClose(file) } }
    while let sample = output.copyNextSampleBuffer() {
      if cancelled() {
        reader.cancelReading()
        throw EditError.message(L("音频处理已取消。"))
      }
      guard CMSampleBufferGetNumSamples(sample) > 0 else { continue }
      try autoreleasepool {
        guard let desc = CMSampleBufferGetFormatDescription(sample),
          var format = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee,
          let block = CMSampleBufferGetDataBuffer(sample), format.mBytesPerFrame > 0
        else { throw EditError.message(L("不支持该音频格式。")) }
        let hz = format.mSampleRate
        if file == nil {
          sampleRate = hz
          if !needsFilter { format.mSampleRate *= pow(2, semitones / 12) }
          guard
            AudioFileCreateWithURL(
              destination as CFURL, kAudioFileCAFType, &format, .eraseFile, &file) == noErr
          else { throw EditError.message(L("无法创建变调音频缓存。")) }
        }
        let pts = CMSampleBufferGetPresentationTimeStamp(sample).seconds
        let bpf = Int(format.mBytesPerFrame)
        let sampleCount = CMBlockBufferGetDataLength(block) / bpf
        let offset = bound(Int(((range.start.seconds - pts) * hz).rounded()), 0, sampleCount)
        let end = bound(Int(((range.end.seconds - pts) * hz).rounded()), offset, sampleCount)
        let byteCount = (end - offset) * bpf
        guard byteCount > 0, let file else { return }
        var bytes = [UInt8](repeating: 0, count: byteCount)
        guard
          CMBlockBufferCopyDataBytes(
            block, atOffset: offset * bpf, dataLength: byteCount, destination: &bytes) == noErr
        else { throw EditError.message(L("读取音频样本失败。")) }
        var count = UInt32(byteCount)
        guard AudioFileWriteBytes(file, false, position, &count, bytes) == noErr,
          Int(count) == byteCount
        else { throw EditError.message(L("写入变调音频失败。")) }
        position += Int64(count)
      }
    }
    guard reader.status == .completed, position > 0 else {
      throw EditError.message(L("未能解码所选范围的音频样本。") + (reader.error?.localizedDescription ?? ""))
    }
    if let outputFile = file {
      AudioFileClose(outputFile)
      file = nil
    }
    let outputFile = needsFilter
      ? try filterPCM(from: storage.url, sampleRate: sampleRate, strength: denoise,
                        semitones: semitones, tempo: tempo, duration: range.duration.seconds,
                        cancelled: cancelled)
      : storage
    let result = ProcessedAudio(storage: outputFile)
    let size = try? outputFile.url.resourceValues(forKeys: [.fileSizeKey]).fileSize
    return size.map { remember(result, as: key, size: Int64($0)) } ?? result
  }

  private static func filterPCM(
    from input: URL, sampleRate: Double, strength: Double, semitones: Double, tempo: Double, duration: Double, cancelled: () -> Bool
  ) throws -> MediaScratch.File {
    guard !cancelled() else { throw EditError.message(L("音频处理已取消。")) }
    let helper = WebMImport.helper
    guard FileManager.default.isExecutableFile(atPath: helper.path) else {
      throw EditError.message(L("无法找到本地音频处理工具。"))
    }
    let output = try MediaScratch.shared.make(.caf)
    let log = try MediaScratch.shared.make(.log)
    try Data().write(to: log.url)
    let diagnostics = try FileHandle(forWritingTo: log.url)
    defer { try? diagnostics.close() }
    // The bundled filter emits two hops of latency. Pad before it and trim
    // afterwards in samples to preserve both timing and the full audio tail.
    let latency = 2 * Int(sampleRate / 80)
    let reduction = max(0.01, 30 * strength)
    let floor = -48 + 18 * strength
    var stages: [String] = []
    if strength > 0 {
      stages.append("apad=pad_len=\(latency),afftdn=nr=\(reduction):nf=\(floor):gs=5,"
        + "atrim=start_sample=\(latency),asetpts=PTS-STARTPTS")
    }
    let newRate = Int((sampleRate * pow(2, semitones / 12)).rounded())
    if semitones != 0 { stages.append("asetrate=\(newRate)") }
    if tempo > 1 {
      // Pitch first, then stretch to exactly the requested number of 48 kHz
      // samples. Avoid a second spectral stretch in the system mixer.
      stages.append("aresample=48000")
      var remaining = tempo * sampleRate / Double(newRate)
      var seconds = duration * sampleRate / Double(newRate)
      while remaining > 1 {
        // Larger atempo factors skip samples. Flush and trim each analysis window.
        let step = min(2, remaining)
        remaining /= step
        seconds /= step
        let count = max(1, Int((seconds * 48000).rounded()))
        stages.append("apad=pad_len=9600,atempo=\(step),atrim=end_sample=\(count),asetpts=PTS-STARTPTS")
      }
    }
    let filter = stages.joined(separator: ",")
    let process = Process()
    process.executableURL = helper
    process.arguments = [
      "-hide_banner", "-nostdin", "-loglevel", "error", "-i", input.path, "-af", filter,
      "-c:a", "pcm_s16le", "-f", "caf", output.url.path,
    ]
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = diagnostics
    process.qualityOfService = .userInitiated
    try process.run()
    while process.isRunning && !cancelled() { Thread.sleep(forTimeInterval: 0.02) }
    if process.isRunning { process.terminate() }
    process.waitUntilExit()
    if cancelled() { throw EditError.message(L("音频处理已取消。")) }
    guard process.terminationStatus == 0 else {
      let details = (try? String(contentsOf: log.url, encoding: .utf8)) ?? ""
      throw EditError.message(L("音频处理失败。") + " " + String(details.suffix(500)))
    }
    return output
  }
}
