import SwiftUI

extension Color {
    static let musicRose = Color(red: 1, green: 0.72, blue: 0.79)
    static let musicInk = Color(red: 0.085, green: 0.075, blue: 0.095)
    static let musicPanel = Color(red: 0.145, green: 0.13, blue: 0.16)
}

extension View {
    func listeningSurface() -> some View {
        scrollContentBackground(.hidden)
            .background(LinearGradient(colors: [.musicPanel, .musicInk],
                                       startPoint: .top, endPoint: .bottom).ignoresSafeArea())
            .tint(.musicRose)
            .preferredColorScheme(.dark)
    }
}
