import AVFoundation
import Foundation

enum VocalSeparation {
  struct Output {
    let folder: URL
    let tracks: [Media]

    func discard() { try? FileManager.default.removeItem(at: folder) }
  }

  private static let inputBytesPerFrame = 4

  static func run(
    source: Clip, media: Media, bundle: Bundle = .main, scratch: MediaScratch = .shared,
    support: URL? = nil, progress: @escaping @MainActor (Double) -> Void
  ) async throws -> Output {
    guard let resources = bundle.resourceURL else { throw EditError.message(L("缺少本地人声分离模型。")) }
    let root = resources.appendingPathComponent("VocalSeparation")
    let python = resources.appendingPathComponent("Audio8/python/bin/python3")
    let script = root.appendingPathComponent("separate.py")
    let files = FileManager.default
    guard files.isExecutableFile(atPath: python.path),
      ["separate.py", "vocals.fp16.onnx", "accompaniment.fp16.onnx"].allSatisfy({
        files.isReadableFile(atPath: root.appendingPathComponent($0).path)
      }) else { throw EditError.message(L("缺少本地人声分离模型。")) }
    let input = try scratch.make(.caf)
    let report = try scratch.make(.log)
    let vocals = try scratch.make(.caf)
    let accompaniment = try scratch.make(.caf)
    defer { withExtendedLifetime((input, report, vocals, accompaniment)) {} }
    let localMedia = support ?? files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent(bundle.bundleIdentifier ?? "local.framecut.editor")
      .appendingPathComponent("VocalStems")
    try await prepareAudio(source: source, media: media, input: input.url, scratch: scratch)
    await progress(0.1)
    var last = 0
    let result = try await LocalInference.run(python, arguments: [
      "-IB", script.path, input.url.path, vocals.url.path, accompaniment.url.path, root.path, report.url.path,
    ], scratch: scratch, label: "Spleeter") {
      guard let value = try? String(contentsOf: report.url, encoding: .ascii) else { return }
      let counts = value.split(separator: "/").compactMap { Int($0) }
      guard counts.count == 2, counts[1] > 0, counts[0] > last, counts[0] <= counts[1] else { return }
      last = counts[0]
      await progress(0.1 + 0.9 * Double(last) / Double(counts[1]))
    }
    guard result == 0 else { throw EditError.message(L("无法完成人声分离。")) }

    try Task.checkCancellation()
    let folder = localMedia.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try files.createDirectory(at: folder, withIntermediateDirectories: true)
    var keep = false
    defer { if !keep { try? files.removeItem(at: folder) } }
    let name = String(media.name.prefix(45))
    var tracks: [Media] = []
    for (file, title) in [(vocals, L("人声")), (accompaniment, L("伴奏"))] {
      try Task.checkCancellation()
      var asset = try inspect(file.url)
      guard asset.audio, !asset.video, asset.frames == source.length else {
        throw EditError.message(L("分离音轨与原片段时长不一致。"))
      }
      let destination = folder.appendingPathComponent(name + " · " + title + ".caf")
      try files.moveItem(at: file.url, to: destination)
      asset.path = destination.path
      tracks.append(asset)
    }
    keep = true
    return Output(folder: folder, tracks: tracks)
  }

  private static func prepareAudio(source: Clip, media: Media, input: URL, scratch: MediaScratch) async throws {
    let rendered = try scratch.make(.caf)
    defer { withExtendedLifetime(rendered) {} }
    try writeAudio(source: source, media: media, to: rendered.url)
    let result = try await LocalInference.run(WebMImport.helper, arguments: [
      "-hide_banner", "-nostdin", "-loglevel", "error", "-i", rendered.url.path,
      "-ar", "44100", "-c:a", "pcm_s16le", "-f", "caf", input.path,
    ], scratch: scratch, label: "Spleeter")
    guard result == 0 else { throw EditError.message(L("无法读取片段声音。")) }
  }

