import AVFoundation
import AppKit
import CoreText
import Foundation

if CommandLine.arguments.dropFirst().first == ExportEstimate.argument {
  do {
    try ExportEstimate.runWorker()
    exit(0)
  } catch { exit(1) }
}

do {
  var project = Project()
  project.clips = [Clip(kind: .caption, start: 0, length: 60 * fps)]
  for short in [720, 1080] {
    for codec in ExportCodec.allCases {
      for canvas in Canvas.allCases {
        project.canvas = canvas
        var settings = ExportSettings(short: short, codec: codec)
        precondition(settings.videoMbps(canvas: canvas) == 2)
        precondition(settings.estimatedBytes(for: project) == 15_182_768)
        settings.quality = .high
        precondition(settings.videoMbps(canvas: canvas) == 6)
        precondition(settings.estimatedBytes(for: project) == 45_482_768)
        settings.customMbps = 8
        precondition(settings.videoMbps(canvas: canvas) == 8)
      }
    }
  }
}
print("Passed MP4 bitrate presets, size estimates, and custom overrides.")

do {
  func clock(_ seconds: Int64) -> CMTime { CMTime(value: seconds, timescale: 1) }
  var timeline = RecordingTimeline()
  timeline.setPaused(true, at: clock(7))
  precondition(!timeline.accepts(clock(8)))
  timeline.setPaused(false, at: clock(20))
  precondition(!timeline.accepts(clock(19)))
  timeline.begin(at: clock(20))
  precondition(timeline.position(of: clock(21)) == clock(1))
  timeline.setPaused(true, at: clock(22))
  precondition(timeline.elapsed(at: clock(25)) == clock(2))
  precondition(timeline.position(of: clock(26)) == nil)
  timeline.setPaused(false, at: clock(28))
  precondition(timeline.position(of: clock(27)) == nil)
  precondition(timeline.position(of: clock(28)) == clock(2))
  timeline.setPaused(true, at: clock(31))
  timeline.setPaused(false, at: clock(43))
  precondition(timeline.position(of: clock(45)) == clock(7))
  timeline.setPaused(true, at: clock(46))
  precondition(timeline.elapsed(at: clock(77)) == clock(8))

  var region = RecordingRegion(size: CGSize(width: 1000, height: 800))
  region.begin(at: CGPoint(x: 20, y: 30))
  region.update(to: CGPoint(x: 320, y: 230))
  region.end()
  precondition(region.rect == CGRect(x: 20, y: 30, width: 300, height: 200))
  region.begin(at: CGPoint(x: 320, y: 230))
  region.update(to: CGPoint(x: 500, y: 330))
  region.end()
  precondition(region.rect.size == CGSize(width: 480, height: 300))
  region.begin(at: CGPoint(x: 100, y: 100))
  region.update(to: CGPoint(x: 1300, y: 900))
  precondition(region.rect.maxX == 1000 && region.rect.maxY == 800)

  let retina = ScreenRecordingSize(points: CGSize(width: 3008, height: 1692), scale: 2)
  precondition(retina.width == 3840 && retina.height == 2160)
  let crop = ScreenRecordingSize(points: CGSize(width: 501, height: 321), scale: 1)
  precondition(crop.width == 500 && crop.height == 320)
  print("Passed recording pause and resume, stale sample rejection, stop while paused, crop editing and capture size.")
}

do {
  let suite = "recording-region-tests." + UUID().uuidString
  let defaults = UserDefaults(suiteName: suite)!
  defer { defaults.removePersistentDomain(forName: suite) }
  let a = RecordingRegionMemory(display: "a", defaults: defaults)
  let b = RecordingRegionMemory(display: "b", defaults: defaults)
  let size = CGSize(width: 1000, height: 800)
  precondition(RecordingRegion(size: size, memory: a).rect == RecordingRegion(size: size).rect)
  let edge = CGRect(x: 899, y: 729, width: 101, height: 71)
  a.save(edge, in: size)
  precondition(b.restore(in: size) == nil)
  b.save(CGRect(x: 20, y: 30, width: 300, height: 200), in: size)
  let reopened = RecordingRegionMemory(display: "a", defaults: UserDefaults(suiteName: suite)!)
  precondition(RecordingRegion(size: size, memory: reopened).rect == edge)
  let half = CGSize(width: 500, height: 400)
  precondition(a.restore(in: half) == CGRect(x: 436, y: 336, width: 64, height: 64))
  precondition(b.restore(in: half) == CGRect(x: 10, y: 15, width: 150, height: 100))
  precondition(a.restore(in: size) == edge)
  defaults.set(Data("bad".utf8), forKey: "editor.recording.region.v1.a")
  precondition(RecordingRegion(size: size, memory: a).rect == RecordingRegion(size: size).rect)
  print("Passed per-display recording region persistence, resolution changes, edge and corrupt data.")
}

do {
  let size = CGSize(width: 1000, height: 800)
  var region = RecordingRegion(size: size)
  let initial = region.rect
  for _ in 0..<100 {
    for delta: CGFloat in [0.5, -0.5, 0.25, -0.25] {
      region.begin(at: CGPoint(x: 500.5, y: 400.25))
      region.update(to: CGPoint(x: 500.5 + delta, y: 400.25 - delta))
      region.end()
      precondition(region.rect.size == initial.size)
    }
    precondition(region.rect == initial)
  }
  for x in -1...1 {
    for y in -1...1 where x != 0 || y != 0 {
      for inset: CGFloat in [-10, -3.5, 0, 8, 10] {
        let press = CGPoint(x: initial.midX + CGFloat(x) * (initial.width / 2 - inset),
                            y: initial.midY + CGFloat(y) * (initial.height / 2 - inset))
        region.begin(at: press)
        region.update(to: press)
        precondition(region.rect == initial)
        region.update(to: CGPoint(x: press.x + 1, y: press.y - 2))
        precondition(region.rect.minX == initial.minX + (x < 0 ? 1 : 0))
        precondition(region.rect.maxX == initial.maxX + (x > 0 ? 1 : 0))
        precondition(region.rect.minY == initial.minY - (y < 0 ? 2 : 0))
        precondition(region.rect.maxY == initial.maxY - (y > 0 ? 2 : 0))
        for travel: CGFloat in [-2000, 2000] {
          region.update(to: CGPoint(x: press.x + CGFloat(x) * travel, y: press.y + CGFloat(y) * travel))
          precondition(CGRect(origin: .zero, size: size).contains(region.rect))
          precondition(region.rect.width >= 64 && region.rect.height >= 64)
          if x != 0 { precondition(region.rect.width == (travel < 0 ? 64 : 850)) }
          if y != 0 { precondition(region.rect.height == (travel < 0 ? 64 : 680)) }
        }
        region.update(to: press)
        region.end()
        region.update(to: .zero)
        precondition(region.rect == initial)
      }
    }
  }
  region.begin(at: CGPoint(x: 960.5, y: 750.5))
  region.update(to: CGPoint(x: 660.5, y: 550.5))
  region.end()
  precondition(region.rect == CGRect(x: 661, y: 551, width: 300, height: 200))
  print("Passed fractional recording drags, grip offsets, fixed opposite edges and reverse selection.")
}

do {
  let editor = Editor()
  let current = AVPlayerItem(asset: AVMutableComposition())
  let stale = AVPlayerItem(asset: AVMutableComposition())
  let frame = 51 * 60 * fps
  let failure = NSError(
    domain: AVFoundationErrorDomain, code: AVError.Code.decodeFailed.rawValue,
    userInfo: [NSLocalizedDescriptionKey: "Test decode failure"])
  editor.player.replaceCurrentItem(with: current)
  editor.transport.frame = frame
  editor.transport.playing = true
  for item in [stale, current] {
    NotificationCenter.default.post(
      name: .AVPlayerItemFailedToPlayToEndTime, object: item,
      userInfo: [AVPlayerItemFailedToPlayToEndTimeErrorKey: failure])
    precondition(editor.transport.frame == frame)
    precondition(editor.transport.playing == (item === stale))
  }
  precondition(editor.status == L("预览失败"))
  precondition(editor.error?.contains(tc(frame)) == true)
  precondition(editor.error?.contains(failure.localizedDescription) == true)
  NotificationCenter.default.post(name: .AVPlayerItemDidPlayToEndTime, object: current)
  precondition(editor.transport.frame == frame)
  editor.error = nil
  editor.player.replaceCurrentItem(with: stale)
  let rendering = NSError(domain: AVFoundationErrorDomain, code: -11800,
    userInfo: [NSUnderlyingErrorKey: PreviewRenderFailure.pixelBuffer as NSError])
  precondition(PreviewRenderFailure.matches(rendering))
  NotificationCenter.default.post(name: .AVPlayerItemFailedToPlayToEndTime, object: stale,
    userInfo: [AVPlayerItemFailedToPlayToEndTimeErrorKey: rendering])
  precondition(editor.error?.contains(L("请重试播放，或重新打开工程。")) == true)
}
print("Passed long preview failure handling and stale item isolation.")

do {
  let drag = ReadbackPreview.Mode.scrub(UUID())
  precondition(drag.accepts(102, for: 112, showing: 98))
  precondition(drag.accepts(102, for: 90, showing: 109))
  precondition(!drag.accepts(102, for: 90, showing: 90))
  precondition(drag != .scrub(UUID()) && drag != .exact)
  precondition(!ReadbackPreview.Mode.exact.accepts(102, for: 103, showing: 100))
  precondition(ReadbackPreview.Mode.exact.accepts(103, for: 103, showing: 103))
  precondition(ReadbackPreview.Mode.playback.accepts(102, for: 108, showing: 99))
  precondition(!ReadbackPreview.Mode.playback.accepts(102, for: 117, showing: 99))
  precondition(!ReadbackPreview.Mode.playback.accepts(112, for: 108, showing: 99))
}
print("Passed drag preview publication, reversing to a displayed frame, and exact release bounds.")

do {
  let target = TimelineFileDropTarget(bounds: CGRect(x: 80, y: 410, width: 440, height: 200),
    first: 120, pointsPerFrame: 2)
  precondition(target.frame(at: CGPoint(x: 100, y: 500)) == 130)
  precondition(target.x(for: 130) == 100)
  precondition(target.frame(at: CGPoint(x: 79, y: 500)) == nil)
  precondition(target.frame(at: CGPoint(x: 100, y: 395)) == nil)

  let editor = Editor()
  let video = Media(path: "/Drop fixture.mp4", frames: 60, video: true, audio: true)
  let audio = Media(path: "/Drop fixture.m4a", frames: 45, video: false, audio: true)
  editor.finishImport([.success(video)], at: nil)
  let original = editor.p
  let duplicate = Media(path: video.path, frames: video.frames, video: true, audio: true)
  editor.finishImport([.success(duplicate), .success(audio)], at: 20)
  precondition(editor.p.assets.map(\.id) == [video.id, audio.id])
  precondition(editor.p.clips.map(\.start) == [0, 20, 80])
  precondition(editor.p.clips.suffix(2).map(\.asset) == [video.id, audio.id])
  precondition(editor.p.clips.last?.kind == .audio)
  precondition(editor.p.videoLanes(editor.p.joins).count == 2)
  precondition(editor.selectedIDs == editor.p.clips.suffix(2).map(\.id))
  editor.undo()
  precondition(editor.p == original)
  editor.finishImport([.success(duplicate), .success(audio)], at: nil)
  precondition(editor.p.clips.map(\.start) == [0, 60, 0])
  let previous = editor.p
  editor.finishImport([.success(video)], at: maxFrames - 1)
  precondition(editor.p == previous && editor.error == L("素材超出工程时长上限。"))
}
print("Passed timeline file drop coordinates, placement, media reuse, undo, duration bounds and regular imports.")

do {
  let cut = 50 * 60 * fps
  let tick = CMTime(value: 1, timescale: 600_000)
  precondition(playbackFrame(time(cut) - tick) == cut - 1)
  precondition(playbackFrame(time(cut)) == cut)
  precondition(playbackFrame(time(cut) + tick) == cut)
  precondition(playbackFrame(.invalid) == nil)

  var first = Clip(kind: .caption, start: 30, length: 12)
  first.text = "嗯"
  first.captionTranslation = "Um"
  var second = Clip(kind: .caption, start: 48, length: 28)
  second.text = "嗯"
  var long = Clip(kind: .caption, start: 120, length: 60)
  long.text = "，" + String(repeating: "测试", count: 16)
  let rows = TranscriptRow.rows([long, second, first])
  precondition(rows.map(\.span) == [30..<42, 48..<76, 76..<120, 120..<180])
  precondition(rows[0].issues.contains(.fast) && rows[0].issues.contains(.filler))
  precondition(rows[1].issues.contains(.missingTranslation) && rows[1].issues.contains(.repeatLine))
  precondition(rows[2].caption == nil && rows[2].issues.isEmpty)
  precondition(rows[3].issues.contains(.long) && rows[3].issues.contains(.breakPoint))
  precondition(TranscriptEdit.cut.intervals([40..<90, 30..<60], duration: 180) == [30..<90])
  let removal = TranscriptEdit.keep.intervals([30..<60, 120..<180], duration: 210)
  precondition(removal == [0..<30, 60..<120, 180..<210])

  let media = Media(path: "/fixture.mp4", frames: 210, video: true, audio: true)
  var project = Project()
  project.assets = [media]
  let image = Clip(kind: .video, asset: media.id, start: 0, length: 210)
  let sound = Clip(kind: .audio, asset: media.id, start: 0, length: 210)
  project.clips = [image, sound, first, second, long]
  for span in removal.reversed() { project.deleteInterval(span.lowerBound, span.upperBound) }
  let checked = try project.checked()
  precondition(checked == project)
  let tracks = project.clips.filter { $0.kind.isMedia }
  precondition(tracks.map(\.start) == [0, 30, 0, 30])
  precondition(tracks.map(\.offset) == [30, 120, 30, 120])
  precondition(tracks.map(\.length) == [30, 60, 30, 60])
  let glossary = CaptionGlossary("Envidia → NVIDIA\nNVDA = 英伟达\n20% = 百分之二十")
  let example = "envidia 上涨20%，NVDA 和 NVDAX"
  precondition(glossary.correct(example) == "NVIDIA 上涨20%，NVDA 和 NVDAX")
  precondition(glossary.read(example) == "NVIDIA 上涨百分之二十，英伟达 和 NVDAX")
  print("Passed precise cut timestamps, transcript cues and gaps, multi-track edits and pronunciation rules.")
}

do {
  var first = Clip(kind: .caption, start: 0, length: 14)
  first.text = "第一句。"
  first.captionTranslation = "First."
  var exact = Clip(kind: .caption, start: 18, length: 15)
  exact.text = "第二句。"
  exact.captionTranslation = "Second."
  var longText = Clip(kind: .caption, start: 35, length: 16)
  longText.text = String(repeating: "测试", count: 16)
  let audited = TranscriptRow.rows([first, exact, longText])
  precondition(audited.map { $0.issues.contains(.fast) } == [true, false, false])
  precondition(audited[2].issues.contains(.long))
  var overlay = Clip(kind: .caption, start: 5, length: 45)
  overlay.text = "不同轨道"
  var subtitles = Project()
  subtitles.clips = [exact, first, overlay, longText]
  let layout = TimelineLayout(subtitles)
  precondition(layout.nextCaption[first.id] == exact.id)
  precondition(layout.nextCaption[exact.id] == longText.id)
  precondition(layout.nextCaption[overlay.id] == nil)
  subtitles.mergeCaptions(first.id, exact.id)
  guard let merged = subtitles.clips.first(where: { $0.id == first.id }) else { fatalError("Missing merged caption") }
  precondition(merged.start == first.start && merged.end == exact.end)
  precondition(merged.text == "第一句。第二句。" && merged.captionTranslation == "First. Second.")
  precondition(subtitles.clips == [merged, overlay, longText])
  print("Passed the half-second threshold, same-lane caption merging, bilingual text and preserved timeline ranges.")
}

do {
  let canvas = CGSize(width: 400, height: 300)
  var clip = Clip(kind: .video, start: 0, length: 15)
  clip.angle = 90
  clip.visualScale = 0.5
  clip.sourceCrop = SourceCrop(left: 0.5)
  let object = CanvasObject(clip: clip, frame: 0, canvas: canvas, mediaSize: canvas, style: nil)
  precondition(object.contains(CGPoint(x: 200, y: 195)))
  precondition(!object.contains(CGPoint(x: 200, y: 125)))
  precondition(abs(object.bounds.midY - 200) < 0.001)

  var overlay = Clip(kind: .rectangle, start: 0, length: 15)
  overlay.w = 0.2
  overlay.x = 0.28
  let art = CanvasObject(clip: overlay, frame: 0, canvas: canvas, mediaSize: nil, style: nil)
  let adjustment = CanvasMove(item: art, canvas: canvas, neighbors: []).translated(by: CGSize(width: 85, height: 0))
  precondition(adjustment.x?.coordinate == 200 && abs(adjustment.clip.x - 0.5) < 0.0001)
  print("Passed rotated and cropped canvas hit regions and drag alignment.")
}

let recognitionProgress = CaptionProgress(startedAt: 10)
recognitionProgress.update(.nan, at: 11)
recognitionProgress.update(0.01, at: 11)
precondition(recognitionProgress.snapshot().remainingSeconds == nil)
recognitionProgress.update(0.25, at: 18)
recognitionProgress.update(0.20, at: 19)
precondition(recognitionProgress.snapshot().fraction == 0.25)
precondition(recognitionProgress.snapshot().remainingSeconds == 24)
recognitionProgress.update(1, at: 28)
precondition(recognitionProgress.snapshot().remainingSeconds == 0)

var translationProject = Project()
var originalCaption = Clip(kind: .caption, start: 21, length: 65)
originalCaption.text = "简体与软件开发"
translationProject.clips = [Clip(kind: .caption, start: 0, length: 19), originalCaption]
let translationLines = SubtitleTranslationLine.snapshot(in: translationProject)
precondition(translationLines == [SubtitleTranslationLine(originalCaption)])
let traditionalPair = SubtitleTranslationPair(source: .mandarin, target: .traditional)
let traditionalText = try SubtitleTranslator.convertScript(translationLines.map(\.text), pair: traditionalPair)
let translationEdits = try SubtitleTranslationLine.replacements(for: translationLines, translated: traditionalText)
precondition(translationEdits == [originalCaption.id: "簡體與軟件開發"])
precondition((try? SubtitleTranslationLine.replacements(for: translationLines, translated: [])) == nil)
precondition(CaptionLanguage.allCases.map(\.translationCode).sorted() == ["en", "ja", "ko", "yue", "zh-Hans", "zh-Hant"])

let recentDefaults = UserDefaults(suiteName: "local.framecut.test.\(UUID().uuidString)")!
let recentProjects = RecentProjects(defaults: recentDefaults)
let firstProject = URL(fileURLWithPath: "/tmp/one/Named.framecut")
let secondProject = URL(fileURLWithPath: "/tmp/two/Named.framecut")
recentProjects.record(firstProject)
recentProjects.record(secondProject)
recentProjects.record(firstProject)
precondition(recentProjects.urls == [firstProject, secondProject])
precondition(recentProjects.title(for: firstProject) != recentProjects.title(for: secondProject))
precondition(RecentProjects(defaults: recentDefaults).urls == recentProjects.urls)
recentProjects.clear()
precondition(RecentProjects(defaults: recentDefaults).urls.isEmpty)
print("Passed caption ETA, Chinese script conversion, translation line identity, and recent-project history.")

var bilingualProject = translationProject
CaptionTranslationMode.bilingual.apply(translationEdits, to: &bilingualProject)
let bilingualCaption = bilingualProject.clips[1]
precondition(bilingualCaption.text == originalCaption.text)
precondition(bilingualCaption.captionTranslation == "簡體與軟件開發")
precondition(bilingualCaption.start == originalCaption.start && bilingualCaption.length == originalCaption.length)
precondition(bilingualProject.clips[0] == translationProject.clips[0])
let bilingualSRT = try SRT.parse(SRT.write([bilingualCaption]))
precondition(bilingualSRT[0].text == "简体与软件开发\n簡體與軟件開發")
precondition(bilingualSRT[0].start == originalCaption.start && bilingualSRT[0].end == originalCaption.end)
let bilingualSaved = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(bilingualProject))
precondition(bilingualSaved == bilingualProject)
let subtitleCanvas = CGSize(width: 1920, height: 1080)
let singleRect = artworkBounds(originalCaption, size: subtitleCanvas, style: nil)
let bilingualRect = artworkBounds(bilingualCaption, size: subtitleCanvas, style: nil)
precondition(singleRect.minY == bilingualRect.minY && bilingualRect.height > singleRect.height)
let bilingualImage = artwork(bilingualCaption, size: subtitleCanvas)!
let singleImage = artwork(originalCaption, size: subtitleCanvas)!
precondition(bilingualImage.width == singleImage.width && bilingualImage.height > singleImage.height)
let layout = WrappedText(
  bilingualCaption, in: CGRect(x: 0, y: 0, width: bilingualImage.width, height: bilingualImage.height),
  unit: 1)
precondition(layout.lines.count == 2)
CaptionTranslationMode.replace.apply(translationEdits, to: &bilingualProject)
precondition(bilingualProject.clips[1].text == "簡體與軟件開發" && bilingualProject.clips[1].captionTranslation == nil)
print("Passed bilingual caption timing, shared render bounds, SRT export, persistence, and translation-only replacement.")

let translationFixture = [
  (0, "先看英伟达这季度的指引。"), (30, "它比市场预期高了不少，"),
  (65, "但估值已经反映了这点。"), (130, "打开安装指南。"),
].map { start, text in
  var clip = Clip.annotation(.caption, at: start)
  clip.length = 24
  clip.text = text
  return SubtitleTranslationLine(clip)
}
let passages = CaptionTranslationPassage.make(from: translationFixture, source: translationFixture.map(\.text))
precondition(passages.map(\.indices) == [0..<3, 3..<4])
precondition(passages[0].taggedSource?.contains("[102] 它比市场预期高了不少，") == true)
precondition(passages[0].unpack("〔101〕 First.\n[102] Second.\n［103］ Third.") == ["First.", "Second.", "Third."])
precondition(passages[0].unpack("[101] First. [103] Third. [102] Second.") == nil)
precondition(passages[0].unpack("[101] First. [102] [103] Third.") == nil)
precondition(CaptionTranslationPassage.refineEnglish("Quarterly guidelines", original: translationFixture[0].text,
  context: translationFixture[0].text) == "Quarterly guidance")
precondition(CaptionTranslationPassage.refineEnglish("Installation guidelines", original: translationFixture[3].text,
  context: translationFixture.map(\.text).joined()) == "Installation guidelines")

do {
  let sample = ["When we started testing", "the newer models,", "we discovered that", "the new system could",
                "complete all the tasks", "in just 12 seconds.", "Next up.", "A different speaker."]
  let lines = sample.enumerated().map { i, text -> SubtitleTranslationLine in
    var c = Clip.annotation(.caption, at: i * 30)
    c.length = 27
    c.text = text
    return .init(c)
  }
  let groups = CaptionSentence.group(lines)
  precondition(groups.map(\.range) == [0..<6, 6..<7, 7..<8])
  let complete = "当我们开始测试新模型时，我们发现新系统只需要12秒就能完成全部任务。"
  let parts = groups[0].distribute(complete)!
  precondition(parts.count == 6 && parts.joined() == complete && parts.contains { $0.contains("12秒") })
  precondition(groups[0].distribute("新系统只要几秒就能完成全部任务。") == nil)
  let two = CaptionSentence(range: 0..<2, source: ["If you're not letting", "your agents merge."], durations: [20, 26])
  let translated = two.distribute("如果您不让您的智能体合并。")!
  precondition(translated[1].contains("智能体"))
  let compute = CaptionSentence(range: 0..<2, source: ["you quickly realize just how big", "of a bottleneck compute really is."],
                                durations: [42, 45])
  let computeParts = compute.distribute("你会很快意识到算力的瓶颈到底有多大。")!
  precondition(computeParts.contains { $0.contains("算力") } && computeParts.contains { $0.contains("意识到") })
  let tech = EnglishChineseCaptions(technology: true)
  precondition(EnglishChineseCaptions.detectsTechnology(["Gemini", "AI agents."]))
  precondition(!EnglishChineseCaptions.detectsTechnology(["Gemini is a constellation.", "Fashion models."]))
  precondition(tech.prepare("I fired off, I told it to try again.").contains("sent a request"))
  precondition(tech.prepare("I fired off a shot.") == "I fired off a shot.")
  precondition(tech.prepare("She said \"quote unquote\".") == "She said \"quote unquote\".")
  precondition(tech.prepare("The Open AI model") == "The OpenAI model")
  precondition(tech.refine("双子座4霓虹灯。", original: "Gemini 4 neon.") == "Gemini 4 Neon。")
  precondition(tech.refine("很多模特。", original: "Many fashion models.") == "很多模特。")
  precondition(tech.refine("模特和经纪人。", original: "Models and agents.") == "模型和智能体。")
  precondition(tech.refine("这些代币", original: "crypto tokens") == "这些代币")
  let bilingual = """
  1
  00:00:00,000 --> 00:00:01,000
  A lot of models.
  很多模特。

  2
  00:00:01,000 --> 00:00:02,000
  The agents.
  经纪人。
  """
  let cues = try SRT.parse(bilingual)
  precondition(cues[0].text == "A lot of models." && cues[0].captionTranslation == "很多模特。")
  precondition(SRT.write(cues).trimmingCharacters(in: .newlines) == bilingual)
  precondition(tech.corrections(in: cues, traditional: false) == [0: "很多模型。", 1: "智能体。"])
  let body = "We got early access to a new Open AI model and we tested it for 3 weeks."
  let segmented = CaptionSegmentation.captions([.init(start: 0, end: 7, text: body)],
    offset: 0, duration: 240, language: "en-US")
  precondition(segmented.map(\.text).joined(separator: " ") == body)
  precondition(segmented.contains { $0.text.contains("Open AI") } && segmented.contains { $0.text.contains("3 weeks") })
  let brief = CaptionSegmentation.captions([.init(start: 0, end: 0.23, text: "Yes."),
    .init(start: 0.8, end: 1.3, text: "No.")], offset: 15, duration: 45, language: "en-US")
  precondition(brief[0].length == fps / 2 && brief[1].start == 39 && brief[0].end <= brief[1].start)
}
print("Passed full sentence translation, numeric and terminology anchors, bilingual SRT round-trip and English segmentation.")

do {
  func generate(_ input: [RecognizedSpeech], terms: [String] = [], overrides: [String] = []) -> [Clip] {
    CaptionSegmentation.captions(input, offset: 75, duration: 600, language: "en-US",
                                 terms: terms, overrides: overrides)
  }
  let phrase = "This is running at a locked 60 FPS on my MacBook."
  let display = generate([.init(start: 0, end: 2.88, text: "This"),
                          .init(start: 2.88, end: 5.82, text: " is running at a locked 60 FPS on my MacBook.")])
  precondition(display.count == 1 && display[0].text == phrase)
  var card = display[0]
  precondition(card.captionText == phrase)
  // 0.16.66 saved a suggested wrap separately from the original text.
  var legacy = try JSONSerialization.jsonObject(with: JSONEncoder().encode(card)) as! [String: Any]
  legacy["captionLineBreak"] = 27
  let reopened = try JSONDecoder().decode(Clip.self, from: JSONSerialization.data(withJSONObject: legacy))
  precondition(reopened == card)
  precondition(card.alignedCaptionSpeech?.valid == true && card.spokenPrefix(at: 86) == phrase.utf16.count)
  precondition(!TranscriptRow.rows([card])[0].issues.contains(.long))
  let size = CGSize(width: 1920, height: 1080)
  let original = artworkBounds(card, size: size, style: CaptionStyle())
  let wide = WrappedText(reopened, in: original, unit: 1, style: CaptionStyle())
  precondition(wide.lines.count == 1)
  let narrow = WrappedText(reopened, in: CGRect(x: 0, y: 0, width: 540, height: 240), unit: 1, style: CaptionStyle())
  precondition(narrow.lines.count > 1)
  precondition(CTFrameGetVisibleStringRange(narrow.frame).length == phrase.utf16.count)
  card.captionTranslation = "这台电脑能稳定跑到每秒 60 帧。"
  let translated = artworkBounds(card, size: size, style: CaptionStyle())
  precondition(original.minY == translated.minY && original.height < translated.height)
  precondition(card.captionText == phrase + "\n" + card.captionTranslation!)
  precondition(artwork(card, size: size, style: CaptionStyle()) != nil)
  let restored = try JSONDecoder().decode(Clip.self, from: JSONEncoder().encode(card))
  precondition(restored.captionText == card.captionText)
  let written = SRT.write([card])
  precondition(written.contains(phrase + "\n" + card.captionTranslation!))
  card.text = "First line.\nSecond line."
  precondition(card.captionText.hasPrefix("First line.\nSecond line.\n"))

  let input: [RecognizedSpeech] = [
    .init(start: 0, end: 0.54, text: "Opening"), .init(start: 0.54, end: 0.72, text: " I"),
    .init(start: 0.72, end: 2.34, text: " is back for real this time."),
    .init(start: 2.4, end: 4.7, text: " GPT models from open AI and Anthropic."),
    .init(start: 4.8, end: 6.7, text: " Why is opening eye still so bad at UI?"),
    .init(start: 6.8, end: 9, text: " The cat clawed at a box."),
    .init(start: 9.1, end: 10, text: " Clawed Code is 3 X faster."),
    .init(start: 11.5, end: 12, text: " Sure."),
  ]
  let cues = generate(input)
  precondition(cues.map(\.text) == ["OpenAI is back for real this time.", "GPT models from OpenAI and Anthropic.",
    "Why is OpenAI still so bad at UI?", "The cat clawed at a box.", "Claude Code is 3x faster.", "Sure."])
  precondition(cues.allSatisfy { $0.alignedCaptionSpeech?.valid == true })
  precondition(cues[0].spokenPrefix(at: 15) == 4 && cues[0].spokenPrefix(at: 16) == 6)
  precondition(cues[1].start == 75 + 72 && cues.last!.start == 75 + 345)
  precondition(zip(cues, cues.dropFirst()).allSatisfy { $0.end <= $1.start })
  precondition(generate(input, overrides: ["opening I"])[0].text.hasPrefix("Opening I"))
  let plain = "Astro said the kitten clawed the door. Opening eye drops is easy."
  let unrelated = generate([.init(start: 0, end: 5, text: plain)])
  precondition(unrelated.map(\.text).joined(separator: " ") == plain)
  let contextual = generate([.init(start: 0, end: 3, text: "OpenAI tested Astra against Astra."),
                             .init(start: 3, end: 6, text: "63 Astro scored higher than Astro Boy.")])
  precondition(contextual.last?.text == "63 Astra scored higher than Astro Boy.")
  precondition(EnglishCaptionCorrection.needsReview("63 Astra scored higher."))
  let consecutive = generate([.init(start: 0, end: 1, text: "Sorry, OpenAI."),
    .init(start: 1, end: 2, text: "You said 9."), .init(start: 2, end: 2.5, text: "5%"),
    .init(start: 2.5, end: 3.5, text: "and counting.")])
  precondition(consecutive.map(\.text) == ["Sorry, OpenAI.", "You said 9.5% and counting."])
  let separate = generate([.init(start: 0, end: 0.4, text: "Open"),
                           .init(start: 2, end: 3, text: " AI models.")], terms: ["OpenAI"])
  precondition(separate.map(\.text) == ["Open", "AI models."])
}
print("Passed adaptive English caption layout, full-transcript terminology, pause boundaries and spoken-word timing.")

let scrubVideo = AVMutableVideoComposition()
let beforeScrubBoundary = AVMutableVideoCompositionInstruction()
beforeScrubBoundary.timeRange = CMTimeRange(start: .zero, duration: time(100))
let afterScrubBoundary = AVMutableVideoCompositionInstruction()
afterScrubBoundary.timeRange = CMTimeRange(start: time(100), duration: time(40))
scrubVideo.instructions = [beforeScrubBoundary, afterScrubBoundary]
let scrubComposition = Composition(graph: MediaGraph(asset: AVMutableComposition(), audio: AVMutableAudioMix(),
  sources: [:], clock: 0, processedAudio: [], stills: [:]), video: scrubVideo)
let tailTolerance = scrubComposition.scrubTolerance(at: 99)
precondition(tailTolerance.before == time(12) && tailTolerance.after == .zero)
let headTolerance = scrubComposition.scrubTolerance(at: 100)
precondition(headTolerance.before == .zero && headTolerance.after == time(12))
let outsideTolerance = scrubComposition.scrubTolerance(at: 140)
precondition(outsideTolerance.before == .zero && outsideTolerance.after == .zero)
print("Passed contextual translation ordering, terminology guard and slice-bounded scrubbing tolerance.")

let spoken = "主动表示要暂缓上市，但Anthropic仍在考虑审核进度。接下来会不会冲冲冲，什么时候确认1.25万亿美元的估值。"
let speech = spoken.enumerated().map { index, character in
  let start = Double(index) * 0.18
  return RecognizedSpeech(start: start, end: start + 0.17, text: String(character))
}
let adjustedSpeech = speech.reduce(into: [RecognizedSpeech]()) { result, segment in
  // Real recognition returns Latin names and decimals as whole tokens.
  if let previous = result.last,
    previous.text.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == ".") }),
    segment.text.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == ".") })
  {
    result[result.count - 1] = RecognizedSpeech(
      start: previous.start, end: segment.end, text: previous.text + segment.text)
  } else {
    result.append(segment)
  }
}
let generated = CaptionSegmentation.captions(
  adjustedSpeech, offset: 120, duration: 420, language: "zh-CN", terms: ["Anthropic"])
precondition(generated.first?.start == 120 && generated.last!.end <= 540)
precondition(generated.map(\.text).joined() == spoken)
precondition(generated.contains { $0.text.contains("Anthropic") })
precondition(generated.contains { $0.text.contains("1.25万亿美元") })
precondition(generated.contains { $0.text.contains("什么时候") })
precondition(generated.contains { $0.text.contains("冲冲冲") })
precondition(generated.allSatisfy {
  $0.text.first.map { !"，。！？；、".contains($0) } == true
})
let cutText = generated.map(\.text).joined(separator: "|")
precondition(!cutText.contains("考|虑") && !cutText.contains("审|核") && !cutText.contains("上|市"))
precondition(zip(generated, generated.dropFirst()).allSatisfy { $0.end <= $1.start })
let paused = CaptionSegmentation.captions(
  [RecognizedSpeech(start: 0, end: 0.95, text: "第一段"),
   RecognizedSpeech(start: 3, end: 4, text: "第二段"),
   RecognizedSpeech(start: 4, end: 4.1, text: "。")],
  offset: 210, duration: 180, language: "zh-CN")
precondition(paused.map(\.text) == ["第一段", "第二段。"] && paused.map(\.start) == [210, 300])
let longSpeech = "我们先看数据中心业务的增长速度再把过去四个季度的收入拆开比较最后回到现金流看看这次增长到底有没有带来更多利润"
let shortCues = CaptionSegmentation.captions(
  [RecognizedSpeech(start: 0, end: 7.1, text: longSpeech)], offset: 75, duration: 240,
  language: "zh-CN", terms: ["数据中心业务", "现金流"])
