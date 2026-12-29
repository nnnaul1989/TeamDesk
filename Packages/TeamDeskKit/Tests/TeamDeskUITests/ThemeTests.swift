import AppKit
import SwiftUI
import Testing
@testable import TeamDeskUI

@MainActor @Suite struct ThemeTests {
    private typealias RGB = [Double]

    private func rgb(_ color: Color, _ appearance: NSAppearance.Name) throws -> RGB {
        var resolved: NSColor?
        try #require(NSAppearance(named: appearance)).performAsCurrentDrawingAppearance {
            resolved = NSColor(color).usingColorSpace(.sRGB)
        }
        let color = try #require(resolved)
        return [color.redComponent, color.greenComponent, color.blueComponent].map(Double.init)
    }

    /// Công thức tương phản của WCAG.
    private func contrast(_ a: RGB, _ b: RGB) -> Double {
        func luminance(_ color: RGB) -> Double {
            let linear = color.map { $0 <= 0.03928 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
        }
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
    func textColorsAreReadable(appearance: NSAppearance.Name) throws {
        let texts = [("brand", Theme.brand), ("circuit", Theme.circuit), ("success", Theme.success), ("warning", Theme.warning), ("error", Theme.error)]
        for (name, text) in texts {
            let foreground = try rgb(text, appearance)
            for surface in [Theme.background, Theme.sidebar, Theme.panelFill] {
                let plain = try rgb(surface, appearance)
                // Chữ cũng hay nằm trên nền pha 12% của chính màu đó.
                let tinted = zip(plain, foreground).map { $0 * 0.88 + $1 * 0.12 }
                #expect(contrast(foreground, plain) >= 4.5, "\(name)")
                #expect(contrast(foreground, tinted) >= 4.5, "\(name) trên nền pha")
            }
        }
        #expect(contrast(try rgb(Theme.brandFill, appearance), [1, 1, 1]) >= 4.5)
    }
}
