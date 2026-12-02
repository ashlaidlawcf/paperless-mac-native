import SwiftUI

extension View {
    /// A text field on a glass capsule instead of the standard bordered box.
    func glassField() -> some View {
        textFieldStyle(.plain)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .glassEffect(.regular.interactive(), in: .capsule)
    }
}