precondition(shortCues.count >= 3 && shortCues.allSatisfy { $0.text.count <= 20 })
precondition(shortCues.map(\.text).joined() == longSpeech)
precondition(shortCues.contains { $0.text.contains("数据中心业务") } && shortCues.contains { $0.text.contains("现金流") })
precondition(shortCues.first?.start == 75 && shortCues.last?.end == 288)
precondition(zip(shortCues, shortCues.dropFirst()).allSatisfy { $0.end <= $1.start })
let naturalPause = CaptionSegmentation.captions(
  [RecognizedSpeech(start: 0, end: 2.1, text: "先看公司过去一年的现金流变化，"),
   RecognizedSpeech(start: 2.55, end: 4.5, text: "再比较三个主要部门的营收。")],
  offset: 0, duration: 150, language: "zh-CN")
precondition(naturalPause.map(\.text) == ["先看公司过去一年的现金流变化，", "再比较三个主要部门的营收。"])
let english = "The team reviewed the internationalization plan before closing the quarterly report."
let englishCues = CaptionSegmentation.captions(
  [RecognizedSpeech(start: 0, end: 12, text: english)], offset: 0, duration: 360, language: "en-US")
precondition(englishCues.allSatisfy { $0.length <= 165 && $0.text.count <= 36 })
precondition(englishCues.map(\.text).joined(separator: " ") == english)
precondition(englishCues.contains { $0.text.contains("internationalization") })
print("Passed short Chinese and English cues, unpunctuated speech, vocabulary, pauses and timeline alignment.")

do {
  let transcript = "是云带来的六成多云营业利润从 36亿美元涨到 111亿美元利润率从 23.7%到了 36.2% 其实和 Amazon 一样谷歌发展到最后性质也变了不再是纯粹的互联网公司了当然谷歌云以前也很大"
  let captions = CaptionSegmentation.captions(
    [RecognizedSpeech(start: 0, end: 18, text: transcript)], offset: 75, duration: 540,
    language: "zh-CN")
  let lines = captions.map(\.text)
  let breaks = lines.joined(separator: "|")
  precondition(lines.prefix(3) == [
    "是云带来的六成多", "云营业利润从 36亿美元涨到 111亿美元", "利润率从 23.7%到了 36.2%",
  ])
  precondition(lines.contains { $0.hasPrefix("其实和 Amazon 一样") })
  precondition(!breaks.contains("发展到|最后") && !breaks.contains("纯粹|的"))
  precondition(lines.contains { $0.hasPrefix("当然谷歌云") })
  precondition(lines.joined().filter { !$0.isWhitespace } == transcript.filter { !$0.isWhitespace })
  precondition(captions.first?.start == 75 && captions.last?.end == 615)
  precondition(zip(captions, captions.dropFirst()).allSatisfy { $0.end <= $1.start })

  let traditional = "前一季的市佔率從 15.3%升至 18.5%其實採用新產品之後組織的情況也有很大的變化"
  let traditionalCues = CaptionSegmentation.captions(
    [RecognizedSpeech(start: 0.1, end: 6, text: traditional)], offset: 0, duration: 180, language: "zh-TW")
  precondition(traditionalCues.first?.text == "前一季的市佔率從 15.3%升至 18.5%")
  precondition(traditionalCues.dropFirst().first?.text.hasPrefix("其實") == true)

  let quarterSpeech = "自己的算力不够用找外面租的那批机器到三季度快结束才用上第四季度才要大规模用"
  let quarters = CaptionSegmentation.captions(
    [RecognizedSpeech(start: 0, end: 8, text: quarterSpeech)], offset: 0, duration: 240, language: "zh-CN")
  precondition(quarters.contains { $0.text.contains("三季度") })
  precondition(quarters.contains { $0.text.contains("第四季度") })
}
print("Passed spoken percentages, metric boundaries, complete clauses and traditional Chinese subtitle timing.")

do {
  let spoken = CaptionSegmentation.captions([
    RecognizedSpeech(start: 0.1, end: 0.48, text: "Hello"),
    RecognizedSpeech(start: 0.7, end: 0.9, text: " 🐈"),
    RecognizedSpeech(start: 1.1, end: 1.7, text: " world."),
  ], offset: 75, duration: 60, language: "en-US")
  precondition(spoken.count == 1 && spoken[0].text == "Hello 🐈 world.")
  let caption = spoken[0]
  precondition(caption.captionSpeech?.steps == [
    .init(frame: 0, prefix: 5), .init(frame: 18, prefix: 8), .init(frame: 30, prefix: 15),
  ])
  precondition(caption.spokenPrefix(at: -1) == 0 && caption.spokenPrefix(at: 17) == 5)
  let suffix = caption.segment(caption.start + 20..<caption.end, timedSource: false)
  precondition(suffix.spokenPrefix(at: 0) == 8 && suffix.spokenPrefix(at: 10) == 15)
  var copy = caption
  copy.text = "Hello kitten world."
  precondition(copy.spokenPrefix(at: 18) == 12 && copy.spokenPrefix(at: 30) == 19)
  copy.text = "Completely different"
  precondition(copy.spokenPrefix(at: 30) == 0)
  let untimed = CaptionSegmentation.captions([
    RecognizedSpeech(start: 0, end: 1, text: "No timing", hasWordTiming: false),
  ], offset: 0, duration: 60, language: "en-US")
  precondition(untimed.count == 1 && untimed[0].captionSpeech == nil)

  copy = caption
  copy.id = UUID()
  copy.start = caption.end + 6
  var project = Project()
  project.clips = [caption, copy]
  project.mergeCaptions(caption.id, copy.id)
  precondition(project.clips[0].spokenPrefix(at: caption.length + 5) == 15)
  precondition(project.clips[0].spokenPrefix(at: caption.length + 6) == 21)
  let restored = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project)).checked()
  precondition(restored == project)
}
print("Passed word onsets, Unicode offsets, trims, merging and caption timing persistence.")

do {
  var proofread = Clip.annotation(.caption, at: 1800)
  proofread.length = 90
  proofread.text = "The quick red fox.\n"
  proofread.captionTranslation = "敏捷的红狐狸。"
  var unmatched = Clip.annotation(.caption, at: 1800)
  unmatched.length = 90
  unmatched.text = "与这段声音无关。"
  let spoken = [
    RecognizedSpeech(start: 0.1, end: 0.3, text: "The"),
    RecognizedSpeech(start: 0.4, end: 0.7, text: "quick"),
    RecognizedSpeech(start: 1.15, end: 1.5, text: "brown"),
    RecognizedSpeech(start: 1.9, end: 2.2, text: "fox"),
  ]
  let result = CaptionSpeechAlignment.align([proofread, unmatched], speech: spoken, offset: 1800)
  precondition(result.count == 1)
  let steps = result[0].captionSpeech!.steps
  precondition(steps.map(\.frame) == [3, 12, 35, 57])
  precondition(steps.last?.prefix == proofread.text.utf16.count)
  var unchanged = result[0]
  unchanged.captionSpeech = nil
  precondition(unchanged == proofread)

  var chinese = proofread
  chinese.text = "高亮，\n在这里。"
  let runs = [
    RecognizedSpeech(start: 0.4, end: 0.7, text: "高亮"),
    RecognizedSpeech(start: 1, end: 1.1, text: "在"),
    RecognizedSpeech(start: 1.3, end: 1.7, text: "这里"),
  ]
  let timed = CaptionSpeechAlignment.align([chinese], speech: runs, offset: 1800).first!
  precondition(timed.spokenPrefix(at: 11) == 0 && timed.spokenPrefix(at: 12) >= 2)
  precondition(timed.spokenPrefix(at: 42) == chinese.text.utf16.count)
  precondition(CaptionSpeechAlignment.align([chinese], speech: [], offset: 1800).isEmpty)
}
print("Passed proofread caption alignment, corrected words, low-confidence skips and preservation of authored fields.")

do {
  // Some macOS tokenizers emit the final digits twice, once within the
  // complete number and once again as a nested token.
  var project = Project()
  var speech = [RecognizedSpeech]()
  for (i, number) in ["15.3", "32.3", "999,900", "6.2"].enumerated() {
    var caption = Clip.annotation(.caption, at: i * 90)
    caption.text = number + " 分，测试结束。"
    caption.captionTranslation = "Score"
    caption.length = 70
    project.clips.append(caption)
    let t = Double(i * 3)
    speech += [
      RecognizedSpeech(start: t, end: t + 0.6, text: number.replacingOccurrences(of: ",", with: "")),
      RecognizedSpeech(start: t + 0.7, end: t + 0.9, text: "分"),
      RecognizedSpeech(start: t + 1, end: t + 1.8, text: "测试结束"),
    ]
  }
  let aligned = CaptionSpeechAlignment.align(project.clips, speech: speech, offset: 0)
  precondition(aligned.count == project.clips.count)
  for clip in aligned {
    let timing = clip.captionSpeech!
    precondition(timing.valid && timing.steps.last?.prefix == clip.text.utf16.count)
    precondition(clip.spokenPrefix(at: 20) == clip.text.prefix(while: { $0 != " " }).utf16.count)
    precondition(clip.spokenPrefix(at: 21) > clip.spokenPrefix(at: 20))
  }
  let updates = CaptionSpeechAlignment.updates(for: project.clips, from: aligned)
  precondition(updates.count == aligned.count)
  for i in project.clips.indices { project.clips[i].captionSpeech = updates[project.clips[i].id] }
  _ = try project.checked()
  var damaged = aligned
  damaged[0].captionSpeech = .init(text: damaged[0].text, steps: [
    .init(frame: 0, prefix: 4), .init(frame: 9, prefix: 4)])
  damaged[1].start += 1
  damaged[2].text += "!"
  let accepted = CaptionSpeechAlignment.updates(for: project.clips, from: damaged)
  precondition(accepted.count == 1 && accepted[aligned[3].id] == aligned[3].captionSpeech)
  let original = project
  for i in project.clips.indices {
    if let timing = accepted[project.clips[i].id] { project.clips[i].captionSpeech = timing }
  }
  precondition(project == original)
}
print("Passed decimal and thousands alignment, duplicate prefix isolation, and stale cue preservation.")

// Pixel comparisons are exact before video compression.
let size = CGSize(width: 240, height: 160)
let base = bitmap(240, 160)!
for y in 0..<16 {
  for x in 0..<24 {
    let color = CGColor(
      srgbRed: CGFloat(x % 5 + 1) / 6, green: CGFloat(y % 7 + 1) / 8, blue: 0.4, alpha: 1)
    base.setFillColor(color)
    base.fill(CGRect(x: x * 10, y: y * 10, width: 10, height: 10))
  }
}
let image = base.makeImage()!
let video = Clip(kind: .video, start: 0, length: 120)
func render(_ effects: [Clip]) -> [UInt8] {
  let g = bitmap(240, 160)!
  FramePainter(Project(), size).paint(g, frame: 12, active: [video] + effects) { _ in
    Picture(image: image)
  }
  return Array(
    UnsafeBufferPointer(start: g.data!.assumingMemoryBound(to: UInt8.self), count: 240 * 160 * 4))
}
let reference = render([])
var lens = Clip.annotation(.zoom, at: 0)
lens.setRegion(CGRect(x: 0.5, y: 0.25, width: 0.4, height: 0.5))
lens.scale = 2
var spot = Clip.annotation(.highlight, at: 0)
spot.setRegion(lens.region)
spot.opacity = 0.64
let magnified = render([lens])
let highlighted = render([spot])
var changed = 0
for y in 0..<160 {
  for x in 0..<240 {
    let i = (y * 240 + x) * 4
    let inside = (120..<216).contains(x) && (40..<120).contains(y)
    for c in 0..<3 {
      if inside {
        precondition(
          reference[i + c] == highlighted[i + c], "Spotlight affected the selected region")
        if reference[i + c] != magnified[i + c] { changed += 1 }
      } else {
        precondition(reference[i + c] == magnified[i + c], "Magnification escaped its region")
        precondition(
          abs(Double(highlighted[i + c]) - Double(reference[i + c]) * 0.36) <= 1.5,
          "Incorrect outside darkness")
      }
    }
  }
}
precondition(changed > 2000)
for (x, y) in [(130, 52), (200, 98), (155, 67)] {
  let sourceX = Int(168.0 + (Double(x) + 0.5 - 168.0) / 2)
  let sourceY = Int(80.0 + (Double(y) + 0.5 - 80.0) / 2)
  for c in 0..<3 {
    precondition(
      abs(Int(magnified[(y * 240 + x) * 4 + c]) - Int(reference[(sourceY * 240 + sourceX) * 4 + c]))
        < 3, "Wrong magnification center")
  }
}
var p = Project()
let a = Clip(kind: .video, start: 0, length: 60)
let b = Clip(kind: .video, start: 60, length: 90)
let c = Clip(kind: .video, start: 150, length: 60)
let leftCaption = Clip.annotation(.caption, at: 57)
let rightCaption = Clip.annotation(.caption, at: 155)
p.clips = [a, b, c, leftCaption, rightCaption]
let authored = p.clips.map { [$0.start, $0.length, $0.offset] }
let authoredDuration = p.duration
try p.setTransition(b.id, frames: 15)
precondition(
  p.clips.map { [$0.start, $0.length, $0.offset] } == authored && p.duration == authoredDuration)
precondition(
  p.joins.first?.range == 53..<68 && p.videoVisibility[a.id] == 0..<68
    && p.videoVisibility[b.id] == 53..<150)
try p.setTransition(b.id, frames: 30)
precondition(
  p.clips.map { [$0.start, $0.length, $0.offset] } == authored && p.duration == authoredDuration)
precondition(p.joins.first?.range == 45..<75 && p.joins.first?.frame == 60)
try p.setTransition(b.id, frames: 0)
precondition(p.clips.map(\.start) == [0, 60, 150, 57, 155])
precondition(p.joins.allSatisfy { !$0.active })
p.deleteInterval(20, 30)
precondition(p.duration == 235)
let srt = try SRT.parse("1\r\n00:00:01,000 --> 00:00:02,100\r\n第一行\r\n第二行\r\n")
let decoded = try SRT.parse(SRT.write(srt))
precondition(decoded.first?.text == "第一行\n第二行" && decoded.first?.length == 33)
print(
  "Passed region containment, sample mapping, spotlight brightness, transition timing, ripple and SRT checks."
)

do {
  let editor = Editor()
  var oldCaption = Clip.annotation(.caption, at: 0)
  oldCaption.text = "原字幕"
  oldCaption.captionTranslation = "Original caption"
  oldCaption.captionSpeech = CaptionSpeechTiming(
    text: oldCaption.text, steps: [.init(frame: 0, prefix: 1), .init(frame: 5, prefix: 3)])
  let artwork = Clip.annotation(.rectangle, at: 12)
  var style = CaptionStyle()
  style.fontSize = 64
  editor.change { project in
    project.clips = [oldCaption, artwork]
    project.captionStyle = style
  }
  let original = editor.p
  let replacement = try SRT.parse("""
    1
    00:00:04,000 --> 00:00:05,000
    后一条

    2
    00:00:01,000 --> 00:00:02,100
    第一行
    第二行
    """)
  editor.replaceSubtitles(with: replacement)
  precondition(editor.p.clips == [artwork] + replacement && editor.p.captionStyle == style)
  precondition(editor.selected == replacement[1].id && editor.transport.frame == 30)
  precondition(editor.captionsForSpeechAlignment(in: 0..<200) == replacement)
  precondition(editor.captionsForSpeechAlignment(in: 0..<200, selectedOnly: true) == [replacement[1]])
  precondition(editor.captionsForSpeechAlignment(in: 120..<200) == [replacement[0]])
  precondition(editor.p.clips.last?.length == 33 && editor.p.clips.last?.text == "第一行\n第二行")
  let applied = editor.p
  editor.replaceSubtitles(with: [])
  precondition(editor.p == applied)
  editor.undo()
  precondition(editor.p == original)
  editor.redo()
  precondition(editor.p == applied)
  editor.undo()
  var sameCue = oldCaption
  sameCue.captionTranslation = nil
  let unchanged = try SRT.parse(SRT.write([sameCue]))
  editor.replaceSubtitles(with: unchanged)
  precondition(editor.p.clips.last?.alignedCaptionSpeech == oldCaption.captionSpeech)
}
print("Passed SRT replacement, explicit alignment scope, retained speech timing, and single-step undo and redo.")

do {
  let source = Media(path: "/tmp/comparison-source.mp4", frames: 180, video: true, audio: false)
  let other = Media(path: "/tmp/other-source.mp4", frames: 180, video: true, audio: false)
  let before = Clip(kind: .video, asset: source.id, start: 0, length: 60)
  var after = Clip(kind: .video, asset: source.id, start: 60, length: 60)
  after.offset = 60
  var edit = Project()
  edit.assets = [source, other]
  edit.clips = [before, after]
  try edit.setTransition(after.id, frames: 20, style: .comparison)
  precondition(edit.videoTransitionSamples == [
    before.id: [.init(visible: 50..<70, authored: 50..<51)],
    after.id: [.init(visible: 50..<70, authored: 69..<70)]
  ])
  try edit.setTransition(after.id, frames: 20, style: .dissolve)
  precondition(edit.videoTransitionSamples == [
    before.id: [.init(visible: 50..<70, authored: 50..<60)],
    after.id: [.init(visible: 50..<70, authored: 60..<70)]
  ])
  precondition(edit.videoVisibility == [before.id: 0..<70, after.id: 50..<120])
  precondition(edit.clips.map(\.start) == [0, 60] && edit.duration == 120)
  try edit.setTransition(after.id, frames: 20, style: .slide)
  precondition(edit.videoTransitionSamples.isEmpty)
  try edit.setTransition(after.id, frames: 20, style: .comparison)
  edit.clips[1].offset += 1
  precondition(edit.videoTransitionSamples.isEmpty)
  edit.clips[1].offset = 60
  edit.clips[1].asset = other.id
  precondition(edit.videoTransitionSamples.isEmpty)
}
print("Passed distinct dissolve and comparison samples at contiguous cuts, normal handles for other edits, and fixed timeline timing.")

var roundLens = lens
roundLens.regionShape = .circle
roundLens.borderColor = "#FF0000"
let circle = render([roundLens])
func rgbAt(_ bytes: [UInt8], _ x: Int, _ y: Int) -> [UInt8] {
  let i = (y * 240 + x) * 4
  return [bytes[i + 2], bytes[i + 1], bytes[i]]
}
precondition(
  rgbAt(circle, 130, 42) == rgbAt(reference, 130, 42), "Circle corners must stay outside the lens")
let ring = rgbAt(circle, 168, 40)
precondition(ring[0] > 235 && ring[1] < 20 && ring[2] < 20, "Border must use chosen color")
roundLens.borderColor = nil
let white = rgbAt(render([roundLens]), 168, 40)
precondition(white.min()! > 230, "Default lens border must be white")
var roundLight = spot
roundLight.regionShape = .circle
let exposed = render([roundLight])
precondition(rgbAt(exposed, 168, 80) == rgbAt(reference, 168, 80))
precondition(rgbAt(exposed, 132, 44)[0] < rgbAt(reference, 132, 44)[0])
let sr = RegionShape.square.fit(lens.region, in: size)
precondition(abs(sr.width * size.width - sr.height * size.height) < 0.001)
precondition(SlidePhase(0.2).travel == 0 && SlidePhase(0.2).blur > 0.8)
precondition(SlidePhase(0.55).travel > 0.28 && SlidePhase(0.55).travel < 0.6)
precondition(SlidePhase(0.55).overlap > 0.4)
precondition(SlidePhase(1).travel == 1 && SlidePhase(1).blur == 0)
let out = Clip(kind: .video, start: 0, length: 70)
var inc = Clip(kind: .video, start: 40, length: 90)
inc.from = out.id
inc.blend = 30
let red = bitmap(240, 160)!
red.setFillColor(ink("#E00000"))
red.fill(CGRect(origin: .zero, size: size))
let redFrame = red.makeImage()!
var note = Clip.annotation(.rectangle, at: 0)
note.length = 70
note.x = 0.45
note.y = 0.33
note.w = 0.5
note.h = 0.22
note.color = "#FFFFFF"
func slide(_ f: Int, _ active: [Clip]) -> [UInt8] {
  let ctx = bitmap(240, 160)!
  FramePainter(Project(), size).paint(ctx, frame: f, active: active) { id in
    Picture(image: id == inc.id ? redFrame : image)
  }
  return Array(
    UnsafeBufferPointer(start: ctx.data!.assumingMemoryBound(to: UInt8.self), count: 240 * 160 * 4))
}
let original = slide(40, [out, note])
let first = slide(40, [out, inc, note])
let early = slide(46, [out, inc, note])
let middle = slide(56, [out, inc, note])
let final = slide(69, [out, inc, note])
precondition(first == original)
precondition(
  rgbAt(early, 48, 80) != rgbAt(original, 48, 80),
  "The footage must blur before travel")
precondition(final == slide(69, [inc, note]), "The independent outline must stay above the slide")
precondition(rgbAt(middle, 226, 75)[0] > 210 && rgbAt(middle, 16, 75) != rgbAt(middle, 226, 75))
let seamColors = [85, 100, 115, 130, 145, 160].map { rgbAt(middle, $0, 120)[0] }
precondition(Set(seamColors).count >= 5, "Moving shots should feather over a broad band")
precondition([16, 88, 125, 170, 226].allSatisfy { middle[(120 * 240 + $0) * 4 + 3] == 255 })
precondition(rgbAt(final, 16, 75) == rgbAt(final, 220, 75) && rgbAt(final, 16, 75)[0] > 210)
print("Passed circle/square geometry, lens border colors and full-frame blur-before-slide checks.")

var ramp = lens
ramp.start = 20
ramp.length = 31
ramp.zoomInFrames = 6
ramp.zoomOutFrames = 12
precondition(ramp.zoomAmount(at: 20) == 0 && ramp.zoomAmount(at: 50) == 0)
precondition(ramp.zoomAmount(at: 23) == 0.5 && ramp.zoomAmount(at: 44) == 0.5)
precondition(ramp.zoomAmount(at: 26) == 1 && ramp.zoomAmount(at: 38) == 1)
func sampleLens(_ effect: Clip, _ frame: Int) -> Data {
  let ctx = bitmap(240, 160)!
  FramePainter(Project(), size).paint(ctx, frame: frame, active: [video, effect]) { _ in
    Picture(image: image)
  }
  return Data(bytes: ctx.data!, count: 240 * 160 * 4)
}
precondition(sampleLens(ramp, 20) == Data(reference) && sampleLens(ramp, 50) == Data(reference))
precondition(sampleLens(ramp, 23) == sampleLens(ramp, 44))
precondition(sampleLens(ramp, 26) == Data(magnified))
ramp.zoomInFrames = 0
precondition(ramp.zoomAmount(at: 20) == 1 && ramp.zoomAmount(at: 50) == 0)
ramp.zoomOutFrames = 0
precondition(ramp.zoomAmount(at: 50) == 1)
for short in 1...7 {
  ramp.zoomInFrames = 9
  ramp.zoomOutFrames = 18
  ramp.length = short
  let values = (0..<short).map { ramp.zoomAmount(at: 20 + $0) }
  precondition(values.first == 0 && values.last == 0)
  if short >= 3 { precondition(values.max() == 1) }
}
ramp.zoomInFrames = nil
ramp.zoomOutFrames = nil
ramp.length = 61
precondition(ramp.entryFrames == 9 && ramp.exitFrames == 9)
let stored = try JSONEncoder().encode(ramp)
let restoredLens = try JSONDecoder().decode(Clip.self, from: stored)
precondition(restoredLens.entryFrames == 9)
print(
  "Passed zoom timing, asymmetric ramps, zero length ramps, short clips, project defaults and endpoint pixels."
)

var motionClip = Clip.annotation(.arrow, at: 5)
motionClip.motion = .slide
motionClip.motionFrames = 13
precondition(motionClip.entranceFrames == 13)
precondition(motionClip.motionOffset(at: 5, size: size).x == -size.width)
motionClip.setSlide(8)
motionClip.motion = .shake
precondition(motionClip.motionOffset(at: 36, size: size) == .zero)
motionClip.motionContinuous = true
let displacement = motionClip.motionOffset(at: 36, size: size)
precondition(abs(displacement.x) + abs(displacement.y) > 0.1)
motionClip.setSlide(0)
precondition(motionClip.motion == .shake && motionClip.motionContinuous == true)

var styledProject = Project()
var style = CaptionStyle()
style.font = "Helvetica Neue"
style.background = "#FF0000"
style.backgroundOpacity = 1
style.outlineWidth = 2
style.border = .solid
style.borderColor = "#00FF00"
style.borderWidth = 10
styledProject.captionStyle = style
let cue = Clip.annotation(.caption, at: 0)
styledProject.clips = [cue, Clip.annotation(.caption, at: 90)]
let restored = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(styledProject))
precondition(restored == styledProject && restored.captionStyle == style)
let legacy = try JSONDecoder().decode(
  Project.self, from: Data("{\"version\":1,\"canvas\":\"16∶9\",\"assets\":[],\"clips\":[]}".utf8))
precondition(legacy.captionStyle == nil)
func subtitlePixels(_ cue: Clip, _ style: CaptionStyle) -> [UInt8] {
  let im = artwork(cue, size: CGSize(width: 1920, height: 1080), style: style)!
  let g = bitmap(im.width, im.height)!
  g.draw(im, in: CGRect(x: 0, y: 0, width: im.width, height: im.height))
  return Array(
    UnsafeBufferPointer(
      start: g.data!.assumingMemoryBound(to: UInt8.self), count: im.width * im.height * 4))
}
let solid = subtitlePixels(cue, style)
precondition(
  stride(from: 0, to: solid.count, by: 4).contains { solid[$0 + 1] > 200 && solid[$0 + 2] < 30 })
precondition(
  stride(from: 0, to: solid.count, by: 4).contains { solid[$0 + 2] > 200 && solid[$0 + 1] < 30 })
style.border = .dashed
precondition(subtitlePixels(cue, style) != solid)
print(
  "Passed global caption styling, border rendering, project persistence, legacy entrance and sustained animation checks."
)

do {
  var caption = Clip.annotation(.caption, at: 358)
  caption.length = 74
  caption.text = "这就是 too young too simple"
  var moving = Clip.annotation(.caption, at: 35_900)
  moving.motion = .shake
  let video = Clip(kind: .video, start: 35_900, length: 120)
  let composition = AVMutableVideoComposition()
  let graph = MediaGraph(asset: AVMutableComposition(), audio: AVMutableAudioMix(),
    sources: [:], clock: 1, processedAudio: [], stills: [:])
  let painter = FramePainter(Project(), size, preview: true)
  let playback = PreviewPlayback()
  func slice(_ start: Int, _ end: Int, _ clips: [Clip], preview: Bool = true) -> Slice {
    Slice(CMTimeRange(start: time(start), duration: time(end - start)), clips, [:], graph.clock,
      painter, preview: preview, playback: playback, canvasFrames: nil, stills: [:])
  }
  let text = slice(358, 432, [caption])
  let overVideo = slice(35_900, 35_990, [video, moving])
  composition.instructions = [slice(0, 358, []), text, slice(432, 35_900, []),
                              overVideo, slice(35_990, 36_020, [video])]
  let preview = Composition(graph: graph, video: composition)
  precondition(preview.captionPreview(at: 405)?.slice === text)
  precondition(preview.captionPreview(at: 405)?.frame == 358)
  precondition(preview.captionPreview(at: 432)?.slice.captions.isEmpty == true)
  precondition(preview.captionPreview(at: 35_950) == nil)
  precondition(overVideo.compositedClips == [video] && overVideo.inlineCaptions == [moving])
  precondition(preview.captionPreview(at: 35_990) == nil)
  precondition(slice(35_900, 35_990, [video, moving], preview: false).compositedClips == [video, moving])

  var highlighted = caption
  highlighted.text = "HELLO WORLD"
  highlighted.captionTranslation = "你好世界"
  highlighted.captionSpeech = .init(text: highlighted.text,
    steps: [.init(frame: 5, prefix: 5), .init(frame: 30, prefix: 11)])
  var speechStyle = CaptionStyle()
  speechStyle.highlightsSpeech = true
  speechStyle.spokenColor = "#FF3300"
  speechStyle.backgroundOpacity = 0
  var spokenProject = Project()
  spokenProject.captionStyle = speechStyle
  let speechPainter = FramePainter(spokenProject, CGSize(width: 640, height: 360), preview: true)
  let speech = Slice(CMTimeRange(start: time(358), duration: time(74)), [highlighted], [:], graph.clock,
    speechPainter, preview: true, playback: playback, canvasFrames: nil, stills: [:])
  composition.instructions = [speech]
  precondition(preview.captionPreview(at: 380)?.frame == 380)
  func textColors(at frame: Int) -> (accent: Int, white: Int) {
    let g = bitmap(640, 360)!
    speechPainter.paintCaptions(g, frame: frame, active: [highlighted])
    let pixels = g.data!.assumingMemoryBound(to: UInt8.self)
    var counts = (accent: 0, white: 0)
    for i in stride(from: 0, to: g.bytesPerRow * g.height, by: 4) {
      if pixels[i + 2] > 220 && pixels[i + 1] < 65 { counts.accent += 1 }
      if pixels[i + 2] > 220 && pixels[i + 1] > 220 && pixels[i] > 220 { counts.white += 1 }
    }
    return counts
  }
  let unspoken = textColors(at: 360)
  let firstWord = textColors(at: 380)
  let allWords = textColors(at: 391)
  precondition(unspoken.accent == 0 && firstWord.accent > 0 && allWords.accent > firstWord.accent)
  precondition(allWords.white > 0 && firstWord.white > allWords.white)
  precondition(textColors(at: 380) == firstWord)

  var liftedStyle = speechStyle
  liftedStyle.liftsSpokenWord = true
  let onset = highlighted.captionHighlight(at: 5, style: liftedStyle)
  let peak = highlighted.captionHighlight(at: 7, style: liftedStyle)
  let settle = highlighted.captionHighlight(at: 13, style: liftedStyle)
  precondition(onset.liftedRange == 0..<5 && peak.lift == 1 && onset.lift < peak.lift)
  precondition(settle.lift < peak.lift)
  precondition(highlighted.captionHighlight(at: 14, style: liftedStyle) == .init(prefix: 5))
  precondition(highlighted.captionHighlight(at: 32, style: liftedStyle).liftedRange == 5..<11)
  let artworkSize = CGSize(width: 1920, height: 1080)
  func captionRaster(_ style: CaptionStyle, at frame: Int) -> Data {
    let image = artwork(highlighted, size: artworkSize, style: style, localFrame: frame)!
    let context = bitmap(image.width, image.height)!
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return Data(bytes: context.data!, count: context.bytesPerRow * context.height)
  }
  precondition(captionRaster(liftedStyle, at: 7) != captionRaster(speechStyle, at: 7))
  precondition(captionRaster(liftedStyle, at: 14) == captionRaster(speechStyle, at: 14))
  let savedLift = try JSONDecoder().decode(CaptionStyle.self, from: JSONEncoder().encode(liftedStyle))
  precondition(savedLift == liftedStyle && !speechStyle.liftsSpokenWord)
  print("Passed per-word caption lift, easing, reset and style persistence.")
  composition.instructions = [text]

  let live = LiveCanvasPreview()
  var draft = caption
  draft.y = 0.5
  live.update(draft, frame: 405, composition: preview)
  precondition(live.captionDraft == draft)
  live.end(with: draft, frame: 405, composition: preview)
  precondition(live.captionDraft == draft)
  live.clearCommittedCaption()
  precondition(live.captionDraft == nil)
  print("Passed shared caption/video frames, independent audio-only captions, and export routing.")
}

var edit = Project()
let firstVideo = Clip(kind: .video, start: 0, length: 60)
var secondVideo = Clip(kind: .video, start: 48, length: 60)
secondVideo.from = firstVideo.id
secondVideo.blend = 12
let overlayVideo = Clip(kind: .video, start: 30, length: 70)
let thirdVideo = Clip(kind: .video, start: 108, length: 36)
edit.clips = [firstVideo, overlayVideo, secondVideo, thirdVideo]
let joins = edit.joins
precondition(joins.count == 2 && joins[0].active && !joins[1].active && joins[0].frame == 54)
let lanes = edit.videoLanes(joins)
precondition(
  lanes.count == 2 && lanes[0].map(\.id) == [firstVideo.id, secondVideo.id, thirdVideo.id]
    && lanes[1].map(\.id) == [overlayVideo.id])
print("Passed connected transition lanes and unrelated overlapping video layout.")

let legacyTimes = edit.clips.map { [$0.start, $0.length, $0.offset] }
try edit.setTransition(secondVideo.id, frames: 0)
precondition(edit.clips.map { [$0.start, $0.length, $0.offset] } == legacyTimes)
precondition(edit.joins[0].frame == 54 && !edit.joins[0].active)
precondition(
  edit.videoVisibility[firstVideo.id] == 0..<54 && edit.videoVisibility[secondVideo.id] == 54..<108)
try edit.setTransition(secondVideo.id, frames: 18)
precondition(
  edit.joins[0].range == 45..<63
    && edit.clips.map { [$0.start, $0.length, $0.offset] } == legacyTimes)
print("Passed fixed cut timing, resizing/removal, visual handles and legacy overlap anchor checks.")

var rateProject = Project()
let rateAsset = Media(path: "/test.mov", frames: 301, video: true, audio: true)
rateProject.assets = [rateAsset]
var timed = Clip(kind: .video, asset: rateAsset.id, start: 7, length: 147, offset: 5)
try timed.retime(1.75)
precondition(timed.length == 84 && timed.sourceIn == 5 && timed.sourceEnd == 152)
try timed.retime(0.1)
precondition(timed.length == 1470 && timed.rate == 0.1 && timed.start == 7)
precondition(timed.sourceIn == 5 && timed.sourceEnd == 152)
rateProject.clips = [timed]
let slowCheck = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(rateProject))
  .checked()
precondition(slowCheck == rateProject)
try timed.retime(0.25)
precondition(timed.length == 588 && timed.start == 7)
try timed.retime(1)
precondition(timed.length == 147 && timed.sourceEnd == 152)
try timed.retime(1.37)
timed.pitchSemitones = 7
rateProject.clips = [timed]
let sourceSplit = timed.sourceFrame(at: 33)
let rightID = rateProject.cut(timed.id, at: 33)!
let afterCut = rateProject.clips
precondition(afterCut[1].id == rightID && abs(afterCut[1].sourceIn - sourceSplit) < 1e-8)
precondition(abs(afterCut[0].sourceEnd - afterCut[1].sourceIn) < 1e-8)
precondition(afterCut[1].rate == 1.37 && afterCut[1].pitch == 7 && afterCut[1].sourceEnd == 152)
let rateCheck = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(rateProject))
  .checked()
precondition(rateCheck == rateProject)
rateProject.deleteInterval(20, 40)
_ = try rateProject.checked()
precondition(rateProject.clips.last!.sourceEnd == 152)
for kind in [Kind.audio, .video] {
  var fast = Clip(kind: kind, asset: rateAsset.id, start: 7, length: 288, offset: 5)
  for speed in [4.1, 8, 16, 32, 10000] {
    try fast.retime(speed)
    precondition(fast.rate == speed && fast.length == max(1, Int((288 / speed).rounded())))
    precondition(fast.start == 7 && fast.sourceIn == 5 && fast.sourceEnd == 293)
    var fastProject = Project()
    fastProject.assets = [rateAsset]
    fastProject.clips = [fast]
    let restored = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(fastProject)).checked()
    precondition(restored == fastProject)
  }
  try fast.retime(1)
  precondition(fast.length == 288)
}
print("Passed uncapped audio and video speed, one-frame minimum and project round trip.")
for invalid in [0.0, 0.09, .nan, .infinity] {
  do {
    try timed.retime(invalid)
    preconditionFailure("Invalid speed accepted")
  } catch {}
}
print(
  "Passed retiming, fractional source splits, independent pitch, ripple and project round trip.")

