import AppKit
import SwiftUI

enum Theme {
    static let background = adaptive(light: (0.91, 0.95, 0.96), dark: (0.035, 0.065, 0.085))
    static let sidebar = adaptive(light: (0.86, 0.92, 0.93), dark: (0.055, 0.095, 0.12))
    static let panelFill = adaptive(light: (0.97, 0.985, 0.985), dark: (0.075, 0.12, 0.145))
    static let separator = adaptive(light: (0.36, 0.60, 0.61), dark: (0.12, 0.38, 0.40))

    /// Nền nút chính, luôn đi với chữ trắng.
    static let brandFill = Color(red: 0.04, green: 0.40, blue: 0.39)

    // Màu cho chữ và icon: đậm ở chế độ sáng, sáng ở chế độ tối.
    // Phải đạt tương phản 4,5:1 trên các nền ở trên, xem `ThemeTests`.
    static let circuit = adaptive(light: (0.0, 0.40, 0.39), dark: (0.10, 0.82, 0.78))
    static let brand = adaptive(light: (0.0, 0.40, 0.39), dark: (0.18, 0.88, 0.81))
    static let success = adaptive(light: (0.04, 0.40, 0.24), dark: (0.20, 0.82, 0.58))
    static let warning = adaptive(light: (0.51, 0.28, 0.0), dark: (1.0, 0.68, 0.20))
    static let error = adaptive(light: (0.68, 0.07, 0.13), dark: (1.0, 0.32, 0.36))

    private typealias RGB = (red: CGFloat, green: CGFloat, blue: CGFloat)

    private static func adaptive(light: RGB, dark: RGB) -> Color {
        let lightColor = NSColor(srgbRed: light.red, green: light.green, blue: light.blue, alpha: 1)
        let darkColor = NSColor(srgbRed: dark.red, green: dark.green, blue: dark.blue, alpha: 1)
        return Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? darkColor : lightColor
        })
    }
}

struct SectionLabel: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.caption2.weight(.bold)).tracking(1.2).foregroundStyle(.secondary)
    }
}

extension View {
    func panel() -> some View {
        background(Theme.panelFill)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.separator.opacity(0.72), lineWidth: 1))
    }
}

/// Binding cho hộp thoại đang mở khi `item` có giá trị; đóng hộp thoại thì xóa giá trị.
@MainActor func isPresent<T: Sendable>(_ item: Binding<T?>) -> Binding<Bool> {
    Binding { item.wrappedValue != nil } set: { if !$0 { item.wrappedValue = nil } }
}
