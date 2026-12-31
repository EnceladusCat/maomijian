import AVFoundation
import SwiftUI

/// Decodes a small source frame while the playhead moves, then draws the
/// existing composition at that time. AVPlayer retains the last full frame
/// and does its frame-accurate seek when the pointer is released.
final class ScrubPreview: ObservableObject {
  struct Frame {
    let number: Int
    let image: CGImage
  }

  final class Source {
    let generator: AVAssetImageGenerator
    private let asset: AVURLAsset
    private let limit: CGSize
    func makeGenerator() -> AVAssetImageGenerator {
      let other = AVAssetImageGenerator(asset: asset)
      other.maximumSize = limit
      return other
    }
    private(set) var used = false

    func markUsed() { used = true }

    init(_ path: String, size: CGSize) {
      asset = AVURLAsset(url: URL(fileURLWithPath: path))
      generator = AVAssetImageGenerator(asset: asset)
      limit = CGSize(width: max(size.width, size.height), height: max(size.width, size.height))
      generator.maximumSize = limit
    }
  }

  struct Request {
    let frame: Int
    let slice: Slice
    let clip: Clip
    let source: Source
    let transform: CGAffineTransform
    let bounds: Range<Int>
    let painter: FramePainter

    func moving(to frame: Int) -> Self {
      Self(frame: frame, slice: slice, clip: clip, source: source, transform: transform,
           bounds: bounds, painter: painter)
    }

    func render(using generator: AVAssetImageGenerator, fine: Bool) async -> Frame? {
      let lower = max(bounds.lowerBound, frame - 4)
      let upper = min(bounds.upperBound - 1, frame + 4)
      guard lower <= frame, upper >= frame else { return nil }
      let sourceFrame = clip.sourceFrame(at: frame)
      let sourceTime = CMTime(seconds: sourceFrame / Double(fps), preferredTimescale: 600_000)
      generator.requestedTimeToleranceBefore = fine ? .zero : CMTime(
        seconds: (sourceFrame - clip.sourceFrame(at: lower)) / Double(fps), preferredTimescale: 600_000)
      generator.requestedTimeToleranceAfter = fine ? .zero : CMTime(
        seconds: (clip.sourceFrame(at: upper) - sourceFrame) / Double(fps), preferredTimescale: 600_000)
      guard let decoded = try? await generator.image(at: sourceTime), !Task.isCancelled else { return nil }
      let sourceOffset = (decoded.actualTime - sourceTime).seconds
      guard sourceOffset.isFinite else { return nil }
      let actual = frame + Int((sourceOffset * Double(fps) / clip.effectiveRate).rounded())
      guard (lower...upper).contains(actual) else { return nil }
      let picture = Picture(image: decoded.image, transform: transform)
      guard let context = bitmap(Int(painter.size.width), Int(painter.size.height)) else { return nil }
      painter.paint(context, frame: actual, active: slice.compositedClips) { id in
        id == clip.id ? picture : nil
      }
      if !slice.inlineCaptions.isEmpty { painter.paintCaptions(context, frame: actual, active: slice.inlineCaptions) }
      guard let image = context.makeImage() else { return nil }
      return Frame(number: actual, image: image)
    }
  }

  @Published private(set) var frame: Frame?
  // Each generator owns one request at a time. A second slot can overlap
  // decoding with composition. Never queue more than the latest input.
  private var occupied = Set<Int>()
  private var serial = 0
  private var displayedSerial = 0
  private var previousTarget: Int?
  private var fine = false
  private var secondary: (source: Source, generator: AVAssetImageGenerator)?
  private var currentClip: UUID?
  private var next: Request?
  private var session: UUID?
  private var latestTarget: ((Int) -> Request?)?
  private(set) var decodeDelay = 0.028
  private var onFailure: ((Int) -> Void)?

  func update(
    _ request: Request, session id: UUID,
    latest: @escaping (Int) -> Request?, failure: @escaping (Int) -> Void
  ) {
    fine = session == id && previousTarget.map { abs($0 - request.frame) <= 4 } == true
    previousTarget = request.frame
    currentClip = request.clip.id
    session = id
    latestTarget = latest
    onFailure = failure
    next = request
    decodeNext()
  }

  // Prime the decoder using normal playback time, without displaying a frame.
  func warm(_ source: Source, at frame: Double) {
    guard !source.used, occupied.isEmpty, session == nil else { return }
    source.markUsed()
    occupied.insert(0)
    let work = Task.detached(priority: .utility) {
      let tolerance = CMTime(seconds: 0.4, preferredTimescale: 600)
      source.generator.requestedTimeToleranceBefore = tolerance
      source.generator.requestedTimeToleranceAfter = tolerance
      _ = try? await source.generator.image(
        at: CMTime(seconds: frame / Double(fps), preferredTimescale: 600_000))
    }
    Task { @MainActor [weak self] in
      await work.value
      guard let self else { return }
      self.occupied.remove(0)
      self.decodeNext()
    }
  }

  func stopKeepingImage() {
    session = nil
    currentClip = nil
    secondary = nil
    previousTarget = nil
    next = nil
    latestTarget = nil
    onFailure = nil
  }

  func clear() {
    stopKeepingImage()
    if frame != nil { frame = nil }
  }

  private func decodeNext() {
    guard let request = next, let id = session, occupied.count < 2 else { return }
    let slot = occupied.contains(0) ? 1 : 0
    occupied.insert(slot)
    serial += 1
    let ticket = serial
    let generator: AVAssetImageGenerator
    if slot == 0 {
      generator = request.source.generator
    } else if let secondary, secondary.source === request.source {
      generator = secondary.generator
    } else {
      generator = request.source.makeGenerator()
      secondary = (request.source, generator)
    }
    let precise = fine
    request.source.markUsed()
    next = nil
    let adjusted = latestTarget?(request.frame) ?? request
    let started = CACurrentMediaTime()
    let work = Task.detached(priority: .userInitiated) { await adjusted.render(using: generator, fine: precise) }
    Task { @MainActor [weak self] in
      let updated = await work.value
      guard let self else { return }
      self.occupied.remove(slot)
      if self.session == id, ticket > self.displayedSerial, self.currentClip == adjusted.clip.id {
        if let updated {
          let delay = bound(CACurrentMediaTime() - started, 0.008, 0.070)
          self.decodeDelay = 0.7 * self.decodeDelay + 0.3 * delay
          self.displayedSerial = ticket
          if self.frame?.number != updated.number { self.frame = updated }
        } else if self.next == nil && self.serial == ticket {
          self.onFailure?(request.frame)
        }
      }
      self.decodeNext()
    }
  }
}

struct ScrubPreviewOverlay: View {
  @ObservedObject var preview: ScrubPreview

  var body: some View {
    if let frame = preview.frame {
      Image(decorative: frame.image, scale: 1).resizable().allowsHitTesting(false)
    }
  }
}
