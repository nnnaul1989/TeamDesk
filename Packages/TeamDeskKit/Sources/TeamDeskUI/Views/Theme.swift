import AppKit
import SwiftUI

enum Theme {
    /// Nền nút chính, luôn đi với chữ trắng.
    static let brandFill = Color(red: 0.18, green: 0.40, blue: 0.28)
    /// Chữ và icon, sáng hơn ở Dark Mode để đủ tương phản.
    static let brand = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(red: 0.45, green: 0.78, blue: 0.58, alpha: 1)
            : NSColor(red: 0.18, green: 0.40, blue: 0.28, alpha: 1)
    })
    static let separator = Color(nsColor: .separatorColor)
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
        background(Color(nsColor: .textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.separator, lineWidth: 1))
    }
}

/// Binding cho hộp thoại đang mở khi `item` có giá trị; đóng hộp thoại thì xóa giá trị.
@MainActor func isPresent<T: Sendable>(_ item: Binding<T?>) -> Binding<Bool> {
    Binding { item.wrappedValue != nil } set: { if !$0 { item.wrappedValue = nil } }
}
