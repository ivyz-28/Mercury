import SwiftUI

// Liquid Glass (macOS 26 / iOS 26). Older systems get the closest plain style, since the app still runs on macOS 14.

/// The animation, or none when Reduce Motion is on (System Settings → Accessibility → Display).
func motion(_ animation: Animation) -> Animation? {
    #if os(macOS)
    NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : animation
    #else
    UIAccessibility.isReduceMotionEnabled ? nil : animation
    #endif
}

extension View {
    /// Capsule glass button that reacts to presses; bordered on older systems.
    @ViewBuilder func glassButton(prominent: Bool = false) -> some View {
        if #available(macOS 26, iOS 26, *) {
            if prominent { self.buttonStyle(.glassProminent) } else { self.buttonStyle(.glass) }
        } else {
            if prominent { self.buttonStyle(.borderedProminent) } else { self.buttonStyle(.bordered) }
        }
    }

    /// Round glass icon button (star, applied, hide, submitted); borderless on older systems.
    @ViewBuilder func glassIconButton() -> some View {
        if #available(macOS 26, iOS 26, *) {
            self.buttonStyle(.glass).buttonBorderShape(.circle)
        } else {
            self.buttonStyle(.borderless)
        }
    }
}

/// Segmented control whose selected pill is a piece of glass that slides to the tapped option.
/// The pill is one view moved by offset (equal-width segments), so it slides anywhere, including inside Forms.
struct GlassTabBar<Value: Hashable>: View {
    struct Option: Identifiable {
        let value: Value
        let title: String
        var icon: String? = nil
        var id: Value { value }
    }

    let options: [Option]
    @Binding var selection: Value
    /// Where the pill is drawn. Kept here and animated before `selection` is written, because a write to an
    /// @AppStorage binding lands outside the animation (that's why the Appearance pill used to jump).
    @State private var pillAt: Value?

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options) { option in
                let selected = option.value == (pillAt ?? selection)
                Button {
                    withAnimation(motion(.bouncy(duration: 0.4, extraBounce: 0.12))) { pillAt = option.value }
                    selection = option.value   // outside, or the whole list below animates too: hundreds of rows
                } label: {
                    HStack(spacing: 5) {
                        if let icon = option.icon { Image(systemName: icon) }
                        Text(option.title).lineLimit(1)
                    }
                    .font(.callout.weight(selected ? .semibold : .regular))
                    .foregroundStyle(selected ? .primary : .secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .background {
            GeometryReader { geo in
                let width = geo.size.width / CGFloat(max(options.count, 1))
                let index = CGFloat(options.firstIndex { $0.value == (pillAt ?? selection) } ?? 0)
                selectedPill.frame(width: width).offset(x: width * index)
            }
        }
        .padding(3)
        .background { track }
        .onChange(of: selection) { _, new in   // changed from elsewhere: follow it
            if new != pillAt { withAnimation(motion(.bouncy(duration: 0.4))) { pillAt = new } }
        }
    }

    @ViewBuilder private var selectedPill: some View {
        if #available(macOS 26, iOS 26, *) {
            Capsule().fill(.clear)
                .glassEffect(.regular.tint(.accentColor.opacity(0.35)).interactive(), in: .capsule)
        } else {
            Capsule().fill(Color.accentColor.opacity(0.25))
        }
    }

    @ViewBuilder private var track: some View {
        if #available(macOS 26, iOS 26, *) {
            Capsule().fill(.clear).glassEffect(.regular, in: .capsule)
        } else {
            Capsule().fill(.quaternary)
        }
    }
}
