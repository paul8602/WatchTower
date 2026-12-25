import SwiftUI

struct TabBarView: View {
    @Environment(\.palette) private var palette
    @Binding var selection: MetricTab

    var body: some View {
        HStack {
            ForEach(MetricTab.allCases) { tab in
                Button {
                    selection = tab
                } label: {
                    Image(systemName: tab.symbol)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(selection == tab ? palette.accent : palette.secondaryText)
                        .frame(maxWidth: .infinity)
                        .frame(height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(selection == tab ? palette.accent.opacity(0.14) : Color.clear)
                        )
                }
                .buttonStyle(.plain)
                .help(tab.title)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(selection == tab ? .isSelected : [])
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(palette.tabBar)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
