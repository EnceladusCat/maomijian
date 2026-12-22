import Foundation

/// AVFoundation can trap inside copyNextSampleBuffer before returning an error.
/// An estimate is optional. Keep all of its readers and encoders out of the editor.
final class ExportEstimate {
  private struct Request: Codable {
    let project: Project
    let settings: ExportSettings
    let span: Range<Int>?
  }

  static let argument = "--estimate-export-size"
  private let lock = NSLock()
  private var stopped = false
  private var cancelled: Bool { lock.withLock { stopped } }
  func cancel() { lock.withLock { stopped = true } }

  func measure(_ project: Project, settings: ExportSettings, span: Range<Int>?) throws -> Int64 {
    guard !cancelled else { throw CancellationError() }
    let input = try MediaScratch.shared.make(.json)
    defer { withExtendedLifetime(input) {} }
    let request = Request(project: project, settings: settings, span: span)
    try JSONEncoder().encode(request).write(to: input.url)
    let file = try FileHandle(forReadingFrom: input.url)
    defer { try? file.close() }
    let process = Process()
    process.executableURL = Bundle.main.executableURL
    process.arguments = [Self.argument]
    process.standardInput = file
    let output = Pipe()
    process.standardOutput = output
    process.qualityOfService = .utility
    let finished = DispatchSemaphore(value: 0)
    process.terminationHandler = { _ in finished.signal() }
    guard !cancelled else { throw CancellationError() }
    try process.run()
    // Only this serial worker touches Process. Cancelling a sheet never calls
    // cancelReading concurrently with the decoder or blocks the main thread.
    let deadline = DispatchTime.now() + 120
    while finished.wait(timeout: .now() + .milliseconds(50)) == .timedOut {
      if cancelled || DispatchTime.now() >= deadline {
        if process.isRunning { process.terminate() }
        _ = finished.wait(timeout: .now() + 2)
        try? MediaScratch.shared.cleanAbandoned()
        throw CancellationError()
      }
    }
    guard process.terminationReason == .exit, process.terminationStatus == 0,
      let data = try output.fileHandleForReading.readToEnd(),
      let text = String(data: data, encoding: .utf8),
      let bytes = Int64(text.trimmingCharacters(in: .whitespacesAndNewlines)), bytes > 0
    else {
      try? MediaScratch.shared.cleanAbandoned()
      throw EditError.message(L("无法读取抽样文件大小。"))
    }
    return bytes
  }

  static func runWorker() throws {
    defer { MediaScratch.shared.close() }
    let request = try JSONDecoder().decode(Request.self, from: FileHandle.standardInput.readDataToEndOfFile())
    let project = try request.project.checked()
    guard [720, 1080].contains(request.settings.short),
      request.span.map({ !$0.isEmpty && $0.lowerBound >= 0 && $0.upperBound <= project.duration }) ?? true
    else { throw EditError.message(L("无法读取抽样文件大小。")) }
    let bytes = try ExportJob().sampleSize(project, settings: request.settings, span: request.span)
    try FileHandle.standardOutput.write(contentsOf: Data(String(bytes).utf8))
  }
}