var countdown = TimerSettings(
  direction: .custom, format: .decimal, initialSeconds: 10,
  speed: -1.5, prefix: "T ", suffix: " s")
precondition(countdown.display(frames: 60) == "T 7.0 s")
precondition(countdown.display(frames: 600) == "T 0.0 s")
countdown.direction = .down
precondition(countdown.display(frames: 1) == "T 10.0 s")
precondition(countdown.display(frames: 60) == "T 8.0 s")
countdown.direction = .up
precondition(countdown.display(frames: 60) == "T 12.0 s")
var timedArt = Clip.annotation(.timer, at: 0)
timedArt.timerSettings = countdown
timedArt.textAppearance?.outline = VisualBorder(style: .solid, width: 10, color: "#FF3500")
var footage = Clip(kind: .video, start: 0, length: 180)
var sample = Project()
let still = Media(path: "/sample.png", frames: 150, video: true, audio: false, still: true)
footage.asset = still.id
footage.angle = 90
footage.visualScale = 0.5
footage.sourceCrop = SourceCrop(left: 0.25, top: 0, right: 0.25, bottom: 0)
footage.visualBorder = VisualBorder(style: .dashed, width: 10, color: "#FFFF00")
sample.assets = [still]
sample.clips = [footage, timedArt]
sample.backgroundColor = "#21513E"
let newTimer = sample.cut(timedArt.id, at: 60)!
precondition(
  sample.clips.first { $0.id == newTimer }?.displayedText(at: 90)
    == timedArt.displayedText(at: 90))
let roundTrip = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(sample)).checked()
precondition(roundTrip == sample)
let geometry = VisualGeometry(clip: footage, canvas: size, aspect: 1.5)
precondition(
  geometry.full.width == 120 && geometry.visible.width == 60 && geometry.visible.height == 80)
var resizeClip = footage
resizeClip.visualScale = 1
resizeClip.angle = 33
resizeClip.sourceCrop = SourceCrop(left: 0.15, top: 0.07, right: 0.25, bottom: 0.12)
func handleCenters(_ clip: Clip) -> [CGPoint] {
  let geometry = VisualGeometry(clip: clip, canvas: size, aspect: 1.5)
  let pivot = clip.placement(at: 0, canvas: size, geometry: geometry).center
  return VisualGeometry.corners(geometry.visible).map {
    $0.applying(CGAffineTransform(rotationAngle: clip.angle * .pi / 180))
      .applying(CGAffineTransform(translationX: pivot.x, y: pivot.y))
  }
}
let originalHandles = handleCenters(resizeClip)
for index in originalHandles.indices {
  let fixed = originalHandles[3 - index]
  let active = originalHandles[index]
  let drag = CGSize(width: (fixed.x - active.x) / 2, height: (fixed.y - active.y) / 2)
  let resized = resizeClip.resizedFromCorner(index, by: drag, canvas: size, aspect: 1.5, frame: 0)
  let handles = handleCenters(resized)
  precondition(abs(resized.displayScale - 0.5) < 1e-9)
  precondition(hypot(handles[3 - index].x - fixed.x, handles[3 - index].y - fixed.y) < 1e-8)
  precondition(hypot(handles[index].x - active.x - drag.width, handles[index].y - active.y - drag.height) < 1e-8)
}
func paintFixture(_ clips: [Clip], at frame: Int) -> [UInt8] {
  let context = bitmap(240, 160)!
  FramePainter(sample, size).paint(context, frame: frame, active: clips) { _ in
    Picture(image: image)
  }
  return Array(
    UnsafeBufferPointer(
      start: context.data!.assumingMemoryBound(to: UInt8.self), count: 240 * 160 * 4))
}
let boxOnly = paintFixture([footage], at: 0)
precondition(Array(boxOnly[0..<4]) == [62, 81, 33, 255])
precondition(Array(boxOnly[(80 * 240 + 120) * 4..<(80 * 240 + 120) * 4 + 3]) != [62, 81, 33])
var fixedText = timedArt
fixedText.kind = .text
fixedText.text = "AA 12"
fixedText.textAppearance?.outline.width = 20
var noOutline = fixedText
noOutline.textAppearance?.outline.style = .none
precondition(paintFixture([fixedText], at: 0) != paintFixture([noOutline], at: 0))
var dashed = fixedText
dashed.textAppearance?.outline.style = .dashed
precondition(paintFixture([fixedText], at: 0) != paintFixture([dashed], at: 0))
precondition(paintFixture([timedArt], at: 0) != paintFixture([timedArt], at: 60))
for look: FootageFilter in [.camera, .vhs, .neon, .prism] {
  var filtered = footage
  filtered.footageFilter = look
  precondition(paintFixture([filtered], at: 0) != boxOnly, "Filter \(look) did not affect pixels")
  var migrated = filtered
  migrated.filters = filtered.filters
  precondition(paintFixture([filtered], at: 0) == paintFixture([migrated], at: 0))
  filtered.filterAmount = 0
  precondition(paintFixture([filtered], at: 0) == boxOnly)
}
var layered = footage
layered.filters = [ClipFilter(look: .vhs, amount: 0.65), ClipFilter(look: .neon, amount: 0.85)]
var reordered = layered
reordered.filters.reverse()
precondition(paintFixture([layered], at: 0) != paintFixture([reordered], at: 0))
var bypassed = layered
bypassed.filters = bypassed.filters.map { ClipFilter(look: $0.look, amount: 0) }
precondition(paintFixture([bypassed], at: 0) == boxOnly)
let layeredRoundTrip = try JSONDecoder().decode(Clip.self, from: JSONEncoder().encode(layered))
precondition(layeredRoundTrip.filters == layered.filters && layeredRoundTrip.footageFilter == nil)
let keySize = CGSize(width: 192, height: 108)
let keySource = bitmap(Int(keySize.width), Int(keySize.height))!
keySource.setFillColor(ink("#22BB55"))
keySource.fill(CGRect(origin: .zero, size: keySize))
keySource.setFillColor(ink("#AC323E"))
keySource.fill(CGRect(x: 80, y: 36, width: 32, height: 36))
keySource.setFillColor(ink("#16774D"))
keySource.fill(CGRect(x: 55, y: 42, width: 15, height: 24))
let screen = keySource.makeImage()!
func keyPixel(_ image: CGImage, _ x: Int, _ y: Int) -> [UInt8] {
  let g = bitmap(1, 1)!
  g.draw(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1))!,
         in: CGRect(x: 0, y: 0, width: 1, height: 1))
  let pixel = g.data!.assumingMemoryBound(to: UInt8.self)
  return [pixel[2], pixel[1], pixel[0], pixel[3]]
}
let narrowKey = BackgroundKey.image(screen, sensitivity: 0.1, strength: 1)
let wideKey = BackgroundKey.image(screen, sensitivity: 0.9, strength: 1)
let fadingKey = BackgroundKey.image(screen, sensitivity: 0.9, strength: 0.5)
precondition(keyPixel(narrowKey, 10, 10) == [0, 0, 0, 0])
precondition(keyPixel(narrowKey, 90, 54) == [172, 50, 62, 255])
precondition(keyPixel(narrowKey, 60, 54).last == 255 && keyPixel(wideKey, 60, 54).last == 0)
precondition((126...129).contains(keyPixel(fadingKey, 10, 10)[3]))
precondition(BackgroundKey.image(screen, sensitivity: 0.5, strength: 0) === screen)

let variedScene = bitmap(Int(keySize.width), Int(keySize.height))!
for (index, color) in ["#D13C30", "#2268AE", "#E8D94C", "#121212"].enumerated() {
  variedScene.setFillColor(ink(color))
  variedScene.fill(CGRect(x: (index % 2) * 96, y: (index / 2) * 54, width: 96, height: 54))
}
let variedImage = variedScene.makeImage()!
precondition(BackgroundKey.image(variedImage, sensitivity: 0.9, strength: 1) === variedImage)

var keyProject = Project()
keyProject.backgroundColor = "#294C87"
let keyMedia = Media(path: "/Color-Key.png", frames: 120, video: true, audio: false, still: true)
var keyClip = Clip(kind: .video, asset: keyMedia.id, start: 0, length: 60)
keyClip.filters = [ClipFilter(look: .backgroundKey, keySensitivity: 0.9), ClipFilter(look: .vhs, amount: 0.65)]
keyProject.assets = [keyMedia]
keyProject.clips = [keyClip]
let storedKey = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(keyProject)).checked()
precondition(storedKey == keyProject && storedKey.clips[0].filters[0].sensitivity == 0.9)
let keyedCanvas = bitmap(Int(keySize.width), Int(keySize.height))!
FramePainter(keyProject, keySize).paint(keyedCanvas, frame: 20, active: [keyClip]) { _ in Picture(image: screen, still: true) }
let keyedImage = keyedCanvas.makeImage()!
precondition(keyPixel(keyedImage, 10, 10) == [41, 76, 135, 255])
precondition(keyPixel(keyedImage, 90, 54) != [41, 76, 135, 255])

let redSample = BackgroundKey.sample(variedImage, at: CGPoint(x: 0.25, y: 0.75))
precondition(redSample == 0xD13C30)
let manualKey = BackgroundKey.image(variedImage, sensitivity: 0.1, strength: 1, color: redSample)
precondition(keyPixel(manualKey, 48, 81) == [0, 0, 0, 0])
precondition(keyPixel(manualKey, 48, 27) == [232, 217, 76, 255])
precondition(BackgroundKey.sample(manualKey, at: CGPoint(x: 0.25, y: 0.75)) == nil)
precondition(BackgroundKey.sample(manualKey, at: CGPoint(x: -0.1, y: 0.75)) == nil)
precondition(storedKey.clips[0].filters[0].keyColor == nil)

let keyPainter = FramePainter(keyProject, keySize)
var placedKey = keyClip
placedKey.visualScale = 0.5
placedKey.x = 0.625
placedKey.angle = 90
placedKey.opacity = 0.25
var pickedFilters = placedKey.filters
pickedFilters[0].keyColor = redSample
placedKey.filters = pickedFilters
let unkeyed = keyPainter.backgroundKeyPreview(placedKey, picture: Picture(image: variedImage, still: true),
                                             frame: 20, filterIndex: 0)!
precondition(BackgroundKey.sample(unkeyed, at: CGPoint(x: 0.05, y: 0.05)) == nil)
precondition(BackgroundKey.sample(unkeyed, at: CGPoint(x: 0.555, y: 0.278)) == redSample)
precondition(BackgroundKey.sample(unkeyed, at: CGPoint(x: 0.695, y: 0.278)) == 0xE8D94C)
let restoredPick = try JSONDecoder().decode(Clip.self, from: JSONEncoder().encode(placedKey))
precondition(restoredPick.filters[0].keyColor == redSample)
precondition(!ClipFilter(look: .backgroundKey, keyColor: 0x1000000).valid)

do {
  let frame = bitmap(Int(keySize.width), Int(keySize.height))!
  frame.setFillColor(ink("#22BB55"))
  frame.fill(CGRect(origin: .zero, size: keySize))
  frame.setFillColor(ink("#202020"))
  frame.fill(CGRect(x: 28, y: 18, width: 136, height: 72))
  frame.setFillColor(ink("#22BB55"))
  frame.fill(CGRect(x: 33, y: 23, width: 126, height: 62))
  let closed = frame.makeImage()!
  for color in [nil, UInt32(0x22BB55)] {
    let image = BackgroundKey.image(closed, sensitivity: 0.4, strength: 1, color: color)
    precondition(keyPixel(image, 10, 10)[3] == 0)
    precondition(keyPixel(image, 96, 54) == [34, 187, 85, 255])
    precondition(keyPixel(image, 30, 54) == [32, 32, 32, 255])
  }
  let faded = BackgroundKey.image(closed, sensitivity: 0.4, strength: 0.5)
  precondition((126...129).contains(keyPixel(faded, 10, 10)[3]))
  precondition(keyPixel(faded, 96, 54)[3] == 255)

  frame.fill(CGRect(x: 28, y: 51, width: 5, height: 6))
  let open = BackgroundKey.image(frame.makeImage()!, sensitivity: 0.4, strength: 1)
  precondition(keyPixel(open, 96, 54)[3] == 0)

  let corner = bitmap(3, 3)!
  corner.setFillColor(ink("#202020"))
  corner.fill(CGRect(x: 0, y: 0, width: 3, height: 3))
  corner.setFillColor(ink("#22BB55"))
  corner.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
  corner.fill(CGRect(x: 1, y: 1, width: 1, height: 1))
  let diagonal = BackgroundKey.image(corner.makeImage()!, sensitivity: 0.4, strength: 1, color: 0x22BB55)
  precondition(keyPixel(diagonal, 1, 1) == [34, 187, 85, 255])

  var project = keyProject
  var clip = keyClip
  clip.filters = [ClipFilter(look: .backgroundKey)]
  project.clips = [clip]
  func render(_ preview: Bool, project: Project) -> CGImage {
    let canvas = bitmap(Int(keySize.width), Int(keySize.height))!
    FramePainter(project, keySize, preview: preview)
      .paint(canvas, frame: 20, active: project.clips) { _ in Picture(image: closed, still: true) }
    return canvas.makeImage()!
  }
  for preview in [true, false] {
    let image = render(preview, project: project)
    precondition(keyPixel(image, 10, 10) == [41, 76, 135, 255])
    precondition(keyPixel(image, 96, 54) == [34, 187, 85, 255])
  }
  clip.filters = [ClipFilter(look: .backgroundKey, keyOutsideOnly: false)]
  project.clips = [clip]
  let decoded = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project)).checked()
  precondition(!decoded.clips[0].filters[0].outsideOnly)
  precondition(keyPixel(render(false, project: decoded), 96, 54) == [41, 76, 135, 255])
}
print("Passed exterior keying for closed outlines, gaps, diagonal separation, fades, preview/export parity and saved settings.")

if let folder = ProcessInfo.processInfo.environment["MAOMI_KEY_QA"] {
  let directory = URL(fileURLWithPath: folder)
  let source = directory.appendingPathComponent("Color-Key.png")
  try NSBitmapImageRep(cgImage: screen).representation(using: .png, properties: [:])!.write(to: source)
  try NSBitmapImageRep(cgImage: keyedImage).representation(using: .png, properties: [:])!
    .write(to: directory.appendingPathComponent("Keyed-Result.png"))
  keyProject.assets[0].path = source.path
  try keyProject.write(to: directory.appendingPathComponent("BackgroundKey.framecut"))
  let multicolor = directory.appendingPathComponent("Color-Pick.png")
  try NSBitmapImageRep(cgImage: variedImage).representation(using: .png, properties: [:])!.write(to: multicolor)
  var pickProject = keyProject
  pickProject.assets[0].path = multicolor.path
  pickProject.clips[0].filters = [ClipFilter(look: .backgroundKey)]
  try pickProject.write(to: directory.appendingPathComponent("Eyedropper.framecut"))

}
print("Passed auto and manual color keying, transformed eyedropper sampling, sensitivity, fades, alpha stacking and persistence.")
print("Passed ordered filter rendering, legacy pixel parity, zero intensity and persistence.")
print(
  "Passed still persistence, crop/rotation and background pixels, glyph outlines, timer phase and four filters."
)

var twoScenes = Project()
let outgoingVideo = Clip(kind: .video, start: 0, length: 60)
let enteringVideo = Clip(kind: .video, start: 60, length: 60)
twoScenes.clips = [outgoingVideo, enteringVideo]
let alternate = bitmap(240, 160)!
alternate.setFillColor(ink("#57B7C9"))
alternate.fill(CGRect(origin: .zero, size: size))
let alternateImage = alternate.makeImage()!
func transitionPixels(_ p: Project, frame: Int, parts: [Clip]) -> [UInt8] {
  let context = bitmap(240, 160)!
  FramePainter(p, size).paint(context, frame: frame, active: parts) { id in
    Picture(image: id == outgoingVideo.id ? image : alternateImage)
  }
  return Array(
    UnsafeBufferPointer(
      start: context.data!.assumingMemoryBound(to: UInt8.self),
      count: 240 * 160 * 4))
}
var intermediates = [[UInt8]]()
for look in TransitionLook.allCases {
  try twoScenes.setTransition(enteringVideo.id, frames: 15, style: look)
  let join = twoScenes.joins[0]
  precondition(join.frame == 60 && twoScenes.duration == 120 && join.after.transitionStyle == look)
  precondition(
    transitionPixels(twoScenes, frame: join.range.lowerBound, parts: twoScenes.clips)
      == transitionPixels(twoScenes, frame: join.range.lowerBound, parts: [outgoingVideo]))
  precondition(
    transitionPixels(twoScenes, frame: join.range.upperBound - 1, parts: twoScenes.clips)
      == transitionPixels(twoScenes, frame: join.range.upperBound - 1, parts: [enteringVideo]))
  intermediates.append(transitionPixels(twoScenes, frame: 60, parts: twoScenes.clips))
  try twoScenes.setTransition(enteringVideo.id, frames: 9)
  precondition(twoScenes.joins[0].after.transitionStyle == look)
}
precondition(Set(intermediates).count == TransitionLook.allCases.count)
var unfoldProject = twoScenes
try unfoldProject.setTransition(enteringVideo.id, frames: 15, style: .unfold)
let unfoldRange = unfoldProject.joins[0].range
let earlyUnfold = transitionPixels(unfoldProject, frame: unfoldRange.lowerBound + 3, parts: unfoldProject.clips)
let halfUnfold = transitionPixels(unfoldProject, frame: unfoldRange.lowerBound + 7, parts: unfoldProject.clips)
let laterUnfold = transitionPixels(unfoldProject, frame: unfoldRange.lowerBound + 11, parts: unfoldProject.clips)
let unfoldBefore = transitionPixels(unfoldProject, frame: 60, parts: [outgoingVideo])
let unfoldAfter = transitionPixels(unfoldProject, frame: 60, parts: [enteringVideo])
for y in [10, 80, 149] {
  for x in [20, 50, 80, 120, 159, 189, 219] {
    let fromBefore = rgbAt(unfoldBefore, x, y)
    let fromAfter = rgbAt(unfoldAfter, x, y)
    precondition(rgbAt(earlyUnfold, x, y) == (x == 120 ? fromAfter : fromBefore))
    precondition(rgbAt(halfUnfold, x, y) == ((60..<180).contains(x) ? fromAfter : fromBefore))
    precondition(rgbAt(laterUnfold, x, y) == fromAfter)
  }
}
let unfoldSaved = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(unfoldProject))
precondition(unfoldSaved.joins[0].after.transitionStyle == .unfold && unfoldSaved.duration == twoScenes.duration)
if let path = ProcessInfo.processInfo.environment["MAOMI_UNFOLD_QA"] {
  let qa = URL(fileURLWithPath: path)
  var fixture = unfoldProject
  let pngs = [image, alternateImage]
  for index in fixture.clips.indices {
    let url = qa.appendingPathComponent("Unfold-\(index + 1).png")
    try NSBitmapImageRep(cgImage: pngs[index]).representation(using: .png, properties: [:])!.write(to: url)
    let media = Media(path: url.path, frames: 180, video: true, audio: false, still: true)
    fixture.assets.append(media)
    fixture.clips[index].asset = media.id
  }
  try fixture.write(to: qa.appendingPathComponent("Unfold.framecut"))
}
let restoredLook = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(twoScenes))
precondition(restoredLook.joins[0].after.transitionStyle == .shake)
print(
  "Passed distinct transition renders, symmetric center-out reveal, endpoints, duration edits and look persistence.")

do {
  var seamProject = twoScenes
  try seamProject.setTransition(enteringVideo.id, frames: 15, style: .circleWipe)
  let span = seamProject.joins[0].range
  let middle = span.lowerBound + 7
  let before = transitionPixels(seamProject, frame: middle, parts: [outgoingVideo])
  let after = transitionPixels(seamProject, frame: middle, parts: [enteringVideo])
  let early = transitionPixels(seamProject, frame: span.lowerBound + 3, parts: seamProject.clips)
  let half = transitionPixels(seamProject, frame: middle, parts: seamProject.clips)
  precondition(rgbAt(early, 160, 80) == rgbAt(before, 160, 80))
  for (x, y) in [(120, 80), (60, 80), (180, 80), (120, 20), (120, 140)] {
    precondition(rgbAt(half, x, y) == rgbAt(after, x, y))
  }
  for (x, y) in [(15, 15), (225, 15), (15, 145), (225, 145), (120, 4), (196, 80)] {
    precondition(rgbAt(half, x, y) == rgbAt(before, x, y))
  }

  var edged = Project()
  edged.backgroundColor = "#203550"
  edged.clips = [outgoingVideo]
  for side in ClipEnd.allCases {
    try edged.setEdgeEffect(EdgeTarget(clipID: outgoingVideo.id, end: side), frames: 15, style: .circleWipe)
  }
  let clip = edged.clips[0]
  let background = transitionPixels(edged, frame: 0, parts: [])
  let full = transitionPixels(edged, frame: 20, parts: [outgoingVideo])
  let head = clip.transitionRange(at: .head)!
  let tail = clip.transitionRange(at: .tail)!
  precondition(transitionPixels(edged, frame: head.lowerBound, parts: [clip]) == background)
  precondition(transitionPixels(edged, frame: tail.upperBound - 1, parts: [clip]) == background)
  for frame in [head.lowerBound + 7, tail.lowerBound + 7] {
    let visible = transitionPixels(edged, frame: frame, parts: [clip])
    precondition(rgbAt(visible, 120, 80) == rgbAt(full, 120, 80))
    precondition(rgbAt(visible, 15, 15) == rgbAt(background, 15, 15))
  }
  precondition(transitionPixels(edged, frame: head.lowerBound + 3, parts: [clip])
    == transitionPixels(edged, frame: tail.upperBound - 4, parts: [clip]))
  let saved = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(edged))
  precondition(saved == edged && saved.duration == outgoingVideo.end)
}
print("Passed round mask growth, circular entrance and reverse exit, and fixed timeline timing.")

// Both clip ends use the full range of previews without changing the authored clip timing.
var trimProject = Project()
trimProject.backgroundColor = "#268074"
let edgeClip = Clip(kind: .video, start: 10, length: 60)
trimProject.clips = [edgeClip]
let headEdge = EdgeTarget(clipID: edgeClip.id, end: .head)
let tailEdge = EdgeTarget(clipID: edgeClip.id, end: .tail)
try trimProject.setEdgeEffect(headEdge, frames: 15, style: .dissolve)
try trimProject.setEdgeEffect(tailEdge, frames: 15, style: .comparison)
let renderedHead = transitionPixels(trimProject, frame: 10, parts: trimProject.clips)
precondition(renderedHead == transitionPixels(trimProject, frame: 10, parts: []))
let renderedHeadEnd = transitionPixels(trimProject, frame: 24, parts: trimProject.clips)
precondition(renderedHeadEnd == transitionPixels(trimProject, frame: 24, parts: [edgeClip]))
precondition(
  transitionPixels(trimProject, frame: 69, parts: trimProject.clips)
    == transitionPixels(trimProject, frame: 69, parts: []))
let rightEdgeID = trimProject.cut(edgeClip.id, at: 30)!
let rightEdge = trimProject.clips.first { $0.id == rightEdgeID }!
precondition(trimProject.clips[0].startEffect != nil && trimProject.clips[0].endEffect == nil)
precondition(rightEdge.startEffect == nil && rightEdge.endEffect != nil)

var longTimeline = Project()
let rawAsset = Media(path: "/recording.mov", frames: 21690, video: true, audio: true)
longTimeline.assets = [rawAsset]
var recording = Clip(kind: .video, asset: rawAsset.id, start: 100, length: 18000)
recording.setSource(50.4, 21650.4)
recording.speed = 1.2
recording.pitchSemitones = 2.5
recording.startEffect = ClipEdgeEffect(style: .dissolve, frames: 12)
recording.endEffect = ClipEdgeEffect(style: .fire, frames: 16)
longTimeline.clips = [recording]
var cut = try BatchCutPlan(clips: longTimeline.clips, settings: BatchCutSettings())
precondition(cut.parts.count == 600 && cut.remainders.isEmpty)
for i in cut.parts.indices {
  cut.parts[i].adjustments.time = Double(i) * 0.1
  cut.parts[i].adjustments.scale = 100 + Double(i) * 0.5
  cut.parts[i].adjustments.x = Double(i) * 0.01
}
let batch = try longTimeline.applying(cut)
precondition(batch.project.clips.count == 600 && Set(batch.selected).count == 600)
let part = batch.project.clips[22]
precondition(part.start == 826 && part.length == 30 && abs(part.displayScale - 1.11) < 0.001)
precondition(abs(part.sourceIn - (50.4 + Double(22 * 36))) < 1e-7 && part.pitch == 2.5)
precondition(batch.project.clips[0].startEffect?.style == .dissolve)
precondition(batch.project.clips.last?.endEffect?.style == .fire)
precondition(batch.project.clips.dropFirst().allSatisfy { $0.startEffect == nil })
let limited = try BatchCutPlan(clips: [recording], settings: BatchCutSettings(limit: 10))
var halfStep = limited
halfStep.parts[3].adjustments.time = 0.15 * 3
let roundedBatch = try longTimeline.applying(halfStep)
precondition(roundedBatch.project.clips[3].start == 204)
let limitedBatch = try longTimeline.applying(limited)
precondition(limitedBatch.selected.count == 10 && limitedBatch.project.clips.count == 11)
precondition(limitedBatch.project.clips.last?.length == 17700)
var uneven = recording
uneven.length = 103
let equalCuts = try BatchCutPlan(clips: [uneven], settings: BatchCutSettings(mode: .count))
precondition(equalCuts.parts.count == 10 && equalCuts.parts.map(\.range.count).reduce(0, +) == 103)
precondition(equalCuts.parts.contains { $0.range.count == 11 })
var bad = limited
bad.parts[1].adjustments.time = -100
do {
  _ = try longTimeline.applying(bad)
  preconditionFailure("Invalid timeline move accepted")
} catch {}
print(
  "Passed both clip ends, retimed source partitions, 600 cuts, capped and equal divisions, per-part shifts and rejection."
)

let batchAudio = Media(path: "/tmp/framecut-split.wav", frames: 180, video: false, audio: true)
let batchAudioClip = Clip(kind: .audio, asset: batchAudio.id, start: 15, length: 90)
var batchTitle = Clip.annotation(.text, at: 15)
batchTitle.textAppearance = TextAppearance(size: 80, fixedSize: true)
var batchTimer = Clip.annotation(.timer, at: 15)
batchTimer.length = 90
let batchCaption = Clip.annotation(.caption, at: 15)
var batchMixed = Project()
batchMixed.assets = [batchAudio]
batchMixed.clips = [
  batchAudioClip, batchTitle, batchTimer, batchCaption, Clip.annotation(.highlight, at: 15),
  Clip.annotation(.zoom, at: 15), Clip.annotation(.ellipse, at: 15),
]
batchMixed.group([batchCaption.id, batchAudioClip.id])
var mixedPlan = try BatchCutPlan(
  clips: batchMixed.clips, settings: BatchCutSettings(mode: .count, count: 2))
for i in mixedPlan.parts.indices where mixedPlan.parts[i].ordinal == 1 {
  mixedPlan.parts[i].adjustments = BatchAdjustment(time: 0.5, x: 10, y: 5, scale: 125)
}
let mixedOutput = try batchMixed.applying(mixedPlan)
precondition(mixedOutput.selected.count == batchMixed.clips.count * 2)
let audioPart = mixedOutput.project.clips[1]
precondition(audioPart.kind == .audio && audioPart.start == 75 && audioPart.offset == 45 && audioPart.x == 0.5)
let titlePart = mixedOutput.project.clips[3]
precondition(titlePart.kind == .text && titlePart.start == 75 && titlePart.x == 0.6)
precondition(titlePart.w == batchTitle.w * 1.25 && titlePart.textAppearance?.size == 100)
precondition(mixedOutput.project.clips[5].timerPhase == 45)
let captionPart = mixedOutput.project.clips[7]
precondition(captionPart.kind == .caption && captionPart.w == batchCaption.w && captionPart.x == 0.6)
precondition(mixedOutput.project.expandingGroups([captionPart.id]).count == 4)
precondition(mixedOutput.project.clips[11].scale == batchMixed.clips[5].scale)
print("Passed batch splitting and per-part edits for mixed audio, text, captions, timers, shapes and regions.")

var placements = Project()
let clipA = Clip(kind: .video, start: 0, length: 60)
let clipB = Clip(kind: .video, start: 60, length: 60)
let isolated = Clip(kind: .video, start: 150, length: 42)
placements.clips = [clipA, clipB, isolated]
func placedAt(_ point: Double) -> [TransitionTarget] {
  TransitionTarget.at(x: point, first: 0, per: 2, clips: placements.clips, joins: placements.joins)
}
let seam = TransitionTarget.join(clipB.id)
let head = TransitionTarget.edge(EdgeTarget(clipID: isolated.id, end: .head))
let tail = TransitionTarget.edge(EdgeTarget(clipID: isolated.id, end: .tail))
precondition(placedAt(121) == [seam] && placedAt(133) == [seam])
precondition(placedAt(138) == [.edge(EdgeTarget(clipID: clipB.id, end: .head))])
precondition(placedAt(299).isEmpty && placedAt(260).isEmpty)
precondition(placedAt(308) == [head])
precondition(placedAt(342) == [head, tail])
precondition(placedAt(376) == [tail])
let lengthBefore = placements.duration
try placements.placeTransition(.fire, on: placedAt(342))
precondition(placements.transitionEffect(head)?.style == .fire)
precondition(placements.transitionEffect(tail)?.frames == 15)
try placements.placeTransition(.comparison, on: placedAt(121))
try placements.updateTransition(seam, frames: 27)
precondition(placements.transitionEffect(seam)?.frames == 27)
try placements.placeTransition(.dissolve, on: [seam])
precondition(placements.transitionEffect(seam) == ClipEdgeEffect(style: .dissolve, frames: 27))
let incomingHead = TransitionTarget.edge(EdgeTarget(clipID: clipB.id, end: .head))
try placements.placeTransition(.glitch, on: [incomingHead])
precondition(placements.transitionEffect(seam) == nil)
precondition(placements.transitionEffect(incomingHead)?.style == .glitch)
try placements.placeTransition(.warp, on: [seam])
precondition(placements.transitionEffect(incomingHead) == nil)
try placements.updateTransition(seam, frames: 0)
precondition(placements.transitionEffect(seam) == nil && placements.duration == lengthBefore)
precondition(placements.clips.map(\.start) == [0, 60, 150])
precondition(placements.clips.map(\.length) == [60, 60, 42])
let tiny = Clip(kind: .video, start: 0, length: 4)
var shortTransition = Project()
shortTransition.clips = [tiny]
try shortTransition.placeTransition(.dissolve, on: TransitionTarget.ends(of: tiny))
precondition(shortTransition.clips[0].startEffect?.frames == 2)
precondition(shortTransition.clips[0].endEffect?.frames == 2)
print("Passed direct transition placement, fixed timing, resizing, replacement and short clips.")

// Artwork transitions blend transparent layers without modifying the canvas or the soundtrack.
let animationWave = AudioWaveform(frames: 450, peaks: Array(repeating: 180, count: 450))
let animationAudio = Clip(kind: .audio, start: 0, length: 450)
let animationSignals = [animationAudio.id: AudioSignalTrack([
  AudioSignal(clip: animationAudio, wave: animationWave)
])]
var stillOverlay = Clip.annotation(.rectangle, at: 0)
stillOverlay.color = "#75BD5E"
stillOverlay.shapeAppearance = ShapeAppearance(fill: .solid)
stillOverlay.x = 0.10
stillOverlay.y = 0.14
stillOverlay.w = 0.12
stillOverlay.h = 0.12
func artTransitionPixels(_ p: Project, frame: Int, parts: [Clip], preview: Bool = false) -> [UInt8] {
  let g = bitmap(240, 160)!
  FramePainter(p, size, preview: preview, audioSignals: animationSignals)
    .paint(g, frame: frame, active: [video, stillOverlay] + parts) { _ in Picture(image: image) }
  return Array(
    UnsafeBufferPointer(start: g.data!.assumingMemoryBound(to: UInt8.self), count: 240 * 160 * 4))
}
var exampleArtwork: [Clip] = []
for (index, kind) in [Kind.text, .rectangle, .ellipse, .audioVisual, .editorial].enumerated() {
  var clip = kind == .editorial ? EditorialStyle.stripes.clip(at: index * 90) : Clip.annotation(kind, at: index * 90)
  clip.text = "Motion"
  clip.color = "#F19230"
  if kind.supportsShapeAppearance { clip.shapeAppearance = ShapeAppearance(fill: .solid) }
  if kind == .audioVisual {
    clip.audioVisualization = AudioVisualization(source: animationAudio.id, style: .bars)
  }
  if kind == .editorial {
    clip.w = 0.42
    clip.h = 0.26
  } else {
    exampleArtwork.append(clip)
  }
  var edgeProject = Project()
  edgeProject.clips = [clip]
  let edges = TransitionTarget.cardTargets(for: [clip])
  precondition(edges.count == 2)
  for look in TransitionLook.allCases {
    try edgeProject.placeTransition(look, on: edges)
    let animated = edgeProject.clips[0]
    precondition(edgeProject.duration == clip.end)
    let headSpan = animated.transitionRange(at: .head)!
    let tailSpan = animated.transitionRange(at: .tail)!
    for (frame, originals) in [
      (headSpan.lowerBound, []), (headSpan.upperBound - 1, [clip]),
      (tailSpan.lowerBound, [clip]), (tailSpan.upperBound - 1, []),
    ] {
      precondition(
        artTransitionPixels(edgeProject, frame: frame, parts: [animated])
          == artTransitionPixels(edgeProject, frame: frame, parts: originals),
        "Incorrect artwork endpoint for \(kind) / \(look)")
    }
    let midpoint = headSpan.lowerBound + headSpan.count / 2
    let rendered = artTransitionPixels(edgeProject, frame: midpoint, parts: [animated], preview: true)
    let under = artTransitionPixels(edgeProject, frame: midpoint, parts: [])
    for (x, y) in [(0, 0), (238, 138), (24, 22)] {
      precondition(rgbAt(rendered, x, y) == rgbAt(under, x, y),
                   "Artwork transition modified another layer for \(kind) / \(look)")
    }
    if look == .dissolve {
      precondition(rendered != under)
      precondition(rendered != artTransitionPixels(edgeProject, frame: midpoint, parts: [clip]))
    }
  }
}

let incomingArtwork = exampleArtwork[2]
let artworkSeam = TransitionTarget.join(incomingArtwork.id)
var artworkCuts = Project()
artworkCuts.clips = exampleArtwork
precondition(artworkCuts.artworkJoins.count == 3)
let hit = TransitionTarget.at(
  x: Double(incomingArtwork.start * 2 + 3), first: 0, per: 2,
  clips: artworkCuts.clips, joins: artworkCuts.artworkJoins)
