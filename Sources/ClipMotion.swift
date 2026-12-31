import CoreGraphics

struct ClipPlacement {
  let center: CGPoint
  var scaleX: CGFloat = 1
  var scaleY: CGFloat = 1
  var anchorY: CGFloat = 0
  var anchorsToCanvas = false

  func transform(degrees: Double) -> CGAffineTransform {
    CGAffineTransform(translationX: center.x, y: center.y)
      .rotated(by: degrees * .pi / 180).translatedBy(x: 0, y: anchorY)
      .scaledBy(x: scaleX, y: scaleY).translatedBy(x: 0, y: -anchorY)
  }
}

private enum Bounce {
  static let poses: [(time: Double, stretch: Double)] = [
    (0, 0), (0.22, -0.34), (0.46, 0.30), (0.67, -0.12), (0.84, 0.045), (1, 0),
  ]

  static func stretch(at progress: Double) -> Double {
    guard let next = poses.firstIndex(where: { $0.time > progress }), next > 0 else { return 0 }
    let before = poses[next - 1], after = poses[next]
    let t = (progress - before.time) / (after.time - before.time)
    return before.stretch + (after.stretch - before.stretch) * t * t * (3 - 2 * t)
  }
}

extension Clip {
  func basePlacement(
    at frame: Int, canvas: CGSize, geometry: VisualGeometry? = nil, captionStyle: CaptionStyle? = nil,
    audioLevel: Double = 0
  ) -> ClipPlacement {
    let position = CGPoint(x: x * canvas.width, y: y * canvas.height)
    let offset = motionOffset(at: frame, size: canvas)
    let center = CGPoint(x: position.x + offset.x, y: position.y + offset.y)
    if motion == .bounce, (length > 2 || motionTiming != nil), bounceAmount > 0 {
      let cycle = max(4, motionFrames)
      let age = max(0, frame - start - (motionTiming?.first ?? 0))
      let progress = motionContinuous == true ? Double(age % cycle) / Double(cycle)
        : motionTiming?.progress(frame-start) ?? min(1, Double(age) / Double(min(cycle, max(1,length - 1))))
      let stretch = Bounce.stretch(at: progress) * bounceAmount
        * (motionContinuous == true ? (motionTiming?.envelope(frame-start) ?? 1) : 1)
      guard stretch != 0 else { return ClipPlacement(center: center) }
      // Draw the squash and stretch around the lower edge instead of the center.
      let bottom = geometry?.visible.maxY ?? -artworkBounds(self, size: canvas, style: captionStyle).minY
      let width = stretchesBounceWidth ? 1 - 0.26 * stretch : 1
      return ClipPlacement(center: center, scaleX: width, scaleY: 1 + stretch, anchorY: bottom)
    }
    guard motion == .audioPulse || (motion.isZoom && (length > 1 || motionTiming != nil)) else {
      return ClipPlacement(center: center)
    }
    let target = CGPoint(x: canvas.width / 2, y: canvas.height / 2)
    let minimum = geometry.flatMap { $0.minimumCoverScale(center: target, at: position, degrees: angle, canvas: canvas) }
    let pivot = minimum == nil ? position : target
    let scale: CGFloat
    if motion == .audioPulse {
      scale = 1 + (audioMotion?.strength ?? AudioMotion().strength) * audioLevel * (motionTiming?.envelope(frame-start) ?? 1)
    } else {
      let strength = motionZoom ?? 1.22
      let age = Double(max(0, frame - start - (motionTiming?.first ?? 0)))
      let progress: Double
      if motionContinuous == true {
        progress = (1 - cos(age * 2 * .pi / Double(motionFrames))) / 2 * (motionTiming?.envelope(frame-start) ?? 1)
      } else if let motionTiming {
        progress = motionTiming.progress(frame-start)
      } else {
        let t = min(1, age / Double(min(motionFrames, length - 1)))
        progress = t * t * (3 - 2 * t)
      }
      if motion == .pushIn {
        scale = 1 + (strength - 1) * progress
      } else {
        let end = max(1 / strength, minimum ?? 0)
        let start = end * strength
        scale = start + (end - start) * progress
      }
    }
    return ClipPlacement(
      center: CGPoint(x: pivot.x + (position.x - pivot.x) * scale + offset.x,
                      y: pivot.y + (position.y - pivot.y) * scale + offset.y),
      scaleX: scale, scaleY: scale, anchorsToCanvas: minimum != nil)
  }

  func resizedFromCorner(
    _ index: Int, by translation: CGSize, canvas: CGSize, aspect: Double, frame: Int, audioLevel: Double = 0
  ) -> Clip {
    let geometry = VisualGeometry(clip: self, canvas: canvas, aspect: aspect)
    let placement = placement(at: frame, canvas: canvas, geometry: geometry, audioLevel: audioLevel)
    let corners = VisualGeometry.corners(geometry.visible)
    let point = corners[index]
    let fixed = corners[3 - index]
    let rotation = angle * .pi / 180
    let move = CGPoint(x: translation.width, y: translation.height)
      .applying(CGAffineTransform(rotationAngle: -rotation))
    let dx = (point.x - fixed.x) * placement.scaleX
    let dy = (point.y - fixed.y) * placement.scaleY
    let projection = 1 + (move.x * dx + move.y * dy) / max(1, dx * dx + dy * dy)
    let scale = bound(displayScale * projection, 0.05, 8)
    let ratio = scale / displayScale
    let foot = motion == .bounce
      ? CGPoint(x: fixed.x * placement.scaleX, y: placement.anchorY + (fixed.y - placement.anchorY) * placement.scaleY)
      : fixed
    let shift = CGPoint(x: foot.x * (1 - ratio), y: foot.y * (1 - ratio))
      .applying(CGAffineTransform(rotationAngle: rotation))
    var updated = self
    updated.visualScale = scale
    updated.x = bound(x + shift.x / canvas.width, -4, 5)
    updated.y = bound(y + shift.y / canvas.height, -4, 5)
    return updated
  }
}

extension VisualGeometry {
  static func corners(_ r: CGRect) -> [CGPoint] {
    [
      CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
      CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY),
    ]
  }

  // Project all four canvas corners onto the rotated source axes. Scale around
  // the canvas center so an off-center crop can still cover the same corners.
  fileprivate func minimumCoverScale(
    center: CGPoint, at position: CGPoint, degrees: Double, canvas: CGSize
  ) -> Double? {
    let radians = degrees * .pi / 180
    let local = CGPoint(x: center.x - position.x, y: center.y - position.y)
      .applying(CGAffineTransform(rotationAngle: -radians))
    let (c, s): (CGFloat, CGFloat) = (abs(cos(CGFloat(radians))), abs(sin(CGFloat(radians))))
    let radiusX = (c * canvas.width + s * canvas.height) / 2
    let radiusY = (s * canvas.width + c * canvas.height) / 2
    let roomX = min(local.x - visible.minX, visible.maxX - local.x)
    let roomY = min(local.y - visible.minY, visible.maxY - local.y)
    guard roomX > 0, roomY > 0 else { return nil }
    let minimum = max(radiusX / roomX, radiusY / roomY)
    return minimum <= 1 + 1e-8 ? min(minimum, 1) : nil
  }
}
