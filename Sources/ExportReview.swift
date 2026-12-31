import AVFoundation
import SwiftUI

struct ReviewFinding: Identifiable {
  enum Level: Int { case error, warning, note }
  let id = UUID()
  let frame: Int
  let message: String
  let level: Level
}

enum ExportReview {
  // Inspect only intersecting media and never run playback or change the project.
  static func scan(_ p: Project, range: Range<Int>, waves: [UUID:AudioWaveform],
                   cancelled: () -> Bool = { false }) -> [ReviewFinding] {
    var issues: [ReviewFinding] = []
    func note(_ frame: Int, _ text: String, _ level: ReviewFinding.Level = .warning) {
      issues.append(ReviewFinding(frame:max(range.lowerBound,frame),message:text,level:level))
    }
    let clips = p.clips.filter { range.overlaps($0.start..<$0.end) }.sorted { $0.start < $1.start }
    let media = p.mediaByID
    let ids = Set(p.clips.map(\.id))
    var captionEnd = 0, visualEnd = range.lowerBound
    var checked = Set<UUID>(), candidates = [Clip]()
    var hasSound = false, unchecked = false
    let canvas = p.canvas.size(540)
    func gap(_ end: Int) {
      if end-visualEnd >= 3 { note(visualEnd,L("画面轨空档") + " · " + tc(end-visualEnd),.note) }
    }
    for c in clips {
      if cancelled() { return [] }
      let start = max(range.lowerBound,c.start), end = min(range.upperBound,c.end)
      if c.kind != .audio && c.kind != .caption && !c.kind.isRegion {
        gap(start)
        visualEnd = max(visualEnd,end)
      }
      if let id = c.asset, let asset = media[id] {
        if checked.insert(id).inserted && asset.soundID == nil &&
           !FileManager.default.isReadableFile(atPath:asset.path) {
          note(start,L("无法读取素材") + " · " + asset.name,.error)
        }
        if c.kind == .video && !asset.isStill { candidates.append(c) }
        if asset.audio && c.volume > 0 {
          hasSound = true
          if let wave = waves[id] {
            var quiet: Int?
            var peak = 0.0
            for f in stride(from:start,to:end,by:fps) {
              let last = min(f+fps,end)
              let level = wave.peak(for:c,from:Double(f-c.start),to:Double(last-c.start))*c.volume
              peak = max(peak,level)
              if level < 0.004 { quiet = quiet ?? f } else { quiet = nil }
              if let quiet, last-quiet >= fps*4 {
                note(quiet,L("素材连续静音") + " · " + asset.name,.note)
                break
              }
            }
            if peak > 1.02 { note(start,L("音量可能削波") + " · " + asset.name) }
          } else { unchecked = true }
        }
      }
      if c.kind == .caption {
        if start < captionEnd { note(start,L("字幕时间重叠")) }
        captionEnd = max(captionEnd,end)
        if c.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty { note(start,L("空白字幕")) }
        if let translation = c.captionTranslation, !translation.isEmpty {
          let digits = { (s:String) in s.filter { $0.isNumber && $0.isASCII } }
          if digits(c.text) != digits(translation) { note(start,L("原文与译文的数字不同"),.note) }
        }
      }
      if c.kind == .text || c.kind == .caption {
        let f = (start+end-1)/2
        let object = CanvasObject(clip:c,frame:f,canvas:canvas,mediaSize:nil,style:p.captionStyle,
                                  camera:p.cameraTransform(f,size:canvas,active:p.camera?.follow == nil ? [] : clips))
        if !CGRect(origin:.zero,size:canvas).insetBy(dx:-1,dy:-1).contains(object.bounds) {
          note(f,L("文字边界超出画布"))
        }
      }
      if let from = c.from, !ids.contains(from) { note(start,L("转场缺少相邻素材")) }
      if (c.startEffect?.frames ?? 0)+(c.endEffect?.frames ?? 0) > c.length {
        note(start,L("首尾转场时长超过片段"))
      }
      if c.keys?.lanes.values.contains(where: { $0.contains(where: { $0.frame >= c.length }) }) == true {
        note(end-1,L("片段外仍有关键帧"),.note)
      }
    }
    gap(range.upperBound)
    if !hasSound { note(range.lowerBound,L("选区没有启用声音"),.note) }
    if unchecked { note(range.lowerBound,L("部分波形未就绪，未检查其音量"),.note) }
    if let id = p.camera?.follow, !ids.contains(id) { note(range.lowerBound,L("摄影机跟随目标已删除")) }
    // Bounded source sampling; a dark input can be intentional or covered by another layer.
    var previous = [UUID:(Int,[UInt8])]()
    let samples = min(12,candidates.count*3)
    for i in 0..<samples {
      if cancelled() { return [] }
      let c = candidates[i % candidates.count]
      guard let m = c.asset.flatMap({ media[$0] }), FileManager.default.isReadableFile(atPath:m.path) else { continue }
      let start = max(c.start,range.lowerBound), end = min(range.upperBound,c.end)
      let round = i/candidates.count
      let sample = start + (end-start)*[5,1,9][round]/10
      autoreleasepool {
        let generator = AVAssetImageGenerator(asset:AVURLAsset(url:URL(fileURLWithPath:m.path)))
        generator.maximumSize = CGSize(width:96,height:96)
        let time = CMTime(seconds:c.sourceFrame(at:sample)/Double(fps),preferredTimescale:600)
        generator.requestedTimeToleranceBefore = CMTime(seconds:0.2,preferredTimescale:600)
        generator.requestedTimeToleranceAfter = generator.requestedTimeToleranceBefore
        guard let image = try? generator.copyCGImage(at:time,actualTime:nil) else {
          note(sample,L("源视频抽帧失败") + " · " + m.name); return
        }
        if let gray = CGContext(data:nil,width:16,height:16,bitsPerComponent:8,bytesPerRow:16,
                                space:CGColorSpaceCreateDeviceGray(),bitmapInfo:0), let data = gray.data {
          gray.draw(image,in:CGRect(x:0,y:0,width:16,height:16))
          let pixels = UnsafeBufferPointer(start:data.assumingMemoryBound(to:UInt8.self),count:256)
          if pixels.allSatisfy({$0<8}) { note(sample,L("源视频抽样接近黑屏") + " · " + m.name,.note) }
          else if let old = previous[c.id], abs(old.0-sample) >= 4*fps, pixels.elementsEqual(old.1) {
            note(min(sample,old.0),L("间隔抽帧画面相同，请确认是否为静止画面") + " · " + m.name,.note)
          } else { previous[c.id] = (sample,Array(pixels)) }
        }
      }
    }
    return issues.sorted { $0.level == $1.level ? $0.frame < $1.frame : $0.level.rawValue < $1.level.rawValue }
  }
}

