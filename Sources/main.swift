import AppKit
import SwiftUI

@MainActor
final class Delegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSDraggingDestination,
  NSMenuItemValidation, NSMenuDelegate {
  let e = Editor()
  private let fileDrop = ExternalFileDrop()
  var window: NSWindow!, monitor: Any?
  var deferredURL: URL?
  private var recentMenu: NSMenu?
  private lazy var screenRecorder = ScreenRecorder(saved: { [weak self] url in
    guard let self else { return }
    self.e.importURLs([url])
    self.e.status = L("录屏已保存至 \(url.lastPathComponent)")
  }, failed: { [weak self] error in self?.e.error = error })
  func applicationDidFinishLaunching(_ notification: Notification) {
    let view = Workspace(e: e, recordScreen: recordScreen, fileDrop: fileDrop)
    window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 1190, height: 770),
      styleMask: [.titled, .resizable, .closable, .miniaturizable], backing: .buffered, defer: false
    )
    window.title = AppLanguage.appName
    e.workspaceWindow = window
    window.minSize = NSSize(width: 880, height: 640)
    window.appearance = NSAppearance(named: .darkAqua)
    window.contentView = NSHostingView(rootView: view)
    window.delegate = self
    window.registerForDraggedTypes(ExternalFileDrop.types)
    window.isReleasedWhenClosed = false
    window.center()
    window.setFrameAutosaveName("FramecutWorkspace")
    menus()
    DispatchQueue.global(qos: .utility).async { try? MediaScratch.shared.cleanAbandoned() }
    #if FRAME_BENCH
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { PlaybackProbe.launch(self.e) }
      window.orderBack(nil)
    #elseif INTERACTION_BENCH
      window.orderBack(nil)
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
        InteractionProbe(self.e, self.window).start()
      }
    #else
      window.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
      if e.offerRecovery() { deferredURL = nil }
    #endif
    if let u = deferredURL {
      e.open(u)
      deferredURL = nil
    }
    monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      guard let self, self.window.isKeyWindow, NSApp.modalWindow == nil,
        self.window.attachedSheet == nil, self.textEditor == nil,
        event.modifierFlags.intersection([.command, .option, .control]).isEmpty
      else { return event }
      switch event.keyCode {
      case 53:
        if self.e.framing { self.e.framing = false; return nil }
        if self.e.timelinePoint != nil { self.e.timelinePoint = nil; return nil }
        if self.e.timelineMarquee.cancel() || self.e.libraryMarquee.cancel() { return nil }
        if self.e.backgroundColorPick != nil {
          self.e.cancelBackgroundColorPick()
          return nil
        }
        if self.e.pathDrawingID != nil {
          self.e.cancelPathDrawing()
          return nil
        }
        if self.e.cropID != nil {
          self.e.cropID = nil
          return nil
        }
        if self.e.regionTool != nil { self.e.regionTool = nil }
        else { self.e.clearSelection() }
      case 115: self.e.navigate(to: 0)
      case 119: self.e.navigate(to: self.e.timelineDuration)
      case 125, 126:
        guard !self.e.libraryFocus, !event.modifierFlags.contains(.shift) else { return event }
        self.e.jump(forward: event.keyCode == 125)
      case 49:
        guard !event.modifierFlags.contains(.shift), self.window.attachedSheet == nil else { return event }
        if !event.isARepeat { self.togglePlayback() }
      case 51, 117:
        if self.e.libraryFocus && self.e.toolTab == .media { return event }
        if event.modifierFlags.contains(.shift) { self.e.ripple() } else { self.e.remove() }
      case 123:
        self.e.navigate(to: self.e.transport.frame - (event.modifierFlags.contains(.shift) ? 30 : 1))
      case 124:
        self.e.navigate(to: self.e.transport.frame + (event.modifierFlags.contains(.shift) ? 30 : 1))
      default: return event
      }
      return nil
    }
  }
  func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }
  func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
    guard let point = fileDropPoint(sender) else {
      fileDrop.show(at: nil)
      return []
    }
    fileDrop.show(at: point)
    return .copy
  }
  func draggingExited(_ sender: NSDraggingInfo?) { fileDrop.show(at: nil) }
  func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
    fileDropPoint(sender) != nil
  }
  func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    fileDrop.show(at: nil)
    guard let point = fileDropPoint(sender) else { return false }
    let urls = ExternalFileDrop.fileURLs(from: sender.draggingPasteboard)
    guard let first = urls.first else {
      e.error = L("无法读取拖入的文件。")
      return false
    }
    if urls.count == 1, first.pathExtension.lowercased() == "framecut" {
      e.open(first)
    } else {
      e.importURLs(urls, at: fileDrop.timeline?.frame(at: point))
    }
    return true
  }
  private func fileDropPoint(_ sender: NSDraggingInfo) -> CGPoint? {
    guard window.attachedSheet == nil, NSApp.modalWindow == nil,
      sender.draggingSourceOperationMask.contains(.copy),
      let content = window.contentView else { return nil }
    let point = content.convert(sender.draggingLocation, from: nil)
    guard content.bounds.contains(point) else { return nil }
    return CGPoint(x: point.x - content.bounds.minX,
      y: content.isFlipped ? point.y - content.bounds.minY : content.bounds.maxY - point.y)
  }
  func application(_ application: NSApplication, open urls: [URL]) {
    guard let u = urls.first else { return }
    if window == nil { deferredURL = u } else { e.open(u) }
  }
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    if screenRecorder.isCapturing {
      e.error = L("请先停止录屏并等待文件保存。")
      return .terminateCancel
    }
    return e.mayLeave() ? .terminateNow : .terminateCancel
  }
  func applicationWillTerminate(_ notification: Notification) {
    e.automaticCaptions.cancel()
    e.captionVoiceover.reset()
    e.cancelVocalSeparation()
    e.imageEnhancement.cancel()
    MediaScratch.shared.close()
  }
  func windowShouldClose(_ sender: NSWindow) -> Bool {
    NSApp.terminate(nil)
    return false
  }
  func menus() {
    let bar = NSMenu()
    NSApp.mainMenu = bar
    func menu(_ name: String) -> NSMenu {
      let item = NSMenuItem()
      bar.addItem(item)
      let m = NSMenu(title: name)
      item.submenu = m
      return m
    }
    func add(
      _ m: NSMenu, _ name: String, _ s: Selector, _ key: String = "", shift: Bool = false,
      target: AnyObject? = nil
    ) {
      let item = NSMenuItem(title: name, action: s, keyEquivalent: key)
      item.target = target
      item.keyEquivalentModifierMask = shift ? [.command, .shift] : [.command]
      m.addItem(item)
    }
    let app = menu(AppLanguage.appName)
    add(app, L("关于毛咪剪"), #selector(NSApplication.orderFrontStandardAboutPanel(_:)))
    add(app, L("缓存管理…"), #selector(cachePanel), target: self)
    let language = NSMenu(title: L("语言"))
    for choice in AppLanguage.allCases {
      let item = NSMenuItem(title: choice.menuTitle, action: #selector(changeLanguage(_:)), keyEquivalent: "")
      item.target = self
      item.representedObject = choice.rawValue
      item.state = choice == AppLanguage.current ? .on : .off
      language.addItem(item)
    }
    let languageMenu = NSMenuItem(title: L("语言"), action: nil, keyEquivalent: "")
    languageMenu.submenu = language
    app.addItem(languageMenu)
    app.addItem(.separator())
    add(app, L("隐藏毛咪剪"), #selector(NSApplication.hide(_:)), "h")
    add(app, L("退出毛咪剪"), #selector(NSApplication.terminate(_:)), "q")
    let file = menu(L("文件"))
    add(file, L("新建工程"), #selector(newFile), "n", target: self)
    add(file, L("打开工程…"), #selector(openFile), "o", target: self)
    let recent = NSMenu(title: L("最近使用"))
    recent.delegate = self
    recentMenu = recent
    let recentItem = NSMenuItem(title: recent.title, action: nil, keyEquivalent: "")
    recentItem.submenu = recent
    file.addItem(recentItem)
    menuNeedsUpdate(recent)
    add(file, L("保存"), #selector(saveFile), "s", target: self)
    add(file, L("另存为…"), #selector(saveAs), "s", shift: true, target: self)
    file.addItem(.separator())
    add(file, L("导入图片和音视频…"), #selector(media), "i", target: self)
    add(file, L("录制屏幕…"), #selector(recordScreen), "r", shift: true, target: self)
    add(file, L("暂停或继续录屏"), #selector(pauseScreenRecording), target: self)
    add(file, L("停止录屏"), #selector(stopScreenRecording), target: self)
    add(file, L("导入 SRT…"), #selector(subIn), target: self)
    file.addItem(.separator())
    add(file, L("导出 MP4…"), #selector(render), "e", target: self)
    add(file, L("导出当前帧（PNG）…"), #selector(frameOut), target: self)
    add(file, L("仅导出音频（M4A）…"), #selector(audioOut), target: self)
    add(file, L("仅导出字幕（SRT）…"), #selector(subOut), target: self)
    add(file, L("导出音频和字幕…"), #selector(audioAndSubtitleOut), target: self)
    let edit = menu(L("编辑"))
    add(edit, L("撤销"), #selector(undoEdit), "z", target: self)
    add(edit, L("重做"), #selector(redoEdit), "z", shift: true, target: self)
    edit.addItem(.separator())
    add(edit, L("剪切"), #selector(cutSelection(_:)), "x", target: self)
    add(edit, L("复制"), #selector(copySelection(_:)), "c", target: self)
    add(edit, L("粘贴"), #selector(pasteSelection(_:)), "v", target: self)
    add(edit, L("全选"), #selector(selectItems), "a", target: self)
    edit.addItem(.separator())
    add(edit, L("播放 / 暂停（空格）"), #selector(togglePlayback), target: self)
    add(edit, L("在播放头分割"), #selector(split), "b", target: self)
    add(edit, L("批量切割…"), #selector(batchCut), "b", shift: true, target: self)
    add(edit, L("编组"), #selector(groupClips), "g", target: self)
    add(edit, L("取消编组"), #selector(ungroupClips), "g", shift: true, target: self)
    configureTimelineMenu(menu(L("时间线")))
    let win = menu(L("窗口"))
    add(win, L("最小化"), #selector(NSWindow.performMiniaturize(_:)), "m")
    add(win, L("缩放"), #selector(NSWindow.performZoom(_:)))
    NSApp.windowsMenu = win
  }
  func menuNeedsUpdate(_ menu: NSMenu) {
    guard menu === recentMenu else { return }
    menu.removeAllItems()
    if e.recentProjects.urls.isEmpty {
      let empty = NSMenuItem(title: L("暂无最近使用的工程"), action: nil, keyEquivalent: "")
      empty.isEnabled = false
      menu.addItem(empty)
      return
    }
    for url in e.recentProjects.urls {
      let item = NSMenuItem(
        title: e.recentProjects.title(for: url), action: #selector(openRecent(_:)), keyEquivalent: "")
      item.target = self
      item.representedObject = url
      item.toolTip = url.path
      menu.addItem(item)
    }
    menu.addItem(.separator())
    let clear = NSMenuItem(title: L("清除列表"), action: #selector(clearRecent), keyEquivalent: "")
    clear.target = self
    menu.addItem(clear)
  }
  @objc private func openRecent(_ item: NSMenuItem) {
    if let url = item.representedObject as? URL { e.open(url) }
  }
  @objc private func clearRecent() { e.recentProjects.clear() }
  @objc func newFile() { e.new() }
  @objc func openFile() { e.open() }
  @objc func saveFile() { e.save() }
  @objc func saveAs() { e.save(as: true) }
  @objc func media() { e.importPanel() }
  @objc func recordScreen() { screenRecorder.open(from: window) }
  @objc func pauseScreenRecording() { screenRecorder.togglePause() }
  @objc func stopScreenRecording() { screenRecorder.stopRecording() }
  @objc func subIn() { e.subtitleImport() }
  @objc func subOut() { e.subtitleExport() }
  @objc func audioOut() { e.audioExport() }
  @objc func audioAndSubtitleOut() { e.audioAndSubtitleExport() }
  @objc func render() { e.export() }
  @objc func frameOut() { e.exportFrame() }
  @objc func changeLanguage(_ item: NSMenuItem) {
    guard let value = item.representedObject as? String, let choice = AppLanguage(rawValue: value),
      choice != AppLanguage.current, window.attachedSheet == nil else { return }
    let wasReady = e.status == L("就绪")
    choice.select()
    if wasReady { e.status = L("就绪") }
    window.title = AppLanguage.appName
    window.contentView = NSHostingView(rootView: Workspace(e: e, recordScreen: recordScreen, fileDrop: fileDrop))
    menus()
  }
  @objc func cachePanel() {
    guard window.attachedSheet == nil else { return }
    let sheet = NSPanel(
      contentRect: NSRect(x: 0, y: 0, width: 360, height: 164),
      styleMask: [.titled], backing: .buffered, defer: false)
    sheet.title = L("缓存管理")
    sheet.appearance = NSAppearance(named: .darkAqua)
    sheet.contentView = NSHostingView(rootView: CachePanel { [weak self, weak sheet] in
      if let sheet { self?.window.endSheet(sheet) }
    })
    window.beginSheet(sheet) { _ in sheet.contentView = nil }
  }
  private struct TimelineCommand {
    let enabled: (Editor) -> Bool
    let perform: (Editor) -> Void
  }

  private func configureTimelineMenu(_ menu: NSMenu) {
    typealias Flags = NSEvent.ModifierFlags
    var section = menu
    func item(_ title: String, _ key: String = "", _ flags: Flags = .command,
              when enabled: @escaping (Editor) -> Bool = { _ in true },
              _ perform: @escaping (Editor) -> Void) {
      let entry = NSMenuItem(title: title, action: #selector(runTimelineCommand(_:)), keyEquivalent: key)
      entry.target = self
      entry.keyEquivalentModifierMask = flags
      entry.representedObject = TimelineCommand(enabled: enabled, perform: perform)
      section.addItem(entry)
    }
    let hasClips: (Editor) -> Bool = { !$0.libraryFocus && !$0.selectedIDs.isEmpty }
    let hasSelection: (Editor) -> Bool = { $0.canCopyClips }
    item(L("在播放头分割"), "t") { $0.split() }
    item(L("分割所有轨道"), "t", [.command, .shift]) { $0.splitAtPlayhead(all: true) }
    item(L("修剪开头至播放头"), "[", .option, when: hasClips) { $0.trimToPlayhead(start: true) }
    item(L("修剪结尾至播放头"), "]", .option, when: hasClips) { $0.trimToPlayhead(start: false) }
    item(L("片段左移一帧"), "\u{f702}", when: hasClips) { $0.nudgeClips(-1) }
    item(L("片段右移一帧"), "\u{f703}", when: hasClips) { $0.nudgeClips(1) }
    item(L("创建副本"), "d", when: hasClips) { $0.duplicateClips() }
    item(L("复制属性"), "c", [.command, .option], when: hasClips) {
      if let id = $0.selected { $0.copyProperties(from: id) }
    }
    item(L("粘贴属性"), "v", [.command, .option], when: { hasClips($0) && $0.hasCopiedProperties }) { $0.pasteProperties() }
    menu.addItem(.separator())
    item(L("设置入点"), "i", []) { $0.markTime(start: true) }
    item(L("设置出点"), "o", []) { $0.markTime(start: false) }
    item(L("选取片段所在时段"), when: hasClips) { $0.selectClipTime() }
    item(L("选择播放头之后的片段"), "a", [.command, .option]) { $0.selectFollowing() }
    item(L("取消选择"), "a", [.command, .shift]) { $0.clearSelection() }
    item(L("删除并合拢所有轨道"), "\u{8}", when: hasSelection) { $0.ripple() }
    item(L("合拢当前空档")) { $0.closeGaps(all: false) }
    item(L("合拢所有空档")) { $0.closeGaps(all: true) }
    menu.addItem(.separator())
    item(L("添加或移除标记"), "m", []) { $0.toggleMarker() }
    item(L("上一标记"), ",", [.control, .shift]) { $0.jump(forward: false, markersOnly: true) }
    item(L("下一标记"), ".", [.control, .shift]) { $0.jump(forward: true, markersOnly: true) }
    item(L("上一剪辑点"), ",", .control) { $0.jump(forward: false) }
    item(L("下一剪辑点"), ".", .control) { $0.jump(forward: true) }
    item(L("跳转到时间"), "j") { $0.goToTime() }
    menu.addItem(.separator())
    let canvas = NSMenuItem(title: L("画布对齐与微调"), action: nil, keyEquivalent: "")
    section = NSMenu(title: canvas.title)
    menu.addItem(canvas)
    canvas.submenu = section
    item(L("画布居中"), when: hasClips) { $0.adjustCanvas(.center) }
    item(L("水平居中"), when: hasClips) { $0.adjustCanvas(.centerX) }
    item(L("垂直居中"), when: hasClips) { $0.adjustCanvas(.centerY) }
    let directions: [(String, String, Double, Double)] = [
      (L("画面左移"), "\u{f702}", -1, 0), (L("画面右移"), "\u{f703}", 1, 0),
      (L("画面上移"), "\u{f700}", 0, -1), (L("画面下移"), "\u{f701}", 0, 1)
    ]
    for (name, key, dx, dy) in directions {
      for step in [1.0, 10.0] {
        let flags: Flags = step == 1 ? .option : [.option, .shift]
        item(name + " \(Int(step)) px", key, flags, when: hasClips) {
          $0.adjustCanvas(.nudge(CGSize(width: dx * step, height: dy * step)))
        }
      }
    }
    menu.addItem(.separator())
    section = menu
    item(L("切换吸附"), "s", [.option, .command]) { $0.snapping.toggle() }
    item(L("放大时间线"), "=") { $0.zoomRequest.send(.closer) }
    item(L("缩小时间线"), "-") { $0.zoomRequest.send(.wider) }
    item(L("适应整个工程"), "0") { $0.zoomRequest.send(.fit) }
    item(L("放大至选区"), "9", when: hasSelection) { $0.zoomRequest.send(.selection) }
  }
  private var timelineActive: Bool {
    window.isKeyWindow && window.attachedSheet == nil && NSApp.modalWindow == nil && textEditor == nil
  }
  @objc private func runTimelineCommand(_ item: NSMenuItem) {
    guard timelineActive, let command = item.representedObject as? TimelineCommand,
          command.enabled(e), NSApp.currentEvent?.type != .keyDown || NSApp.currentEvent?.isARepeat != true
    else { return }
    command.perform(e)
  }
  @objc func undoEdit() {
    if let textEditor { textEditor.undoManager?.undo() }
    else if timelineActive { e.undo() }
  }
  @objc func redoEdit() {
    if let textEditor { textEditor.undoManager?.redo() }
    else if timelineActive { e.redo() }
  }
  @objc func togglePlayback() { e.play() }
  private var textEditor: NSText? { NSApp.keyWindow?.firstResponder as? NSText }
  @objc func cutSelection(_ sender: Any?) {
    if let textEditor { textEditor.cut(sender) }
    else if window.isKeyWindow { e.cutClips() }
  }
  @objc func copySelection(_ sender: Any?) {
    if let textEditor { textEditor.copy(sender) }
    else if window.isKeyWindow { e.copyClips() }
  }
  @objc func pasteSelection(_ sender: Any?) {
    if let textEditor { textEditor.paste(sender) }
    else if window.isKeyWindow { e.pasteClips() }
  }
  func validateMenuItem(_ item: NSMenuItem) -> Bool {
    switch item.action {
    case #selector(runTimelineCommand(_:)):
      guard timelineActive, let command = item.representedObject as? TimelineCommand else { return false }
      return command.enabled(e)
    case #selector(split), #selector(batchCut), #selector(groupClips), #selector(ungroupClips):
      return timelineActive
    case #selector(undoEdit): return textEditor?.undoManager?.canUndo ?? timelineActive
    case #selector(redoEdit): return textEditor?.undoManager?.canRedo ?? timelineActive
    case #selector(pauseScreenRecording), #selector(stopScreenRecording): return screenRecorder.canPause
    case #selector(togglePlayback): return window.isKeyWindow && window.attachedSheet == nil && e.p.duration > 0
    case #selector(render), #selector(frameOut): return e.progress == nil && e.p.duration > 0
    case #selector(audioOut): return e.progress == nil && e.canExportAudio
    case #selector(subOut): return e.progress == nil && e.canExportSubtitles
    case #selector(audioAndSubtitleOut): return e.progress == nil && e.canExportAudio && e.canExportSubtitles
    case #selector(cutSelection(_:)):
      if let textEditor { return textEditor.isEditable && textEditor.selectedRange.length > 0 }
      return window.isKeyWindow && e.canCopyClips
    case #selector(copySelection(_:)):
      if let textEditor { return textEditor.selectedRange.length > 0 }
      return window.isKeyWindow && e.canCopyClips
    case #selector(pasteSelection(_:)):
      if let textEditor { return textEditor.isEditable && NSPasteboard.general.string(forType: .string) != nil }
      return window.isKeyWindow && e.canPasteClips
    default: return true
    }
  }
  @objc func selectItems() {
    if let text = NSApp.keyWindow?.firstResponder as? NSTextView {
      text.selectAll(nil)
    } else {
      e.selectAllItems()
    }
  }
  @objc func split() { e.split() }
  @objc func batchCut() { e.batchCut() }
  @objc func groupClips() { e.groupSelection() }
  @objc func ungroupClips() { e.ungroupSelection() }
}
do {
  let args = CommandLine.arguments
  if args.count == 2, args[1] == ExportEstimate.argument {
    try ExportEstimate.runWorker()
    exit(0)
  }
  if args.count >= 4, args[1] == "--render" {
    let project = try Project.read(from: URL(fileURLWithPath: args[2]))
    let resolution = args.count > 4 ? Int(args[4]) ?? 1080 : 1080
    guard [360, 540, 720, 1080].contains(resolution) else {
      throw EditError.message(L("分辨率应为 360、540、720 或 1080。"))
    }
    try ExportJob().run(project, to: URL(fileURLWithPath: args[3]), short: resolution) { _ in }
    MediaScratch.shared.close()
    exit(0)
  }
  if args.count == 3, args[1] == "--check" {
    let p = try Project.read(from: URL(fileURLWithPath: args[2]))
    let result = try buildComposition(p, short: 540)
    print(
      "frames=\(p.duration) instructions=\(result.video.instructions.count) tracks=\(result.asset.tracks.count)"
    )
    MediaScratch.shared.close()
    exit(0)
  }
  MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = Delegate()
    app.setActivationPolicy(.regular)
    app.delegate = delegate
    app.run()
  }
} catch {
  MediaScratch.shared.close()
  FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
  exit(1)
}
