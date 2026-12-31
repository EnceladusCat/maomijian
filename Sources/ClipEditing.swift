import Foundation

struct TimelineClipboard: Codable {
  var clips: [Clip]
  var assets: [Media]

  private let origin: Int?

  init(project: Project, selection: [UUID], origin: Int? = nil) {
    self.origin = origin
    let ids = Set(project.expandingGroups(selection))
    clips = project.clips.filter { ids.contains($0.id) }
    let usedAssets = Set(clips.compactMap(\.asset))
    assets = project.assets.filter { usedAssets.contains($0.id) }
  }

  func paste(into project: inout Project, at start: Int) throws -> [UUID] {
    guard !clips.isEmpty else { return [] }
    var copied = Project()
    copied.assets = assets
    copied.clips = clips
    try _ = copied.checked()
    guard let first = origin ?? clips.map(\.start).min(), first >= 0,
      clips.allSatisfy({ $0.start >= first }), start >= 0,
      start <= maxFrames - (copied.duration - first)
    else { throw EditError.message(L("粘贴的片段超出工程时长上限。")) }

    let existing = Dictionary(uniqueKeysWithValues: project.assets.map { ($0.id, $0) })
    var mediaIDs: [UUID: UUID] = [:]
    for asset in assets {
      var added = asset
      if let original = existing[asset.id], original != asset { added.id = UUID() }
      mediaIDs[asset.id] = added.id
      if existing[added.id] == nil { project.assets.append(added) }
    }
    let clipIDs = Dictionary(uniqueKeysWithValues: clips.map { ($0.id, UUID()) })
    let families = Set(clips.filter { $0.kind.isMedia }.compactMap(\.audioLink))
    let newFamilies = Dictionary(uniqueKeysWithValues: families.map { ($0, UUID()) })
    let existingFamilies = Set(project.clips.filter { $0.kind.isMedia }.map(\.audioFamily))
    let groups = Dictionary(grouping: clips.compactMap(\.groupID), by: { $0 })
      .compactMapValues { $0.count > 1 ? UUID() : nil }
    let pasted = clips.map { clip in
      var next = clip
      next.id = clipIDs[clip.id]!
      next.start = start + (clip.start - first)
      next.asset = clip.asset.flatMap { mediaIDs[$0] }
      next.audioLink = clip.audioLink.flatMap { newFamilies[$0] }
      if let source = next.audioVisualization?.source {
        if let copied = newFamilies[source] ?? clipIDs[source] {
          next.audioVisualization?.source = copied
        } else {
          next.audioVisualization?.source = existingFamilies.contains(source) ? source : nil
          next.audioVisualization?.followsSource = false
        }
      }
      next.groupID = clip.groupID.flatMap { groups[$0] }
      next.from = clip.from.flatMap { clipIDs[$0] }
      if clip.from != nil && next.from == nil {
        next.fixedCutOffset = nil
        next.blend = 0
        next.transitionLook = nil
      }
      let followers = clip.transitionFollowers?.compactMap { clipIDs[$0] } ?? []
      next.transitionFollowers = followers.isEmpty ? nil : followers
      return next
    }
    project.clips += pasted
    project.syncAudioVisualizations()
    return pasted.map(\.id)
  }
}

extension Clip {
  private var hasTypography: Bool { kind == .text || kind == .timer }

  func acceptsProperties(from source: Clip, sharedAudio: Bool) -> Bool {
    sharedAudio || (kind != .audio && source.kind != .audio)
  }

