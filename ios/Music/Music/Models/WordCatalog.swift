// 在本地匹配公开的 AMLL 元数据索引，不把标题、歌手或曲库上传给查询服务。
import Foundation

struct WordCatalog {
    private struct Record {
        let artists: [String]
        let file: String
    }
    private var records: [String: [Record]] = [:]

    static func key(_ text: String) -> String {
        let simple = text.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) ?? text
        return simple.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    init?(_ data: Data) {
        guard data.count <= 16_777_216 else { return nil }
        for row in data.split(separator: 10) {
            guard let json = try? JSONSerialization.jsonObject(with: Data(row)) as? [String: Any],
                  let file = json["rawLyricFile"] as? String,
                  file.range(of: #"^[a-zA-Z0-9_-]{1,120}\.ttml$"#, options: .regularExpression) != nil,
                  let pairs = json["metadata"] as? [[Any]] else { continue }
            var fields: [String: [String]] = [:]
            for pair in pairs where pair.count == 2 {
                if let name = pair[0] as? String, let values = pair[1] as? [String] {
                    fields[name] = values
                }
            }
            let artists = (fields["artists"] ?? []).map(Self.key).filter { !$0.isEmpty }
            guard !artists.isEmpty else { continue }
            for title in Set((fields["musicName"] ?? []).map(Self.key)) where !title.isEmpty {
                records[title, default: []].append(Record(artists: artists, file: file))
            }
        }
        if records.isEmpty { return nil }
    }

    func candidates(title: String, artist: String?, original: String) -> [String] {
        let name = Self.key(title)
        guard let rows = records[name] else { return [] }
        let singer = Self.key(artist ?? "")
        let full = Self.key(original)
        return rows.reversed().filter { entry in
            entry.artists.contains { a in
                if a == singer { return true }
                guard a.count >= 2, a != name else { return false }
                return singer.contains(a) || (a.count >= 3 && full.contains(a))
            }
        }.map(\.file)
    }

    // TTML 的最后一个字不一定是音频结尾。不能用尾奏长度当成前奏偏移。
    static func verified(_ candidate: Lyrics, duration: Double, reference: Lyrics?) -> Lyrics? {
        guard duration > 0, candidate.hasWords, let last = candidate.lines.last else { return nil }
        let end = last.time + (last.words?.last?.end ?? 0)
        var result = candidate
        var shift = 0.0
        if let ref = reference, ref.isSynced {
            let groups = Dictionary(grouping: ref.lines, by: { key($0.text) })
            var diffs: [Double] = []
            for line in candidate.lines {
                let k = key(line.text)
                if k.count >= 3, let hits = groups[k], hits.count == 1 {
                    diffs.append(hits[0].time - line.time)
                }
            }
            if diffs.count >= 3 {
                diffs.sort()
                let median = diffs[diffs.count / 2]
                guard abs(median) <= 3, diffs.filter({ abs($0 - median) <= 1.5 }).count * 3 >= diffs.count * 2 else { return nil }
                if let source = ref.sourceDuration, source > 0, duration - source > 8 {
                    shift = duration - source
                    guard shift <= 60 else { return nil }
                    result.sourceDuration = source
                }
            } else if let source = ref.sourceDuration, abs(source - duration) > 8 {
                return nil
            }
        }
        guard end + shift <= duration + 2, duration - end - shift <= 35 else { return nil }
        return result
    }
}
