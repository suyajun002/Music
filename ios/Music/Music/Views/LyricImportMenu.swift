import SwiftUI
import UniformTypeIdentifiers

struct LyricImportMenu: ViewModifier {
    @EnvironmentObject private var player: MediaPlayer
    @State private var picking = false
    @State private var target: String?
    @State private var message: String?
    private var types: [UTType] {
        [.plainText] + ["lrc", "lrcx"].compactMap { UTType(filenameExtension: $0) }
    }

    func body(content: Content) -> some View {
        content.toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button("导入歌词") {
                    target = player.currentID
                    picking = true
                }
                .disabled(player.currentID == nil)
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: types) { result in
            guard let id = target, let url = try? result.get() else { return }
            Task {
                do {
                    let value = try await Task.detached(priority: .userInitiated) {
                        try LyricsSync.importLyrics(from: url, id: id)
                    }.value
                    if player.currentID == id { player.lyrics.useImported(value) }
                } catch {
                    message = "请选用不超过 1 MB、包含时间戳的 UTF-8 歌词文件（LRC 或明文 LRCX）。"
                }
            }
        }
        .alert("无法导入歌词", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("知道了") { message = nil }
        } message: { Text(message ?? "") }
    }
}