  private static func writeAudio(source: Clip, media: Media, to url: URL) throws {
    // Keep timeline timing and the export sample rate when rendering retimed audio.
    let sampleRate = ExportJob.audioSampleRate
    var isolated = Project()
    isolated.assets = [media]
    isolated.clips = [source]
    let graph = try buildMediaGraph(isolated, includeVideo: false) { Task.isCancelled }
    let reader = try AVAssetReader(asset: graph.asset)
    graph.retainAudio(on: reader)
    let tracks = graph.asset.tracks(withMediaType: .audio)
    guard !tracks.isEmpty else { throw EditError.message(L("片段没有可分离的声音。")) }
    let stream = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
      AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: Int(sampleRate), AVNumberOfChannelsKey: 2,
      AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
      AVLinearPCMIsNonInterleaved: false,
    ])
    stream.audioMix = graph.audio
    stream.audioTimePitchAlgorithm = .spectral
    stream.alwaysCopiesSampleData = false
    guard reader.canAdd(stream) else { throw EditError.message(L("无法读取片段声音。")) }
    reader.add(stream)
    let readStart = time(max(0, source.start - 3 * fps))
    reader.timeRange = CMTimeRange(start: readStart, end: time(source.end))
    guard reader.startReading() else { throw EditError.message(L("无法读取片段声音。")) }
    defer { if reader.status == .reading { reader.cancelReading() } }
    let samplesPerFrame = Int(sampleRate) / fps
    let timelineOffset = source.start * samplesPerFrame
    let limit = source.length * samplesPerFrame
    let header = inputCAFHeader(sampleRate: sampleRate, frames: limit)
    try header.write(to: url)
    let file = try FileHandle(forWritingTo: url)
    defer { try? file.close() }
    try file.seek(toOffset: UInt64(header.count))
    var written = 0
    while let sample = stream.copyNextSampleBuffer() {
      try Task.checkCancellation()
      try autoreleasepool {
        let stamp = sample.presentationTimeStamp
        guard stamp.isNumeric, let buffer = sample.dataBuffer else { return }
        let origin = Int(stamp.convertScale(sampleRate, method: .roundHalfAwayFromZero).value) - timelineOffset
        let first = max(written, max(0, origin))
        let last = min(limit, origin + sample.numSamples)
        guard first < last else { return }
        var data = Data(count: (last - first) * inputBytesPerFrame)
        let copied = data.withUnsafeMutableBytes { bytes in
          CMBlockBufferCopyDataBytes(buffer, atOffset: (first - origin) * inputBytesPerFrame,
                                    dataLength: bytes.count, destination: bytes.baseAddress!)
        }
        guard copied == noErr else { throw EditError.message(L("无法读取片段声音。")) }
        if first > written { try file.seek(toOffset: UInt64(header.count + first * inputBytesPerFrame)) }
        try file.write(contentsOf: data)
        written = last
      }
    }
    guard reader.status == .completed, written > 0 else {
      throw EditError.message(L("无法读取片段声音。"))
    }
    // The final gap, if any, is silence. Both stems match the clip exactly.
    try file.truncate(atOffset: UInt64(header.count + limit * inputBytesPerFrame))
  }

  private static func inputCAFHeader(sampleRate: Int32, frames: Int) -> Data {
    // CAF's 64-bit data size supports the full timeline length.
    var header = Data("caff".utf8)
    func append<T: FixedWidthInteger>(_ value: T) {
      withUnsafeBytes(of: value.bigEndian) { header.append(contentsOf: $0) }
    }
    append(UInt16(1))
    append(UInt16(0))
    header.append(contentsOf: "desc".utf8)
    append(UInt64(32))
    append(Double(sampleRate).bitPattern)
    header.append(contentsOf: "lpcm".utf8)
    let description: [UInt32] = [2, UInt32(inputBytesPerFrame), 1, 2, 16]
    for field in description { append(field) }
    header.append(contentsOf: "data".utf8)
    append(UInt64(frames * inputBytesPerFrame + 4))
    append(UInt32(0))
    return header
  }
}

extension Project {
  mutating func insertVocalStems(_ tracks: [Media], for source: Clip) -> [Clip] {
    guard tracks.count == 2, tracks.allSatisfy({ $0.audio && !$0.video && $0.frames == source.length }),
      let index = clips.firstIndex(where: { $0.id == source.id && $0.sameSource(as: source) }) else { return [] }
    let family = clips[index].audioFamily
    let stems = tracks.map { media -> Clip in
      var stem = Clip(kind: .audio, asset: media.id, start: source.start, length: source.length)
      stem.audioLink = family
      return stem
    }
    clips[index].volume = 0
    assets += tracks
    clips += stems
    return stems
  }
}