precondition(hit == [artworkSeam])
let authoredArtTiming = artworkCuts.clips.map { [$0.start, $0.end] }
try artworkCuts.placeTransition(.dissolve, on: hit, preferredFrames: 27)
let paintedJoin = artworkCuts.artworkJoins.first { $0.active }!
precondition(paintedJoin.frame == incomingArtwork.start && paintedJoin.range.count == 27)
precondition(
  artworkCuts.artworkTransitionVisibility[paintedJoin.before.id]?.upperBound == paintedJoin.range.upperBound
    && artworkCuts.artworkTransitionVisibility[paintedJoin.after.id]?.lowerBound == paintedJoin.range.lowerBound)
let seek = paintedJoin.range.lowerBound + paintedJoin.range.count / 2
let artJoinMiddle = artTransitionPixels(artworkCuts, frame: seek, parts: [paintedJoin.before, paintedJoin.after])
precondition(artJoinMiddle != artTransitionPixels(artworkCuts, frame: seek, parts: [paintedJoin.before]))
precondition(artJoinMiddle != artTransitionPixels(artworkCuts, frame: seek, parts: [incomingArtwork]))
let waveTarget = TransitionTarget.edge(EdgeTarget(clipID: exampleArtwork[3].id, end: .tail))
precondition(
  TransitionTarget.at(
    x: 650, first: 0, per: 2, clips: artworkCuts.clips, joins: artworkCuts.artworkJoins,
    bothEnds: false
  ) == [waveTarget])
try artworkCuts.moveTransition(from: artworkSeam, to: waveTarget)
precondition(artworkCuts.transitionEffect(artworkSeam) == nil)
precondition(artworkCuts.transitionEffect(waveTarget) == ClipEdgeEffect(style: .dissolve, frames: 27))
precondition(artworkCuts.clips.map { [$0.start, $0.end] } == authoredArtTiming)
let restoredArt = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(artworkCuts)).checked()
precondition(restoredArt == artworkCuts)
let removedArtTransition = artworkCuts
do {
  try artworkCuts.moveTransition(
    from: waveTarget, to: .edge(EdgeTarget(clipID: animationAudio.id, end: .head)))
  preconditionFailure("An invalid drop must not remove the source transition")
} catch { precondition(artworkCuts == removedArtTransition) }
if let path = ProcessInfo.processInfo.environment["MAOMI_ARTWORK_TRANSITION_QA"] {
  artworkCuts.clips.removeLast()
  try artworkCuts.placeTransition(.comparison, on: [artworkSeam])
  try artworkCuts.write(to: URL(fileURLWithPath: path))
}
print("Passed all artwork transition looks, layer isolation, same-track joins, transfer and persistence.")

do {
  let first = EditorialStyle.stripes.clip(at: 0)
  var second = EditorialStyle.pattern.clip(at: first.end)
  second.color = "#F2C878"
  var project = Project()
  project.clips = [first, second]
  let dropped = TransitionTarget.at(x: Double(first.end), first: 0, per: 1, clips: project.clips,
                                    joins: project.artworkJoins)
  precondition(dropped == [.join(second.id)])
  try project.placeTransition(.dissolve, on: dropped, preferredFrames: 20)
  let join = project.artworkJoins.first!
  precondition(join.active && join.range.count == 20 && join.frame == first.end)
  precondition(project.clips.map(\.start) == [0, first.end] && project.duration == second.end)
  let frame = join.frame
  let blend = artTransitionPixels(project, frame: frame, parts: project.clips)
  precondition(blend == artTransitionPixels(project, frame: frame, parts: project.clips, preview: true))
  precondition(blend != artTransitionPixels(project, frame: frame, parts: [first]))
  precondition(blend != artTransitionPixels(project, frame: frame, parts: [second]))
  let decoded = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project)).checked()
  precondition(decoded == project && decoded.transitionEffect(.join(second.id))?.style == .dissolve)
  if let path = ProcessInfo.processInfo.environment["MAOMI_QUICK_TRANSITION_QA"] {
    try project.write(to: URL(fileURLWithPath: path))
  }
}
print("Passed animated Quick Graphic edge and seam transitions, preview/export parity, and unchanged timeline timing.")


var groups = Project()
let groupText = Clip.annotation(.text, at: 0)
let groupTimer = Clip.annotation(.timer, at: 30)
let otherArt = Clip.annotation(.rectangle, at: 180)
groups.clips = [groupText, groupTimer, otherArt]
groups.group([groupText.id, groupTimer.id])
let savedGroup = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(groups)).checked()
precondition(savedGroup == groups && groups.clips[0].groupID != nil && groups.clips[2].groupID == nil)
precondition(groups.expandingGroups([groupTimer.id]) == [groupText.id, groupTimer.id])
let groupPart = groups.cut(groupTimer.id, at: 60)!
precondition(Set(groups.expandingGroups([groupText.id])) == [groupText.id, groupTimer.id, groupPart])
groups.group([groupText.id, otherArt.id])
precondition(groups.expandingGroups([otherArt.id]).count == 4)
groups.ungroup([groupPart])
precondition(groups.clips.allSatisfy { $0.groupID == nil })
groups = savedGroup
groups.clips.removeAll { $0.id == groupTimer.id }
groups.clearSingletonGroups()
precondition(groups.clips.allSatisfy { $0.groupID == nil })

var headline = Clip.annotation(.text, at: 0)
headline.text = "H"
var headlineStyle = TextAppearance(size: 240, fixedSize: true, shadow: TextShadow(enabled: false))
headline.textAppearance = headlineStyle
func textPixels(_ clip: Clip) -> [UInt8] {
  let g = bitmap(240, 160)!
  FramePainter(Project(), size).paint(g, frame: 0, active: [clip]) { _ in nil }
  return Array(UnsafeBufferPointer(start: g.data!.assumingMemoryBound(to: UInt8.self), count: 240 * 160 * 4))
}
func whiteRows(_ pixels: [UInt8]) -> Int {
  (0..<160).filter { y in (0..<240).contains { x in pixels[(y * 240 + x) * 4] > 235 } }.count
}
let normalRows = whiteRows(textPixels(headline))
headlineStyle.size = 720
headline.textAppearance = headlineStyle
let large = textPixels(headline)
precondition(normalRows > 15 && whiteRows(large) > 2 * normalRows, "Large text shrank into its old box")
headlineStyle.shadow = TextShadow(color: "#FF0000", opacity: 1, blur: 0, x: 235, y: 85)
headline.textAppearance = headlineStyle
let shadowed = textPixels(headline)
let shadowDots = (0..<240 * 160).filter {
  shadowed[$0 * 4 + 2] > 200 && shadowed[$0 * 4] < 20
}
precondition(!shadowDots.isEmpty && shadowDots.map { $0 % 240 }.max()! > 170)
headlineStyle.shadow?.enabled = false
headline.textAppearance = headlineStyle
precondition(textPixels(headline) == large)
headlineStyle.size = 1e25
headline.textAppearance = headlineStyle
groups.clips = [headline]
let giantProject = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(groups)).checked()
precondition(giantProject == groups)
precondition(textPixels(headline).count == 240 * 160 * 4)
print("Passed group persistence and splitting, fixed large text, and custom shadow pixels.")

var joinedGroup = twoScenes
let internalCut = TransitionTarget.join(enteringVideo.id)
try joinedGroup.updateTransition(internalCut, frames: 19, style: .slide)
let seamBefore = joinedGroup.transitionEffect(internalCut)
let beforeGrouping = (51..<70).map { transitionPixels(joinedGroup, frame: $0, parts: joinedGroup.clips) }
joinedGroup.group([outgoingVideo.id, enteringVideo.id])
let afterGrouping = (51..<70).map { transitionPixels(joinedGroup, frame: $0, parts: joinedGroup.clips) }
precondition(beforeGrouping == afterGrouping, "Grouping must not change the existing transition pixels")
let headOfGroup = TransitionTarget.edge(EdgeTarget(clipID: outgoingVideo.id, end: .head))
let tailOfGroup = TransitionTarget.edge(EdgeTarget(clipID: enteringVideo.id, end: .tail))
let cardTargets = TransitionTarget.cardTargets(for: joinedGroup.clips)
precondition(cardTargets == [headOfGroup, tailOfGroup])
try joinedGroup.placeTransition(.dissolve, on: cardTargets)
precondition(joinedGroup.transitionEffect(internalCut) == seamBefore)
precondition(joinedGroup.transitionEffect(headOfGroup)?.style == .dissolve)
precondition(joinedGroup.transitionEffect(tailOfGroup)?.style == .dissolve)
let internalPixels = transitionPixels(joinedGroup, frame: 60, parts: joinedGroup.clips)
for i in joinedGroup.clips.indices { joinedGroup.clips[i].start += 23 }
precondition(joinedGroup.joins.first?.frame == 83 && joinedGroup.transitionEffect(internalCut) == seamBefore)
precondition(transitionPixels(joinedGroup, frame: 83, parts: joinedGroup.clips) == internalPixels)
try joinedGroup.placeTransition(.flip, on: [internalCut])
precondition(joinedGroup.transitionEffect(internalCut) == ClipEdgeEffect(style: .flip, frames: 19))
precondition(joinedGroup.transitionEffect(headOfGroup)?.style == .dissolve)
precondition(joinedGroup.transitionEffect(tailOfGroup)?.style == .dissolve)
print("Passed grouped transition pixels, outer-edge application, movement and direct seam replacement.")

do {
  var project = Project()
  let a = Clip(kind: .rectangle, start: 0, length: 480)
  let b = Clip(kind: .ellipse, start: 480, length: 480)
  project.clips = [a, b]
  let join = TransitionTarget.join(b.id)
  try project.updateTransition(join, frames: 210, style: .dissolve)
  let saved = try JSONEncoder().encode(project)
  let restored = try JSONDecoder().decode(Project.self, from: saved).checked()
  precondition(restored.transitionEffect(join)?.frames == 210)
  precondition(restored.clips.map(\.start) == [0, 480] && restored.duration == 960)

  try project.updateTransition(join, frames: 0)
  let entry = EdgeTarget(clipID: a.id, end: .head)
  let exit = EdgeTarget(clipID: a.id, end: .tail)
  try project.setEdgeEffect(entry, frames: 195, style: .dissolve)
  try project.setEdgeEffect(exit, frames: 105, style: .unfold)
  let rawEdges = [TransitionTarget.edge(entry), .edge(exit)]
  try project.placeTransition(.comparison, on: rawEdges)
  precondition(project.transitionEffect(rawEdges[0]) == ClipEdgeEffect(style: .comparison, frames: 195))
  precondition(project.transitionEffect(rawEdges[1]) == ClipEdgeEffect(style: .comparison, frames: 105))

  var early = Clip.annotation(.rectangle, at: 0)
  early.length = 300
  early.startEffect = ClipEdgeEffect(style: .dissolve, frames: 240)
  var late = Clip.annotation(.ellipse, at: 180)
  late.length = 180
  late.endEffect = ClipEdgeEffect(style: .unfold, frames: 180)
  project.clips = [early, late]
  project.group([early.id, late.id])
  let edges = GroupTransitionEdges(project.clips)
  let start = edges.range(of: project.clips[0], at: .head)!
  let finish = edges.range(of: project.clips[1], at: .tail)!
  precondition(start == 0..<206 && finish == 206..<360)
  let headTarget = TransitionTarget.edge(EdgeTarget(clipID: early.id, end: .head))
  let tailTarget = TransitionTarget.edge(EdgeTarget(clipID: late.id, end: .tail))
  precondition(project.transitionEffect(headTarget) == ClipEdgeEffect(style: .dissolve, frames: 206))
  precondition(project.transitionEffect(tailTarget) == ClipEdgeEffect(style: .unfold, frames: 154))
  try project.updateTransition(headTarget, frames: 100, style: .warp)
  precondition(project.transitionEffect(headTarget) == ClipEdgeEffect(style: .warp, frames: 100))
  precondition(project.transitionEffect(tailTarget) == ClipEdgeEffect(style: .unfold, frames: 180))
  precondition(project.clips.map(\.start) == [0, 180] && project.duration == 360)
}
print("Passed seven-second transitions and independent group endpoint timing.")

do {
  var first = Clip(kind: .video, start: 0, length: 300)
  first.filters = [ClipFilter(look: .camera), ClipFilter(look: .vhs), ClipFilter(look: .camera, amount: 0.3)]
  var second = Clip(kind: .video, start: 60, length: 300)
  second.filters = [ClipFilter(look: .camera), ClipFilter(look: .camera, amount: 0.7)]
  let selection = FilterSelection([first, second])
  let secondCamera = FilterSlot(look: .camera, occurrence: 1)
  precondition(selection.values[secondCamera]?.map(\.amount) == [0.3, 0.7])
  precondition(secondCamera.index(in: first.filters) == 2 && secondCamera.index(in: second.filters) == 1)
  precondition(!selection.canReorder && FilterSelection([first, first]).canReorder)
  precondition(selection.values[FilterSlot(look: .vhs, occurrence: 0)]?.count == 1)

  let editor = Editor()
  let asset = Media(path: "/Group filter fixture.mp4", frames: 360, video: true, audio: false)
  first.asset = asset.id
  second.asset = asset.id
  first.x = 0.22
  second.x = 0.71
  let unselected = Clip(kind: .video, asset: asset.id, start: 90, length: 300)
  editor.change {
    $0.assets = [asset]
    $0.clips = [first, second, unselected]
    $0.group([first.id, second.id])
  }
  let original = editor.p
  editor.selected = first.id
  let ids = Set(editor.selectedIDs)
  precondition(ids == Set([first.id, second.id]))
  editor.editFilterStacks(ids) { filters in
    if let index = secondCamera.index(in: filters) { filters[index].amount = 0.6 }
  }
  precondition(editor.p.clips[0].filters.map(\.amount) == [1, 1, 0.6])
  precondition(editor.p.clips[1].filters.map(\.amount) == [1, 0.6])
  precondition(editor.p.clips[2] == unselected)
  editor.undo()
  precondition(editor.p == original)

  editor.setMotion(.shake, for: ids)
  editor.editMotion(ids) { $0.setSlide(45) }
  precondition(editor.p.clips.prefix(2).allSatisfy { $0.motion == .shake && $0.entranceFrames == 45 })
  editor.beginPathDrawing(for: first.id)
  editor.finishPathDrawing(for: first.id, stroke: [CGPoint(x: 10, y: 10), CGPoint(x: 90, y: 45)],
                           canvas: CGSize(width: 100, height: 100))
  precondition(editor.p.clips.prefix(2).allSatisfy { $0.motion == .path && $0.entranceFrames == 45 })
  precondition(editor.p.clips[0].motionPath == editor.p.clips[1].motionPath)
  precondition(editor.p.clips.map(\.x) == [0.22, 0.71, unselected.x])
  editor.undo()
  precondition(editor.p.clips.prefix(2).allSatisfy { $0.motion == .shake && $0.entranceFrames == 45 })

}
print("Passed mixed group filters, batch undo, slide, shake and relative motion paths.")

var layeredSeam = twoScenes
let cutFrame = 60
let outgoingGroup = UUID(), incomingGroup = UUID()
layeredSeam.clips[0].groupID = outgoingGroup
layeredSeam.clips[1].groupID = incomingGroup
var upperBefore = Clip.annotation(.rectangle, at: 0)
upperBefore.length = cutFrame
upperBefore.groupID = outgoingGroup
upperBefore.color = "#FFFFFF"
var upperAfter = Clip.annotation(.ellipse, at: cutFrame)
upperAfter.length = 60
upperAfter.groupID = incomingGroup
upperAfter.color = "#FFE046"
layeredSeam.clips += [upperBefore, upperAfter]
try layeredSeam.updateTransition(internalCut, frames: 24, style: .glitch)
let seamShot = layeredSeam.joins[0]
let beforeScene = bitmap(240, 160)!, afterScene = bitmap(240, 160)!
let painter = FramePainter(layeredSeam, size)
painter.paint(beforeScene, frame: cutFrame - 1, active: [seamShot.before, upperBefore]) { _ in Picture(image: image) }
painter.paint(afterScene, frame: cutFrame, active: [seamShot.after, upperAfter]) { _ in Picture(image: alternateImage) }
let beforePixels = beforeScene.makeImage()!, afterPixels = afterScene.makeImage()!
for frame in seamShot.range.dropFirst().dropLast() {
  let expected = bitmap(240, 160)!, scratch = bitmap(240, 160)!
  let progress = Double(frame - seamShot.range.lowerBound) / Double(seamShot.range.count - 1)
  TransitionEffects.draw(.glitch, before: beforePixels, after: afterPixels, progress: progress,
    in: expected, scratch: scratch, canvas: CGRect(origin: .zero, size: size))
  let visible = layeredSeam.clips.filter { clip in
    (layeredSeam.videoVisibility[clip.id] ?? (clip.start..<clip.end)).contains(frame)
  }
  let actual = transitionPixels(layeredSeam, frame: frame, parts: visible)
  let reference = Array(UnsafeBufferPointer(start: expected.data!.assumingMemoryBound(to: UInt8.self), count: actual.count))
  precondition(actual == reference, "Grouped layers and their media differ at transition frame \(frame)")
}

var endProject = Project()
var lowerAtEnd = outgoingVideo
lowerAtEnd.groupID = outgoingGroup
lowerAtEnd.endEffect = ClipEdgeEffect(style: .dissolve, frames: 24)
var upperIndependent = upperBefore
upperIndependent.id = UUID()
upperIndependent.groupID = nil
upperIndependent.x = 0.20
endProject.clips = [lowerAtEnd, upperBefore, upperIndependent]
let endPixels = transitionPixels(endProject, frame: cutFrame - 1, parts: endProject.clips)
precondition(endPixels == transitionPixels(endProject, frame: cutFrame - 1, parts: [upperIndependent]))
var lowerAtStart = lowerAtEnd
lowerAtStart.endEffect = nil
lowerAtStart.startEffect = ClipEdgeEffect(style: .dissolve, frames: 24)
endProject.clips[0] = lowerAtStart
let startPixels = transitionPixels(endProject, frame: 0, parts: endProject.clips)
precondition(startPixels == transitionPixels(endProject, frame: 0, parts: [upperIndependent]))

var stackedSeam = layeredSeam
var upperVideoBefore = Clip(kind: .video, start: 12, length: 48)
upperVideoBefore.groupID = outgoingGroup
upperVideoBefore.visualScale = 0.3
upperVideoBefore.x = 0.25
upperVideoBefore.y = 0.25
var upperVideoAfter = Clip(kind: .video, start: cutFrame, length: 42)
upperVideoAfter.groupID = incomingGroup
upperVideoAfter.visualScale = 0.3
upperVideoAfter.x = 0.75
upperVideoAfter.y = 0.75
upperVideoAfter.visualBorder = VisualBorder(style: .solid, width: 45, color: "#FF3300")
stackedSeam.clips += [upperVideoBefore, upperVideoAfter]
let stackedTiming = stackedSeam.clips.map { $0.start..<$0.end }
for look in TransitionLook.allCases {
  try stackedSeam.updateTransition(internalCut, frames: 24, style: look)
  let seam = stackedSeam.joins.first { $0.id == enteringVideo.id }!
  let visibility = stackedSeam.videoVisibility
  precondition(seam.before.id == outgoingVideo.id)
  precondition(visibility[upperVideoBefore.id]?.upperBound == seam.range.upperBound)
  precondition(visibility[upperVideoAfter.id]?.lowerBound == seam.range.lowerBound)
  for (frame, parts) in [
    (seam.range.lowerBound, [seam.before, upperBefore, upperVideoBefore]),
    (seam.range.upperBound - 1, [seam.after, upperAfter, upperVideoAfter]),
  ] {
    let active = stackedSeam.clips.filter {
      (visibility[$0.id] ?? ($0.start..<$0.end)).contains(frame)
    }
    precondition(transitionPixels(stackedSeam, frame: frame, parts: active)
      == transitionPixels(stackedSeam, frame: frame, parts: parts), "Stacked seam endpoint for \(look)")
  }
}
precondition(stackedSeam.clips.map { $0.start..<$0.end } == stackedTiming)
try stackedSeam.updateTransition(internalCut, frames: 0)
precondition(stackedSeam.videoVisibility[upperVideoBefore.id] == 12..<60)
precondition(stackedSeam.videoVisibility[upperVideoAfter.id] == 60..<102)

var stackedEdge = endProject
stackedEdge.clips[0] = lowerAtEnd
stackedEdge.clips.append(upperVideoBefore)
let endFrame = cutFrame - 1
precondition(transitionPixels(stackedEdge, frame: endFrame, parts: stackedEdge.clips)
  == transitionPixels(stackedEdge, frame: endFrame, parts: [upperIndependent]))
let followerTail = TransitionTarget.edge(EdgeTarget(clipID: upperVideoBefore.id, end: .tail))
let anchorTail = TransitionTarget.edge(EdgeTarget(clipID: lowerAtEnd.id, end: .tail))
precondition(TimelineLayout(stackedEdge).groupTransitionEdges.placementTargets([followerTail]) == [anchorTail])

var groupedArt = Project()
var secondArt = Clip.annotation(.ellipse, at: 0)
secondArt.groupID = outgoingGroup
secondArt.length = upperBefore.length
secondArt.x = 0.7
groupedArt.clips = [outgoingVideo, upperBefore, secondArt]
let artworkEdges = TransitionTarget.cardTargets(for: [upperBefore, secondArt])
precondition(artworkEdges.count == 2)
for look in TransitionLook.allCases {
  try groupedArt.placeTransition(look, on: artworkEdges, preferredFrames: 12)
  precondition(transitionPixels(groupedArt, frame: 0, parts: groupedArt.clips)
    == transitionPixels(groupedArt, frame: 0, parts: [outgoingVideo]))
  precondition(transitionPixels(groupedArt, frame: endFrame, parts: groupedArt.clips)
    == transitionPixels(groupedArt, frame: endFrame, parts: [outgoingVideo]))
}
var continuousBackground = outgoingVideo
continuousBackground.length = 120
var fourthArt = secondArt
fourthArt.id = UUID()
fourthArt.groupID = incomingGroup
fourthArt.start = cutFrame
fourthArt.color = "#6BE89D"
groupedArt.clips = [continuousBackground, upperBefore, secondArt, upperAfter, fourthArt]
let artSeamID = groupedArt.artworkJoins.first { $0.before.id == upperBefore.id }!.id
try groupedArt.setTransition(artSeamID, frames: 24, style: .unfold)
let groupArtSeam = groupedArt.artworkJoins.first { $0.id == artSeamID }!
let artVisibility = groupedArt.artworkTransitionVisibility
for (frame, parts) in [
  (groupArtSeam.range.lowerBound, [continuousBackground, upperBefore, secondArt]),
  (groupArtSeam.range.upperBound - 1, [continuousBackground, upperAfter, fourthArt]),
] {
  let active = groupedArt.clips.filter {
    (artVisibility[$0.id] ?? ($0.start..<$0.end)).contains(frame)
  }
  precondition(transitionPixels(groupedArt, frame: frame, parts: active)
    == transitionPixels(Project(), frame: frame, parts: parts))
}
print("Passed all grouped transition looks, stacked source visibility, outer-edge routing and separate artwork.")

// Partially overlapping video chains may have non-monotonic end frames.
var viewportProject = Project()
let viewportMedia = Media(path: "/tmp/viewport.mp4", frames: 400, video: true, audio: true)
viewportProject.assets = [viewportMedia]
let viewportLead = Clip(kind: .video, asset: viewportMedia.id, start: 0, length: 100)
var viewportFollow = Clip(kind: .video, asset: viewportMedia.id, start: 70, length: 13)
viewportFollow.blend = 5
viewportFollow.from = viewportLead.id
viewportFollow.fixedCutOffset = 4
let viewportThird = Clip(kind: .video, asset: viewportMedia.id, start: 100, length: 40)
let viewportOverlap = Clip(kind: .video, asset: viewportMedia.id, start: 72, length: 40)
let viewportCaption = Clip.annotation(.caption, at: 60)
viewportProject.clips = [viewportLead, viewportFollow, viewportThird, viewportOverlap, viewportCaption]
let viewportLayout = TimelineLayout(viewportProject)
let viewportJoins = viewportProject.joins
let viewportTracks = viewportProject.timelineTracks(joins: viewportJoins)
precondition(viewportLayout.lanes.map(\.id) == viewportTracks.map(\.id))
for (lane, track) in zip(viewportLayout.lanes, viewportTracks) {
  let ids = Set(track.clips.map(\.id))
  precondition(lane.joins.map(\.id) == viewportJoins.filter {
    ids.contains($0.before.id) && ids.contains($0.after.id)
  }.map(\.id))
  let laneFrame = CGRect(x: 90, y: 80, width: 180, height: ClipLane.rowHeight(track.kind))
  for scale in [0.0001, 0.05, 0.7, 4.0] {
    for left in [0.0, 64.5, 80.0] {
      for x in stride(from: 85.0, through: 272, by: 1.5) {
        let box = CGRect(x: x, y: 84, width: 3, height: 18)
        let expected = track.clips.compactMap { clip -> UUID? in
          let rect = ClipLane.clipBox(clip, first: left, per: scale)
            .offsetBy(dx: laneFrame.minX, dy: laneFrame.minY).intersection(laneFrame)
          return rect.intersection(box).isEmpty ? nil : clip.id
        }
        precondition(lane.marqueeHits(box, in: laneFrame, first: left, per: scale) == expected)
      }
    }
  }
  for shift in [-180.0, -31, 0, 3.5, 40, 185] {
    let selected = Set([viewportLead.id, viewportThird.id, viewportCaption.id])
    for start in stride(from: 0.0, through: 260, by: 7.5) {
      let range = start...(start + 18)
      let expected = track.clips.filter {
        let movement = selected.contains($0.id) ? shift : 0
        return Double($0.end) >= range.lowerBound - movement && Double($0.start) <= range.upperBound - movement
      }
      let actual = lane.visible(in: range, selected: selected, shift: shift)
      precondition(actual.map(\.clip) == expected)
      precondition(actual.map(\.name) == expected.map { viewportProject.name($0) })
      precondition(actual.map(\.hasAudio) == expected.map { viewportProject.asset($0.asset)?.audio == true })
    }
  }
}
print("Passed timeline viewport parity, overlapping chains and group movements from offscreen.")

let dragSnap = TimelineSnap(anchors: [20, 45], targets: [0, 58, 89, 58], limits: -20...100)
precondition(dragSnap.placement(for: 11.5, per: 2).shift == 13)
precondition(dragSnap.placement(for: 11.5, per: 2).guide == 58)
precondition(dragSnap.placement(for: 20, per: 2).guide == nil)
precondition(dragSnap.placement(for: -50, per: 2).shift == -20)
let trimSnap = TimelineSnap(anchors: [40], targets: [43, 44, 45], limits: -5...3)
precondition(trimSnap.placement(for: 5.5, per: 2).guide == 43)
let groupedSnap = TimelineSnap(anchors: [40, 65, 20, 95], targets: [105], limits: -20...100)
precondition(groupedSnap.placement(for: 9, per: 2).guide == 105)
print("Passed grouped upper/lower transition frames and move and trim alignment.")

let clipboardMedia = Media(path: "/tmp/framecut-clipboard.mp4", frames: 180, video: true, audio: true)
var clipboardSource = Project()
clipboardSource.assets = [clipboardMedia]
var copyA = Clip(kind: .video, asset: clipboardMedia.id, start: 10, length: 40)
copyA.x = -0.25
copyA.volume = 0.55
copyA.pitchSemitones = -3
copyA.filters = [ClipFilter(look: .neon), ClipFilter(look: .prism, amount: 0.5)]
copyA.startEffect = ClipEdgeEffect(style: .dissolve, frames: 10)
let copyB = Clip(kind: .video, asset: clipboardMedia.id, start: 50, length: 40, offset: 11)
let copyLabel = Clip.annotation(.text, at: 20)
clipboardSource.clips = [copyA, copyB, copyLabel]
clipboardSource.group([copyA.id, copyB.id, copyLabel.id])
try clipboardSource.setTransition(copyB.id, frames: 15, style: .glitch)
let payload = TimelineClipboard(project: clipboardSource, selection: [copyLabel.id])
let clipboard = try JSONDecoder().decode(TimelineClipboard.self, from: JSONEncoder().encode(payload))
var pasteTarget = clipboardSource
let newIDs = try clipboard.paste(into: &pasteTarget, at: 150)
let pasted = Array(pasteTarget.clips.suffix(3))
precondition(newIDs == pasted.map(\.id) && Set(newIDs).isDisjoint(with: [copyA.id, copyB.id, copyLabel.id]))
precondition(pasteTarget.assets == clipboardSource.assets && pasted.map(\.start) == [150, 190, 160])
precondition(pasteTarget.expandingGroups([newIDs[0]]).count == 3 && pasted[0].groupID != clipboardSource.clips[0].groupID)
precondition(pasted[1].from == newIDs[0] && pasted[1].offset == 11 && pasted[1].transitionStyle == .glitch)
precondition(pasted[0].startEffect == copyA.startEffect)
let validPaste = try pasteTarget.checked()
precondition(validPaste == pasteTarget)
do {
  _ = try clipboard.paste(into: &pasteTarget, at: maxFrames - 10)
  preconditionFailure("A paste outside the timeline was accepted")
} catch { precondition(pasteTarget == validPaste) }
clipboardSource.ungroup([copyA.id])
let singleClip = TimelineClipboard(project: clipboardSource, selection: [copyB.id])
var newDocument = Project()
_ = try singleClip.paste(into: &newDocument, at: 0)
precondition(newDocument.assets == [clipboardMedia] && newDocument.clips[0].from == nil)

var propertyReceiver = clipboardSource.clips[1]
let propertyIdentity = propertyReceiver
propertyReceiver.applyProperties(from: clipboardSource.clips[0], sharedAudio: true)
precondition(propertyReceiver.x == copyA.x && propertyReceiver.volume == copyA.volume)
precondition(propertyReceiver.pitch == copyA.pitch && propertyReceiver.filters == copyA.filters)
precondition(propertyReceiver.id == propertyIdentity.id && propertyReceiver.asset == propertyIdentity.asset)
precondition(propertyReceiver.start == propertyIdentity.start && propertyReceiver.sourceIn == propertyIdentity.sourceIn)
precondition(propertyReceiver.length == propertyIdentity.length && propertyReceiver.from == propertyIdentity.from)
precondition(propertyReceiver.startEffect == propertyIdentity.startEffect && propertyReceiver.blend == propertyIdentity.blend)
var titleSource = copyLabel
titleSource.textAppearance = TextAppearance(size: 640, shadow: TextShadow(color: "#FF0000"))
var titleTarget = Clip.annotation(.text, at: 92)
titleTarget.text = "Different title"
titleTarget.applyProperties(from: titleSource)
precondition(titleTarget.text == "Different title" && titleTarget.textAppearance == titleSource.textAppearance)
let existingTextAppearance = titleTarget.textAppearance
titleTarget.applyProperties(from: copyA)
precondition(titleTarget.x == 0 && titleTarget.opacity == copyA.opacity && titleTarget.textAppearance == existingTextAppearance)
var audioReceiver = Clip(kind: .audio, asset: clipboardMedia.id, start: 15, length: 25)
precondition(audioReceiver.acceptsProperties(from: copyA, sharedAudio: true))
precondition(!audioReceiver.acceptsProperties(from: titleSource, sharedAudio: false))
audioReceiver.applyProperties(from: copyA, sharedAudio: true)
precondition(audioReceiver.volume == copyA.volume && audioReceiver.pitch == copyA.pitch && audioReceiver.start == 15)

var layers = Project()
var overlapVideo = enteringVideo
overlapVideo.start = 0
layers.clips = [outgoingVideo, overlapVideo, leftCaption]
layers.moveTrack("video0", to: "text0")
precondition(layers.timelineTracks(joins: layers.joins).map(\.id).prefix(3) == ["caption0", "video0", "text0"])
let lowerVideoOnTop = transitionPixels(layers, frame: 0, parts: [outgoingVideo, overlapVideo])
precondition(lowerVideoOnTop == transitionPixels(layers, frame: 0, parts: [outgoingVideo]))
layers.moveTrack("video0", to: "video1")
let upperVideoOnTop = transitionPixels(layers, frame: 0, parts: [outgoingVideo, overlapVideo])
precondition(upperVideoOnTop == transitionPixels(layers, frame: 0, parts: [overlapVideo]))
let layerOrder = layers.trackOrder
layers.moveTrack("caption0", to: "video1")
layers.moveTrack("video1", to: "caption0")
precondition(layers.trackOrder == layerOrder && layers.timelineTracks(joins: layers.joins)[0].pinned)
let layerRoundTrip = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(layers))
precondition(layerRoundTrip.trackOrder == layerOrder)
var fullDim = Clip.annotation(.highlight, at: 0)
fullDim.setRegion(CGRect(x: 0.1, y: 0.1, width: 0.1, height: 0.1))
fullDim.opacity = 1
var captionOnTop = Clip.annotation(.caption, at: 0)
captionOnTop.text = "Always above"
layers.clips = [outgoingVideo, fullDim, captionOnTop]
layers.moveTrack("text0", to: "zoom0")
let captionWithEffect = transitionPixels(layers, frame: 0, parts: layers.clips)
let withoutCaption = transitionPixels(layers, frame: 0, parts: [outgoingVideo, fullDim])
precondition(captionWithEffect != withoutCaption)
print("Passed clipboard remapping, property application, track order persistence and caption stacking.")

func effectFrame(_ effect: Clip?, frame: Int) -> [UInt8] {
  let canvas = bitmap(240, 160)!
  FramePainter(Project(), size).paint(canvas, frame: frame, active: [video] + (effect.map { [$0] } ?? [])) {
    _ in Picture(image: image)
  }
  return Array(UnsafeBufferPointer(
    start: canvas.data!.assumingMemoryBound(to: UInt8.self), count: 240 * 160 * 4))
}
var fadingSpot = spot
fadingSpot.highlightFadeIn = true
fadingSpot.highlightFadeOut = true
precondition(effectFrame(fadingSpot, frame: 0) == reference)
precondition(effectFrame(fadingSpot, frame: fadingSpot.end - 1) == reference)
precondition(effectFrame(fadingSpot, frame: 9) == highlighted)
let dim = effectFrame(fadingSpot, frame: 4)
precondition((highlighted[0]..<reference[0]).contains(dim[0]))
fadingSpot.highlightFadeIn = false
precondition(effectFrame(fadingSpot, frame: 0) == highlighted)

var wideLens = lens
wideLens.lensBorderWidth = 48
wideLens.borderColor = "#FF00FF"
let wideLensPixels = effectFrame(wideLens, frame: 12)
var borderlessLens = wideLens
borderlessLens.lensBorderWidth = 0
let borderless = effectFrame(borderlessLens, frame: 12)
precondition(wideLensPixels != borderless)
let lensCenter = (80 * 240 + 170) * 4
precondition(wideLensPixels[lensCenter..<lensCenter + 4] == borderless[lensCenter..<lensCenter + 4])

for kind in [Kind.text, .timer, .rectangle, .ellipse, .arrow] {
  var art = Clip.annotation(kind, at: 0)
  art.text = "MEOW"
  art.color = "#FABAB5"
  art.w = 0.60
  art.h = 0.25
  let appearances = ReliefStyle.allCases.map { style -> [UInt8] in
    art.reliefStyle = style
    return textPixels(art)
  }
  precondition(Set(appearances).count == ReliefStyle.allCases.count)
}
var fixedRelief = Clip.annotation(.text, at: 0)
fixedRelief.text = "Aa猫"
fixedRelief.textAppearance = TextAppearance(size: 290, fixedSize: true)
let flatRelief = textPixels(fixedRelief)
fixedRelief.reliefStyle = .chrome
precondition(textPixels(fixedRelief) != flatRelief)
var annotations = Project()
annotations.clips = [fadingSpot, wideLens, fixedRelief]
let reopenedAnnotations = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(annotations)).checked()
precondition(reopenedAnnotations == annotations)
print("Passed spotlight fades, variable zoom border, and distinct 3D annotation renders.")

