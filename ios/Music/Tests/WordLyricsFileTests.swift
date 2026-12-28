// 独立测试使用虚构歌词和本地响应，不访问音乐服务。
import Foundation

@main
struct WordLyricsFileTests {
    static func main() async throws {
        let document = """
        version: "1.0"
        lines:
          - text: 测试
            start_ms: 1000
            end_ms: 3000
            words:
              - text: 测
                start_ms: 1000
              - text: 试
                start_ms: 1350
                end_ms: 2750
          - text: 段落
            start_ms: 4000
        """
        let parsed = WordLyricsFile.parse(document, duration: 10)!
        precondition(parsed.lines[0].words?.first?.end == 0.35)
        precondition(parsed.lines[0].words?.last?.end == 1.75)
        precondition(parsed.forPlayback().lines[0] == parsed.lines[0])
        precondition(parsed.forPlayback().lines[1].estimated == true)
        precondition(WordLyricsFile.parse(document.replacingOccurrences(of: "1350", with: "500"), duration: 10) == nil)
        precondition(WordLyricsFile.parse("lines: null", duration: 10) == nil)
        let base = Lyrics.parse(synced: "[00:01]测试\n[00:04]段落", plain: nil, sourceDuration: 10)!
        func candidate(_ name: String, _ artist: String, _ seconds: Double, _ text: String) -> Lyrics? {
            let row = LyricsProvider.Row(trackName: name, artistName: artist, duration: seconds,
                                         instrumental: false, plainLyrics: nil, syncedLyrics: nil, lyricsfile: text)
            return LyricsProvider.preferredWords([row], matching: base, duration: 17, title: "甲 / 乙", artist: "樣本")
        }
        precondition(candidate("样本", "甲, 乙", 10, document) == parsed)
        precondition(candidate("样本", "甲", 10, document) == nil)
        precondition(candidate("样本", "甲, 乙", 17, document) == nil)
        precondition(candidate("样本", "甲, 乙", 10, document.replacingOccurrences(of: "段落", with: "其他")) == nil)
        precondition(candidate("样本", "甲, 乙", 10, "bad: [") == nil)
        let credits = Lyrics.parse(synced: "[00:00]署名\n[00:01]测试\n[00:04]测试\n[00:07]测试", plain: nil)!
        let repeated = (1...3).map { index -> String in
            let ms = (index * 3 - 2) * 1000
            return """
              - start_ms: \(ms)
                words:
                  - {text: 测, start_ms: \(ms)}
                  - {text: 试, start_ms: \(ms + 300), end_ms: \(ms + 600)}
            """
        }.joined(separator: "\n")
        let row = LyricsProvider.Row(trackName: "样本", artistName: "甲", duration: 10,
                                     instrumental: false, plainLyrics: nil, syncedLyrics: nil,
                                     lyricsfile: "lines:\n" + repeated)
        let merged = LyricsProvider.preferredWords([row], matching: credits, duration: 10,
                                                  title: "样本", artist: "甲")
        precondition(merged?.lines.first?.text == "署名" && merged?.lines.last?.time == 7)
        precondition(merged?.lines.filter({ $0.words != nil }).count == 3)
        print("逐词时间、缺失结束时间、混合回退、歌手与歌名颠倒、错版、损坏响应测试通过")
    }
}
