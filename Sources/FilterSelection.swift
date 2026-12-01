import Foundation

/// Match repeated effects by their occurrence within each clip's own stack.
struct FilterSlot: Hashable {
  let look: FootageFilter
  let occurrence: Int

  static func ordered(in filters: [ClipFilter]) -> [Self] {
    var counts: [FootageFilter: Int] = [:]
    return filters.map { filter in
      let occurrence = counts[filter.look, default: 0]
      counts[filter.look] = occurrence + 1
      return Self(look: filter.look, occurrence: occurrence)
    }
  }

  func index(in filters: [ClipFilter]) -> Int? {
    var remaining = occurrence
    for (index, filter) in filters.enumerated() where filter.look == look {
      if remaining == 0 { return index }
      remaining -= 1
    }
    return nil
  }
}

struct FilterSelection {
  let slots: [FilterSlot]
  let values: [FilterSlot: [ClipFilter]]
  let canReorder: Bool

  init(_ clips: [Clip]) {
    var slots = [FilterSlot]()
    var values: [FilterSlot: [ClipFilter]] = [:]
    var firstOrder: [FilterSlot]?
    var canReorder = true
    for clip in clips {
      let filters = clip.filters
      let order = FilterSlot.ordered(in: filters)
      if let firstOrder { canReorder = canReorder && order == firstOrder }
      else { firstOrder = order }
      for (slot, filter) in zip(order, filters) {
        if values[slot] == nil { slots.append(slot) }
        values[slot, default: []].append(filter)
      }
    }
    self.slots = slots
    self.values = values
    self.canReorder = canReorder
  }
}