func animatedPixels(_ clip: Clip, at frame: Int) -> [UInt8] {
  let g = bitmap(240, 160)!
  FramePainter(Project(), size).paint(g, frame: frame, active: [clip]) { _ in nil }
  return Array(UnsafeBufferPointer(
    start: g.data!.assumingMemoryBound(to: UInt8.self), count: 240 * 160 * 4))
}
func paintedDots(_ pixels: [UInt8]) -> Set<Int> {
  Set((0..<240 * 160).filter { index in
    pixels[index * 4] > 20 || pixels[index * 4 + 1] > 20 || pixels[index * 4 + 2] > 20
  })
}
var animatedTitle = Clip.annotation(.text, at: 0)
animatedTitle.text = "ABCD"
animatedTitle.textAppearance = TextAppearance(size: 270, fixedSize: true, shadow: TextShadow(enabled: false))
animatedTitle.textAnimation = TextAnimation(characters: true)
let firstLetter = animatedPixels(animatedTitle, at: 3)
let halfTitle = animatedPixels(animatedTitle, at: 6)
let entireTitle = animatedPixels(animatedTitle, at: 12)
precondition(paintedDots(animatedPixels(animatedTitle, at: 0)).isEmpty)
precondition(!paintedDots(firstLetter).isEmpty)
precondition(paintedDots(firstLetter).isStrictSubset(of: paintedDots(halfTitle)))
precondition(paintedDots(halfTitle).isStrictSubset(of: paintedDots(entireTitle)))
precondition(animatedPixels(animatedTitle, at: animatedTitle.end - 1 - 3) == firstLetter)
precondition(paintedDots(animatedPixels(animatedTitle, at: animatedTitle.end - 1)).isEmpty)

animatedTitle.text = "A👩‍🔬汉B"
let beforeEmoji = animatedPixels(animatedTitle, at: 3)
let afterEmoji = animatedPixels(animatedTitle, at: 6)
precondition(paintedDots(beforeEmoji).isStrictSubset(of: paintedDots(afterEmoji)))
precondition(animatedPixels(animatedTitle, at: 5) == beforeEmoji)

animatedTitle.text = "Underlined\nTitle"
animatedTitle.textAppearance = nil
animatedTitle.h = 0.38
animatedTitle.textAnimation = TextAnimation(underline: true)
let unlined = paintedDots(animatedPixels(animatedTitle, at: 0))
let growing = paintedDots(animatedPixels(animatedTitle, at: 6))
let underlined = paintedDots(animatedPixels(animatedTitle, at: 12))
precondition(!unlined.isEmpty && unlined.isStrictSubset(of: growing))
precondition(growing.isStrictSubset(of: underlined))
precondition(animatedPixels(animatedTitle, at: animatedTitle.end - 1 - 6)
  == animatedPixels(animatedTitle, at: 6))
let animatedCopy = try JSONDecoder().decode(Clip.self, from: JSONEncoder().encode(animatedTitle))
precondition(animatedCopy == animatedTitle)
precondition(BuiltInSound.woosh.frames == 9 && BuiltInSound.woosh.rawValue == "WOOSH_300MS")
precondition(BuiltInSound(rawValue: "WOOSH_SHORT")?.frames == 12 && BuiltInSound(rawValue: "WOOSH")?.frames == 24)
precondition(BuiltInSound.legacyShortWoosh.name == "WOOSH")
precondition(BuiltInSound.library.filter { $0.name == "WOOSH" } == [.woosh])
print("Passed grapheme-by-grapheme animation, stable text layout, animated underlines and WOOSH compatibility.")

var fadingFilter = ClipFilter(look: .edgeBlur, amount: 0.8, fadeInFrames: 10, fadeOutFrames: 8)
precondition(video.filterIntensity(fadingFilter, at: video.start) == 0)
precondition(abs(video.filterIntensity(fadingFilter, at: video.start + 5) - 0.4) < 0.0001)
precondition(video.filterIntensity(fadingFilter, at: video.start + 10) == 0.8)
precondition(video.filterIntensity(fadingFilter, at: video.end - 1) == 0)
let checker = bitmap(240, 160)!
for y in stride(from: 0, to: 160, by: 4) {
  for x in stride(from: 0, to: 240, by: 4) {
    checker.setFillColor(ink((x / 4 + y / 4).isMultiple(of: 2) ? "#FFFFFF" : "#000000"))
    checker.fill(CGRect(x: x, y: y, width: 4, height: 4))
  }
}
let grid = checker.makeImage()!
var filteredImage = video
fadingFilter.amount = 1
filteredImage.filters = [fadingFilter]
let photoPainter = FramePainter(Project(), size)
func photoPixels(_ frame: Int, painter: FramePainter = photoPainter) -> [UInt8] {
  let g = bitmap(240, 160)!
  painter.paint(g, frame: frame, active: [filteredImage]) { _ in Picture(image: grid, still: true) }
  return Array(UnsafeBufferPointer(
    start: g.data!.assumingMemoryBound(to: UInt8.self), count: 240 * 160 * 4))
}
let sharpGrid = photoPixels(0)
let softEdge = photoPixels(20)
let halfBlur = photoPixels(5)
let edgePixel = (4 * 240 + 4) * 4
let middlePixel = (81 * 240 + 121) * 4
precondition(abs(Int(sharpGrid[middlePixel]) - Int(softEdge[middlePixel])) < 3)
precondition(abs(Int(sharpGrid[edgePixel]) - Int(softEdge[edgePixel])) > 30)
precondition(sharpGrid != halfBlur && softEdge != halfBlur)
precondition(photoPixels(filteredImage.end - 1) == sharpGrid)
precondition(photoPixels(20) == softEdge)
precondition(photoPixels(20, painter: FramePainter(Project(), size, preview: true)) == softEdge)

// A balanced black and white texture should settle near mid-grey, without bright edges.
let edgeAverage = (0..<16).reduce(0) { sum, y in
  sum + (0..<16).reduce(0) { $0 + Int(softEdge[(y * 240 + $1) * 4]) }
} / 256
precondition((118...137).contains(edgeAverage), "Unexpected edge brightness: \(edgeAverage)")

let defocusFixture = bitmap(480, 320)!
func defocusPixels(_ image: CGImage, amount: Double) -> [UInt8] {
  let target = bitmap(image.width, image.height)!
  target.draw(FootageLook.image(image, look: .edgeBlur, amount: amount),
              in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
  return Array(UnsafeBufferPointer(
    start: target.data!.assumingMemoryBound(to: UInt8.self), count: target.bytesPerRow * target.height))
}
defocusFixture.setFillColor(ink("#000000"))
defocusFixture.fill(CGRect(x: 0, y: 0, width: 480, height: 320))
defocusFixture.setFillColor(ink("#FFFFFF"))
defocusFixture.fill(CGRect(x: 426, y: 26, width: 12, height: 30))
let stripe = defocusFixture.makeImage()!
func stripeCenter(_ pixels: [UInt8]) -> Double {
  var total = 0
  var moment = 0
  for y in 0..<320 {
    for x in 0..<480 {
      let level = Int(pixels[(y * 480 + x) * 4])
      total += level
      moment += x * level
    }
  }
  return Double(moment) / Double(total)
}
let unfilteredCenter = stripeCenter(defocusPixels(stripe, amount: 0))
let softCenter = stripeCenter(defocusPixels(stripe, amount: 1))
precondition((4...12).contains(softCenter - unfilteredCenter), "Unexpected outward stretch: \(softCenter - unfilteredCenter)")
precondition((unfilteredCenter..<softCenter).contains(stripeCenter(defocusPixels(stripe, amount: 0.5))))

defocusFixture.clear(CGRect(x: 0, y: 0, width: 480, height: 320))
defocusFixture.setFillColor(ink("#888888", 0.5))
defocusFixture.fill(CGRect(x: 32, y: 30, width: 416, height: 260))
let transparentDefocus = defocusFixture.makeImage()!
let originalMatte = defocusPixels(transparentDefocus, amount: 0)
let filteredMatte = defocusPixels(transparentDefocus, amount: 1)
precondition(zip(originalMatte, filteredMatte).allSatisfy { abs(Int($0) - Int($1)) <= 2 })

let storedFilter = try JSONDecoder().decode(Clip.self, from: JSONEncoder().encode(filteredImage))
precondition(storedFilter.filters == [fadingFilter])
print("Passed edge defocus brightness, stretch, alpha, preview parity, filter fades and still-image caching.")

func shapePixels(_ clip: Clip) -> (width: Int, height: Int, bytes: [UInt8]) {
  let image = artwork(clip, size: CGSize(width: 768, height: 432))!
  let canvas = bitmap(image.width, image.height)!
  canvas.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
  return (image.width, image.height, Array(UnsafeBufferPointer(
    start: canvas.data!.assumingMemoryBound(to: UInt8.self), count: canvas.bytesPerRow * canvas.height)))
}
func centerAlpha(_ clip: Clip) -> UInt8 {
  let (w, h, pixels) = shapePixels(clip)
  return pixels[(h / 2 * w + w / 2) * 4 + 3]
}
func coveredPixels(_ clip: Clip) -> Int {
  let (_, _, pixels) = shapePixels(clip)
  return stride(from: 3, to: pixels.count, by: 4).filter { pixels[$0] > 180 }.count
}
for kind in [Kind.rectangle, .ellipse] {
  var shape = Clip.annotation(kind, at: 0)
  precondition(centerAlpha(shape) == 0)
  shape.shapeAppearance = nil
  precondition(centerAlpha(shape) == 0)
  shape.reliefStyle = .chrome
  precondition(centerAlpha(shape) == 255, "Legacy 3D shapes stay filled")
  shape.shapeAppearance = ShapeAppearance(fill: .hollow, outlineWidth: 14)
  precondition(centerAlpha(shape) == 0 && coveredPixels(shape) > 0)
  shape.shapeAppearance?.edge = .rough
  precondition(centerAlpha(shape) == 0, "Rough 3D outlines remain hollow")
  shape.reliefStyle = nil
  let thin = coveredPixels(shape)
  shape.shapeAppearance?.outlineWidth = 34
  precondition(coveredPixels(shape) > thin)
  let texturedOutline = shapePixels(shape).bytes
  shape.shapeAppearance?.edge = .smooth
  precondition(shapePixels(shape).bytes != texturedOutline)
  shape.shapeAppearance = ShapeAppearance(fill: .solid, edge: .rough, roughness: 0.90)
  precondition(centerAlpha(shape) == 255)
  let texturedFill = shapePixels(shape).bytes
  precondition(shapePixels(shape).bytes == texturedFill, "Rough shape edges must be stable")
  shape.shapeAppearance?.roughness = 0
  precondition(shapePixels(shape).bytes != texturedFill)
  let savedShape = try JSONDecoder().decode(Clip.self, from: JSONEncoder().encode(shape))
  precondition(savedShape == shape)
  var otherShape = Clip.annotation(kind == .ellipse ? .rectangle : .ellipse, at: 60)
  otherShape.applyProperties(from: shape)
  precondition(otherShape.shapeAppearance == shape.shapeAppearance && centerAlpha(otherShape) == 255)
}
print("Passed hollow and solid shapes, adjustable rough edges, 3D outlines, and appearance persistence.")

let csv = try ChartCSV(name: "含引号.csv", text: "\u{feff}分类,横轴,数值\r\n\"甲,\"\"乙\"\"\",10,25%\r\n\"第二\n行\",20,-5\r\n丙,abc,9\r\n丁,40,NaN")
precondition(csv.columns(header: true) == ["分类", "横轴", "数值"])
let pieRows = csv.points(for: .pie, header: true, x: 0, y: 2)
let scatterRows = csv.points(for: .scatter, header: true, x: 1, y: 2)
precondition(pieRows.points.map(\.y) == [0.25, 9] && pieRows.points[0].label == "甲,\"乙\"" && pieRows.skipped == 2)
precondition(scatterRows.points.map(\.x) == [10, 20] && scatterRows.points.map(\.y) == [0.25, -5])
precondition(csv.rows[2][0] == "第二\n行")
precondition((try? ChartCSV(name: "bad.csv", text: "x,y\n\"unclosed,1")) == nil)
let semicolonCSV = try ChartCSV(name: "semicolon.csv", text: "Type;Value\r\nA;3\r\nB;7")
let tabCSV = try ChartCSV(name: "tab.tsv", text: "A\t3\nB\t7")
precondition(semicolonCSV.points(for: .bar, header: true, x: 0, y: 1).points.map(\.y) == [3, 7])
precondition(tabCSV.points(for: .line, header: false, x: 0, y: 1).points.map(\.label) == ["A", "B"])

let graphicsSize = CGSize(width: 640, height: 360)
func graphicsPixels(_ clip: Clip, frame: Int, painter: FramePainter) -> [UInt8] {
  let g = bitmap(Int(graphicsSize.width), Int(graphicsSize.height))!
  painter.paint(g, frame: frame, active: [clip]) { _ in nil }
  return Array(UnsafeBufferPointer(
    start: g.data!.assumingMemoryBound(to: UInt8.self), count: g.bytesPerRow * g.height))
}
do {
  var linear = EditorialStyle.stripes.clip(at: 0)
  linear.editorial?.stripes?.direction = 0
  linear.editorial?.stripes?.speed = 1
  var radial = linear
  radial.editorial?.stripes?.pattern = .radial
  radial.editorial?.stripes?.background = "#22283D"
  radial.color = "#FF8F56"
  let preview = FramePainter(Project(), graphicsSize, preview: true)
  let export = FramePainter(Project(), graphicsSize)
  func rendered(_ clip: Clip, _ frame: Int = 0) -> [UInt8] {
    graphicsPixels(clip, frame: frame, painter: export)
  }
  for clip in [linear, radial] {
    precondition(rendered(clip) != rendered(clip, 9))
    precondition(rendered(clip) == rendered(clip, 30))
    precondition(rendered(clip, 9) == graphicsPixels(clip, frame: 9, painter: preview))
    let tail = clip.segment(9..<clip.end, timedSource: false)
    precondition(rendered(tail, 17) == rendered(clip, 17))
  }
  var changed = radial
  changed.editorial?.stripes?.clockwise = false
  precondition(rendered(changed) == rendered(radial) && rendered(changed, 9) != rendered(radial, 9))
  changed.editorial?.stripes?.speed = 0
  precondition(rendered(changed) == rendered(changed, 9))

  func bands(in pixels: [UInt8]) -> Int {
    let row = 180 * 640 * 4
    var count = 0
    var white = false
    for x in 0..<640 {
      let next = pixels[row + x * 4 + 2] > 230
      if next && !white { count += 1 }
      white = next
    }
    return count
  }
  precondition(bands(in: rendered(linear)) == 6)
  changed = linear
  changed.editorial?.stripes?.density = 12
  precondition(bands(in: rendered(changed)) == 12)
  changed.editorial?.stripes?.direction = 180
  precondition(rendered(changed, 9) != rendered(linear, 9))

  var project = Project()
  linear.editorial?.stripes?.direction = 47
  linear.editorial?.stripes?.speed = 1.4
  radial.id = UUID()
  radial.start = linear.end
  radial.editorial?.stripes?.density = 13
  radial.editorial?.stripes?.clockwise = false
  project.clips = [linear, radial]
  let decoded = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project)).checked()
  precondition(decoded == project)
  var copied = linear
  copied.applyProperties(from: radial)
  precondition(copied.color == radial.color && copied.editorial?.stripeSettings == radial.editorial?.stripeSettings)
  if let path = ProcessInfo.processInfo.environment["MAOMI_STRIPE_QA"] {
    try project.write(to: URL(fileURLWithPath: path))
  }
}
print("Passed linear and radial stripes, period and phase continuity, rotation, density, property copying and preview/export parity.")
do {
  let scratch = try MediaScratch.shared.make(.png)
  let icon = bitmap(80, 48)!
  icon.setFillColor(ink("#FFAE65"))
  icon.fill(CGRect(x: 2, y: 17, width: 76, height: 14))
  icon.fill(CGRect(x: 33, y: 2, width: 14, height: 44))
  try StillImages.writePNG(icon.makeImage()!, to: scratch.url)
  let picture = EditorialCardImages.prepare(scratch.url)!
  precondition(EditorialCardImages.photo(picture)!.width == 80)
  let preview = FramePainter(Project(), graphicsSize, preview: true)
  let export = FramePainter(Project(), graphicsSize)
  var project = Project()
  var openingFrames: [[UInt8]] = []
  for (index, motif) in EditorialMotif.allCases.enumerated() {
    var clip = EditorialStyle.pattern.clip(at: index * 60)
    clip.length = 60
    clip.editorial?.pattern?.motif = motif
    clip.editorial?.pattern?.picture = motif == .custom ? picture : nil
    let first = graphicsPixels(clip, frame: clip.start, painter: export)
    let next = graphicsPixels(clip, frame: clip.start + 9, painter: export)
    precondition(!openingFrames.contains(first) && first != next)
    openingFrames.append(first)
    precondition(next == graphicsPixels(clip, frame: clip.start + 9, painter: preview))
    let split = clip.segment((clip.start + 7)..<clip.end, timedSource: false)
    precondition(next == graphicsPixels(split, frame: clip.start + 9, painter: export))
    if motif == .custom {
      let sample = (180 * 640 + 320) * 4
      precondition(first[sample + 2] == 255 && first[sample + 1] == 174)
      // Transparent space between the cross's arms should reveal the pattern background.
      let gap = (168 * 640 + 330) * 4
      precondition(first[gap + 2] == 23 && first[gap + 1] == 38)
      var customSpin = clip
      customSpin.editorial?.pattern?.globalRotation = false
      customSpin.editorial?.pattern?.selfRotation = PatternSpin()
      precondition(graphicsPixels(customSpin, frame: clip.start + 9, painter: export) != first)
    }
    project.clips.append(clip)
  }
  var edited = project.clips[2]
  edited.editorial?.pattern?.clockwise = false
  precondition(graphicsPixels(edited, frame: edited.start + 9, painter: export)
    != graphicsPixels(project.clips[2], frame: edited.start + 9, painter: export))
  edited.editorial?.pattern?.rpm = 0
  precondition(graphicsPixels(edited, frame: edited.start, painter: export)
    == graphicsPixels(edited, frame: edited.start + 9, painter: export))
  var copied = project.clips[0]
  copied.applyProperties(from: project.clips[3])
  precondition(copied.editorial?.patternSettings == project.clips[3].editorial?.patternSettings)
  let reopened = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project)).checked()
  precondition(reopened == project && project.assets.isEmpty)
  if let path = ProcessInfo.processInfo.environment["MAOMI_PATTERN_QA"] {
    try project.write(to: URL(fileURLWithPath: path))
  }
}
print("Passed rotating motifs, embedded transparent image import, direction, phase continuity and preview/export parity.")
do {
  var global = EditorialStyle.pattern.clip(at: 0)
  global.length = 60
  global.editorial?.pattern?.motif = .capsule
  let painter = FramePainter(Project(), graphicsSize)
  let preview = FramePainter(Project(), graphicsSize, preview: true)
  func rendered(_ clip: Clip, _ frame: Int) -> [UInt8] {
    graphicsPixels(clip, frame: frame, painter: painter)
  }
  var still = global
  still.editorial?.pattern?.globalRotation = false
  var spin = still
  spin.editorial?.pattern?.selfRotation = PatternSpin(clockwise: false, rpm: 30)
  var drift = still
  drift.editorial?.pattern?.movement = PatternMovement(direction: 90, speed: 0.25)
  var combined = global
  combined.editorial?.pattern?.selfRotation = spin.editorial?.pattern?.selfRotation
  combined.editorial?.pattern?.movement = drift.editorial?.pattern?.movement
  let start = rendered(still, 0)
  precondition(start == rendered(still, 9))
  var poses: [[UInt8]] = [start]
  for clip in [global, spin, drift, combined] {
    precondition(rendered(clip, 0) == start)
    let active = rendered(clip, 9)
    precondition(!poses.contains(active) && active == graphicsPixels(clip, frame: 9, painter: preview))
    poses.append(active)
    let tail = clip.segment(7..<clip.end, timedSource: false)
    precondition(rendered(tail, 9) == active)
  }
  let selfOnly = spin.editorial!.patternSettings!
  precondition(selfOnly.angle(at: 9) == selfOnly.angle(at: 0) && selfOnly.motifAngle(at: 9) != 0)
  let layered = combined.editorial!.patternSettings!
  let angle = layered.angle(at: 3)
  let local = layered.gridOffset(at: 3, angle: angle, spacing: 60, size: graphicsSize)
  let canvasOffset = local.applying(CGAffineTransform(rotationAngle: angle))
  precondition(abs(canvasOffset.x) < 1e-8 && abs(canvasOffset.y + 9) < 1e-8)

  var repeating = still.editorial!.patternSettings!
  repeating.movement = PatternMovement(direction: 75, speed: 1)
  let fixedAngle = repeating.angle(at: 0)
  let beforeWrap = repeating.gridOffset(at: 9, angle: fixedAngle, spacing: 60, size: graphicsSize)
  let afterWrap = repeating.gridOffset(at: 10, angle: fixedAngle, spacing: 60, size: graphicsSize)
  precondition(abs(beforeWrap.y + 108) < 1e-8)
  precondition(abs(afterWrap.y.truncatingRemainder(dividingBy: 120)) < 1e-8)

  var dot = spin
  dot.editorial?.pattern?.motif = .dot
  precondition(rendered(dot, 0) == rendered(dot, 9))

  var motionDemo = Project()
  motionDemo.clips = [global, spin, drift, combined].enumerated().map { index, original in
    var clip = original
    clip.id = UUID()
    clip.start = index * clip.length
    return clip
  }
  let saved = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(motionDemo)).checked()
  precondition(saved == motionDemo)
  if let path = ProcessInfo.processInfo.environment["MAOMI_PATTERN_MOTION_QA"] {
    try motionDemo.write(to: URL(fileURLWithPath: path))
  }
}
print("Passed independent layout rotation, motif spin, canvas drift, staggered wrap, compositing and timeline round trips.")
do {
  var ticker = EditorialStyle.scrollingText.clip(at: 0)
  ticker.text = "滚动文字  ·  MaoMiJian  ·  实时消息"
  ticker.editorial?.scroller?.speed = 780
  ticker.editorial?.scroller?.backgroundOpacity = 0
  let painter = FramePainter(Project(), graphicsSize)
  let preview = FramePainter(Project(), graphicsSize, preview: true)
  let first = graphicsPixels(ticker, frame: 0, painter: painter)
  let moving = graphicsPixels(ticker, frame: 11, painter: painter)
  precondition(first != moving && moving == graphicsPixels(ticker, frame: 11, painter: preview))
  let tail = ticker.segment(7..<ticker.end, timedSource: false)
  precondition(graphicsPixels(tail, frame: 11, painter: painter) == moving)
  var poses: [[UInt8]] = [moving]
  for direction in ScrollingDirection.allCases {
    var clip = ticker
    clip.setScrollingDirection(direction)
    clip.text = "新消息 / News\n明日节目预告\n彩蛋放送"
    clip.editorial?.scroller?.repeats = false
    let start = graphicsPixels(clip, frame: 0, painter: painter)
    let next = graphicsPixels(clip, frame: 15, painter: painter)
    precondition(!start.enumerated().contains { $0.offset % 4 == 2 && $0.element > 220 })
    precondition(next.enumerated().contains { $0.offset % 4 == 2 && $0.element > 220 })
    precondition(!poses.contains(next))
    poses.append(next)
  }
  var credits = ticker
  credits.id = UUID()
  credits.start = ticker.end
  credits.setScrollingDirection(.up)
  precondition(credits.y == EditorialScroller.verticalPosition && credits.h == EditorialScroller.verticalHeight)
  credits.text = "毛咪剪\n\n剪辑与制作\n独立创作团队\n\n感谢观看！"
  credits.editorial?.scroller?.speed = 295
  credits.editorial?.scroller?.background = "#17263A"
  credits.editorial?.scroller?.backgroundOpacity = 1
  ticker.editorial?.scroller?.backgroundOpacity = 1
  var resized = ticker
  resized.h = 0.2
  resized.setScrollingDirection(.up)
  precondition(resized.h == 0.2)
  var demo = Project()
  demo.backgroundColor = "#2D4561"
  demo.clips = [ticker, credits]
  let restored = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(demo)).checked()
  precondition(restored == demo)
  if let path = ProcessInfo.processInfo.environment["MAOMI_SCROLL_TEXT_QA"] {
    try demo.write(to: URL(fileURLWithPath: path))
  }
}
print("Passed rolling text, four directions, single pass, looping, viewport changes, trimming and preview/export parity.")

do {
  let editor = Editor()
  let ticker = EditorialStyle.scrollingText.clip(at: 0)
  let pattern = EditorialStyle.pattern.clip(at: 0)
  editor.change { project in
    project.clips = [ticker, pattern]
    project.group([ticker.id, pattern.id])
  }
  editor.selected = ticker.id
  editor.addFilter(.neon)
  editor.addFilter(.vhs)
  precondition(editor.p.clips.allSatisfy { $0.filters.map(\.look) == [.neon, .vhs] })
  editor.undo()
  precondition(editor.p.clips.allSatisfy { $0.filters.map(\.look) == [.neon] })
  var video = Clip(kind: .video, start: 0, length: 60)
  video.applyProperties(from: editor.p.clips[0])
  precondition(video.filters.map(\.look) == [.neon])
  var restored = pattern
  restored.applyProperties(from: video)
  precondition(restored.filters == video.filters)

  var bare = ticker
  bare.editorial?.scroller?.backgroundOpacity = 0
  var filtered = bare
  filtered.filters = [.init(look: .neon, fadeInFrames: 8, fadeOutFrames: 8),
                      .init(look: .vhs, fadeInFrames: 8, fadeOutFrames: 8)]
  let painter = FramePainter(Project(), graphicsSize)
  let preview = FramePainter(Project(), graphicsSize, preview: true)
  let middle = graphicsPixels(filtered, frame: 20, painter: painter)
  let original = graphicsPixels(bare, frame: 20, painter: painter)
  precondition(middle != original && middle == graphicsPixels(filtered, frame: 20, painter: preview))
  precondition(middle != graphicsPixels(filtered, frame: 32, painter: painter))
  for frame in [0, filtered.end - 1] {
    precondition(graphicsPixels(filtered, frame: frame, painter: painter)
      == graphicsPixels(bare, frame: frame, painter: painter))
  }
  // An empty transparent bar must not become visible through the VHS overlay.
  var blank = filtered
  blank.text = ""
  var blankUnfiltered = blank
  blankUnfiltered.filters = []
  precondition(graphicsPixels(blank, frame: 20, painter: painter)
    == graphicsPixels(blankUnfiltered, frame: 20, painter: painter))
  var title = EditorialStyle.chapter.clip(at: 0)
  title.x = 0.62
  title.w = 0.56
  title.filters = [.init(look: .backgroundKey)]
  let keyed = painter.backgroundKeyPreview(title, frame: 30, filterIndex: 0)!
  precondition(BackgroundKey.sample(keyed, at: CGPoint(x: 0.8, y: 0.85)) != nil)
  precondition(BackgroundKey.sample(keyed, at: CGPoint(x: 0.1, y: 0.85)) == nil)

  var project = Project()
  project.clips = [filtered]
  let roundTrip = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project)).checked()
  precondition(roundTrip == project)
  if let path = ProcessInfo.processInfo.environment["MAOMI_QUICK_FILTER_QA"] {
    try project.write(to: URL(fileURLWithPath: path))
  }
}
print("Passed Quick Graphic filter editing, undo, properties, fades, transparency, eyedropper and preview parity.")

var renderedCharts = [[UInt8]]()
var fixture = Project()
for kind in ChartKind.allCases {
  var chart = Clip.annotation(.chart, at: fixture.clips.count * 30)
  chart.length = 30
  let data = csv.points(for: kind, header: true, x: kind == .scatter ? 1 : 0, y: 2)
  let subtitle = kind == .scatter ? "Samples" : "Category"
  chart.chart = ChartSpec(kind: kind, title: kind.title, xTitle: subtitle, yTitle: "Value",
                         points: data.points, entryFrames: 16)
  if kind == .pie {
    chart.chart?.points = [ChartPoint(label: "All", y: 1)]
  }
  fixture.clips.append(chart)
  let painter = FramePainter(fixture, graphicsSize)
  let start = graphicsPixels(chart, frame: chart.start, painter: painter)
  let middle = graphicsPixels(chart, frame: chart.start + 8, painter: painter)
  let finished = graphicsPixels(chart, frame: chart.start + 16, painter: painter)
  precondition(start != middle && middle != finished && start != finished, kind.rawValue)
  precondition(finished == graphicsPixels(chart, frame: chart.end - 1, painter: painter))
  precondition(!renderedCharts.contains(finished))
  renderedCharts.append(finished)
}
let scorePoints: [ChartPoint] = [-100.0, 0, 20, 20, 70].map { ChartPoint(label: String($0), y: $0) }
let ranked = ChartPalette(scorePoints, mode: .rank, high: "#F5CB66", low: "#4431C4")
let absolute = ChartPalette(scorePoints, mode: .magnitude, high: "#F5CB66", low: "#4431C4")
precondition(ranked.slots == [0, 11, 21, 21, 32])
precondition(absolute.slots == [32, 0, 6, 6, 22])
var styled = fixture.clips[1]
styled.chart?.points = scorePoints
styled.chartAppearance = ChartAppearance(theme: .light, font: "Courier", fontScale: 1.1, showsValues: true,
                                         colorMode: .rank, lowColor: "#4431C4", markSize: 1.2)
styled.color = "#C85636"
let stylePainter = FramePainter(Project(), graphicsSize)
let rankingPixels = graphicsPixels(styled, frame: styled.end - 1, painter: stylePainter)
styled.chartAppearance?.colorMode = .magnitude
let absolutePixels = graphicsPixels(styled, frame: styled.end - 1, painter: stylePainter)
precondition(rankingPixels != absolutePixels)
fixture.clips[1] = styled
styled.chartAppearance?.showsValues = false
let noValues = graphicsPixels(styled, frame: styled.end - 1, painter: stylePainter)
precondition(noValues != absolutePixels)
styled.chartAppearance?.showsLabels = false
styled.chartAppearance?.showsGrid = false
styled.chartAppearance?.showsTitle = false
styled.chartAppearance?.theme = .transparent
let noLabels = graphicsPixels(styled, frame: styled.end - 1, painter: stylePainter)
precondition(noLabels != noValues)
var ringChart = fixture.clips[0]
ringChart.chartAppearance = ChartAppearance(pieHole: 0.52)
precondition(graphicsPixels(ringChart, frame: ringChart.end - 1, painter: stylePainter) != renderedCharts[0])
fixture.clips[0] = ringChart
var otherChart = fixture.clips[2]
let otherData = otherChart.chart?.points
otherChart.applyProperties(from: styled)
precondition(otherChart.chart?.points == otherData && otherChart.chartAppearance == styled.chartAppearance)
var splitTitle = Clip.annotation(.text, at: 120)
splitTitle.length = 30
splitTitle.text = "MMM"
splitTitle.w = 0.90
splitTitle.h = 0.45
splitTitle.textAppearance = TextAppearance(size: 180, fixedSize: true, shadow: TextShadow(enabled: false),
                                           duotone: TextDuotone(firstColor: "#FF8000"))
let splitColors = FramePainter(Project(), graphicsSize)
func colorCount(_ bytes: [UInt8], red: UInt8, green: UInt8, blue: UInt8, inHalf: Int? = nil) -> Int {
  stride(from: 0, to: bytes.count, by: 4).filter { i in
    let half = i / 4 / Int(graphicsSize.width) < Int(graphicsSize.height) / 2 ? 0 : 1
    return (inHalf == nil || inHalf == half) && bytes[i] == blue && bytes[i+1] == green && bytes[i+2] == red
  }.count
}
let upperOrange = graphicsPixels(splitTitle, frame: splitTitle.start, painter: splitColors)
precondition(colorCount(upperOrange, red: 255, green: 128, blue: 0, inHalf: 0) > 50)
precondition(colorCount(upperOrange, red: 255, green: 255, blue: 255, inHalf: 1) > 50)
splitTitle.textAppearance?.duotone?.angle = 90
precondition(graphicsPixels(splitTitle, frame: splitTitle.start, painter: splitColors) != upperOrange)
splitTitle.textAppearance?.duotone?.position = 0
let allWhite = graphicsPixels(splitTitle, frame: splitTitle.start, painter: splitColors)
precondition(colorCount(allWhite, red: 255, green: 128, blue: 0) == 0)
splitTitle.textAppearance?.duotone?.position = 1
let allOrange = graphicsPixels(splitTitle, frame: splitTitle.start, painter: splitColors)
precondition(colorCount(allOrange, red: 255, green: 128, blue: 0) > 50)
splitTitle.textAppearance?.duotone?.position = 0.50
splitTitle.textAppearance?.duotone?.angle = 0
splitTitle.textAppearance?.fixedSize = false
splitTitle.textAnimation = TextAnimation(characters: true, entryFrames: 12, exitFrames: 0)
let letters = graphicsPixels(splitTitle, frame: splitTitle.start + 8, painter: splitColors)
precondition(colorCount(letters, red: 255, green: 128, blue: 0) > 50)
precondition(colorCount(letters, red: 255, green: 255, blue: 255) > 50)
let staticWrapped = shapePixels(splitTitle).bytes
precondition(colorCount(staticWrapped, red: 255, green: 128, blue: 0) > 50)
fixture.clips.append(splitTitle)
let chartRoundTrip = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(fixture)).checked()
precondition(chartRoundTrip.clips == fixture.clips && chartRoundTrip.assets.isEmpty)
if let path = ProcessInfo.processInfo.environment["MAOMI_CHART_QA_FIXTURE"] {
  try fixture.write(to: URL(fileURLWithPath: path))
}
print("Passed CSV parsing, chart animations, styling and value-based coloring, two-tone text, and portable project storage.")

let fontMenu = NSPopUpButton(frame: .zero, pullsDown: false)
let fontMenuCoordinator = MenuField.Coordinator()
var fontListLoads = 0
var pickedFont: Int?
fontMenuCoordinator.loadChoices = {
  fontListLoads += 1
  return ["System", "Courier"]
}
fontMenuCoordinator.currentTitle = "Courier"
fontMenuCoordinator.select = { pickedFont = $0 }
fontMenuCoordinator.setTitles(["Courier"], on: fontMenu)
precondition(fontListLoads == 0 && fontMenu.titleOfSelectedItem == "Courier")
let willShowFonts = Notification(name: NSPopUpButton.willPopUpNotification, object: fontMenu)
fontMenuCoordinator.willPopUp(willShowFonts)
fontMenuCoordinator.willPopUp(willShowFonts)
precondition(fontListLoads == 1 && fontMenu.indexOfSelectedItem == 1)
fontMenu.selectItem(at: 0)
fontMenuCoordinator.picked(fontMenu)
precondition(pickedFont == 0)
print("Passed lazy chart font menu initialization, selection, and reuse.")

let editedChart = try fixture.clips[1].chart!.replacingData(
  from: "分类,数据\n\"深圳, 上海\",32\n华北,-8")
