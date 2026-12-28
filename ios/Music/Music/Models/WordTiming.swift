// 逐字时间相对于行首，整首平移、重复副歌和点击跳转共用同一个行时间。
import Foundation

struct LyricWord: Codable, Equatable {
    let text: String
    let start: Double
    let end: Double

    func fraction(at seconds: Double) -> Double {
        guard seconds > start else { return 0 }
        return min(1, (seconds - start) / max(0.001, end - start))
    }
}

struct WordTiming {
    private let scale: (Double, Double)
    private static let tag = try! NSRegularExpression(
        pattern: #"<\s*(?:(\d{1,3}):([0-5]?\d(?:\.\d{1,3})?)|(-?\d{1,12})\s*,\s*(-?\d{1,12}))\s*>"#
    )

    init(_ source: String) {
        if let range = source.range(of: #"\[kuwo:[0-7]{1,8}\]"#, options: .regularExpression),
           let value = Int(source[range].dropFirst(6).dropLast(), radix: 8),
           value / 10 > 0, value % 10 > 0 {
            scale = (Double(value / 10), Double(value % 10))
        } else {
            scale = (1, 1)
        }
    }

    // 支持增强 LRC <分:秒> 和明文 LRCX <x,y>。尾部空标签只标记结束时间。
    func parse(_ body: String, origin: Double, length: Double?) -> (String, [LyricWord]?) {
        guard body.contains("<") else { return (body, nil) }
        let ns = body as NSString
        let tags = Self.tag.matches(in: body, range: NSRange(location: 0, length: ns.length))
        guard let first = tags.first else { return (body, nil) }
        let clean = Self.tag.stringByReplacingMatches(in: body, range: NSRange(location: 0, length: ns.length), withTemplate: "")
        guard first.range.location == 0 else { return (clean, nil) }
        var spans: [(text: String, start: Double, duration: Double)] = []
        for (i, tag) in tags.enumerated() {
            func number(_ n: Int) -> Double { Double(ns.substring(with: tag.range(at: n))) ?? 0 }
            let from = NSMaxRange(tag.range)
            let to = i + 1 < tags.count ? tags[i+1].range.location : ns.length
            let text = ns.substring(with: NSRange(location: from, length: to - from))
            if tag.range(at: 1).location != NSNotFound {
                spans.append((text, number(1) * 60 + number(2), 0))
            } else {
                let x = number(3), y = number(4)
                spans.append((text, abs(x+y) / (2000 * scale.0), abs(x-y) / (2000 * scale.1)))
            }
        }
        // 有些文件每句从零计时，其余使用全曲绝对时间。
        let base = spans[0].start < origin - 0.1 ? 0 : origin
        var words: [LyricWord] = []
        for (i, span) in spans.enumerated() {
            if span.text.isEmpty { continue }
            let start = max(0, span.start - base)
            let next = i + 1 < spans.count ? spans[i+1].start - base : length
            let end = span.duration > 0 ? start + span.duration : (next ?? start + 0.4)
            guard end > start, next.map({ $0 > start }) ?? true,
                  length.map({ start < $0 }) ?? true else { return (clean, nil) }
            words.append(LyricWord(text: span.text, start: start, end: min(end, next ?? end)))
        }
        return (clean, words.isEmpty ? nil : words)
    }
}

/// 节奏单位：汉字一字一拍，连续拉丁字母合为一个词，标点给前面的音留停顿。
struct LyricPhrase {
    private struct Unit {
        var text: String
        var beats: Double
        var pause = 0.0
    }
    private var units: [Unit] = []
    let weight: Double

    init(_ text: String) {
        var prefix = ""
        var latinCount = 0
        for c in text {
            let latin = c.isASCII && (c.isLetter || c.isNumber)
            if latin && latinCount > 0 {
                latinCount += 1
                units[units.count - 1].text.append(c)
                units[units.count - 1].beats = min(3, 1 + Double(latinCount - 1) * 0.22)
                continue
            }
            latinCount = latin ? 1 : 0
            if c.isWhitespace || c.isPunctuation {
                if units.isEmpty {
                    prefix.append(c)
                } else {
                    let i = units.count - 1
                    units[i].text.append(c)
                    if "，、,；;：:。.!！?？…".contains(c) { units[i].pause = 0.45 }
                }
                continue
            }
            units.append(Unit(text: prefix + String(c), beats: 1))
            prefix = ""
        }
        if !units.isEmpty { units[units.count - 1].pause = 0 }
        weight = units.reduce(0) { $0 + $1.beats + $1.pause }
    }

    func timed(over duration: Double) -> [LyricWord] {
        guard weight > 0 else { return [] }
        let beat = duration / weight
        var time = 0.0
        return units.map { unit in
            let end = time + beat * unit.beats
            defer { time = end + beat * unit.pause }
            return LyricWord(text: unit.text, start: time, end: end)
        }
    }
}
