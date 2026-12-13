import SwiftUI

enum Theme {
    /// #090D16
    static let background = Color(red: 9 / 255, green: 13 / 255, blue: 22 / 255)
    static let card = Color(red: 20 / 255, green: 27 / 255, blue: 42 / 255)
    static let accent = Color(red: 34 / 255, green: 211 / 255, blue: 238 / 255)
    static let danger = Color(red: 248 / 255, green: 113 / 255, blue: 113 / 255)
    static let warning = Color(red: 251 / 255, green: 191 / 255, blue: 36 / 255)
    static let muted = Color(white: 0.58)
}

extension View {
    func cardStyle() -> some View {
        self
            .padding(14)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}