precondition(editedChart.points.map(\.label) == ["深圳, 上海", "华北"])
precondition(editedChart.points.map(\.y) == [32, -8] && editedChart.yTitle == "数据")
let blankHeaders = fixture.clips[0].chart!
var blankChart = blankHeaders
blankChart.xTitle = ""
blankChart.yTitle = ""
let reloadedChart = try blankChart.replacingData(from: blankChart.editableCSV)
precondition(reloadedChart == blankChart)
precondition((try? blankChart.replacingData(from: "X,Y\n甲,4\n乙,-3")) == nil)
let editedScatter = try fixture.clips[3].chart!.replacingData(from: "X,Y\n-7,8\n120,-4")
precondition(editedScatter.points.compactMap(\.x) == [-7, 120])
let editSource = ChartSpec(kind: .line, title: "营收", xTitle: "地区", yTitle: "亿元", points: [
  ChartPoint(label: "华北", y: 100), ChartPoint(label: "华南", y: 200),
], entryFrames: 12, marker: ChartMarker(row: 1, title: "关键节点"))
let headlessEdit = try editSource.replacingData(from: "华北,150\n华南,210", header: false)
precondition(headlessEdit.points.map(\.label) == ["华北", "华南"])
precondition(headlessEdit.xTitle == "地区" && headlessEdit.yTitle == "亿元")
let reorderedEdit = try editSource.replacingData(from: "华南,210\n华北,150", header: false)
precondition(reorderedEdit.marker == ChartMarker(row: 0, title: "关键节点"))
let deletedPoint = try editSource.replacingData(from: "华北,150\n华西,250", header: false)
precondition(deletedPoint.marker == nil)
let ambiguousPoint = try editSource.replacingData(from: "华南,210\n华南,250", header: false)
precondition(ambiguousPoint.marker == nil)
let quotedEdit = try editSource.replacingData(from: "\"东部, \"\"海外\"\"\n业务\",123", header: false)
precondition(quotedEdit.points[0].label == "东部, \"海外\"\n业务")
let blankLabelEdit = try editSource.replacingData(from: ",150\n华南,210", header: false)
precondition(blankLabelEdit.points[0].label.isEmpty)
precondition((try? editSource.replacingData(from: "东部,海外,150", header: false)) == nil)
precondition((try? editSource.replacingData(from: "地区,金额\n华北,150", header: false)) == nil)
let labeledScatter = ChartSpec(kind: .scatter, title: "广告效果", xTitle: "预算", yTitle: "转化",
                              points: [ChartPoint(label: "基准,测试", x: 3, y: 7)], marker: ChartMarker(row: 0))
let scatterRoundTrip = try labeledScatter.replacingData(from: labeledScatter.editableRows, header: false)
precondition(scatterRoundTrip == labeledScatter)
let movedPoint = try labeledScatter.replacingData(from: "4,8,\"基准,测试\"", header: false)
precondition(movedPoint.points[0].label == "基准,测试" && movedPoint.marker?.row == 0)
let panelMarker = editSource.updatingData(with: ChartSpec(kind: .line, title: "新标题", points: reorderedEdit.points))
precondition(panelMarker.marker == reorderedEdit.marker && panelMarker.entryFrames == editSource.entryFrames)
print("Passed headerless data editing, separate axis titles, scatter labels, quoted labels, and marker remapping.")

var moving = Clip(kind: .video, start: 10, length: 90)
moving.motion = .shake
let sampleFrame = moving.start + 2
let baseShake = moving.motionOffset(at: sampleFrame, size: graphicsSize)
moving.shakeAmplitude = 0.036
let stronger = moving.motionOffset(at: sampleFrame, size: graphicsSize)
precondition(abs(stronger.x - baseShake.x * 2) < 1e-9 && abs(stronger.y - baseShake.y * 2) < 1e-9)
moving.shakeFrequency = 3
precondition(moving.motionOffset(at: sampleFrame, size: graphicsSize) != stronger)
moving.shakeAmplitude = 0
precondition(moving.motionOffset(at: sampleFrame, size: graphicsSize) == .zero)

moving.motion = .pullOut
moving.motionZoom = 1.4
let display = graphicsSize.width / graphicsSize.height
func assertCovered(_ clip: Clip, _ geometry: VisualGeometry, at frame: Int) {
  let placement = clip.placement(at: frame, canvas: graphicsSize, geometry: geometry)
  precondition(placement.anchorsToCanvas)
  let corners = [CGPoint.zero, CGPoint(x: graphicsSize.width, y: 0),
    CGPoint(x: 0, y: graphicsSize.height), CGPoint(x: graphicsSize.width, y: graphicsSize.height)]
  for p in corners {
    let local = p.applying(placement.transform(degrees: clip.angle).inverted())
    precondition(geometry.visible.insetBy(dx: -1e-7, dy: -1e-7).contains(local))
  }
}
let fitting = VisualGeometry(clip: moving, canvas: graphicsSize, aspect: display)
precondition(abs(moving.placement(at: moving.start, canvas: graphicsSize, geometry: fitting).scaleX - 1.4) < 1e-9)
precondition(moving.placement(at: moving.end - 1, canvas: graphicsSize, geometry: fitting).scaleX == 1)
for f in moving.start..<moving.end { assertCovered(moving, fitting, at: f) }
moving.visualScale = 3.8
moving.angle = 33
moving.x = 0.68
moving.y = 0.35
moving.sourceCrop = SourceCrop(left: 0.11, top: 0.1, right: 0.07, bottom: 0.13)
let rotated = VisualGeometry(clip: moving, canvas: graphicsSize, aspect: display)
for f in moving.start..<moving.end { assertCovered(moving, rotated, at: f) }
precondition(moving.placement(at: moving.end - 1, canvas: graphicsSize, geometry: rotated).scaleX < 1)
let animatedGeometry = moving
moving.motionContinuous = true
let loopStart = moving.placement(at: moving.start, canvas: graphicsSize, geometry: rotated)
let loopReturn = moving.placement(at: moving.start + moving.motionFrames, canvas: graphicsSize, geometry: rotated)
precondition(abs(loopStart.scaleX - loopReturn.scaleX) < 1e-9)
let small = VisualGeometry(clip: Clip(kind: .video, start: 0, length: 90, visualScale: 0.4),
                          canvas: graphicsSize, aspect: display)
precondition(!moving.placement(at: moving.start, canvas: graphicsSize, geometry: small).anchorsToCanvas)
moving.motion = .pushIn
moving.motionContinuous = false
precondition(moving.placement(at: moving.start, canvas: graphicsSize).scaleX == 1)
precondition(abs(moving.placement(at: moving.end - 1, canvas: graphicsSize).scaleX - 1.4) < 1e-9)
let persistedMotion = try JSONDecoder().decode(Clip.self, from: JSONEncoder().encode(animatedGeometry))
precondition(persistedMotion == animatedGeometry)
print("Passed chart data editor round trips, configurable shake, zoom endpoints, and crop/rotation edge coverage.")

let hostAsset = Media(path: "/host.mov", frames: 240, video: true, audio: true)
let backdropAsset = Media(path: "/backdrop.mov", frames: 240, video: true, audio: false)
let host = Clip(kind: .video, asset: hostAsset.id, start: 0, length: 120)
let backdropClip = Clip(kind: .video, asset: backdropAsset.id, start: 24, length: 60)
var quickProject = Project()
quickProject.assets = [hostAsset, backdropAsset]
quickProject.clips = [host, backdropClip]
let overlayID = quickProject.applyPictureInset(to: host.id, over: backdropClip.id)!
let hostPieces = quickProject.clips.filter { $0.asset == hostAsset.id }
precondition(quickProject.duration == 120 && hostPieces.map(\.length) == [24, 60, 36])
precondition(hostPieces.map(\.sourceIn) == [0, 24, 84] && hostPieces.allSatisfy { $0.volume == host.volume })
precondition(hostPieces.filter { $0.pictureInset != nil }.map(\.id) == [overlayID])
let insetClip = hostPieces[1]
precondition(quickProject.timelineTracks(joins: quickProject.joins)[1].clips.map(\.id) == [overlayID])
precondition(quickProject.joins.allSatisfy { $0.before.id != overlayID && $0.after.id != overlayID })
var restoredInset = insetClip
restoredInset.removePictureInset()
precondition(restoredInset.x == host.x && restoredInset.y == host.y && restoredInset.visualBorder == host.visualBorder)
let circleGeometry = VisualGeometry(clip: insetClip, canvas: graphicsSize, aspect: display)
precondition(circleGeometry.visible.width == circleGeometry.visible.height)
precondition(circleGeometry.full.width > circleGeometry.visible.width)

func solidShot(_ color: String) -> CGImage {
  let g = bitmap(640, 360)!
  g.setFillColor(ink(color))
  g.fill(CGRect(origin: .zero, size: graphicsSize))
  return g.makeImage()!
}
let faceShot = solidShot("#CE5C6C")
let sceneShot = solidShot("#18384A")
func quickFrame(_ project: Project, active: [Clip], at frame: Int, size: CGSize = graphicsSize) -> CGContext {
  let g = bitmap(Int(size.width), Int(size.height))!
  FramePainter(project, size).paint(g, frame: frame, active: active) { id in
    if id == backdropClip.id { return Picture(image: sceneShot) }
    return id == insetClip.id ? Picture(image: faceShot) : nil
  }
  return g
}
func quickPixel(_ g: CGContext, x: Int, y: Int) -> [UInt8] {
  let bytes = g.data!.assumingMemoryBound(to: UInt8.self)
  let i = y * g.bytesPerRow + 4 * x
  return [bytes[i + 2], bytes[i + 1], bytes[i]]
}
do {
  var shape = Clip.annotation(.rectangle, at: 0)
  shape.length = 42
  shape.w = 0.28
  shape.h = 0.40
  shape.color = "#009AF5"
  shape.shapeAppearance = ShapeAppearance(fill: .solid)
  shape.motion = .bounce
  shape.motionFrames = 20
  let asset = Media(path: "/bounce.png", frames: 42, video: true, audio: false, still: true)
  var image = Clip(kind: .video, asset: asset.id, start: 0, length: 42)
  image.motion = .bounce
  image.motionFrames = 20
  image.visualScale = 0.4
  let blue = solidShot(shape.color)

  for clip in [shape, image] {
    var project = Project()
    project.assets = [asset]
    project.clips = [clip]
    let restored = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project)).checked()
    precondition(restored == project)
    let preview = FramePainter(project, graphicsSize, preview: true)
    let export = FramePainter(project, graphicsSize)
    func rect(_ frame: Int) -> CGRect {
      CanvasObject(clip: clip, frame: frame, canvas: graphicsSize, mediaSize: graphicsSize, style: nil).bounds
    }
    func painted(_ frame: Int, with painter: FramePainter) -> CGContext {
      let g = bitmap(Int(graphicsSize.width), Int(graphicsSize.height))!
      painter.paint(g, frame: frame, active: [clip]) { _ in Picture(image: blue, still: true) }
      return g
    }
    let rest = rect(0), squash = rect(4), stretch = rect(9)
    precondition(squash.width > rest.width && squash.height < rest.height * 0.72)
    precondition(stretch.width < rest.width && stretch.height > rest.height * 1.25)
    precondition(abs(squash.maxY - rest.maxY) < 1e-8 && abs(stretch.maxY - rest.maxY) < 1e-8)
    precondition(rect(20) == rest && rect(41) == rest)
    var upright = clip
    upright.bounceHorizontalStretch = false
    let uprightBox = CanvasObject(clip: upright, frame: 4, canvas: graphicsSize,
                                  mediaSize: graphicsSize, style: nil).bounds
    precondition(abs(uprightBox.width - rest.width) < 1e-8 && uprightBox.height == squash.height)
    precondition(abs(uprightBox.maxY - rest.maxY) < 1e-8)
    let saved = try JSONDecoder().decode(Clip.self, from: JSONEncoder().encode(upright))
    precondition(saved == upright && !saved.stretchesBounceWidth && clip.stretchesBounceWidth)
    for frame in [0, 4, 9, 20] {
      let a = painted(frame, with: preview), b = painted(frame, with: export)
      precondition(Data(bytes: a.data!, count: a.bytesPerRow * a.height)
        == Data(bytes: b.data!, count: b.bytesPerRow * b.height))
      let box = rect(frame)
      precondition(quickPixel(a, x: Int(box.midX), y: Int(box.minY) + 2)[2] > 220)
      precondition(quickPixel(a, x: Int(box.midX), y: Int(box.minY) - 2)[2] < 30)
      precondition(quickPixel(a, x: Int(box.midX), y: Int(box.maxY) - 2)[2] > 220)
      precondition(quickPixel(a, x: Int(box.midX), y: Int(box.maxY) + 2)[2] < 30)
    }
  }

  shape.motionContinuous = true
  shape.bounceStrength = 0.5
  shape.bounceHorizontalStretch = false
  precondition(shape.placement(at: 4, canvas: graphicsSize).scaleY > 0.8)
  precondition(shape.placement(at: 24, canvas: graphicsSize).scaleY == shape.placement(at: 4, canvas: graphicsSize).scaleY)
  var copied = Clip.annotation(.ellipse, at: 0)
  copied.applyProperties(from: shape)
  precondition(copied.motion == .bounce && copied.bounceStrength == shape.bounceStrength && copied.motionContinuous == true
    && !copied.stretchesBounceWidth)
  var short = shape
  short.length = 3
  short.motionContinuous = false
  precondition(short.placement(at: 2, canvas: graphicsSize).scaleY == 1)

  image.angle = 21
  image.sourceCrop = SourceCrop(left: 0.14, top: 0.2, right: 0.07, bottom: 0.15)
  func fixedCorner(_ clip: Clip) -> CGPoint {
    let geometry = VisualGeometry(clip: clip, canvas: graphicsSize, aspect: display)
    let transform = clip.placement(at: 4, canvas: graphicsSize, geometry: geometry).transform(degrees: clip.angle)
    return CGPoint(x: geometry.visible.minX, y: geometry.visible.minY).applying(transform)
  }
  let before = fixedCorner(image)
  let resized = image.resizedFromCorner(3, by: CGSize(width: 29, height: 24), canvas: graphicsSize,
                                       aspect: display, frame: 4)
  let after = fixedCorner(resized)
  precondition(abs(before.x - after.x) < 1e-8 && abs(before.y - after.y) < 1e-8)
}
print("Passed bounce squash, stretch, anchor, loop, property copying, canvas bounds, and preview/export parity.")
let pathStroke = [
  CGPoint(x: 96, y: 96), CGPoint(x: 100, y: 96), CGPoint(x: 106, y: 96),
  CGPoint(x: 140, y: 99), CGPoint(x: 265, y: 134), CGPoint(x: 364, y: 175),
  CGPoint(x: 433, y: 253), CGPoint(x: 544, y: 270),
]
let route = MotionPath(stroke: pathStroke, in: graphicsSize)!
precondition(route.valid && route.at(0) == .zero && route.at(1) == CGPoint(x: 0.7, y: 174.0 / 360))
precondition(MotionPath(stroke: Array(repeating: .zero, count: 20), in: graphicsSize) == nil)
let linePath = MotionPath(stroke: [CGPoint(x: 11, y: 5), CGPoint(x: 15, y: 5),
                                   CGPoint(x: 16, y: 5), CGPoint(x: 511, y: 5)], in: graphicsSize)!
precondition(abs(linePath.at(0.5).x - 250.0 / 640) < 1e-9)
let loopPath = MotionPath(stroke: [.zero, CGPoint(x: 100, y: 0), CGPoint(x: 100, y: 100), .zero],
                          in: graphicsSize)!
precondition(loopPath.at(0) == loopPath.at(1) && loopPath.at(0.5) != .zero)

var pathClip = Clip.annotation(.rectangle, at: 0)
pathClip.color = "#FAD271"
pathClip.shapeAppearance = ShapeAppearance(fill: .solid)
pathClip.w = 0.11
pathClip.h = 0.13
pathClip.length = 61
pathClip.x = 96.0 / 640
pathClip.y = 96.0 / 360
pathClip.motion = .path
pathClip.motionPath = route
var pathProject = Project()
pathProject.clips = [pathClip]
let movingFrames = [0, 15, 30, 45, 60]
for frame in movingFrames {
  let position = pathClip.placement(at: frame, canvas: graphicsSize).center
  let output = quickFrame(pathProject, active: [pathClip], at: frame)
  precondition(quickPixel(output, x: Int(position.x), y: Int(position.y)) == [250, 210, 113])
  let portrait = pathClip.placement(at: frame, canvas: CGSize(width: 360, height: 640)).center
  precondition(abs(position.x / 640 - portrait.x / 360) < 1e-9)
  precondition(abs(position.y / 360 - portrait.y / 640) < 1e-9)
}
var copiedRoute = backdropClip
copiedRoute.start = 0
copiedRoute.length = 61
copiedRoute.visualScale = 0.2
copiedRoute.applyProperties(from: pathClip)
let videoAtEnd = quickFrame(pathProject, active: [copiedRoute], at: 60)
precondition(copiedRoute.motionPath == pathClip.motionPath)
let videoCenter = copiedRoute.placement(at: 60, canvas: graphicsSize).center
precondition(hypot(videoCenter.x - 544, videoCenter.y - 270) < 1e-9)
precondition(quickPixel(videoAtEnd, x: 544, y: 270) == [24, 56, 74])
precondition(quickPixel(videoAtEnd, x: 96, y: 96) == [0, 0, 0])
var cutPathProject = pathProject
precondition(cutPathProject.cut(pathClip.id, at: 29) != nil)
for frame in 0..<pathClip.length {
  let piece = cutPathProject.clips.first { ($0.start..<$0.end).contains(frame) }!
  let original = pathClip.placement(at: frame, canvas: graphicsSize).center
  let sliced = piece.placement(at: frame, canvas: graphicsSize).center
  precondition(hypot(sliced.x - original.x, sliced.y - original.y) < 1e-9)
}
let restoredPath = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(cutPathProject)).checked()
precondition(restoredPath == cutPathProject)
if let folder = ProcessInfo.processInfo.environment["MAOMI_PATH_QA"] {
  let directory = URL(fileURLWithPath: folder)
  try pathProject.write(to: directory.appendingPathComponent("MotionPath.framecut"))
  var drawProject = pathProject
  drawProject.clips[0].motion = .none
  drawProject.clips[0].motionPath = nil
  try drawProject.write(to: directory.appendingPathComponent("DrawPath.framecut"))
}
print("Passed freehand paths, endpoint and loop handling, constant speed, frame pixels, property copies, split continuity and project round trip.")

do {
  let editor = Editor()
  var clip = pathClip
  clip.start = 19
  editor.change { $0.clips = [clip] }
  editor.setMotion(.linearMove, for: [clip.id])
  editor.editMotion([clip.id]) {
    var move = LinearMotion()
    move.x = 0.6
    move.y = -0.2
    $0.linearMotion = move
  }
  let moving = editor.p.clips[0]
  precondition(moving.motionPath == nil && moving.motion == .linearMove)
  let travel = moving.motionOffset(at: moving.end - 1, size: graphicsSize)
  precondition(travel == CGPoint(x: 384, y: -72))
  precondition(moving.motionOffset(at: moving.start, size: graphicsSize) == .zero)
  precondition(moving.motionOffset(at: moving.start + 30, size: graphicsSize) == CGPoint(x: 192, y: -36))
  var partition = editor.p
  precondition(partition.cut(clip.id, at: moving.start + 27) != nil)
  for piece in partition.clips {
    for frame in piece.start..<piece.end {
      let original = moving.motionOffset(at: frame, size: graphicsSize)
      let split = piece.motionOffset(at: frame, size: graphicsSize)
      precondition(hypot(original.x - split.x, original.y - split.y) < 1e-8)
    }
  }
  var receiver = Clip.annotation(.ellipse, at: 0)
  receiver.applyProperties(from: moving)
  precondition(receiver.motion == .linearMove && receiver.linearMotion == moving.linearMotion)
  let saved = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(partition)).checked()
  precondition(saved == partition)
}
print("Passed linear motion selection, two-axis constant speed, property copies, split continuity and persistence.")

let pipFrame = quickFrame(quickProject, active: [insetClip, backdropClip], at: 40)
let px = Int(insetClip.x * graphicsSize.width)
let py = Int(insetClip.y * graphicsSize.height)
precondition(quickPixel(pipFrame, x: px, y: py) == [206, 92, 108])
precondition(quickPixel(pipFrame, x: px + 36, y: py - 36) == [24, 56, 74])
precondition(quickPixel(pipFrame, x: 400, y: 180) == [24, 56, 74])

let signedSeries = [-7.0, 0, 4, -2, 8].enumerated().map { ChartPoint(label: String($0.offset), y: $0.element) }
let signPalette = ChartPalette(signedSeries, mode: .sign, high: "#85AEFF", low: "#F18CA7")
precondition(signPalette.slots == [1, 0, 0, 1, 0])
var dataStory = Clip.annotation(.chart, at: 0)
dataStory.chart = ChartSpec(kind: .line, title: "Key inflection", points: signedSeries)
let plainPlot = graphicsPixels(dataStory, frame: 30, painter: FramePainter(Project(), graphicsSize))
dataStory.applyDataStoryStyle()
dataStory.chart?.marker = ChartMarker(row: 4, title: "Release")
precondition(dataStory.chart?.points == signedSeries && dataStory.chartAppearance?.areaFill == true)
precondition(plainPlot != graphicsPixels(dataStory, frame: 30, painter: FramePainter(Project(), graphicsSize)))
let revisedPlot = try dataStory.chart!.replacingData(from: "Date,Value\nDay 1,2")
precondition(revisedPlot.marker == nil && revisedPlot.valid)

var quickGraphics = Project()
let backdropPixel: [UInt8] = [24, 56, 74]
var renderedStill = [CGImage]()
for (index, template) in [EditorialStyle.chapter, .metric, .cards].enumerated() {
  var clip = template.clip(at: index * 120)
  clip.editorial?.subtitle = "An editable subtitle"
  if template == .metric {
    clip.editorial?.value = 72.5
    clip.editorial?.decimals = 1
    precondition(clip.editorial?.number(0) == "0.0%" && clip.editorial?.number(1) == "72.5%")
  }
  let first = quickFrame(quickGraphics, active: [backdropClip, clip], at: clip.start)
  let rest = quickFrame(quickGraphics, active: [backdropClip, clip], at: clip.start + 35)
  precondition(quickPixel(first, x: 20, y: 20) == backdropPixel)
  precondition(quickPixel(rest, x: 20, y: 20) != backdropPixel)
  renderedStill.append(rest.makeImage()!)
  quickGraphics.clips.append(clip)
}
dataStory.start = 360
quickGraphics.clips.append(dataStory)
let reopenedQuick = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(quickGraphics)).checked()
precondition(reopenedQuick == quickGraphics)
let reopenedInset = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(quickProject)).checked()
precondition(quickProject == reopenedInset)
let cardCopy = "续约率提升，订阅和服务收入都在增长。\nProfit margins also improved."
let paragraph = EditorialParagraph(cardCopy, font: .systemFont(ofSize: 16), color: ink("#FFFFFF"),
                                   width: 171, maxLines: 8)
precondition(paragraph.lines.count >= 4 && !paragraph.truncated)
precondition(paragraph.lines.allSatisfy { CTLineGetTypographicBounds($0, nil, nil, nil) <= 173 })
let hardBreak = EditorialParagraph("First\r\nSecond", font: .systemFont(ofSize: 16), color: ink("#FFFFFF"),
                                   width: 220, maxLines: 2)
precondition(hardBreak.lines.count == 2 && !hardBreak.truncated)
let overflow = EditorialParagraph("First\nSecond\nThird", font: .systemFont(ofSize: 16), color: ink("#FFFFFF"),
                                  width: 172, maxLines: 2)
precondition(overflow.truncated && CTLineGetGlyphCount(overflow.lines[1]) > 1)

var richCards = quickGraphics.clips[2]
richCards.text = "一季度经营指标"
richCards.editorial?.cardsAppearance = EditorialCardsAppearance(featured: 1, stagger: 0.3, reverse: true)
richCards.editorial?.cards[0] = EditorialCard(title: "订阅收入", detail: cardCopy, icon: .trend)
richCards.editorial?.cards[1] = EditorialCard(title: "经营利润", detail: "毛利改善 4 个百分点。\n销售费用继续回落。",
                                             icon: EditorialCardIcon.none, background: "#F6DDC8", accent: "#9F342A")
richCards.editorial?.cards[2] = EditorialCard(title: "下季看点", detail: "新市场进入验证期。\n留意服务上线节奏。",
                                             icon: .target)
let cardPicture = NSBitmapImageRep(cgImage: sceneShot).representation(using: .png, properties: [:])!
richCards.editorial?.cards[2].picture = cardPicture
precondition(EditorialCardImages.photo(cardPicture)?.width == 640)
precondition(EditorialCardImages.symbol("target", tint: "#F4AEBB") != nil)
var blankCards = richCards
blankCards.editorial?.cards[0].detail = ""
for size in [graphicsSize, CGSize(width: 360, height: 640)] {
  let actual = quickFrame(quickGraphics, active: [richCards], at: 285, size: size).makeImage()!
  let blank = quickFrame(quickGraphics, active: [blankCards], at: 285, size: size).makeImage()!
  precondition(actual.dataProvider!.data as Data? != blank.dataProvider!.data as Data?)
}

var richMetric = quickGraphics.clips[1]
richMetric.text = "净增用户"
richMetric.editorial?.subtitle = "年度汇总"
richMetric.editorial?.metricAppearance = EditorialMetricAppearance(
  start: 1_750, counting: .linear, groupsDigits: true, showsPlus: true, font: "Avenir Next", unitSize: 0.55)
richMetric.editorial?.suffix = " 万人"
richMetric.editorial?.decimals = 1
richMetric.editorial?.value = -750
richMetric.editorial?.exitFrames = 18
let resolvedMetric = richMetric.editorial!
precondition(resolvedMetric.number(0) == "+1,750.0 万人")
precondition(resolvedMetric.number(0.5) == "+500.0 万人")
precondition(resolvedMetric.number(1) == "-750.0 万人")
precondition(resolvedMetric.exitOpacity(frame: richMetric.end - 1, clip: richMetric) == 0)
precondition(resolvedMetric.exitOpacity(frame: richMetric.end - 10, clip: richMetric) == 0.5)
let metricExit = quickFrame(quickGraphics, active: [backdropClip, richMetric], at: richMetric.end - 1)
precondition(quickPixel(metricExit, x: 20, y: 20) == backdropPixel)
var shortMetric = richMetric
shortMetric.length = 4
precondition(resolvedMetric.progress(frame: shortMetric.end - 2, clip: shortMetric) == 1)
precondition(resolvedMetric.exitOpacity(frame: shortMetric.end - 2, clip: shortMetric) == 1)

var editorialProject = quickGraphics
editorialProject.clips[1] = richMetric
editorialProject.clips[2] = richCards
let reopenedEditorial = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(editorialProject)).checked()
precondition(reopenedEditorial == editorialProject)
print("Passed multilingual card wrapping, paragraph breaks, photos, portrait and landscape composition, counter formats and exit timing.")

var revealClip = EditorialStyle.metric.clip(at: 0)
revealClip.text = "数据中心收入占比"
revealClip.editorial?.subtitle = "2026 Q3"
revealClip.length = 60
var revealStyle = MetricReveal(clipLength: revealClip.length)
revealStyle.mode = .comparison
revealStyle.offsetFrames = 18
revealStyle.durationFrames = 6
revealClip.editorial?.metricReveal = revealStyle
revealClip.editorial?.metricAppearance = EditorialMetricAppearance(start: 38, counting: .linear, unitSize: 0.57)
let revealSpec = revealClip.editorial!
let waiting = revealSpec.progress(frame: 17, clip: revealClip)
let onset = revealSpec.progress(frame: 18, clip: revealClip)
let midway = revealSpec.progress(frame: 20, clip: revealClip)
let settled = revealSpec.progress(frame: 23, clip: revealClip)
precondition(waiting == 0 && onset > 0 && midway == 0.5 && settled == 1)
precondition(revealSpec.number(waiting) == "38%" && revealSpec.number(onset) == "40%")
precondition(revealSpec.number(midway) == "44%" && revealSpec.number(settled) == "50%")
let rising = revealStyle.bar(from: 38, to: 50, showing: revealSpec.metricValue(midway))
precondition(rising.accent == 0.38...0.44)
let falling = revealStyle.bar(from: 50, to: 38, showing: 44)
precondition(falling.accent == 0.44...0.50)
let signed = revealStyle.bar(from: 35, to: -125, showing: -45)
precondition(signed.lower == -125 && signed.upper == 125 && signed.zero == 0.5 && signed.accent == 0.32...0.64)

var shareClip = revealClip
shareClip.editorial?.metricReveal?.mode = .share
let shareSpec = shareClip.editorial!
precondition(shareSpec.metricStart == 0 && shareSpec.number(midway) == "25%")
var instant = revealStyle
instant.durationFrames = 0
precondition(instant.progress(at: 17) == 0 && instant.progress(at: 18) == 1)

var revealProject = Project()
revealProject.clips = [revealClip]
let revealPainter = FramePainter(revealProject, graphicsSize)
func revealFrame(_ frame: Int) -> CGContext {
  let g = bitmap(Int(graphicsSize.width), Int(graphicsSize.height))!
  revealPainter.paint(g, frame: frame, active: [revealClip]) { _ in nil }
  return g
}
let mutedBaseline: [UInt8] = [104, 119, 137], mutedTrack: [UInt8] = [53, 65, 81], bright: [UInt8] = [189, 232, 209]
for frame in [17, 20, 23, 17] {
  let image = revealFrame(frame)
  precondition(quickPixel(image, x: 150, y: 208) == mutedBaseline)
  precondition(quickPixel(image, x: 280, y: 208) == (frame >= 20 ? bright : mutedTrack))
  precondition(quickPixel(image, x: 312, y: 208) == (frame >= 23 ? bright : mutedTrack))
  precondition(quickPixel(image, x: 370, y: 208) == mutedTrack)
}

var slicedReveals = revealProject
precondition(slicedReveals.cut(revealClip.id, at: 20) != nil)
for frame in 0..<revealClip.length {
  let piece = slicedReveals.clips.first { ($0.start..<$0.end).contains(frame) }!
  precondition(revealSpec.progress(frame: frame, clip: revealClip) == piece.editorial?.progress(frame: frame, clip: piece))
}
var metricSwitch = Project()
let classic = quickGraphics.clips[1]
metricSwitch.clips = [classic]
precondition(metricSwitch.useQuickMetricStyle(reveal: true, selected: classic.id, at: classic.start + 23) == classic.id)
precondition(metricSwitch.clips.count == 1 && metricSwitch.clips[0].start == classic.start)
precondition(metricSwitch.clips[0].text == classic.text && metricSwitch.clips[0].editorial?.value == classic.editorial?.value)
metricSwitch.clips[0].editorial?.metricReveal?.offsetFrames = 23
precondition(metricSwitch.useQuickMetricStyle(reveal: false, selected: nil, at: classic.start + 23) == classic.id)
precondition(metricSwitch.clips[0].editorial?.activeMetricReveal == nil)
precondition(metricSwitch.useQuickMetricStyle(reveal: true, selected: nil, at: classic.start + 23) == classic.id)
precondition(metricSwitch.clips.count == 1 && metricSwitch.clips[0].editorial?.activeMetricReveal?.offsetFrames == 23)
let earlier = metricSwitch.useQuickMetricStyle(reveal: true, selected: nil, at: classic.start - 8)
precondition(earlier != classic.id && metricSwitch.clips.last?.end == classic.start)

let reopenedReveal = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(slicedReveals)).checked()
precondition(reopenedReveal == slicedReveals && reopenedQuick.clips[1].editorial?.activeMetricReveal == nil)
print("Passed reveal cue, instant switch, shared counting, signed comparisons, accent pixels, clip splits and project round trip.")

if let path = ProcessInfo.processInfo.environment["MAOMI_QUICK_QA"] {
  let folder = URL(fileURLWithPath: path, isDirectory: true)
  try quickGraphics.write(to: folder.appendingPathComponent("QuickEdit.framecut"))
  try editorialProject.write(to: folder.appendingPathComponent("Editorial.framecut"))
  try revealProject.write(to: folder.appendingPathComponent("NumberReveal.framecut"))
  let revealShots = [
    ("reveal-before", revealClip, 17, graphicsSize),
    ("reveal-comparison", revealClip, 23, graphicsSize),
    ("reveal-portrait", shareClip, 23, CGSize(width: 360, height: 640)),
  ]
  for (name, clip, frame, size) in revealShots {
    let image = quickFrame(revealProject, active: [clip], at: frame, size: size).makeImage()!
    try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
      .write(to: folder.appendingPathComponent(name + ".png"))
  }

  let editorialShots = [
    ("editorial-wide", richCards, graphicsSize),
    ("editorial-portrait", richCards, CGSize(width: 360, height: 640)),
    ("editorial-counter", richMetric, graphicsSize),
  ]
  for (name, clip, size) in editorialShots {
    let image = quickFrame(editorialProject, active: [clip], at: clip.start + 45, size: size).makeImage()!
    try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
      .write(to: folder.appendingPathComponent("\(name).png"))
  }
  renderedStill.append(pipFrame.makeImage()!)
  renderedStill.append(quickFrame(quickGraphics, active: [dataStory], at: 400).makeImage()!)
  renderedStill.append(quickFrame(quickGraphics, active: [quickGraphics.clips[2]], at: 275,
                                  size: CGSize(width: 360, height: 640)).makeImage()!)
  for (index, shot) in renderedStill.enumerated() {
    try NSBitmapImageRep(cgImage: shot).representation(using: .png, properties: [:])!
      .write(to: folder.appendingPathComponent("quick-\(index).png"))
  }
}
print("Passed overlap-only picture-in-picture, masks and track depth, chart styling and position markers, quick graphics and project round-trip.")

let voiceAsset = Media(path: "/voice.wav", frames: 270, video: false, audio: true)
let silentAsset = Media(path: "/silent.mov", frames: 120, video: true, audio: false)
let narration = Clip(kind: .audio, asset: voiceAsset.id, start: 21, length: 90, offset: 15)
let silentVideo = Clip(kind: .video, asset: silentAsset.id, start: 0, length: 50)
var audioProject = Project()
audioProject.assets = [voiceAsset, silentAsset]
audioProject.clips = [narration, silentVideo]
precondition(audioProject.addAudioVisualization(for: silentVideo.id, style: .area) == nil)
let visualID = audioProject.addAudioVisualization(for: narration.id, style: .area)!
let mediaRightID = audioProject.cut(narration.id, at: 51)!
let firstSound = audioProject.clips.first { $0.id == narration.id }!
let secondSound = audioProject.clips.first { $0.id == mediaRightID }!
precondition(firstSound.audioFamily == secondSound.audioFamily && secondSound.sourceIn == 45)
audioProject.clips[audioProject.clips.firstIndex(where: { $0.id == mediaRightID })!].start += 12
audioProject.syncAudioVisualizations()
let visualization = audioProject.clips.first { $0.id == visualID }!
precondition(visualization.length == 102 && visualization.start == narration.start)

