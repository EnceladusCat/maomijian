import AVFoundation
import SwiftUI

/// Pulls composited frames off the UI thread. The player still owns the
/// transport and audio clock, so the preview follows the current playhead.
final class ReadbackPreview: ObservableObject {
  enum Mode: Equatable {
    case exact
    case playback
    case scrub(UUID)

    func accepts(_ rendered: Int, for target: Int, showing displayed: Int?) -> Bool {
      if rendered == target { return true }
      // A direction change can return the pointer to the displayed frame
      // while a different frame is still being decoded.
      if displayed == target { return false }
      switch self {
      case .exact: return false
      case .playback: return (0...12).contains(target - rendered)
      case .scrub: return true
      }
    }

    var isScrubbing: Bool {
      if case .scrub = self { return true }
      return false
    }
  }

  private struct Request {
    let composition: Composition
    let frame: Int
    let mode: Mode
    let onResult: () -> Void

    func matches(_ other: Self) -> Bool { frame == other.frame && mode == other.mode }
  }

  // Only accessed by the serial decode queue.
  private final class Decoder {
    var composition: AVVideoComposition?
    var generator: AVAssetImageGenerator?
    private let playback = ReadbackPlayback()

    func stopPlayback() { playback.clear() }

    func reset() {
      stopPlayback()
      generator = nil
      composition = nil
    }

    func image(for request: Request) throws -> CGImage {
      if request.mode != .exact, let image = playback.image(request.composition, at: request.frame,
          scrubbing: request.mode.isScrubbing) {
        return image
      }
      if composition !== request.composition.video {
        let next = AVAssetImageGenerator(asset: request.composition.asset)
        next.videoComposition = request.composition.video
        next.requestedTimeToleranceBefore = .zero
        next.requestedTimeToleranceAfter = .zero
        generator = next
        composition = request.composition.video
      }
      guard let generator else { throw PreviewRenderFailure.instruction }
      var actual = CMTime.invalid
      let image = try generator.copyCGImage(at: time(request.frame), actualTime: &actual)
      guard CMTimeCompare(actual, time(request.frame)) == 0 else { throw PreviewRenderFailure.instruction }
      return image
    }
  }

  @Published private(set) var frame: ScrubPreview.Frame?
  private(set) var failure: String?
  private let queue = DispatchQueue(label: "framecut.preview.readback", qos: .userInitiated)
  private let decoder = Decoder()
  private var video: AVVideoComposition?
  private var pending: Request?
  private var inFlight: (request: Request, generation: Int)?
  private var desired: Request?
  private var displayedMode = Mode.exact
  private var generation = 0

  func show(_ composition: Composition, at target: Int, mode: Mode, onResult: @escaping () -> Void) {
    if video !== composition.video {
      clear()
      video = composition.video
    }
    let request = Request(composition: composition, frame: target, mode: mode, onResult: onResult)
    desired = request
    guard pending?.matches(request) != true else { return }
    let alreadyShown = frame?.number == target && (displayedMode == .exact || displayedMode == mode)
    if alreadyShown || (inFlight?.generation == generation && inFlight?.request.matches(request) == true) {
      pending = nil
      if alreadyShown {
        failure = nil
        onResult()
      }
      return
    }
    pending = request
    render()
  }

  func stopMotion() {
    if let mode = desired?.mode, mode != .exact {
      queue.async { [decoder] in decoder.stopPlayback() }
    }
    pending = nil
    desired = nil
  }

  func clear() {
    guard video != nil else { return }
    generation += 1
    pending = nil
    desired = nil
    video = nil
    failure = nil
    if frame != nil { frame = nil }
    queue.async { [decoder] in decoder.reset() }
  }

  private func render() {
    guard inFlight == nil, let request = pending else { return }
    pending = nil
    let revision = generation
    inFlight = (request, revision)
    queue.async { [weak self, decoder] in
      let result = autoreleasepool { Result { try decoder.image(for: request) } }
      DispatchQueue.main.async {
        guard let self else { return }
        self.inFlight = nil
        if self.generation == revision, let target = self.desired,
          target.mode == request.mode,
          request.mode.accepts(request.frame, for: target.frame, showing: self.frame?.number)
        {
          switch result {
          case .success(let image):
            self.failure = nil
            self.displayedMode = request.mode
            self.frame = ScrubPreview.Frame(number: request.frame, image: image)
          case .failure(let error):
            if self.pending == nil { self.failure = error.localizedDescription }
          }
          target.onResult()
        }
        self.render()
      }
    }
  }
}

struct ReadbackPreviewOverlay: View {
  @ObservedObject var preview: ReadbackPreview

  var body: some View {
    if let frame = preview.frame {
      Image(decorative: frame.image, scale: 1).resizable().allowsHitTesting(false)
    }
  }
}
