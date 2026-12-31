import CryptoKit
import Darwin
import Foundation

enum InferenceModels: String {
  case image = "RealPLKSR"
  case vocals = "VocalSeparation"

  private struct Weight {
    let name: String
    let url: String
    let size: Int
    let digest: String
  }

  private var weights: [Weight] {
    switch self {
    case .image:
      return [Weight(name: "model_x4.onnx",
        url: "https://huggingface.co/notaneimu/onnx-image-models/resolve/4cd6fa6bf614d37d00350c6cac174897582ed4bc/4xNomosWebPhoto_RealPLKSR.onnx",
        size: 29_943_222, digest: "012c34d6223af4cc65f30f3aae26b63e1eea101652471cbbaff83066651ccbe5")]
    case .vocals:
      let base = "https://huggingface.co/csukuangfj/sherpa-onnx-spleeter-2stems-fp16/resolve/93ba771/"
      return [
        Weight(name: "vocals.fp16.onnx", url: base + "vocals.fp16.onnx", size: 19_681_017,
               digest: "24cef84aedcd1fe87c0b743ef3370ad34dc1fabf6c9014d6128a75a538c7b668"),
        Weight(name: "accompaniment.fp16.onnx", url: base + "accompaniment.fp16.onnx", size: 19_681_024,
               digest: "d14cea55793cc531a5875f5f4da08207d1c5ab9292e8e0099a104eecb014fcc0"),
      ]
    }
  }

  func prepare(in resources: URL, progress: @escaping (Double) async -> Void) async throws -> URL {
    let files = weights
    let bundled = resources.appendingPathComponent(rawValue, isDirectory: true)
    // The offline build also accepts losslessly packed weights. The worker
    // verifies the original bytes before passing them to ONNX Runtime.
    if files.allSatisfy({ weight in
      let original = bundled.appendingPathComponent(weight.name)
      return Self.size(of: original) == weight.size ||
        FileManager.default.isReadableFile(atPath: original.appendingPathExtension("zip").path)
    }) {
      return bundled
    }
    let fm = FileManager.default
    let folder = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent(Bundle.main.bundleIdentifier ?? "local.framecut.editor", isDirectory: true)
      .appendingPathComponent("InferenceModels", isDirectory: true)
      .appendingPathComponent(rawValue, isDirectory: true)
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    let lock = open(folder.appendingPathComponent(".download-lock").path, O_CREAT | O_RDWR, 0o600)
    guard lock >= 0 else { throw POSIXError(.EIO) }
    defer { close(lock) }
    while flock(lock, LOCK_EX | LOCK_NB) != 0 {
      guard errno == EWOULDBLOCK || errno == EINTR else { throw POSIXError(.EIO) }
      try await Task.sleep(for: .milliseconds(250))
    }
    defer { flock(lock, LOCK_UN) }

    let total = files.reduce(0) { $0 + $1.size }
    let configuration = URLSessionConfiguration.ephemeral
    configuration.urlCache = nil
    configuration.timeoutIntervalForRequest = 45
    let session = URLSession(configuration: configuration)
    defer { session.invalidateAndCancel() }
    var completed = 0
    for weight in files {
      try Task.checkCancellation()
      let target = folder.appendingPathComponent(weight.name)
      if try !Self.matches(weight, at: target) {
        let offset = completed
        let delegate = DownloadProgress { bytes in
          await progress(Double(offset + min(bytes, weight.size)) / Double(total))
        }
        let temporary: URL
        let response: URLResponse
        do {
          (temporary, response) = try await session.download(from: URL(string: weight.url)!, delegate: delegate)
        } catch {
          try Task.checkCancellation()
          throw EditError.message(L("首次使用需要下载模型。请检查网络后重试。"))
        }
        defer { try? fm.removeItem(at: temporary) }
        guard (response as? HTTPURLResponse)?.statusCode == 200,
          try Self.matches(weight, at: temporary)
        else { throw EditError.message(L("模型下载不完整或校验失败，请重试。")) }
        try Task.checkCancellation()
        let staged = folder.appendingPathComponent(".download-" + weight.name)
        defer { try? fm.removeItem(at: staged) }
        if fm.fileExists(atPath: staged.path) { try fm.removeItem(at: staged) }
        try fm.moveItem(at: temporary, to: staged)
        // Both paths are now on the same volume. Publish only a verified file.
        guard rename(staged.path, target.path) == 0 else { throw POSIXError(.EIO) }
      }
      completed += weight.size
      await progress(Double(completed) / Double(total))
    }
    return folder
  }

  private static func size(of url: URL) -> Int? {
    try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize
  }

  private static func matches(_ weight: Weight, at url: URL) throws -> Bool {
    guard size(of: url) == weight.size else { return false }
    let file = try FileHandle(forReadingFrom: url)
    defer { try? file.close() }
    var digest = SHA256()
    while let bytes = try file.read(upToCount: 1 << 20), !bytes.isEmpty {
      try Task.checkCancellation()
      digest.update(data: bytes)
    }
    return digest.finalize().map { String(format: "%02x", $0) }.joined() == weight.digest
  }

  private final class DownloadProgress: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let report: @Sendable (Int) async -> Void
    private var last = 0.0

    init(report: @escaping @Sendable (Int) async -> Void) { self.report = report }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}

    func urlSession(
      _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
      totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
    ) {
      let now = ProcessInfo.processInfo.systemUptime
      guard now - last >= 0.2 else { return }
      last = now
      Task { await report(Int(totalBytesWritten)) }
    }
  }
}