  mutating func applyProperties(from source: Clip, sharedAudio: Bool = false) {
    if sharedAudio {
      volume = source.volume
      pitchSemitones = source.pitchSemitones
      audioFadeInFrames = source.audioFadeInFrames
      audioFadeOutFrames = source.audioFadeOutFrames
      denoiseAmount = source.denoiseAmount
    }
    guard kind != .audio && source.kind != .audio else { return }
    let originalInset = kind == .video && source.pictureInset != nil
      ? pictureInset ?? PictureInset(self) : nil

    x = kind == .video ? source.x : bound(source.x, 0, 1)
    y = kind == .video ? source.y : bound(source.y, 0, 1)
    if kind.isRegion && source.kind.isRegion {
      w = source.w
      h = source.h
      regionShape = source.regionShape
      if kind == .highlight && source.kind == .highlight {
        opacity = source.opacity
        highlightFadeIn = source.highlightFadeIn
        highlightFadeOut = source.highlightFadeOut
      }
      if kind == .zoom && source.kind == .zoom {
        scale = source.scale
        borderColor = source.borderColor
        lensBorderWidth = source.lensBorderWidth
        zoomInFrames = source.zoomInFrames
        zoomOutFrames = source.zoomOutFrames
      }
    }
    guard !kind.isRegion && !source.kind.isRegion else { return }
    if kind.isArt && source.kind.isArt {
      w = source.w
      h = source.h
      if kind != .caption && source.kind != .caption { color = source.color }
    }
    angle = source.angle
    opacity = source.opacity
    if supportsMotion && source.supportsMotion {
      keys = source.keys
      screenLock = source.screenLock
      stages = source.stages
      if kind == .text && source.kind == .text { headline = source.headline }
      motion = source.motion
      motionFrames = source.motionFrames
      motionTiming = source.motionTiming
      motionContinuous = source.motionContinuous
      shakeAmplitude = source.shakeAmplitude
      shakeFrequency = source.shakeFrequency
      bounceStrength = source.bounceStrength
      bounceHorizontalStretch = source.bounceHorizontalStretch
      motionZoom = source.motionZoom
      audioMotion = source.audioMotion
      motionPath = source.motionPath
      linearMotion = source.linearMotion
      slideFrames = source.slideFrames
    }
    if kind == .video && source.kind == .video {
      visualScale = source.visualScale
      sourceCrop = source.sourceCrop
      visualBorder = source.visualBorder
      pictureInset = originalInset
      if let shape = source.pictureInset?.shape { pictureInset?.shape = shape }
    }
    if kind.supportsFilters && source.kind.supportsFilters { filters = source.filters }
    if hasTypography && source.hasTypography { textAppearance = source.textAppearance }
    if kind == .text && source.kind == .text { textAnimation = source.textAnimation }
    if kind == .chart && source.kind == .chart {
      chartAppearance = source.chartAppearance
      if let frames = source.chart?.entryFrames { chart?.entryFrames = frames }
    }
    if editorial?.style == .stripes, var stripes = source.editorial?.stripeSettings {
      stripes.phaseFrames = editorial?.stripes?.phaseFrames ?? 0
      editorial?.stripes = stripes
    }
    if editorial?.style == .pattern, var pattern = source.editorial?.patternSettings {
      pattern.phaseFrames = editorial?.pattern?.phaseFrames ?? 0
      editorial?.pattern = pattern
    }
    if editorial?.style == .scrollingText, var settings = source.editorial?.scrollingSettings {
      settings.phaseFrames = editorial?.scroller?.phaseFrames ?? 0
      editorial?.scroller = settings
    }
    if kind == .audioVisual, var visual = source.audioVisualization {
      visual.source = audioVisualization?.source
      visual.followsSource = audioVisualization?.followsSource ?? false
      audioVisualization = visual
    }
    if kind.supportsRelief && source.kind.supportsRelief { reliefStyle = source.reliefStyle }
    if kind.supportsShapeAppearance && source.kind.supportsShapeAppearance {
      shapeAppearance = source.shapeAppearance
    }
  }
}

extension Clip {
  /// Trim against the old timeline coordinates, before any adjacent clips move.
  mutating func setTailLength(_ frames: Int, from original: Clip, timedSource: Bool) {
    length = frames
    if frames < original.length { trimTravel(from: original, to: start..<end) }
    if timedSource { trimSource(from: original) }
  }
}

extension Project {
  func settingDuration(_ frames: Int, for ids: Set<UUID>, joining layout: TimelineLayout?) throws -> Project {
    guard (1...maxFrames).contains(frames) else {
      throw EditError.message(L("片段时长超出工程范围。"))
    }
    var starts = [UUID: Int]()
    if let layout {
      for lane in layout.lanes {
        var previousEnd: Int?
        var nextStart = 0
        for clip in lane.track.clips {
          guard ids.contains(clip.id) else { previousEnd = nil; continue }
          let start = previousEnd == clip.start ? nextStart : clip.start
          starts[clip.id] = start
          nextStart = start + frames
          previousEnd = clip.end
        }
      }
    }
    var next = self
    let media = mediaByID
    for i in clips.indices where ids.contains(clips[i].id) {
      let clip = clips[i]
      let start = starts[clip.id] ?? clip.start
      guard start <= maxFrames - frames else {
        throw EditError.message(L("片段时长超出工程范围。"))
      }
      var edited = clip
      if frames != clip.length {
        let asset = clip.asset.flatMap { media[$0] }
        let timed = clip.kind.isMedia && asset?.isStill != true
        if timed {
          var repositioned = clip
          repositioned.start = start
          guard frames <= repositioned.maximumLength(assetFrames: asset?.frames ?? maxFrames) else {
            throw EditError.message(L("部分素材剩余时长不足，未更改任何片段。请缩短时长或为音频开启循环。"))
          }
        }
        edited.setTailLength(frames, from: clip, timedSource: timed)
      }
      edited.start = start
      next.clips[i] = edited
    }
    // Preserve a linked visualization when its source will have exactly the requested span.
    if next.clips.contains(where: { $0.audioVisualization?.followsSource == true && ids.contains($0.id) }) {
      var synced = next
      synced.syncAudioVisualizations()
      for i in clips.indices where ids.contains(clips[i].id) && synced.clips[i] != next.clips[i] {
        next.clips[i].audioVisualization?.followsSource = false
      }
    }
    return next
  }
}
