// 文本 TTML 的主唱时间轴。忽略翻译、音译和背景声，避免它们被串到主唱行。
import Foundation

final class TimedText: NSObject, XMLParserDelegate {
    private var lines: [LyricLine] = []
    private var words: [LyricWord] = []
    private var text = ""
    private var begin: Double?
    private var span: (Double, Double)?
    private var token = ""
    private var skipDepth = 0

    static func parse(_ data: Data) -> Lyrics? {
        guard data.count <= 1_048_576, let xml = String(data: data, encoding: .utf8),
              !xml.contains("<!DOCTYPE"), !xml.contains("<!ENTITY") else { return nil }
        let parser = XMLParser(data: data)
        let reader = TimedText()
        parser.delegate = reader
        parser.shouldResolveExternalEntities = false
        guard parser.parse(), reader.lines.count <= 4000 else { return nil }
        let sorted = reader.lines.sorted { $0.time < $1.time }
        guard !sorted.isEmpty, sorted.filter({ $0.words != nil }).count * 2 >= sorted.count else { return nil }
        return Lyrics(lines: sorted, isSynced: true)
    }

    static func seconds(_ value: String?) -> Double? {
        guard let value else { return nil }
        let ms = value.hasSuffix("ms")
        let parts = value.dropLast(ms ? 2 : (value.hasSuffix("s") ? 1 : 0)).split(separator: ":", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count) else { return nil }
        var result = 0.0
        for (i, s) in parts.enumerated() {
            guard let n = Double(s), n.isFinite, n >= 0, i == 0 || n < 60 else { return nil }
            result = result * 60 + n
        }
        if ms { result /= 1000 }
        return result < 86400 ? result : nil
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes a: [String: String] = [:]) {
        if skipDepth > 0 { skipDepth += 1; return }
        if name == "p" {
            begin = Self.seconds(a["begin"])
            words = []
            text = ""
        } else if name == "span", let begin {
            guard span == nil, a["ttm:role"] == nil, a["role"] == nil,
                  let from = Self.seconds(a["begin"]), let to = Self.seconds(a["end"]),
                  from >= begin - 0.05, to > from else { skipDepth = 1; return }
            span = (max(0, from - begin), to - begin)
            token = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard skipDepth == 0, begin != nil else { return }
        if span != nil { token += string }
        else if !string.contains("\n") && !string.contains("\r") { text += string }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if skipDepth > 0 { skipDepth -= 1; return }
        if name == "span", let (start, end) = span {
            if !token.isEmpty {
                words.append(LyricWord(text: text + token, start: start, end: end))
                text = ""
            }
            span = nil
        } else if name == "p", let begin {
            let body = words.map(\.text).joined() + text
            if !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let valid = !words.isEmpty && zip(words, words.dropFirst()).allSatisfy { $0.start <= $1.start }
                lines.append(LyricLine(id: lines.count, time: begin, text: body, words: valid ? words : nil))
            }
            self.begin = nil
        }
    }
}
