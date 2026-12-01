import SwiftUI

extension View {
    /// On iPad (and a wide window), keeps a screen's content to a comfortable
    /// reading width, centered, instead of stretching buttons edge to edge.
    /// On iPhone the screen is narrower than this, so nothing changes.
    func readableWidth(_ max: CGFloat = 680) -> some View {
        frame(maxWidth: max).frame(maxWidth: .infinity)
    }
}
