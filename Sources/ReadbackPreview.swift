import AVFoundation
import SwiftUI

/// Pulls composited frames off the UI thread. The player still owns the
/// transport and audio clock, so the preview follows the current playhead.
final class ReadbackPreview: ObservableObject {
  private struct Request {
    let composition: Composition
    let frame: Int
  }

  // Only accessed by the serial decode queue.
  private final class Decoder {
    var composition: AVVideoComposition?
    var generator: AVAssetImageGenerator?

    func reset() {
      generator = nil
      composition = nil
    }

    func image(for request: Request) throws -> CGImage {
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
  private var inFlight: (frame: Int, generation: Int)?
  private var desired: Int?
  private var followsPlayback = false
  private var generation = 0

  func show(_ composition: Composition, at target: Int, playing: Bool, onResult: @escaping () -> Void) {
    if video !== composition.video {
      clear()
      video = composition.video
    }
    // Video at these rates changes slowly. Limit playback work to avoid
    // repeatedly decoding the same source pictures while audio advances.
    if playing, let desired, (0..<2).contains(target - desired) { return }
    desired = target
    followsPlayback = playing
    guard pending?.frame != target else { return }
    if frame?.number == target || (inFlight?.generation == generation && inFlight?.frame == target) {
      pending = nil
      return
    }
    pending = Request(composition: composition, frame: target)
    render(onResult: onResult)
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

  private func render(onResult: @escaping () -> Void) {
    guard inFlight == nil, let request = pending else { return }
    pending = nil
    let revision = generation
    inFlight = (request.frame, revision)
    queue.async { [weak self, decoder] in
      let result = autoreleasepool { Result { try decoder.image(for: request) } }
      DispatchQueue.main.async {
        guard let self else { return }
        self.inFlight = nil
        if self.generation == revision, let target = self.desired,
          target == request.frame || (self.followsPlayback && (0...12).contains(target - request.frame))
        {
          switch result {
          case .success(let image):
            self.failure = nil
            self.frame = ScrubPreview.Frame(number: request.frame, image: image)
          case .failure(let error):
            if self.pending == nil { self.failure = error.localizedDescription }
          }
          onResult()
        }
        self.render(onResult: onResult)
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
