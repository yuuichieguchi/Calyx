import SwiftUI

struct SidebarModeChipsView: View {
    @Binding var sidebarMode: SidebarMode

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.controlActiveState) private var controlActiveState
    @Namespace private var togglePillNS

    private struct Chip {
        let mode: SidebarMode
        let title: String
        let systemImage: String
    }

    private static let chips: [Chip] = [
        Chip(mode: .tabs, title: "Tabs", systemImage: "rectangle.stack"),
        Chip(mode: .changes, title: "Changes", systemImage: "arrow.triangle.branch"),
        Chip(mode: .agents, title: "Agents", systemImage: "sparkles"),
    ]

    private var selectedTitle: String {
        switch sidebarMode {
        case .tabs: return "Tabs"
        case .changes: return "Changes"
        case .agents: return "Agents"
        }
    }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Self.chips, id: \.title) { chip in
                chipButton(chip)
            }
        }
        .opacity(GlassTheme.isInactiveWindowChrome(controlActiveState) ? 0.5 : 1.0)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sidebar mode")
        .accessibilityValue(selectedTitle)
        .accessibilityIdentifier(AccessibilityID.Git.modeToggle)
    }

    @ViewBuilder
    private func chipButton(_ chip: Chip) -> some View {
        let button = Button {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                sidebarMode = chip.mode
            }
        } label: {
            Image(systemName: chip.systemImage)
                .font(.system(size: WindowHeaderLayout.pillFontSize, weight: .medium))
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity)
                .frame(height: WindowHeaderLayout.pillHeight)
                .background {
                    if sidebarMode == chip.mode {
                        Color.clear
                            .overlay { togglePill }
                            .matchedGeometryEffect(id: "togglePill", in: togglePillNS)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(chip.title)
        .accessibilityLabel(chip.title)
        .accessibilityAddTraits(sidebarMode == chip.mode ? [.isSelected] : [])

        if chip.mode == .agents {
            button.accessibilityIdentifier(AccessibilityID.Sidebar.agentModeButton)
        } else {
            button
        }
    }

    @ViewBuilder
    private var togglePill: some View {
        if reduceTransparency {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.gray.opacity(0.18))
        } else {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(0.08))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(GlassTheme.selectedPillEdge, lineWidth: 1)
                }
        }
    }
}
