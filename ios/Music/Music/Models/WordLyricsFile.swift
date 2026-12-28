// 只消费现成的词时间。毫秒时间基于整首歌，渲染层使用行内相对秒数。
import Foundation
import Yams

struct WordLyricsFile: Decodable {
    struct Cue: Decodable {
        let text: String
        let start_ms: Int
        let end_ms: Int?
    }
    struct Line: Decodable {
        let text: String?
        let start_ms: Int
        let end_ms: Int?
        let words: [Cue]?
    }
    let lines: [Line]

    static func parse(_ body: String, duration: Double) -> Lyrics? {
        guard duration > 0, duration < 86400, body.utf8.count <= 1_048_576,
              let doc = try? YAMLDecoder().decode(Self.self, from: body),
              (1...4000).contains(doc.lines.count) else { return nil }
        let limit = Int(duration * 1000) + 1000
        var output = [LyricLine]()
        for (i, line) in doc.lines.enumerated() {
            let start = line.start_ms
            let next = i + 1 < doc.lines.count ? doc.lines[i+1].start_ms : limit
            guard start >= 0, start <= next, next <= limit else { return nil }
            let cues = line.words ?? []
            guard cues.count <= 1024 else { return nil }
            let text = cues.isEmpty ? (line.text ?? "") : cues.map(\.text).joined()
            guard text.utf8.count <= 8192 else { return nil }
            let words = cues.enumerated().compactMap { j, cue -> LyricWord? in
                let boundary = j + 1 < cues.count ? cues[j+1].start_ms : min(line.end_ms ?? next, next)
                guard cue.start_ms >= start, cue.start_ms < boundary, boundary <= limit else { return nil }
                let end = min(cue.end_ms ?? boundary, boundary)
                guard end > cue.start_ms, !cue.text.isEmpty else { return nil }
                return LyricWord(text: cue.text, start: Double(cue.start_ms - start) / 1000,
                                 end: Double(end - start) / 1000)
            }
            let valid = !words.isEmpty && words.count == cues.count
            output.append(LyricLine(id: i, time: Double(start) / 1000, text: text,
                                    words: valid ? words : nil))
        }
        guard output.contains(where: { ($0.words?.count ?? 0) > 1 }) else { return nil }
        return Lyrics(lines: output, isSynced: true, sourceDuration: duration)
    }
}
