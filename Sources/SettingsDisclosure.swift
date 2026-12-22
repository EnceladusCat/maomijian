import SwiftUI

struct SettingsDisclosureStyle: DisclosureGroupStyle {
  func makeBody(configuration: Configuration) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      Button {
        configuration.isExpanded.toggle()
      } label: {
        HStack(spacing: 7) {
          Image(systemName: configuration.isExpanded ? "chevron.down" : "chevron.right")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(configuration.isExpanded ? UI.accent : UI.muted)
            .frame(width: 12)
            .accessibilityHidden(true)
          configuration.label
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
        .background(configuration.isExpanded ? UI.accent.opacity(0.10) : UI.deep.opacity(0.40),
                    in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityValue(configuration.isExpanded ? L("已展开") : L("已折叠"))
      if configuration.isExpanded { configuration.content }
    }
  }
}