struct ExportReviewButton: View {
  @ObservedObject var options: ExportOptions
  let cancel: () -> Void
  @State private var showing = false
  var body: some View {
    Button {
      showing = true
    } label: {
      Label(options.reviewItems.map { L("质检提示") + " · " + String($0.count) } ?? L("质检中…"),
            systemImage:"checklist")
    }.buttonStyle(QuietButton()).popover(isPresented:$showing) {
      VStack(alignment:.leading,spacing:10) {
        Text(L("导出前检查")).font(.headline)
        Text(L("时间线检查与源视频抽样，点击提示返回时间轴。")).font(.caption).foregroundStyle(UI.muted)
        if let findings = options.reviewItems {
          if findings.isEmpty { Text(L("本次检查未发现异常")).foregroundStyle(UI.mint) }
          else {
            ScrollView {
              LazyVStack(alignment:.leading,spacing:5) {
                ForEach(findings) { issue in
                  Button {
                    options.reviewFrame = issue.frame
                    showing = false
                    DispatchQueue.main.async { cancel() }
                  } label: {
                    HStack {
                      Circle().fill(issue.level == .error ? UI.coral : issue.level == .warning ? Color.orange : UI.muted).frame(width:7,height:7)
                      Text(tc(issue.frame)).monospacedDigit().foregroundStyle(UI.mint)
                      Text(issue.message).lineLimit(2)
                      Spacer()
                    }.padding(7).background(UI.deep,in:RoundedRectangle(cornerRadius:7)).contentShape(Rectangle())
                  }.buttonStyle(.plain)
                }
              }
            }.frame(height:min(290,CGFloat(findings.count)*45))
          }
        } else { ProgressView().controlSize(.small) }
      }.padding().frame(width:370).preferredColorScheme(.dark)
    }
  }
}
