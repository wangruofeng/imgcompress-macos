import AppKit
import SwiftUI

extension View {
    func pointingHandOnHover() -> some View {
        modifier(PointingHandOnHover())
    }
}

private struct PointingHandOnHover: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovering = false

    func body(content: Content) -> some View {
        content
            .onHover { hovering in
                isHovering = hovering
                updateCursor()
            }
            .onChange(of: isEnabled) {
                if isHovering { updateCursor() }
            }
            .onDisappear {
                if isHovering {
                    isHovering = false
                    NSCursor.arrow.set()
                }
            }
    }

    private func updateCursor() {
        (isHovering && isEnabled ? NSCursor.pointingHand : NSCursor.arrow).set()
    }
}
