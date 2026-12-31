import SwiftUI

final class ExportOptions: ObservableObject {
  @Published var findings: [ReviewFinding]?
  private var sourceBytes: Int64?
  var reviewItems: [ReviewFinding]? {
    guard var items = findings else { return nil }
    if let bytes = sourceBytes, bytes > 0, let estimate = sampledBytes ?? preliminaryBytes,
       estimate > 10_000_000, estimate/3 > bytes {
      items.append(ReviewFinding(frame:span?.lowerBound ?? 0,message:L("预计体积超过源视频三倍，请核对码率"),level:.note))
    }
    return items
  }
  var reviewFrame: Int?
  private let review = Progress(totalUnitCount:1)
  func startReview(waves:[UUID:AudioWaveform]) {
    let snapshot = project, token = review
    let range = span ?? 0..<project.duration
    DispatchQueue.global(qos:.utility).async { [weak self] in
      let issues = ExportReview.scan(snapshot,range:range,waves:waves) { token.isCancelled }
      let videos = snapshot.clips.filter { $0.kind == .video && range.overlaps($0.start..<$0.end) }
      let bytes: Int64? = videos.count == 1 ? snapshot.asset(videos[0].asset).flatMap { asset in
        guard !asset.isStill, let attr = try? FileManager.default.attributesOfItem(atPath:asset.path) else { return nil }
        return (attr[.size] as? NSNumber)?.int64Value
      } : nil
      DispatchQueue.main.async {
        if !token.isCancelled { self?.sourceBytes = bytes; self?.findings = issues }
      }
    }
  }
  func stopReview() { review.cancel() }

  @Published var settings: ExportSettings {
    didSet {
      if oldValue != settings {
        cancelSample()
        sampledBytes = estimates.first { $0.settings == settings }?.bytes
        sampleError = false
        if sampledBytes == nil { scheduleSample() }
      }
    }
  }
  @Published private(set) var sampledBytes: Int64?
  @Published private(set) var sampling = false
  @Published private(set) var sampleError = false
  private static let queue = DispatchQueue(label: "export.size", qos: .utility)
  private var pending: DispatchWorkItem?
  private var job: ExportEstimate?
  // The project and range are immutable for the lifetime of this sheet.
  private var estimates: [(settings: ExportSettings, bytes: Int64)] = []
  let project: Project
  let coverage: ExportCoverage
  let span: Range<Int>?
  var preliminaryBytes: Int64? {
    guard !settings.screenCompression, coverage.gaps.isEmpty else { return nil }
    return settings.estimatedBytes(for: project, span: span)
  }
  init(settings: ExportSettings, project: Project, span: Range<Int>? = nil) {
    self.span = span
    self.settings = settings
    self.project = project
    coverage = ExportCoverage(project, span: span)
    scheduleSample()
  }

  deinit { review.cancel(); job?.cancel() }

  private func scheduleSample() {
    let work = DispatchWorkItem { [weak self] in self?.sample() }
    pending = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
  }
  func cancelSample() {
    pending?.cancel()
    pending = nil
    job?.cancel()
    job = nil
    if sampling { sampling = false }
  }

