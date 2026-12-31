import SwiftUI

struct SavedScene: Codable, Identifiable {
  let id: UUID
  var name: String
  let category: String
  let payload: TimelineClipboard

  init(name: String, category: String, project: Project, selection: [UUID]) {
    id = UUID()
    self.name = name
    self.category = category
    payload = TimelineClipboard(project: project, selection: selection)
  }
  func resolved(replacements: [UUID:Media] = [:]) throws -> TimelineClipboard {
    var copy = payload
    for i in copy.assets.indices {
      let asset = copy.assets[i]
      if var replacement = replacements[asset.id] {
        let needed = copy.clips.filter { $0.asset == asset.id }.map { $0.requiredSourceEnd }.max() ?? 0
        guard replacement.isStill == asset.isStill, replacement.video == asset.video,
              !asset.audio || replacement.audio, replacement.isStill || Double(replacement.frames)+1e-8 >= needed else {
          throw EditError.message(L("替代素材需要包含原有轨道，且时长要覆盖所有剪辑。"))
        }
        replacement.id = asset.id
        copy.assets[i] = replacement
      }
      if let sound = copy.assets[i].soundID, let url = BuiltInSound(rawValue: sound)?.url {
        copy.assets[i].path = url.path
      }
      guard FileManager.default.isReadableFile(atPath: copy.assets[i].path) else {
        throw EditError.message(L("找不到模板素材") + " · " + asset.path)
      }
    }
    // A relink on an inserted scene must not change another instance.
    let ids = Dictionary(copy.assets.map { ($0.id, UUID()) }, uniquingKeysWith: { first, _ in first })
    for i in copy.assets.indices { copy.assets[i].id = ids[copy.assets[i].id]! }
    for i in copy.clips.indices {
      if let id = copy.clips[i].asset { copy.clips[i].asset = ids[id] }
    }
    return copy
  }
}

struct SceneStore {
  var folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("MaoMiJian/Scenes", isDirectory: true)
  func url(_ id: UUID) -> URL { folder.appendingPathComponent(id.uuidString + ".json") }
  func save(_ scene: SavedScene) throws {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try JSONEncoder().encode(scene).write(to: url(scene.id), options: .atomic)
  }
  func list() throws -> [SavedScene] {
    guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
    return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
      .filter { $0.pathExtension == "json" }.compactMap { file -> SavedScene? in
        guard let scene = try? JSONDecoder().decode(SavedScene.self, from: Data(contentsOf: file)),
              scene.id.uuidString == file.deletingPathExtension().lastPathComponent else { return nil }
        return scene
      }.sorted { ($0.category,$0.name) < ($1.category,$1.name) }
  }
}

struct SceneShelf: View {
  let editor: Editor
  @State private var scenes = [SavedScene]()
  @State private var name = ""
  @State private var category = ""
  @State private var customizing: SavedScene?
  @State private var remove: SavedScene?
  @State private var expanded = false
  private let store = SceneStore()
  private func perform(_ action: () throws -> Void) {
    do { try action() } catch { editor.error = error.localizedDescription }
  }
  private func refresh() {
    Task {
      do { scenes = try await Task.detached(priority: .utility) { try SceneStore().list() }.value }
      catch { editor.error = error.localizedDescription }
    }
  }
  var body: some View {
    DisclosureGroup(isExpanded: $expanded) {
      VStack(alignment: .leading, spacing: 6) {
        TextField(L("模板名称"), text: $name)
        TextField(L("分类（可选）"), text: $category)
        Button(L("保存所选片段")) {
          perform {
            let scene = SavedScene(name: name.trimmingCharacters(in: .whitespacesAndNewlines), category: category,
                                   project: editor.p, selection: editor.selectedIDs)
            guard !scene.payload.clips.isEmpty else { return }
            try store.save(scene)
            refresh()
            name = ""
          }
        }.buttonStyle(QuietButton()).disabled(editor.selectedIDs.isEmpty || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        Text(L("引用本机原文件。点击模板插入播放头位置。")).font(.caption).foregroundStyle(UI.muted)
        ForEach(Set(scenes.map(\.category)).sorted(), id: \.self) { group in
          if !group.isEmpty { SectionName(name: group) }
          ForEach(scenes.filter { $0.category == group }) { scene in
            HStack {
              Button {
                perform { editor.paste(try scene.resolved(), at: editor.transport.frame) }
              } label: {
                HStack {
                  Image(systemName: "square.stack.3d.up.fill").foregroundStyle(UI.mint)
                  Text(scene.name).lineLimit(1)
                  Spacer()
                  Text(String(scene.payload.clips.count)).foregroundStyle(UI.muted)
                }.contentShape(Rectangle())
              }.buttonStyle(QuietButton())
              if !scene.payload.assets.isEmpty {
                Button { customizing = scene } label: { Image(systemName: "arrow.triangle.2.circlepath") }
                  .help(L("替换素材后插入")).buttonStyle(.plain)
              }
              Button { remove = scene } label: { Image(systemName: "trash") }.buttonStyle(.plain)
            }
          }
        }
      }.padding(.vertical, 6)
    } label: { Label(L("场景模板"), systemImage: "square.stack.3d.up").foregroundStyle(UI.mint) }
    .onChange(of: expanded) { _, value in if value { refresh() } }
    .sheet(item: $customizing) { scene in
      SceneSubstitution(editor: editor, scene: scene)
    }
    .alert(L("删除场景模板？"), isPresented: Binding(get: { remove != nil }, set: { if !$0 { remove = nil } }), presenting: remove) { scene in
      Button(L("删除"), role: .destructive) {
        perform { try FileManager.default.removeItem(at: store.url(scene.id)); scenes.removeAll { $0.id == scene.id } }
      }
      Button(L("取消"), role: .cancel) {}
    } message: { scene in Text(scene.name) }
  }
}

private struct SceneSubstitution: View {
  let editor: Editor
  let scene: SavedScene
  @State private var choices = [UUID:Media]()
  @State private var error = ""
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(scene.name).font(.headline)
      ScrollView {
        VStack(alignment: .leading) {
          ForEach(scene.payload.assets) { asset in
            Text(asset.name).lineLimit(1)
            let items = editor.p.assets.filter { $0.video == asset.video && $0.isStill == asset.isStill }
            MenuField(title: asset.name, choices: [L("保留原素材")] + items.map(\.name),
                      selectedIndex: choices[asset.id].flatMap { v in items.firstIndex(of: v).map { $0+1 } } ?? 0) { i in
              choices[asset.id] = i == 0 ? nil : items[i-1]
            }.frame(height: 24)
          }
        }
      }.frame(height: 230)
      if !error.isEmpty { Text(error).foregroundStyle(.orange) }
      HStack {
        Spacer()
        Button(L("取消")) { dismiss() }
        Button(L("插入场景")) {
          do {
            let payload = try scene.resolved(replacements: choices)
            editor.paste(payload, at: editor.transport.frame)
            dismiss()
          } catch { self.error = error.localizedDescription }
        }.keyboardShortcut(.defaultAction)
      }
    }.padding(20).frame(width: 420)
  }
}
