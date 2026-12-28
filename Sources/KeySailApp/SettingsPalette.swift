import AppKit
import SwiftUI

/// Three semantic surfaces. Dark mode deliberately keeps the window darker
/// than its content cards; light mode retains native readable contrast.
enum SettingsPalette {
    static let canvas = adaptive(dark: (32, 32, 33), light: (240, 240, 242))
    static let sidebar = adaptive(dark: (35, 35, 36), light: (234, 234, 236))
    static let surface = adaptive(dark: (48, 48, 50), light: (252, 252, 253))

    private static func adaptive(dark: (Double, Double, Double), light: (Double, Double, Double)) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: rgb.0 / 255, green: rgb.1 / 255, blue: rgb.2 / 255, alpha: 1)
        })
    }
}