let measuredWave = AudioWaveform(frames: voiceAsset.frames, peaks: (0..<voiceAsset.frames).map {
  $0 >= 45 && $0 < 61 ? 224 : ($0 >= 20 && $0 < 36 ? 40 : 0)
})
let track = AudioSignalTrack([
  AudioSignal(clip: firstSound, wave: measuredWave),
  AudioSignal(clip: audioProject.clips.first { $0.id == mediaRightID }!, wave: measuredWave),
])
let visualSettings = visualization.audioVisualization!
let lowWave = track.levels(at: 33, style: visualSettings)
let highWave = track.levels(at: 73, style: visualSettings)
precondition(lowWave.max()! > 0 && lowWave.max()! < 0.3 && highWave.max()! == 1)
precondition(highWave.last! > 0 && track.levels(at: 14, style: visualSettings).allSatisfy { $0 == 0 })
let beforeSlow = AudioSignal(clip: narration, wave: measuredWave)
var retimedNarration = narration
try retimedNarration.retime(2)
let afterFast = AudioSignal(clip: retimedNarration, wave: measuredWave)
precondition(beforeSlow.level(from: 52, to: 53) == afterFast.level(from: 36, to: 37))
retimedNarration.volume = 0
precondition(AudioSignal(clip: retimedNarration, wave: measuredWave).level(from: 36, to: 37) == 0)

let visualsPainter = FramePainter(audioProject, graphicsSize, audioSignals: [narration.id: track])
let areaPainting = graphicsPixels(visualization, frame: 73, painter: visualsPainter)
var barsVisualization = visualization
barsVisualization.audioVisualization?.style = .bars
precondition(areaPainting != graphicsPixels(barsVisualization, frame: 73, painter: visualsPainter))
precondition(areaPainting != graphicsPixels(visualization, frame: 33, painter: visualsPainter))
let audioRoundTrip = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(audioProject)).checked()
precondition(audioRoundTrip == audioProject)
let copiedTimeline = TimelineClipboard(project: audioProject, selection: [narration.id, mediaRightID, visualID])
var targetAudio = Project()
let insertedAudio = try copiedTimeline.paste(into: &targetAudio, at: 8)
let pastedSound = targetAudio.clips.filter { $0.kind == .audio }
let pastedVisual = targetAudio.clips.first { $0.kind == .audioVisual }!
precondition(insertedAudio.count == 3 && pastedSound.count == 2)
precondition(pastedSound.allSatisfy { $0.audioFamily == pastedVisual.audioVisualization?.source })
precondition(pastedVisual.audioVisualization?.source != narration.id && pastedVisual.start == 8)
targetAudio.clips.removeAll { $0.kind.isMedia }
targetAudio.syncAudioVisualizations()
precondition(targetAudio.clips[0].audioVisualization?.source == nil)
print("Passed audio-only eligibility, source offsets and speed, mute, cut and move timing, waveform styles, clipboard and persistence.")

do {
  var source = Clip(kind: .audio, start: 10, length: 30, offset: 4)
  source.volume = 0.5
  var peaks = [UInt8](repeating: 0, count: 60)
  peaks[6] = 204
  let waveform = AudioWaveform(frames: 60, peaks: peaks)
  let segment = AudioSignal(clip: source, wave: waveform)
  let single = AudioSignalTrack([segment])
  let mix = AudioSignalTrack([segment, segment])
  precondition(single.pulse(at: 11) == 0)
  precondition(abs(single.pulse(at: 12) - 0.4) < 1e-10)
  precondition(abs(single.pulse(at: 13) - 0.336) < 1e-10)
  precondition(single.pulse(at: 18) == 0)
  precondition(abs(mix.pulse(at: 12) - sqrt(0.32)) < 1e-10)
  try source.retime(2)
  precondition(AudioSignalTrack([AudioSignal(clip: source, wave: waveform)]).pulse(at: 11) == 0.4)
  source.volume = 0
  precondition(AudioSignalTrack([AudioSignal(clip: source, wave: waveform)]).pulse(at: 11) == 0)

  var art = Clip.annotation(.rectangle, at: 0)
  art.motion = .audioPulse
  art.audioMotion = AudioMotion(trackID: "audio0", strength: 0.5)
  art.shapeAppearance = ShapeAppearance(fill: .solid)
  let sourceID = AudioMotionSource.track("audio0")
  var project = Project()
  project.clips = [art]
  let restored = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project)).checked()
  precondition(restored.clips.first?.audioMotion == art.audioMotion)
  var copied = Clip.annotation(.ellipse, at: 0)
  copied.applyProperties(from: art)
  precondition(copied.motion == .audioPulse && copied.audioMotion == art.audioMotion)
  precondition(art.placement(at: 12, canvas: graphicsSize, audioLevel: 0.4).scaleX == 1.2)
  let preview = FramePainter(project, graphicsSize, preview: true, audioMotionSignals: [sourceID: single])
  let export = FramePainter(project, graphicsSize, audioMotionSignals: [sourceID: single])
  func pixels(_ painter: FramePainter, at frame: Int) -> Data {
    let g = bitmap(Int(graphicsSize.width), Int(graphicsSize.height))!
    painter.paint(g, frame: frame, active: [art]) { _ in nil }
    g.flush()
    return Data(bytes: g.data!, count: g.bytesPerRow * g.height)
  }
  precondition(preview.audioMotionLevel(for: art, at: 12) == 0.4)
  precondition(pixels(preview, at: 11) == pixels(preview, at: 18))
  precondition(pixels(preview, at: 12) != pixels(preview, at: 11))
  precondition(pixels(preview, at: 12) == pixels(export, at: 12))
}
print("Passed audio pulse timing, release, mix, trim, retiming, mute, property copying and preview/export parity.")

if let root = ProcessInfo.processInfo.environment["MAOMI_AUDIO_VIS_QA"] {
  let folder = URL(fileURLWithPath: root, isDirectory: true)
  let input = try inspect(folder.appendingPathComponent("Pulse.wav"))
  let videoInput = try inspect(folder.appendingPathComponent("Pulse.mp4"))
  let silentInput = try inspect(folder.appendingPathComponent("Silent.mp4"))
  precondition(input.audio && !input.video && videoInput.audio && videoInput.video && !silentInput.audio)
  let pcm = AudioWaveform.cached(input) { false }.wave!
  let aac = AudioWaveform.cached(videoInput) { false }.wave!
  precondition(AudioWaveform.cached(input) { false }.wave === pcm)
  for source in [pcm, aac] {
    precondition(source.peak(from: 4, to: 10) < 0.03)
    precondition((0.1...0.25).contains(source.peak(from: 24, to: 39)))
    precondition(source.peak(from: 76, to: 100) > 0.6)
  }
  var realProject = Project()
  realProject.backgroundColor = "#151D2B"
  realProject.assets = [input, videoInput, silentInput]
  let audioOnly = Clip(kind: .audio, asset: input.id, start: 0, length: input.frames)
  let voiced = Clip(kind: .video, asset: videoInput.id, start: input.frames, length: videoInput.frames)
  let silent = Clip(kind: .video, asset: silentInput.id,
                    start: input.frames + videoInput.frames, length: silentInput.frames)
  realProject.clips = [audioOnly, voiced, silent]
  _ = realProject.addAudioVisualization(for: audioOnly.id, style: .area)
  _ = realProject.addAudioVisualization(for: voiced.id, style: .bars)
  precondition(realProject.addAudioVisualization(for: silent.id, style: .bars) == nil)
  let signals = audioSignals(in: realProject) { false }.visualizations
  let painter = FramePainter(realProject, graphicsSize, audioSignals: signals)
  precondition(signals.count == 2)
  for (index, clip) in realProject.clips.filter({ $0.kind == .audioVisual }).enumerated() {
    let frame = clip.start + 94
    let g = bitmap(640, 360)!
    painter.paint(g, frame: frame, active: [clip]) { _ in nil }
    try NSBitmapImageRep(cgImage: g.makeImage()!).representation(using: .png, properties: [:])!
      .write(to: folder.appendingPathComponent("Visual-\(index).png"))
  }
  let tracks = realProject.timelineTracks(joins: realProject.joins)
  let audioTrack = tracks.first { $0.clips.contains { $0.id == audioOnly.id } }!.id
  let videoTrack = tracks.first { $0.clips.contains { $0.id == voiced.id } }!.id
  var square = Clip.annotation(.rectangle, at: 0)
  square.color = "#F9B67B"
  square.x = 0.38
  square.w = 0.14
  square.h = 0.14
  square.length = voiced.end
  square.shapeAppearance = ShapeAppearance(fill: .solid)
  square.motion = .audioPulse
  square.audioMotion = AudioMotion(trackID: audioTrack)
  var circle = Clip.annotation(.ellipse, at: 0)
  circle.color = "#98E5C6"
  circle.x = 0.60
  circle.w = 0.14
  circle.h = 0.14
  circle.length = voiced.end
  circle.shapeAppearance = ShapeAppearance(fill: .solid)
  circle.motion = .audioPulse
  var mark = square
  mark.id = UUID()
  mark.x = 0.82
  mark.audioMotion = AudioMotion(trackID: videoTrack)
  realProject.clips += [square, circle, mark]
  let waves = audioSignals(in: realProject) { false }.motion
  precondition(waves[.track(audioTrack)]!.pulse(at: 94) > 0.6)
  precondition(waves[.track(videoTrack)]!.pulse(at: 94) == 0)
  let reversed = voiced.start + 94
  precondition(waves[.track(audioTrack)]!.pulse(at: reversed) == 0)
  precondition(waves[.track(videoTrack)]!.pulse(at: reversed) > 0.6)
  precondition(waves[.mix]!.pulse(at: reversed) == waves[.track(videoTrack)]!.pulse(at: reversed))
  try realProject.write(to: folder.appendingPathComponent("Audio Pulse.framecut"))
  realProject.clips[1].volume = 0
  let muted = audioSignals(in: realProject) { false }.motion
  precondition(muted[.track(videoTrack)] == nil && muted[.mix]!.pulse(at: reversed) == 0)
  realProject.clips[1].volume = 1
  realProject.clips.removeLast(3)
  try realProject.write(to: folder.appendingPathComponent("Audio Visualizers.framecut"))
  print("Passed PCM and AAC decoding, silent video eligibility, decoded waveform timing and cache reuse.")
}

do {
  let asset = Media(path: "/Fade test.wav", frames: 180, video: false, audio: true)
  let dry = Clip(kind: .audio, asset: asset.id, start: 10, length: 120)
  var clip = dry
  clip.audioFadeInFrames = 30
  clip.audioFadeOutFrames = 60
  clip.denoiseAmount = 0.5
  let fade = AudioFades(clip)
  precondition(fade.gain(at: 10) == 0 && fade.gain(at: 25) == 0.5 && fade.gain(at: 60) == 1)
  precondition(fade.gain(at: 100) == 0.5 && fade.gain(at: 130) == 0)
  precondition(!dry.sameSource(as: clip))
  let mixed = AVMutableAudioMixInputParameters()
  fade.apply(volume: 0.65, to: mixed)
  var start: Float = -1, end: Float = -1
  var span = CMTimeRange.invalid
  precondition(mixed.getVolumeRamp(for: time(20), startVolume: &start, endVolume: &end, timeRange: &span))
  precondition(start == 0 && end == 0.65 && span.start == time(10) && span.end == time(40))
  precondition(mixed.getVolumeRamp(for: time(100), startVolume: &start, endVolume: &end, timeRange: &span))
  precondition(start == 0.65 && end == 0 && span.start == time(70) && span.end == time(130))
  var copied = dry
  copied.applyProperties(from: clip, sharedAudio: true)
  precondition(copied == clip)
  var short = clip
  short.length = 6
  let compressed = AudioFades(short)
  precondition(compressed.fadeIn == 2 && compressed.fadeOut == 4 && compressed.gain(at: 12) == 1)
  var project = Project()
  project.assets = [asset]
  project.clips = [clip]
  let restored = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project)).checked()
  precondition(restored == project)
  _ = project.cut(clip.id, at: 55)
  precondition(project.clips[0].audioFadeInFrames == 30 && project.clips[0].audioFadeOutFrames == nil)
  precondition(project.clips[1].audioFadeInFrames == nil && project.clips[1].audioFadeOutFrames == 60)
  precondition(project.clips.allSatisfy { $0.denoise == 0.5 })
}
print("Passed audio fade boundaries, shared audio mix ramps, overlap, splitting and property copying.")

do {
  let source = Media(path: "/tmp/audio-loop.wav", frames: 180, video: false, audio: true)
  var clip = Clip(kind: .audio, asset: source.id, start: 5, length: 60, offset: 30)
  clip.setAudioLoop(true)
  let original = clip
  let editor = Editor()
  editor.change { project in
    project.assets = [source]
    project.clips = [clip]
  }
  editor.move(clip, by: 96, edge: 1)
  clip = editor.p.clips[0]
  precondition(clip.length == 156 && clip.sourceLength == 156 && clip.requiredSourceEnd == 90)
  precondition(clip.effectiveRate == 1 && editor.dragRange(for: original, edge: 1).contains(200))
  let wave = AudioWaveform(frames: 180, peaks: (0..<180).map { UInt8($0) })
  precondition(wave.peak(for: clip, from: 6, to: 8) == wave.peak(for: clip, from: 66, to: 68))
  precondition(wave.peak(for: clip, from: 58, to: 62) == wave.peak(from: 88, to: 90))
  var project = editor.p
  _ = try project.checked()
  let second = project.cut(clip.id, at: clip.start + 73)!
  let suffix = project.clips.first { $0.id == second }!
  precondition(suffix.sourceIn == 43 && suffix.audioLoop?.span == clip.audioLoop?.span
    && suffix.audioLoop?.continues == true)
  precondition(wave.peak(for: suffix, from: 0, to: 1) == wave.peak(for: clip, from: 73, to: 74))
  let saved = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project)).checked()
  precondition(saved == project)
  clip.setAudioLoop(false)
  precondition(clip == { var copy = original; copy.setAudioLoop(false); return copy }())
  editor.undo()
  precondition(editor.p.clips[0] == original)
}
print("Passed audio loop extension, repeated waveform, wraparound splits, disable, undo and project round trip.")

do {
  let source = Media(path: "/tmp/audio-loop-crossfade.wav", frames: 180, video: false, audio: true)
  var clip = Clip(kind: .audio, asset: source.id, start: 5, length: 60, offset: 30)
  clip.setAudioLoop(true)
  clip.setLoopCrossfade(seconds: 0.4)
  var extended = clip
  extended.length = 180
  extended.trimSource(from: clip)
  let loop = extended.audioLoop!
  precondition(loop.span == 60 && loop.overlap == 12 && loop.period == 48)
  precondition(loop.hasOverlap(in: extended))
  precondition(!loop.hasOverlap(in: extended.segment(5..<50, timedSource: true)))

  var project = Project()
  project.assets = [source]
  project.clips = [extended]
  let cut = extended.start + 52
  let id = project.cut(extended.id, at: cut)!
  var suffix = project.clips.first { $0.id == id }!
  precondition(suffix.sourceIn == 34 && suffix.audioLoop?.continues == true)
  precondition(suffix.audioLoop?.hasOverlap(in: suffix) == true)
  try suffix.retime(2)
  precondition(suffix.loopCrossfadeSeconds == 0.2 && suffix.audioLoop == project.clips[1].audioLoop)
  suffix.setLoopCrossfade(seconds: 60)
  precondition(suffix.audioLoop?.overlap == 30)
  suffix.setLoopCrossfade(seconds: 0)
  precondition(suffix.audioLoop?.overlap == 0 && suffix.audioLoop?.span == 60)
  let roundTrip = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project)).checked()
  precondition(roundTrip == project)
}
print("Passed adjustable audio loop crossfade, half-cycle limit, source phase across a split, retiming and persistence.")

if let root = ProcessInfo.processInfo.environment["MAOMI_AUDIO_EDIT_QA"] {
  let folder = URL(fileURLWithPath: root, isDirectory: true)
  let tone = try inspect(folder.appendingPathComponent("Tone.wav"))
  var faded = Clip(kind: .audio, asset: tone.id, start: 0, length: tone.frames)
  faded.audioFadeInFrames = 45
  faded.audioFadeOutFrames = 45
  let adjacent = Clip(kind: .audio, asset: tone.id, start: faded.end, length: tone.frames)
  var fadeProject = Project()
  fadeProject.assets = [tone]
  fadeProject.clips = [faded, adjacent]
  try ExportJob().runAudio(fadeProject, to: folder.appendingPathComponent("Fades.m4a")) { _ in }

  let video = try inspect(folder.appendingPathComponent("Noisy-Video.mov"))
  var clip = Clip(kind: .video, asset: video.id, start: 0, length: video.frames)
  var project = Project()
  project.assets = [video]
  project.clips = [clip]
  try ExportJob().runAudio(project, to: folder.appendingPathComponent("Dry.m4a")) { _ in }
  clip.denoiseAmount = 0.5
  project.clips[0] = clip
  let built = try buildComposition(project, short: 360, preview: true, playback: PreviewPlayback())
  let item = built.item()
  precondition(item.audioMix?.inputParameters.count == 1 && built.graph.processedAudio.count == 1)
  let repeated = try buildMediaGraph(project, includeVideo: false) { false }
  precondition(repeated.processedAudio[0] === built.graph.processedAudio[0])
  try ExportJob().runAudio(project, to: folder.appendingPathComponent("Denoised.m4a")) { _ in }
  try project.write(to: folder.appendingPathComponent("Denoised.framecut"))
  try clip.retime(1.5)
  clip.pitchSemitones = 4
  clip.audioFadeInFrames = 30
  project.clips[0] = clip
  let pitched = try buildMediaGraph(project, includeVideo: false) { false }
  precondition(pitched.asset.duration == time(clip.length))
  try ExportJob().runAudio(project, to: folder.appendingPathComponent("All-Effects.m4a")) { _ in }
  print("Passed native audio effects in preview setup and M4A export with video audio, denoise caching and retiming.")
}

do {
  let media = Media(path: "/Vocal source.mov", frames: 600, video: true, audio: true)
  var source = Clip(kind: .video, asset: media.id, start: 85, length: 180, offset: 30)
  source.speed = 1.5
  source.sourceSpan = 270
  source.volume = 0.8
  source.audioFadeInFrames = 15
  source.denoiseAmount = 0.4
  let stems = [
    Media(path: "/Vocals.caf", frames: 180, video: false, audio: true),
    Media(path: "/Accompaniment.caf", frames: 180, video: false, audio: true),
  ]
  var project = Project()
  project.assets = [media]
  project.clips = [source]
  let edited = source
  source.start += 1
  precondition(project.insertVocalStems(stems, for: source).isEmpty)
  precondition(project.clips == [edited])
  let added = project.insertVocalStems(stems, for: edited)
  precondition(added.count == 2 && project.duration == edited.end)
  precondition(project.clips[0].id == edited.id && project.clips[0].volume == 0)
  precondition(project.clips[0].sourceIn == edited.sourceIn && project.clips[0].effectiveRate == 1.5)
  precondition(added.allSatisfy {
    $0.start == edited.start && $0.end == edited.end && $0.rate == 1 && $0.offset == 0
      && $0.audioFamily == edited.audioFamily && $0.audioFadeInFrames == nil && $0.denoise == 0
  })
  let decoded = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project)).checked()
  precondition(decoded == project)
}
print("Passed vocal stem insertion, edited source safety, alignment, original mute and project persistence.")
do {
  var clip = Clip(kind: .video, start: 0, length: 60)
  clip.sourceCrop = SourceCrop(left: 0.22, top: 0.1, right: 0.05, bottom: 0.02)
  clip.angle = 29
  clip.x = 0.34
  clip.y = 0.72
  func center(_ c: Clip) -> CGPoint {
    let box = VisualGeometry(clip: c, canvas: size, aspect: 1.8).visible
    let v = CGPoint(x: box.midX, y: box.midY).applying(CGAffineTransform(rotationAngle: c.angle * .pi / 180))
    return CGPoint(x: c.x * size.width + v.x, y: c.y * size.height + v.y)
  }
  let scaled = clip.scaledMedia(to: 2, canvas: size, aspect: 1.8)
  precondition(abs(center(scaled).x - center(clip).x) < 0.001 && abs(center(scaled).y - center(clip).y) < 0.001)
  for fill in [false, true] {
    let adjusted = clip.fittedMedia(canvas: size, aspect: 1.8, fill: fill)
    precondition(adjusted.sourceCrop == clip.sourceCrop && adjusted.angle == clip.angle)
    precondition(abs(center(adjusted).x - 120) < 0.001 && abs(center(adjusted).y - 80) < 0.001)
    let box = VisualGeometry(clip: adjusted, canvas: size, aspect: 1.8).visible
    let inner = fill ? CGRect(origin: .zero, size: size) : box
    let outer = fill ? box : CGRect(origin: .zero, size: size)
    let bounds = inner.applying(CGAffineTransform(rotationAngle: clip.angle * .pi / 180))
    precondition(bounds.width <= outer.width + 0.001 && bounds.height <= outer.height + 0.001)
    precondition(min(abs(bounds.width - outer.width), abs(bounds.height - outer.height)) < 0.001)
  }
  print("Passed rotated asymmetric crop scaling, centering, fit and fill.")
}

do {
  var backdrop = outgoingVideo
  backdrop.length = 120
  var label = Clip.annotation(.text, at: 0)
  label.text = "STATIC"
  label.length = 120
  var p = Project()
  p.clips = [backdrop, label]
  let reference = transitionPixels(p, frame: 60, parts: p.clips)
  for look in TransitionLook.allCases {
    var a = Clip(kind: .video, start: 0, length: 60)
    a.visualScale = 0.25
    a.opacity = 0
    var b = a
    b.id = UUID()
    b.start = 60
    var pair = Project()
    pair.clips = [a, b]
    try pair.setTransition(b.id, frames: 15, style: look)
    pair.clips = [backdrop] + pair.clips + [label]
    precondition(transitionPixels(pair, frame: 60, parts: pair.clips) == reference, "Unrelated seam: \(look)")
    a.startEffect = ClipEdgeEffect(style: look, frames: 15)
    a.endEffect = ClipEdgeEffect(style: look, frames: 15)
    p.clips = [backdrop, a, label]
    for frame in [7, 52] {
      precondition(transitionPixels(p, frame: frame, parts: p.clips) == reference, "Unrelated edge: \(look)")
    }
  }
  var left = Clip(kind: .video, start: 0, length: 60)
  left.startEffect = ClipEdgeEffect(style: .dissolve, frames: 15)
  left.visualScale = 0.25
  left.x = 0.25
  var right = left
  right.id = UUID()
  right.x = 0.75
  p.clips = [left, right]
  let half = transitionPixels(p, frame: 7, parts: p.clips)
  let full = transitionPixels(p, frame: 20, parts: p.clips)
  for x in [60, 180] {
    let mid = rgbAt(half, x, 80)
    let end = rgbAt(full, x, 80)
    precondition(zip(mid, end).allSatisfy { abs(2 * Int($0) - Int($1)) <= 2 })
  }
  print("Passed per-layer isolation for every video seam, head and tail, plus simultaneous independent fades.")
}

do {
  for quality in ExportQuality.allCases {
    let settings = ExportSettings(quality: quality)
    for frames in [1, settings.fullSampleLimit, settings.fullSampleLimit + 1, 120 * fps, 7200 * fps] {
      let ranges = settings.sampleRanges(frames: frames)
      precondition(ranges.allSatisfy { !$0.isEmpty && $0.lowerBound >= 0 && $0.upperBound <= frames })
      precondition(zip(ranges, ranges.dropFirst()).allSatisfy { $0.upperBound <= $1.lowerBound })
      if frames <= settings.fullSampleLimit { precondition(ranges == [0..<frames]) }
    }
  }
  print("Passed export sampling coverage and non-overlap for short and long timelines.")
}

do {
  var p = Project()
  let media = Media(path: "/sample.caf", frames: 300, video: false, audio: true)
  p.assets = [media]
  var muted = Clip(kind: .audio, asset: media.id, start: 5 * fps, length: fps)
  muted.volume = 0
  p.clips = [Clip(kind: .audio, asset: media.id, start: fps, length: 2 * fps),
             Clip(kind: .audio, asset: media.id, start: 0, length: 2 * fps), muted]
  precondition(ExportSettings().audioBytes(for: p) == 3 * ExportSettings.audioBitrate / 8)
  print("Passed mixed-track audio size accounting for overlaps, silence and mute.")
}

do {
  // A visible picture-in-picture clip must not move either of its neighbours.
  var background = outgoingVideo
  background.length = 120
  var inset = Clip(kind: .video, start: 0, length: 60)
  inset.visualScale = 0.22
  var foreground = Clip(kind: .video, start: 0, length: 120)
  foreground.visualScale = 0.1
  foreground.x = 0.1
  var p = Project()
  func pixels(_ preview: Bool, _ clips: [Clip], at frame: Int) -> [UInt8] {
    let g = bitmap(240, 160)!
    FramePainter(p, size, preview: preview).paint(g, frame: frame, active: clips) { id in
      Picture(image: id == foreground.id ? redFrame : (id == background.id ? image : alternateImage))
    }
    return Array(UnsafeBufferPointer(start: g.data!.assumingMemoryBound(to: UInt8.self), count: 240 * 160 * 4))
  }
  for preview in [true, false] {
    let reference = pixels(preview, [background, foreground], at: 7)
    for look in TransitionLook.allCases {
      inset.startEffect = ClipEdgeEffect(style: look, frames: 15)
      p.clips = [background, inset, foreground]
      let mid = pixels(preview, p.clips, at: 7)
      for (x, y) in [(24, 80), (5, 5), (234, 154)] {
        precondition(rgbAt(mid, x, y) == rgbAt(reference, x, y), "Unrelated video layer moved during \(look)")
      }
      precondition(pixels(preview, p.clips, at: 0) == reference)
      precondition(pixels(preview, p.clips, at: 14) != reference)
    }
  }
  print("Passed visible picture-in-picture transitions with independent front and back video tracks.")
}

do {
  var p = Project()
  let video = Clip(kind: .video, start: 0, length: 448)
  let caption = Clip(kind: .caption, start: 16_367, length: 49)
  p.clips = [caption, video]
  let options = ExportOptions(settings: .init(), project: p)
  defer { options.cancelSample() }
  precondition(options.preliminaryBytes == nil && options.project == p)
  let coverage = options.coverage
  precondition(coverage.duration == 16_416 && coverage.longestGap == 448..<16_367)
  let samples = coverage.contentSamples(ExportSettings())
  precondition(samples.contains { $0.contains(0) || $0.contains(120) })
  precondition(samples.contains { $0.overlaps(caption.start..<caption.end) })
  precondition(samples.allSatisfy { !$0.overlaps(448..<16_367) })
  p.clips = [video]
  let single = ExportOptions(settings: .init(), project: p)
  defer { single.cancelSample() }
  precondition(single.preliminaryBytes != nil)
  precondition(single.coverage.contentSamples(.init()) == ExportSettings().sampleRanges(frames: 448))
  p.clips = [Clip(kind: .audio, start: 0, length: 1200)]
  precondition(ExportCoverage(p).contentSamples(.init()).isEmpty)
  p.clips += [Clip(kind: .video, start: 300, length: 90), Clip(kind: .text, start: 600, length: 120)]
  let multiple = ExportCoverage(p)
  precondition(multiple.emptyFrames == 990 && multiple.contentSamples(.init()) == [300..<390, 600..<720])
  print("Passed sparse timeline size estimation, full timeline retention and audio-only backgrounds.")
}

do {
  var p = Project()
  let video = Clip(kind: .video, start: 0, length: 448)
  let caption = Clip(kind: .caption, start: 16_367, length: 49)
  p.clips = [video, caption]
  let run = BlankRun(p, settings: .init())!
  precondition(run.compact.clips.first == video && p.clips.last == caption)
  precondition(run.compact.duration + run.skipped == p.duration && run.gap.lowerBound == video.end)
  precondition(run.compact.clips.last!.start + run.skipped == caption.start)
  precondition(run.skipped.isMultiple(of: 57) && run.skipped.isMultiple(of: 60))
  precondition(BlankRun(p, settings: ExportSettings(quality: .screen)) == nil)
  p.clips.append(Clip(kind: .audio, start: 0, length: 500))
  precondition(BlankRun(p, settings: .init()) == nil)
  p.clips = [video, Clip(kind: .video, start: caption.start, length: 240)]
  precondition(BlankRun(p, settings: .init()) == nil)
  p.clips = [video, Clip(kind: .caption, start: 700, length: 30)]
  precondition(BlankRun(p, settings: .init()) == nil)
  print("Passed blank export eligibility, timestamp restoration and audio safety.")
}

if let root = ProcessInfo.processInfo.environment["MAOMI_SPARSE_EXPORT_QA"] {
  let folder = URL(fileURLWithPath: root, isDirectory: true)
  var p = Project()
  var title = Clip(kind: .caption, start: 48 * fps, length: fps)
  title.text = "End"
  p.clips = [title]
  for codec in ExportCodec.allCases {
    let settings = ExportSettings(short: 360, codec: codec)
    let file = folder.appendingPathComponent("Sparse-\(codec.rawValue).mp4")
    try ExportJob().run(p, to: file, settings: settings) { _ in }
    let movie = AVURLAsset(url: file)
    precondition(movie.duration == time(p.duration) && movie.tracks(withMediaType: .audio).isEmpty)
    let track = movie.tracks(withMediaType: .video).first!
    let cursor = track.makeSampleCursor(presentationTimeStamp: .zero)!
    let origin = cursor.presentationTimeStamp
    for frame in 0..<p.duration {
      precondition(cursor.presentationTimeStamp - origin == time(frame))
      if frame + 1 < p.duration { precondition(cursor.stepInPresentationOrder(byCount: 1) == 1) }
    }
    precondition(cursor.stepInPresentationOrder(byCount: 1) == 0)
  }
  print("Passed sparse HEVC and H.264 export duration, continuous timestamps and silent output.")
}

#if compiler(>=6.2) && canImport(Speech)
if #available(macOS 26, *) {
  let scratch = try MediaScratch.shared.make(.wav)
  defer { withExtendedLifetime(scratch) {} }
  let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000,
                             channels: 1, interleaved: true)!
  do {
    let output = try AVAudioFile(forWriting: scratch.url, settings: format.settings,
                                 commonFormat: .pcmFormatInt16, interleaved: true)
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48_000)!
    buffer.frameLength = buffer.frameCapacity
    let values = buffer.int16ChannelData![0]
    for i in 0..<48_000 { values[i] = Int16((i / 16_000 + 1) * 1000) }
    try output.write(from: buffer)
  }
  let media = Media(path: scratch.url.path, frames: 90, video: false, audio: true)
  let original = Clip(kind: .audio, asset: media.id, start: 0, length: 60, offset: 30)
  var p = Project()
  p.assets = [media]
  p.clips = [original]
  func key(_ p: Project, language: CaptionLanguage = .english, terms: [String] = []) -> CaptionRecognitionKey? {
    CaptionRecognitionKey(p, language: language, terms: terms)
  }
  let baseline = key(p)!
  var history = CaptionTranscriptCache()
  let words = [RecognizedSpeech(start: 0.1, end: 0.6, text: "One"),
               RecognizedSpeech(start: 0.6, end: 1.5, text: " two.")]
  history.insert(.init(key: baseline, window: 0..<60, words: words))
  var other = p
  other.clips[0].volume = 0.5
  let mixed = key(other)!
  precondition(history.match(mixed, window: 0..<60, aligning: false) == nil)
  history.insert(.init(key: mixed, window: 0..<60, words: Array(words.prefix(1))))
  let restored = history.match(baseline, window: 0..<60, aligning: false)!
  precondition(restored.words.count == 2 && restored.words.last?.end == 1.5)
  precondition(history.match(baseline, window: 0..<30, aligning: false) == nil)
  precondition(history.match(baseline, window: 0..<30, aligning: true) != nil)
  precondition(history.match(baseline, window: 0..<61, aligning: true) == nil)
  let fixedID = UUID()
  func rows(_ input: [RecognizedSpeech]) -> [Clip] {
    CaptionSegmentation.captions(input, offset: 75, duration: 60, language: "en-US").map {
      var row = $0
      row.id = fixedID
      return row
    }
  }
  let originalRows = rows(words)
  precondition(originalRows.first?.alignedCaptionSpeech?.valid == true && originalRows == rows(restored.words))
  for i in 1...3 {
    let custom = key(p, terms: [String(i)])!
    precondition(history.match(custom, window: 0..<60, aligning: false) == nil)
    history.insert(.init(key: custom, window: 0..<60, words: words))
  }
  precondition(history.match(baseline, window: 0..<60, aligning: false) == nil)
  precondition(history.match(mixed, window: 0..<60, aligning: false) != nil)
  history.insert(.init(key: baseline, window: 0..<60,
    words: Array(repeating: words[0], count: CaptionTranscriptCache.limit)))
  precondition(history.match(mixed, window: 0..<60, aligning: false) == nil)
  print("Passed bounded speech history, exact audio keys, range guards, caption and highlight parity.")
  precondition(key(p, language: .mandarin) != baseline && key(p, terms: ["New"]) != baseline)
  p.clips[0].visualScale = 1.1
  precondition(key(p) == baseline && CaptionAudioReader.directClip(p) != nil)
  for change: (inout Clip) -> Void in [
    { $0.pitchSemitones = 1 }, { $0.volume = 0.4 }, { $0.audioFadeOutFrames = 5 },
    { $0.sourceSpan = 45 }, { $0.denoiseAmount = 0.2 }, { $0.audioFadeInFrames = 2 },
    { $0.audioLoop = AudioLoop(start: 30, span: 30) }, { $0.start = 1 },
  ] {
    var edited = p
    change(&edited.clips[0])
    precondition(key(edited) != baseline && CaptionAudioReader.directClip(edited) == nil)
  }
  func read(_ project: Project, window: Range<Int>, direct: Bool) throws -> [Int16] {
    let reader = try CaptionAudioReader(project, window: window, format: format)
    defer { reader.cancel() }
    precondition(reader.direct == direct)
    try reader.prime()
    var samples = [Int16]()
    while let chunk = try reader.next() {
      precondition(chunk.bufferStartTime == CMTime(value: Int64(samples.count), timescale: 16_000))
      let pcm = chunk.buffer
      samples += UnsafeBufferPointer(start: pcm.int16ChannelData![0], count: Int(pcm.frameLength))
    }
    precondition(reader.finished)
    return samples
  }
  let part = try read(p, window: 15..<45, direct: true)
  precondition(part.count == 16_000 && part[100] == 2000 && part[15_900] == 3000)
  p.clips[0].start = 30
  p.clips[0].volume = 0.5
  precondition(AutomaticCaptions.speechWindow(p, within: 0..<100) == 30..<90)
  precondition(AutomaticCaptions.speechWindow(p, within: 0..<30) == nil)
  precondition(AutomaticCaptions.speechWindow(p, within: 38..<76) == 38..<76)
  let mix = try read(p, window: 0..<90, direct: false)
  precondition(mix.count == 48_000 && mix[8000] == 0 && abs(Int(mix[24_000]) - 1000) < 3)
  p.clips.append(Clip(kind: .audio, asset: media.id, start: 60, length: 30))
  let overlap = try read(p, window: 30..<90, direct: false)
  precondition(overlap.count == 32_000 && abs(Int(overlap[24_000]) - 2500) < 4)
  print("Passed caption PCM direct offsets, timeline gaps, mixing, speech cache invalidation and effect routing.")
}
#endif

