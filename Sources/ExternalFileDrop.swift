import AppKit
import SwiftUI

struct TimelineFileDropTarget: Equatable {
  let bounds: CGRect
  let first: Double
  let pointsPerFrame: Double

  func frame(at point: CGPoint) -> Int? {
    guard bounds.contains(point), pointsPerFrame > 0 else { return nil }
    return Int(bound((first + (point.x - bounds.minX) / pointsPerFrame).rounded(), 0, Double(maxFrames - 1)))
  }

  func x(for frame: Int) -> Double {
    bound(bounds.minX + (Double(frame) - first) * pointsPerFrame, bounds.minX, bounds.maxX)
  }
}

struct TimelineFileDropKey: PreferenceKey {
  static var defaultValue: TimelineFileDropTarget? { nil }
  static func reduce(value: inout TimelineFileDropTarget?, nextValue: () -> TimelineFileDropTarget?) {
    if let target = nextValue() { value = target }
  }
}

final class ExternalFileDrop: ObservableObject {
  enum Destination: Equatable {
    case workspace
    case timeline(Int)
  }

  @Published private(set) var destination: Destination?
  var timeline: TimelineFileDropTarget?

  private static let filenames = NSPasteboard.PasteboardType("NSFilenamesPboardType")
  static let types: [NSPasteboard.PasteboardType] = [.fileURL, filenames]

  func show(at point: CGPoint?) {
    let next = point.map { point in
      timeline?.frame(at: point).map { Destination.timeline($0) } ?? .workspace
    }
    if destination != next { destination = next }
  }

  static func fileURLs(from pasteboard: NSPasteboard) -> [URL] {
    let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) ?? []
    let files = urls.compactMap { object -> URL? in
      guard let url = object as? URL, url.isFileURL else { return nil }
      return url
    }
    if !files.isEmpty { return files }
    let paths = pasteboard.propertyList(forType: filenames) as? [String] ?? []
    return paths.filter { $0.hasPrefix("/") }.map { URL(fileURLWithPath: $0) }
  }
}

struct FileDropHighlight: View {
  @ObservedObject var drop: ExternalFileDrop

  var body: some View {
    Group {
      switch drop.destination {
      case .timeline(let frame):
        if let timeline = drop.timeline {
          Path { line in
            let x = timeline.x(for: frame)
            line.move(to: CGPoint(x: x, y: timeline.bounds.minY))
            line.addLine(to: CGPoint(x: x, y: timeline.bounds.maxY))
          }.stroke(UI.mint, lineWidth: 2)
        }
      case .workspace:
        RoundedRectangle(cornerRadius: 7).strokeBorder(UI.accent, lineWidth: 3)
      case nil:
        EmptyView()
      }
    }.allowsHitTesting(false).accessibilityHidden(true)
  }
}