  private func sample() {
    pending?.cancel()
    pending = nil
    let task = ExportEstimate()
    job = task
    sampling = true
    sampleError = false
    let project = project, span = span
    let settings = settings
    Self.queue.async { [weak self] in
      let result = Result { try task.measure(project, settings: settings, span: span) }
      DispatchQueue.main.async {
        guard let self, self.job === task else { return }
        self.job = nil
        self.sampling = false
        switch result {
        case .success(let bytes):
          if self.estimates.count == 8 { self.estimates.removeFirst() }
          self.estimates.append((settings, bytes))
          self.sampledBytes = bytes
        case .failure: self.sampleError = true
        }
      }
    }
  }
}
struct ExportSettingsView: View {
  @ObservedObject var options: ExportOptions
  let cancel: () -> Void
  let proceed: () -> Void
  var body: some View {
    let settings = options.settings
    let project = options.project
    let bitrateEstimate = options.preliminaryBytes
    let estimated = options.sampledBytes ?? bitrateEstimate
    let displayed = estimated.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
    VStack(alignment: .leading, spacing: 9) {
      HStack {
        Text(options.span == nil ? L("导出 MP4") : L("导出选区 MP4")).font(.headline)
        Spacer()
        Text(L("导出时长")).foregroundStyle(UI.muted)
        Text(tc(options.coverage.duration)).monospacedDigit().help(L("分:秒:帧"))
      }.padding(.bottom, 5)
      HStack(spacing: 14) {
        Picker(
          L("分辨率"),
          selection: Binding(
            get: { settings.short },
            set: {
              options.settings.short = $0
              options.settings.customMbps = nil
            })
        ) {
          ForEach([720, 1080], id: \.self) { Text(String($0) + "p").tag($0) }
        }.fixedSize()
        Picker(
          L("编码"),
          selection: Binding(
            get: { settings.codec },
            set: {
              var updated = settings
              updated.codec = $0
              updated.customMbps = nil
              if !ExportQuality.available(for: $0).contains(updated.quality) {
                updated.quality = .balanced
              }
              options.settings = updated
            })
        ) {
          ForEach(ExportCodec.allCases, id: \.self) { Text(LKey($0.rawValue)).tag($0) }
        }.fixedSize()
        Spacer(minLength: 0)
      }
      VStack(alignment: .leading, spacing: 5) {
        SectionName(name: L("压缩档位"))
        PanelSegments(
          title: L("压缩档位"), options: ExportQuality.available(for: settings.codec),
          selection: Binding(
            get: { settings.quality },
            set: {
              options.settings.quality = $0
              options.settings.customMbps = nil
            }),
          tint: UI.buttonTint
        ) { LKey($0.rawValue) }
      }
      if settings.screenCompression {
        Text(L("适合文档、表格和软件演示。高动态画面可能比均衡档更大。"))
          .font(.caption).foregroundStyle(UI.muted)
      } else {
        NumberRow(
          label: L("目标视频码率"), value: settings.videoMbps(canvas: project.canvas),
          range: ExportSettings.bitrateRange, unit: "Mbps", precision: 1
        ) {
          options.settings.customMbps = $0
        }
      }
      Divider()
      HStack {
        Text(options.sampledBytes != nil ? L("抽样预计大小") : (bitrateEstimate == nil ? L("预计文件大小") : L("按码率粗估")))
        Spacer()
        if options.sampling { ProgressView().controlSize(.small) }
        Text(displayed ?? L("待抽样"))
          .font(.system(size: 16, weight: .semibold, design: .monospaced))
          .foregroundStyle(UI.accent).accessibilityLabel(L("预计大小"))
          .accessibilityValue(displayed ?? L("待抽样"))
      }
      Text(estimateNote(settings: settings))
        .font(.caption).foregroundStyle(UI.muted).fixedSize(horizontal: false, vertical: true)
      Divider().padding(.top, 3)
      HStack {
        ExportReviewButton(options:options,cancel:cancel)
        Spacer()
        Button(L("取消"), action: cancel).buttonStyle(QuietButton()).keyboardShortcut(.cancelAction)
        Button(L("选择保存位置…"), action: proceed).buttonStyle(PrimaryButton())
          .keyboardShortcut(.defaultAction)
      }
    }.padding(16).frame(width: 466).background(UI.panel)
      .foregroundStyle(.white).preferredColorScheme(.dark)
  }

  private func estimateNote(settings: ExportSettings) -> String {
    if let gap = options.coverage.longestGap {
      let offset = options.span?.lowerBound ?? 0
      if options.sampleError { return L("无法完成抽样，请重试或切换压缩档位。") }
      if gap.upperBound < options.coverage.duration {
        return L("画面空档 \(tc(gap.lowerBound + offset)) – \(tc(gap.upperBound + offset))，之后还有片段。")
      }
      return L("从 \(tc(gap.lowerBound + offset)) 到结尾只有画布背景。")
    }
    if options.sampleError {
      return settings.screenCompression ? L("无法完成抽样，请重试或切换压缩档位。") : L("无法完成抽样，当前显示码率估算。")
    }
    if options.sampledBytes == nil {
      return settings.screenCompression
        ? L("有损压缩。抽样可比较本档与其他档位的预计大小。")
        : L("按目标码率估算。简单画面通常更小，抽样可纳入画面复杂度。")
    }
    return options.coverage.duration <= settings.fullSampleLimit
      ? L("这次试编码覆盖了整段。")
      : L("根据分段试编码估算，实际大小随画面变化。")
  }
}