do {
  let partial = "科技巨头 Microsot 的大模型用 OpenAI 和 enthopic，卖蒜粒做平台。"
  func corrected(_ text: String, overrides: [String] = []) -> String {
    let source = RecognizedSpeech(start: 0, end: 5, text: text)
    let rows = CaptionSegmentation.captions([source], offset: 0, duration: 150, language: "zh-CN", overrides: overrides)
    precondition(rows.allSatisfy { $0.alignedCaptionSpeech?.valid == true })
    return rows.map(\.text).joined().filter { !$0.isWhitespace }
  }
  let fixed = corrected(partial)
  precondition(fixed.contains("Microsoft") && fixed.contains("Anthropic") && fixed.contains("卖算力"))
  precondition(corrected(partial, overrides: ["Microsot"]).contains("Microsot"))
  precondition(corrected("市场卖蒜粒，今天二十元。") == "市场卖蒜粒，今天二十元。")
  precondition(corrected("OpenAI的大模型对比，GPT6.31和Cloud。").contains("GPT-6.31和Cloud"))
  let text = ["上周Microsot说", "模型价格上涨3.99%", "第二天又下跌了。"]
  let captions = text.enumerated().map { i, s -> Clip in
    var c = Clip.annotation(.caption, at: i * 60)
    c.length = 55
    c.text = s
    c.captionTranslation = "Line \(i)"
    c.captionSpeech = .init(text: s, steps: [.init(frame: 0, prefix: 2), .init(frame: 32, prefix: s.utf16.count)])
    return c
  }
  let script = "上周 Microsoft 说，模型价格上涨百分之三点九九。第二天又下跌了。"
  let result = CaptionScript.proofread(captions, script: script)!
  precondition(result.count == captions.count)
  precondition(result.map(\.text).joined().filter { !$0.isWhitespace } == script.filter { !$0.isWhitespace })
  precondition(result[1].text.contains("百分之三点九九"))
  for (old, new) in zip(captions, result) {
    precondition(old.id == new.id && old.start == new.start && old.length == new.length)
    precondition(old.captionTranslation == new.captionTranslation && new.alignedCaptionSpeech?.valid == true)
  }
  precondition(CaptionScript.proofread(captions, script: "另一个视频的天气预报和背景介绍") == nil)
  var overlap = captions
  overlap[1].start = 20
  precondition(CaptionScript.proofread(overlap, script: script) == nil)
  print("Passed mixed Mandarin recognition, glossary precedence, script alignment, timing and mismatch guards.")
}

do {
  // Check a partial final block and the row seams of the concurrent radial filter.
  let w = 517, h = 515
  let src = bitmap(w, h)!
  let pixels = src.data!.assumingMemoryBound(to: UInt8.self)
  for y in 0..<h {
    for x in 0..<w {
      let i = y * src.bytesPerRow + x * 4
      pixels[i] = UInt8(truncatingIfNeeded: x + y)
      pixels[i + 1] = UInt8(truncatingIfNeeded: x)
      pixels[i + 2] = UInt8(truncatingIfNeeded: x + 3 * y)
      pixels[i + 3] = 255
    }
  }
  let shifted = ChromaticRadial.shift(src.makeImage()!, amount: 1)
  let data = shifted.dataProvider!.data!
  let bytes = CFDataGetBytePtr(data)!
  func sample(_ i: Int, _ length: Int, _ scale: Double) -> Int {
    let center = Double(length - 1) / 2
    return bound(Int((center + (Double(i) - center) / scale).rounded()), 0, length - 1)
  }
  for y in 0..<h {
    let blueY = sample(y, h, 1 - 0.054)
    let redY = sample(y, h, 1 + 0.078)
    for x in [0, 1, 200, 258, 505, w - 1] {
      let i = y * shifted.bytesPerRow + x * 4
      precondition(bytes[i] == UInt8(truncatingIfNeeded: sample(x, w, 1 - 0.054) + blueY))
      precondition(bytes[i + 1] == UInt8(truncatingIfNeeded: x))
      precondition(bytes[i + 2] == UInt8(truncatingIfNeeded: sample(x, w, 1 + 0.078) + 3 * redY))
      precondition(bytes[i + 3] == 255)
    }
  }
  withExtendedLifetime(data) {}
}
print("Passed parallel radial filter, row boundaries and final partial block.")

do {
  var a = Clip.annotation(.caption, at: 107999)
  a.length = 2
  a.text = "hour"
  var b = Clip.annotation(.caption, at: 107999)
  b.length = 1
  b.text = "same"
  var c = Clip.annotation(.caption, at: 2591999)
  c.length = 1
  c.text = "end"
  let expected = """
    1
    00:59:59,967 --> 01:00:00,033
    hour

    2
    00:59:59,967 --> 01:00:00,000
    same

    3
    23:59:59,967 --> 24:00:00,000
    end

    """
  precondition(SRT.write([c, a, Clip.annotation(.text, at: 0), b]) == expected)
}
print("Passed stable SRT ordering, rounded time codes and 24-hour boundary.")

do {
  let image = Media(path: "/duration.png", frames: 30, video: true, audio: false, still: true)
  let movie = Media(path: "/duration.mov", frames: 150, video: true, audio: true)
  var project = Project()
  project.assets = [image, movie]
  let a = Clip(kind: .video, asset: image.id, start: 5, length: 30)
  let b = Clip(kind: .video, asset: image.id, start: 35, length: 50)
  let c = Clip(kind: .video, asset: image.id, start: 170, length: 20)
  var video = Clip(kind: .video, asset: movie.id, start: 300, length: 80)
  video.setSource(30, 110)
  try video.retime(2)
  var loop = Clip(kind: .audio, asset: movie.id, start: 0, length: 15)
  loop.setAudioLoop(true)
  let text = Clip.annotation(.text, at: 0)
  project.clips = [b, a, c, video, text, loop]
  let ids = Set([a.id, b.id, video.id, text.id, loop.id])
  let fixed = try project.settingDuration(60, for: ids, joining: nil)
  precondition(fixed.clips.map(\.start) == project.clips.map(\.start))
  let together = try project.settingDuration(60, for: ids, joining: TimelineLayout(project))
  precondition(together.clips.map(\.start) == [65, 5, 170, 300, 0, 0])
  precondition(together.clips.map(\.length) == [60, 60, 20, 60, 60, 60])
  precondition(together.clips[3].sourceIn == 30 && together.clips[3].sourceLength == 120)
  precondition(together.clips[5].audioLoop == loop.audioLoop)
  _ = try together.checked()
  precondition((try? project.settingDuration(61, for: ids, joining: nil)) == nil)
  precondition(project.clips[0] == b)
}
print("Passed mixed batch duration, adjacency, source bounds, playback rate and loop retention.")

do {
  let painter = FramePainter(Project(), size)
  func rendered(_ image: CGImage, at frame: Int) -> [UInt8] {
    let g = bitmap(240, 160)!
    painter.paint(g, frame: frame, active: [filteredImage]) { _ in Picture(image: image) }
    return Array(UnsafeBufferPointer(
      start: g.data!.assumingMemoryBound(to: UInt8.self), count: g.bytesPerRow * g.height))
  }
  let changed = bitmap(grid.width, grid.height)!
  changed.draw(grid, in: CGRect(x: 0, y: 0, width: grid.width, height: grid.height))
  changed.setFillColor(ink("#FF5555"))
  changed.fill(CGRect(x: 115, y: 75, width: 10, height: 10))
  precondition(rendered(grid, at: 20) == softEdge)
  precondition(rendered(grid, at: 21) == softEdge)
  precondition(rendered(changed.makeImage()!, at: 22) != softEdge)
  precondition(rendered(grid, at: 20) == softEdge)
  precondition(rendered(grid, at: 5) == halfBlur)
}
print("Passed video filter reuse with changing input pixels, repeated frames and animated filter intensity.")

if let input = ProcessInfo.processInfo.environment["MAOMI_NATIVE_MIX_QA"] {
  // A 44.1 or 48 kHz AAC source with at least three seconds of non-silent audio.
  let media = try inspect(URL(fileURLWithPath: input))
  let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
  defer { try? FileManager.default.removeItem(at: folder) }
  var p = Project()
  p.assets = [media]
  var voice = Clip(kind: .audio, asset: media.id, start: 0, length: 3 * fps)
  voice.audioFadeOutFrames = fps / 2
  p.clips = [voice, Clip(kind: .text, start: 0, length: 4 * fps)]
  var baseline: Data?
  for i in 0..<4 {
    let url = folder.appendingPathComponent("mix-\(i).m4a")
    try ExportJob().runAudio(p, to: url) { _ in }
    let file = try AVAudioFile(forReading: url)
    let format = file.processingFormat
    precondition(format.sampleRate == 48_000 && format.channelCount == 2)
    let samples = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 192_000)!
    try file.read(into: samples)
    precondition(samples.frameLength == 192_000)
    let left = UnsafeBufferPointer(start: samples.floatChannelData![0], count: 192_000)
    precondition(left.prefix(120_000).contains { abs($0) > 0.001 })
    precondition(left.suffix(36_000).allSatisfy { abs($0) < 0.0001 })
    var pcm = Data()
    for channel in 0..<2 {
      pcm.append(Data(bytes: samples.floatChannelData![channel], count: 192_000 * MemoryLayout<Float>.size))
    }
    if let baseline { precondition(pcm == baseline) }
    baseline = pcm
  }
  print("Passed AAC native mix, repeat decoded PCM, 48 kHz stereo output and padded silence.")
}

do {
  precondition(TimelineTime.parse("1:02:09") == 62 * fps + 9)
  precondition(TimelineTime.parse("01：05") == 65 * fps)
  precondition(TimelineTime.parse("2.5") == 75)
  for invalid in ["NaN", "inf", "-1", "3:60", "00:00:30", "1::5", "99999999999999999999"] {
    precondition(TimelineTime.parse(invalid) == nil)
  }
  var selection = TimelineSelection.spanning(60, 10)
  precondition(selection.range == 10..<60)
  selection.mark(60, isStart: true)
  precondition(selection.range == nil && selection.end == nil)
  selection.mark(75, isStart: false)
  precondition(selection.range == 60..<75)
  let snap = TimelineSnap(anchors: [10], targets: [40], limits: -10...45)
  precondition(snap.placement(for: 29, per: 2).shift == 30)
  precondition(snap.placement(for: 29, per: 2, snapping: false).shift == 29)
  precondition(snap.placement(for: -20, per: 2, snapping: false).shift == -10)
  print("Passed timecode, range boundaries, snapping and temporary bypass.")
}

do {
  var p = Project()
  p.clips = [Clip(kind: .text, start: 10, length: 60), Clip(kind: .caption, start: 30, length: 100),
             Clip(kind: .rectangle, start: 150, length: 25)]
  let old = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(p))
  precondition(old.timelineMarkers.isEmpty)
  for f in [150, 40, 35, 38, 38] { p.toggleMarker(at: f) }
  p.markers?[0].name = "start"
  let restored = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(p)).checked()
  precondition(restored == p && p.timelineMarkers.map(\.frame) == [35, 40, 150])
  precondition(p.editPoint(from: 40, forward: true, markersOnly: false) == 70)
  precondition(p.editPoint(from: 40, forward: false, markersOnly: true) == 35)
  precondition(p.emptyIntervals == [0..<10, 130..<150])
  var tightened = p
  tightened.closeGaps(p.emptyIntervals)
  precondition(tightened.emptyIntervals.isEmpty && tightened.duration == 145)
  precondition(tightened.timelineMarkers.map(\.frame) == [25, 30, 120])
  var blank = p
  blank.deleteInterval(35, 40, ripple: false)
  precondition(blank.emptyIntervals.contains(35..<40) && blank.markers == p.markers)
  var ripple = p
  ripple.deleteInterval(35, 40)
  precondition(ripple.duration == 170 && ripple.timelineMarkers.map(\.frame) == [35, 145])
  _ = try ripple.checked()
  var copy = Project()
  let ids = try p.clipboard(for: 0..<45).paste(into: &copy, at: 100)
  precondition(ids.count == 2 && copy.clips.map(\.start) == [110, 130] && copy.duration == 145)
  precondition(Set(ids).isDisjoint(with: p.clips.map(\.id)))
  copy.trimSelection(Set(ids), at: 135, start: true)
  precondition(copy.clips.allSatisfy { $0.start == 135 && $0.length == 10 })
  _ = try copy.checked()
  print("Passed marker persistence, track-safe gaps, range copy, trim and ripple boundaries.")
}

if let input = ProcessInfo.processInfo.environment["MAOMI_RANGE_QA"] {
  // At least four seconds of video with audio. Write test exports only in the QA directory.
  let media = try inspect(URL(fileURLWithPath: input))
  let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
  defer { try? FileManager.default.removeItem(at: folder) }
  var p = Project()
  p.assets = [media]
  p.clips = [Clip(kind: .video, asset: media.id, start: 0, length: 4 * fps)]
  let span = 66..<111
  let movie = folder.appendingPathComponent("excerpt.mp4")
  let sound = folder.appendingPathComponent("excerpt.m4a")
  let settings = ExportSettings(short: 720)
  let estimate = try ExportJob().sampleSize(p, settings: settings, span: span)
  precondition(estimate > 0 && ExportCoverage(p, span: span).duration == span.count)
  // The worker must fail independently, and failures must not poison the next estimate.
  let options = ExportOptions(settings: settings, project: p, span: span)
  defer { options.cancelSample() }
  func waitForEstimate() {
    let end = Date().addingTimeInterval(30)
    while options.sampledBytes == nil && !options.sampleError {
      precondition(Date() < end)
      RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    }
  }
  options.settings.short = 0
  waitForEstimate()
  precondition(options.sampleError && options.sampledBytes == nil)
  options.settings = settings
  waitForEstimate()
  guard let cached = options.sampledBytes, cached > 0 else { fatalError("No estimate") }
  options.settings.quality = .high
  precondition(options.sampledBytes == nil)
  options.settings = settings
  precondition(!options.sampling && !options.sampleError && options.sampledBytes == cached)
  print("Passed isolated size estimate failure, retry, nonzero range and cache reuse.")
  try ExportJob().run(p, to: movie, settings: settings, span: span) { _ in }
  try ExportJob().runAudio(p, to: sound, frames: span) { _ in }
  for url in [movie, sound] {
    let output = AVURLAsset(url: url)
    precondition(abs(output.duration.seconds - 1.5) < 0.001)
    precondition(!output.tracks(withMediaType: .audio).isEmpty)
    if url == movie { precondition(!output.tracks(withMediaType: .video).isEmpty) }
  }
  for rate in [8, 16, 32] {
    try p.clips[0].retime(Double(rate))
    let fastURL = folder.appendingPathComponent("fast-\(rate).mp4")
    try ExportJob().run(p, to: fastURL, settings: settings) { _ in }
    let fastVideo = AVURLAsset(url: fastURL)
    precondition(abs(fastVideo.duration.seconds - Double(p.duration) / Double(fps)) < 0.001)
    precondition(!fastVideo.tracks(withMediaType: .video).isEmpty)
    let fastTrack = fastVideo.tracks(withMediaType: .audio).first!
    precondition(abs(fastTrack.timeRange.duration.seconds - fastVideo.duration.seconds) < 0.001)
  }
  print("Passed 8x, 16x and 32x MP4 exports with audio.")
  print("Passed nonzero-start MP4 and M4A selection exports and sample estimate.")
}

do {
  let size = CGSize(width: 1920, height: 1080)
  let c = Clip(kind: .rectangle, start: 0, length: 60)
  let item = CanvasObject(clip: c, frame: 15, canvas: size, mediaSize: nil, style: nil)
  let move = CanvasMove(item: item, canvas: size, neighbors: [])
  let delta = CGSize(width: 1, height: -1)
  let free = move.translated(by: delta, snapping: false)
  precondition(abs((free.clip.x - c.x) * size.width - 1) < 0.00001)
  precondition(abs((free.clip.y - c.y) * size.height + 1) < 0.00001)
  precondition(free.x == nil && free.y == nil)
  let locked = move.translated(by: delta)
  precondition(locked.x != nil && locked.y != nil)
  print("Passed pixel nudging independent of canvas snap guides.")
}

do {
  let editor = Editor()
  func search(_ text: String) -> [WorkspaceActions.Entry] {
    WorkspaceActions.matches(text, editor: editor, recordScreen: {})
  }
  let source = Media(path: "/tmp/Finder-测试录屏.mp4", frames: 180, video: true, audio: true)
  editor.change { $0.assets = [source] }
  precondition(search("  vhs ").isEmpty)
  precondition(search("no-matching-action-555").isEmpty)
  let files = search("finder-测试")
  precondition(files.count == 1 && editor.p.clips.isEmpty)
  files[0].run()
  precondition(editor.p.clips.count == 1 && editor.p.clips[0].asset == source.id)
  editor.selected = editor.p.clips.first?.id
  let filters = search(" vhs ")
  precondition(filters.count == 1)
  filters[0].run()
  precondition(editor.p.clips[0].filters.map(\.look) == [.vhs])
  let dissolve = search(LKey(TransitionLook.dissolve.rawValue))
  precondition(dissolve.count == 1)
  dissolve[0].run()
  let ends = TransitionTarget.ends(of: editor.p.clips[0])
  precondition(ends.count == 2 && ends.allSatisfy { editor.p.transitionEffect($0)?.style == .dissolve })
  precondition(TimelineDivider.height(share: 0.35, available: 800) == 280)
  precondition(TimelineDivider.height(share: 0.02, available: 612) == 158)
  precondition(TimelineDivider.height(share: 0.99, available: 612) <= 240)
  for width in [95.0, 210.0] {
    precondition(TransportBar.scrubFrame(-1, width: width, duration: 177) == 0)
    precondition(TransportBar.scrubFrame(width / 2, width: width, duration: 177) == 89)
    precondition(TransportBar.scrubFrame(width + 4, width: width, duration: 177) == 177)
  }
  print("Passed action search, insertion, filters, transitions, timeline sizing and preview scrub targets.")
}

do {
  let editor = Editor()
  let movie = Media(path: "/trim.mov", frames: 150, video: true, audio: false)
  var video = Clip(kind: .video, asset: movie.id, start: 50, length: 80)
  video.setSource(30, 110)
  try video.retime(2)
  let timer = Clip.annotation(.timer, at: 20)
  let untouched = Clip.annotation(.rectangle, at: 10)
  editor.change {
    $0.assets = [movie]
    $0.clips = [video, timer, untouched]
  }
  let original = editor.p
  editor.selectedIDs = [timer.id, video.id]
  precondition(editor.dragRange(for: timer, edge: 1) == -39...20)
  editor.move(timer, by: 100, edge: 1)
  precondition(editor.p.clips.map(\.length) == [60, 320, untouched.length])
  precondition(editor.p.clips[0].sourceEnd == 150 && editor.selectedIDs.count == 2)
  editor.undo()
  precondition(editor.p == original)
  editor.selectedIDs = [timer.id, video.id]
  editor.move(video, by: 12, edge: -1)
  precondition(editor.p.clips.map(\.end) == original.clips.map(\.end))
  precondition(editor.p.clips[0].sourceIn == 54 && editor.p.clips[1].timerPhase == 12)
  editor.move(editor.p.clips[1], by: -100, edge: -1)
  precondition(editor.p.clips[0].sourceIn == 0 && editor.p.clips[1].start == 5)
  editor.move(editor.p.clips[0], by: -100, edge: 1)
  precondition(editor.p.clips[0].length == 1 && editor.p.clips[2] == untouched)
}
print("Passed selection edge trims, shared source limits, timing and atomic undo.")

do {
  let canvas = CGSize(width: 1000, height: 600)
  func object(_ clip: Clip) -> CanvasObject {
    CanvasObject(clip: clip, frame: 0, canvas: canvas, mediaSize: nil, style: nil)
  }
  func corner(_ item: CanvasObject) -> CGPoint {
    item.path.boundingBoxOfPath.origin.applying(item.transform)
  }
  for kind in [Kind.arrow, .rectangle, .ellipse, .highlight, .zoom, .timer, .text] {
    var clip = Clip.annotation(kind, at: 0)
    if kind.isRegion { clip.regionShape = .circle }
    if kind == .text { clip.textAppearance = TextAppearance(size: 42, fixedSize: true) }
    let before = object(clip)
    let next = before.resizing(x: 1, y: 1, by: CGSize(width: 50, height: 40), canvas: canvas, locked: false)
    let after = object(next)
    precondition(after.bounds.width > before.bounds.width)
    precondition(hypot(corner(before).x - corner(after).x, corner(before).y - corner(after).y) < 0.001)
    if kind.isRegion { precondition(abs(after.bounds.width - after.bounds.height) < 0.001) }
    if kind == .text { precondition(next.textAppearance!.size > 42) }
    let editor = Editor()
    editor.change { $0.clips = [clip] }
    editor.commitCanvas(next)
    precondition(editor.p.clips.first == next)
    editor.undo()
    precondition(editor.p.clips.first == clip)
  }
}
print("Passed rotated artwork, type, circle handles and resize undo.")

do {
  // Exercise the lane's actual hit testing and selection guard, not just Editor.move.
  for side in [-1, 1] {
    let editor = Editor()
    let clip = Clip.annotation(.rectangle, at: 30)
    let other = Clip.annotation(.timer, at: 200)
    editor.change { $0.clips = [clip, other] }
    editor.selectedIDs = [clip.id, other.id]
    editor.snapping = false
    let lane = ClipLane.Surface(frame: NSRect(x: 0, y: 0, width: 600, height: 30))
    lane.editor = editor
    lane.layoutData = .init(pieces: [clip, other].map {
      ClipLane.Piece(clip: $0, name: "", hasAudio: false, waveform: nil)
    }, selection: Set(editor.selectedIDs), first: 0, per: 1, groupOffset: SelectionDrag())
    var live = SelectionDrag()
    lane.groupMove = { live = $0 }
    func mouse(_ type: NSEvent.EventType, _ x: Int) -> NSEvent {
      NSEvent.mouseEvent(with: type, location: CGPoint(x: CGFloat(x), y: 15),
        modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 1,
        clickCount: 1, pressure: 1)!
    }
    let x = side < 0 ? clip.start + 3 : clip.end - 3
    lane.mouseDown(with: mouse(.leftMouseDown, x))
    lane.mouseDragged(with: mouse(.leftMouseDragged, x + 12))
    precondition(live.edge == side && live.offset == 12)
    lane.mouseUp(with: mouse(.leftMouseUp, x + 12))
    precondition(live.offset == 0 && editor.selectedIDs.count == 2)
    precondition(editor.p.clips.map(\.length) == [clip.length + side * 12, other.length + side * 12])
  }
}
print("Passed multi-select edge hit tests, drag feedback and release on both sides.")

do {
  var a = Clip.annotation(.text, at: 13)
  a.x = 0.7
  a.y = 0.18
  a.headline = Headline()
  a.stages = StageMotion(entry: .pop, exit: .fade, loop: .float, delay: 9)
  var b = Clip.annotation(.rectangle, at: 18)
  b.x = 0.25
  b.y = 0.35
  let selection = [b.id,a.id]
  precondition(StageOrder.horizontal.sorted([a,b],selection:selection).first == b)
  precondition(StageOrder.vertical.sorted([a,b],selection:selection).first == a)
  precondition(StageOrder.custom.sorted([a,b],selection:selection).first == b)
  precondition(a.stagePose(18).alpha == 0 && a.stagePose(49).alpha == 1 && a.stagePose(a.end-1).alpha == 0)
  for edge in StageEdge.allCases {
    for length in [1,2,3,5,15,100] {
      let stage = StageMotion(entry: edge, exit: edge, loop: .push)
      for frame in 0..<length {
        let pose = stage.pose(age: frame,length: length)
        precondition(pose.scale > 0 && (0...1).contains(pose.alpha) && (0...1).contains(pose.reveal))
      }
    }
  }
  var project = Project()
  a.groupID = UUID()
  b.groupID = a.groupID
  project.clips = [a,b]
  let scene = SavedScene(name: "group",category: "test", project: project,selection:[a.id])
  let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  let store = SceneStore(folder: folder)
  defer { try? FileManager.default.removeItem(at: folder) }
  try store.save(scene)
  let restored = try store.list()[0].resolved()
  var next = Project()
  let first = try restored.paste(into: &next, at: 30)
  let second = try restored.paste(into: &next, at: 150)
  precondition(Set(first).isDisjoint(with: second) && next.clips.map(\.start) == [30,35,150,155])
  precondition(next.clips[0].groupID == next.clips[1].groupID && next.clips[0].groupID != next.clips[2].groupID)
  next.clips[0].text = "independent"
  precondition(next.clips[2].text == a.text && next.clips[2].stages == a.stages && next.clips[2].headline == a.headline)
  _ = try next.checked()
  let blank = quickFrame(project,active:[],at:14)
  let hidden = quickFrame(project,active:[a],at:14)
  func data(_ g: CGContext) -> Data { Data(bytes:g.data!,count:g.bytesPerRow*g.height) }
  precondition(data(blank) == data(hidden))
  for style in Headline.Finish.allCases {
    a.headline?.finish = style
    project.clips = [a]
    let output = quickFrame(project,active:[a],at:45)
    precondition(data(blank) != data(output))
  }
}
print("Passed stage timing, stagger ordering, scene persistence and independent copies, and all headline finishes.")

do {
  let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".SRT")
  defer { try? FileManager.default.removeItem(at: url) }
  try "1\n00:00:01,000 --> 00:00:02,000\n测试\nTest\n\n2\n00:00:03,000 --> 00:00:04,000\n结束\nEnd\n".write(to: url, atomically: true, encoding: .utf8)
  let original = try SRT.read(url)
  let moved = try SRT.read(url, at: 60)
  precondition(original.map(\.start) == [30, 90] && moved.map(\.start) == [90, 150])
  precondition(moved[0].captionTranslation == "Test" && moved[1].length == 30)
  precondition((try? SRT.read(url, at: maxFrames - 119)) == nil)
  let editor = Editor()
  editor.finishImport([], at: 60, subtitles: [.success(moved)])
  precondition(editor.p.clips == moved && editor.selected == moved[0].id)
  let video = Media(path: "/Drop fixture.mp4", frames: 120, video: true, audio: false)
  editor.finishImport([.success(video)], at: 0, subtitles: [.success(original)])
  precondition(editor.p.clips.map(\.start) == [90,150,0,30,90])
  editor.undo()
  precondition(editor.p.clips == moved && editor.p.assets.isEmpty)
}
print("Passed SRT offset, bilingual text, bounds, mixed video import and undo.")

do {
  precondition(TimelineWheel.pan(x: -30, y: 2, precise: true, shift: false, verticalOverflow: true) == 30)
  precondition(TimelineWheel.pan(x: 0, y: -12, precise: true, shift: false, verticalOverflow: true) == nil)
  precondition(TimelineWheel.pan(x: 0, y: -1, precise: false, shift: false, verticalOverflow: true) == 54)
  let z = TimelineWheel.zoomed(2, first: 120, x: 200, width: 800, total: 2400, factor: 2)
  precondition(z.zoom == 4 && z.first == 270)
  let fit = TimelineWheel.zoomed(z.zoom, first: z.first, x: 200, width: 800, total: 2400, factor: 0.1)
  precondition(fit.zoom == 1 && fit.first == 0)
}
print("Passed timeline wheel routing and cursor-centered zoom.")

do {
  let size = CGRect(x: 0, y: 0, width: 960, height: 540)
  let target = bitmap(960, 540)!
  target.setFillColor(ink("#000000"))
  target.fill(size)
  target.setFillColor(ink("#FFFFFF"))
  for x in [30, 480] { target.fill(CGRect(x: x-2, y: 268, width: 4, height: 4)) }
  let src = target.makeImage()!
  precondition(FootageLook.image(src, look: .bokeh, amount: 0) === src)
  func sample(_ edges: Bool, _ exporting: Bool) -> [UInt8] {
    let output = FootageLook.image(src, look: .bokeh, amount: 1, exportVideo: exporting, edgesOnly: edges)
    precondition(output.width == 960 && output.height == 540)
    target.draw(output, in: size)
    let row = target.data!.assumingMemoryBound(to: UInt8.self) + target.bytesPerRow * 270
    return [30, 480, 488, 959].map { row[$0*4] }
  }
  let full = sample(false, false), edge = sample(true, false)
  precondition(full[1] < 220 && full[2] > 0 && full[3] == 0)
  precondition(edge[0] < 220 && edge[1] >= 254 && edge[2] == 0)
  precondition(full == sample(false, true))
  let filter = ClipFilter(look: .bokeh, amount: 0.7, bokehEdgesOnly: true)
  let restored = try JSONDecoder().decode(ClipFilter.self, from: JSONEncoder().encode(filter))
  precondition(restored == filter)
}
print("Passed bokeh blur, edge focus, preview/export matching, zero strength and persistence.")

do {
  let canvas = CGSize(width: 960,height: 540)
  var clip = Clip(kind: .rectangle, start: 100, length: 900)
  clip.motionTiming = MotionTiming(first: 70,last: 670)
  clip.motion = .linearMove
  precondition(clip.pathProgress(at: 169) == 0 && clip.pathProgress(at: 770) == 1)
  precondition(clip.pathProgress(at: 470) == 0.5)
  precondition(clip.motionRange == 170..<771)
  for motion in [Motion.linearMove,.pushIn,.pullOut,.bounce,.shake,.audioPulse] {
    clip.motion = motion
    for loop in [true,false] {
      clip.motionContinuous = loop
      let part = clip.segment(365..<850,timedSource: false)
      let saved = try JSONDecoder().decode(Clip.self, from: JSONEncoder().encode(part))
      for f in 365..<850 {
        let a = clip.basePlacement(at: f,canvas: canvas,audioLevel: 0.6)
        let b = saved.basePlacement(at: f,canvas: canvas,audioLevel: 0.6)
        precondition(a.center == b.center && a.scaleX == b.scaleX && a.scaleY == b.scaleY)
      }
    }
  }
}
print("Passed custom motion ranges, long durations, trimming, looping and persistence.")

do {
  let editor = Editor()
  _ = NSApplication.shared
  var clip = Clip(kind:.rectangle,start:120,length:240)
  clip.motion = .bounce
  let id = clip.id
  editor.change { $0.clips = [clip] }
  editor.selectedIDs = [id]
  editor.pickPoint("start",within:120...358) { e, f in e.setMotionPoint([id],true,f,absolute:true) }
  let point = editor.timelinePoint!
  precondition(point.frame(150,left:100,per:3)==150)
  precondition(point.frame(10,left:100,per:3)==120 && point.frame(1000,left:100,per:3)==358)
  point.apply(editor,150)
  editor.setMotionPoint([id],false,260,absolute:true)
  precondition(editor.p.clips[0].motionRange == 150..<261)
  editor.pickClipEdge(editor.p.clips[0],end:true)
  editor.timelinePoint!.apply(editor,330)
  precondition(editor.p.clips[0].end == 330 && editor.p.clips[0].start == 120)
  editor.pickClipEdge(editor.p.clips[0],end:false)
  editor.timelinePoint!.apply(editor,80)
  precondition(editor.p.clips[0].start == 80 && editor.p.clips[0].length == 210)
  editor.pickMark(true)
  editor.timelinePoint!.apply(editor,100)
  editor.pickMark(false)
  editor.timelinePoint!.apply(editor,200)
  precondition(editor.timeSelection.range == 100..<200)
  editor.timelinePoint = nil
}
print("Passed timeline point picking, zoom, edges, motion and selection.")

do {
  let m = Media(path:"/missing/studio-video.mp4",frames:900,video:true,audio:false)
  let a = Clip(kind:.video,asset:m.id,start:10,length:150)
  let b = Clip(kind:.video,asset:m.id,start:20,length:90)
  var project = Project(assets:[m],clips:[a,b])
  try project.syncEnd([a.id,b.id],at:310)
  precondition(project.clips.map(\.end) == [310,310])
  precondition(project.clips.map(\.sourceLength) == [150,90])
  let saved = project
  do { try project.syncEnd([a.id,b.id],at:1000); preconditionFailure() } catch { precondition(saved == project) }
  let findings = ExportReview.scan(project,range:0..<310,waves:[:])
  precondition(findings.contains { $0.level == .error && $0.frame == 10 })
  let rect = Clip(kind:.rectangle,start:0,length:120)
  project = Project(clips:[rect])
  let scene = SceneStart(project:project,frame:10,selection:[])
  project.clips[0].x = 0.75
  project.clips[0].opacity = 0.5
  project.clips[0].color = "#FF0000"
  try scene.apply(to:&project,through:90)
  let animated = project.clips[0]
  precondition(animated.keyed(at:10).x == 0.5 && animated.keyed(at:90).x == 0.75)
  precondition(animated.keyed(at:50).opacity == 0.75 && animated.keyed(at:50).x == 0.625)
  let split = animated.segment(40..<81,timedSource:false)
  for f in 40..<81 { precondition(split.keyed(at:f).x == animated.keyed(at:f).x) }
  var track = KeyTracks()
  track.set(.zoom,0,100)
  track.set(.zoom,80,300)
  track.set(.focusX,0,100)
  project.camera = track
  let size = CGSize(width:640,height:360)
  let camera = project.cameraTransform(40,size:size,active:project.clips)
  precondition(camera.a == 2 && camera.tx == -640 && camera.ty == -180)
  let decoded = try JSONDecoder().decode(Project.self,from:JSONEncoder().encode(project.checked()))
  precondition(decoded == project)
  for curve in KeyCurve.allCases {
    precondition(curve.map(0,0,1)==0 && curve.map(1,0,1)==1)
  }
}
print("Passed scene transitions, keyframes, sync rollback, camera bounds and export review.")

do {
  let m = Media(path:"/missing/test.mov",frames:600,video:true,audio:false)
  let a = Clip(kind:.video,asset:m.id,start:0,length:180)
  let b = Clip(kind:.video,asset:m.id,start:10,length:120)
  var p = Project(assets:[m],clips:[a,b])
  p.markers = [TimelineMarker(frame:60), TimelineMarker(frame:140)]
  try p.syncSections([a.id,b.id],at:180)
  precondition(p.clips.map(\.end) == [60,140,180,60,140,180])
  precondition(p.clips.map(\.sourceIn) == [0,60,120,0,40,80])
  var art = Clip(kind:.rectangle,start:0,length:120)
  art.shapeAppearance = ShapeAppearance(fill:.solid)
  art.x = 0.25; art.y = 0.5; art.w = 0.1; art.h = 0.1; art.color = "#FF0000"
  var keys = KeyTracks()
  keys.set(.x,0,0); keys.set(.x,90,50)
  art.keys = keys
  var fixed = Clip(kind:.rectangle,start:0,length:120)
  fixed.shapeAppearance = ShapeAppearance(fill:.solid)
  fixed.x = 0.85; fixed.y = 0.5; fixed.w = 0.1; fixed.h = 0.1
  fixed.color = "#00FF00"; fixed.screenLock = true
  p = Project(clips:[art,fixed])
  var lens = KeyTracks()
  lens.follow = art.id; lens.set(.zoom,0,200)
  p.camera = lens
  for f in [0,45,90] {
    func pixels(_ preview: Bool) -> Data {
      let ctx = bitmap(640,360)!
      FramePainter(p,CGSize(width:640,height:360),preview:preview).paint(ctx,frame:f,active:p.clips) { _ in nil }
      return Data(bytes:ctx.data!,count:ctx.bytesPerRow*360)
    }
    let data = pixels(true)
    precondition(data == pixels(false))
    for x in [320,544] {
      let i = 4*(640*180+x)
      precondition(data[i..<(i+4)] != data[0..<4])
    }
  }
}
print("Passed marker sync, moving camera and pinned overlay pixel parity.")
