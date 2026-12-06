import SwiftUI

enum SnapdexTheme {
    // PRD Brand Palette
    static let spaceGrayTop = Color(red: 0x1C / 255.0, green: 0x1C / 255.0, blue: 0x1E / 255.0)
    static let spaceGrayBottom = Color(red: 0x2C / 255.0, green: 0x2C / 255.0, blue: 0x2E / 255.0)
    static let electricCyan = Color(red: 0x00 / 255.0, green: 0xE5 / 255.0, blue: 0xFF / 255.0)
    static let amberOrange = Color(red: 0xFF / 255.0, green: 0x9F / 255.0, blue: 0x0A / 255.0)

    static let backgroundGradient = LinearGradient(
        colors: [spaceGrayTop, spaceGrayBottom],
        startPoint: .top,
        endPoint: .bottom
    )

    static func finderTagColor(for index: Int?) -> Color {
        switch index {
        case 1: return .gray
        case 2: return .green
        case 3: return .purple
        case 4: return .blue
        case 5: return .yellow
        case 6: return .red
        case 7: return .orange
        default: return electricCyan
        }
    }
}
