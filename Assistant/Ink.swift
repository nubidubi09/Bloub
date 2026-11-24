import SwiftUI

/// Bloub's ink icons: filled shapes with cut-out details, drawn in the text colour. They are the SVGs from
/// design/icons/svg/ink (32 pt grid), kept as vector template images in Assets.xcassets/Ink. The notch keeps SF Symbols.
struct InkIcon: View {
    let name: String
    var size: CGFloat = 18

    init(_ name: String, size: CGFloat = 18) {
        self.name = name
        self.size = size
    }

    var body: some View {
        Image("ink-\(name)")
            .renderingMode(.template)
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .accessibilityHidden(true) // the button or label around it carries the words
    }
}

extension Label where Title == Text, Icon == InkIcon {
    /// A label with an ink icon, like `Label("Memory", systemImage: …)`.
    init(_ title: String, ink: String, size: CGFloat = 18) {
        self.init { Text(title) } icon: { InkIcon(ink, size: size) }
    }
}
