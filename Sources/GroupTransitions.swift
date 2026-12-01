import Foundation

struct GroupTransitionEdges {
  private var destinations: [EdgeTarget: EdgeTarget] = [:]
  private var opposingEdges: [EdgeTarget: Clip] = [:]
  private var ranges: [EdgeTarget: Range<Int>] = [:]

  func range(of clip: Clip, at side: ClipEnd) -> Range<Int>? {
    ranges[EdgeTarget(clipID: clip.id, end: side)] ?? clip.transitionRange(at: side)
  }

  func opposite(of edge: EdgeTarget) -> Clip? { opposingEdges[edge] }

  init(_ clips: [Clip]) {
    let groups = Dictionary(grouping: clips.filter {
      $0.groupID != nil && $0.kind.supportsTransitions && $0.length >= 2
    }, by: \.groupID)
    for members in groups.values where members.count > 1 {
      guard let head = TransitionTarget.groupEdge(for: .head, members: members),
        let tail = TransitionTarget.groupEdge(for: .tail, members: members),
        let first = members.first(where: { $0.id == head.clipID }),
        let last = members.first(where: { $0.id == tail.clipID })
      else { continue }
      opposingEdges[head] = last
      opposingEdges[tail] = first
      if head.clipID != tail.clipID,
        let entry = first.transitionRange(at: .head), let exit = last.transitionRange(at: .tail),
        entry.upperBound > exit.lowerBound
      {
        let length = last.end - first.start
        let preferred = first.start + Int(
          (Double(length) * Double(entry.count) / Double(entry.count + exit.count)).rounded())
        let cut = bound(preferred, max(exit.lowerBound, first.start + 2), min(entry.upperBound, last.end - 2))
        ranges[head] = first.start..<cut
        ranges[tail] = cut..<last.end
      }
      for anchor in [head, tail] {
        let side = anchor.end
        for clip in members where clip.effect(at: side) == nil {
          destinations[EdgeTarget(clipID: clip.id, end: side)] = anchor
        }
      }
    }
  }

  func placementTargets(_ targets: [TransitionTarget]) -> [TransitionTarget] {
    var seen = Set<TransitionTarget>()
    return targets.map { target in
      if case .edge(let edge) = target, let placement = destinations[edge] {
        return .edge(placement)
      }
      return target
    }.filter { seen.insert($0).inserted }
  }
}

struct GroupTransitionMembers {
  private struct Boundary: Hashable {
    let group: UUID
    let frame: Int
  }

  private var heads: [Boundary: [Clip]] = [:]
  private var tails: [Boundary: [Clip]] = [:]

  init(_ clips: [Clip]) {
    for clip in clips where clip.kind != .audio && clip.kind != .caption {
      guard let group = clip.groupID else { continue }
      heads[Boundary(group: group, frame: clip.start), default: []].append(clip)
      tails[Boundary(group: group, frame: clip.end), default: []].append(clip)
    }
  }

  func starting(with clip: Clip, at cut: Int) -> [Clip] {
    guard let group = clip.groupID else { return [] }
    return heads[Boundary(group: group, frame: cut)] ?? []
  }

  func ending(with clip: Clip, at cut: Int) -> [Clip] {
    guard let group = clip.groupID else { return [] }
    return tails[Boundary(group: group, frame: cut)] ?? []
  }
}

extension Clip {
  func sharesTransitionEdge(with anchor: Clip, side: ClipEnd) -> Bool {
    guard let groupID, groupID == anchor.groupID, kind != .audio, kind != .caption else { return false }
    return side == .head ? start >= anchor.start : end <= anchor.end
  }
}
