import CryptoKit
import Foundation
import UniformTypeIdentifiers

enum WebMImport {
  static var contentTypes: [UTType] {
    [.movie, .audio, .image, UTType(filenameExtension: "webm") ?? .movie]
  }

  static func matches(_ url: URL) -> Bool {
    url.isFileURL && url.pathExtension.caseInsensitiveCompare("webm") == .orderedSame
  }

  static var helper: URL {
    Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/ffmpeg")
  }

  private static var library: URL {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent(Bundle.main.bundleIdentifier ?? "local.framecut.editor")
      .appendingPathComponent("ImportedWebM", isDirectory: true)
  }

  static func inspectForEditing(
    _ input: URL, helper: URL = WebMImport.helper, library: URL? = nil, scratch: MediaScratch = .shared
  ) throws -> Media {
    guard matches(input) else { return try inspect(input) }
    let source = input.resolvingSymlinksInPath().standardizedFileURL
    let identity = try fingerprint(source)
    let files = FileManager.default
    let folder = (library ?? Self.library).appendingPathComponent(identity, isDirectory: true)
    let name = String(decoding: input.deletingPathExtension().lastPathComponent.utf8.prefix(208), as: UTF8.self)
    let editURL = folder.appendingPathComponent(name).appendingPathExtension("mp4")
    if files.fileExists(atPath: editURL.path), let ready = try? inspect(editURL) { return ready }

    guard files.isExecutableFile(atPath: helper.path) else {
      throw EditError.message(L("当前应用缺少 WebM 解码组件。"))
    }
    try files.createDirectory(at: folder, withIntermediateDirectories: true)
    let stage = try scratch.make(.video, beside: folder)
    let log = try scratch.make(.log)
    defer { withExtendedLifetime((stage, log)) {} }
    try Data().write(to: log.url)
    let errors = try FileHandle(forWritingTo: log.url)
    defer { try? errors.close() }

    let process = Process()
    process.executableURL = helper
    process.arguments = [
      "-hide_banner", "-nostdin", "-loglevel", "error", "-xerror",
      "-protocol_whitelist", "file", "-f", "matroska", "-i", source.path,
      "-map", "0:v:0?", "-map", "0:a:0?", "-map_metadata", "-1", "-map_chapters", "-1",
      "-c:v", "h264_videotoolbox", "-allow_sw", "1", "-q:v", "78", "-g", "60",
      "-vf", "pad=ceil(iw/2)*2:ceil(ih/2)*2", "-pix_fmt", "yuv420p", "-fps_mode", "passthrough",
      "-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart", "-f", "mp4", stage.url.path,
    ]
    process.standardOutput = FileHandle.nullDevice
    process.standardError = errors
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
      let diagnostics = readError(from: log.url)
      let title = L("无法导入 WebM「\(input.lastPathComponent)」。")
      throw EditError.message(diagnostics.isEmpty ? title : title + "\n" + diagnostics)
    }
    guard try fingerprint(source) == identity else {
      throw EditError.message(L("WebM 文件在导入时发生了变化。请重新导入。"))
    }
    var converted = try inspect(stage.url)
    do {
      try ExportJob.commit(stage.url, editURL)
    } catch {
      if let ready = try? inspect(editURL) { return ready }
      throw error
    }
    converted.path = editURL.path
    return converted
  }

  private static func fingerprint(_ source: URL) throws -> String {
    let values = try FileManager.default.attributesOfItem(atPath: source.path)
    guard values[.type] as? FileAttributeType == .typeRegular, let size = values[.size] as? NSNumber,
      let date = values[.modificationDate] as? Date else {
      throw EditError.message(L("无法读取 WebM「\(source.lastPathComponent)」。"))
    }
    let key = ["1", source.path, size.stringValue, String(date.timeIntervalSinceReferenceDate),
      (values[.systemNumber] as? NSNumber)?.stringValue ?? "",
      (values[.systemFileNumber] as? NSNumber)?.stringValue ?? ""]
    let data = Data(key.joined(separator: "\0").utf8)
    return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }

  private static func readError(from url: URL) -> String {
    guard let handle = try? FileHandle(forReadingFrom: url) else { return "" }
    defer { try? handle.close() }
    return String(decoding: (try? handle.read(upToCount: 2048)) ?? Data(), as: UTF8.self)
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }
}
