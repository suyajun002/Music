// 用途：展示层的歌曲元数据清洗：去掉「(Official Video)」「[纯享版]」这类发行噪声、
// 表情符号和歌词频道装饰，让资料库、播放页、锁屏共用同一套干净口径。
import Foundation

enum MediaMetadata {
    /// 括号里带这些词的整段删掉（连括号一起）；话题标签只去掉 `#`，文字保留。
    /// 这份表同时给歌词检索（LyricsProvider）和展示层用，避免两处规则漂移。
    static let noiseWords = [
        "official", "music video", "official video", "official audio", "lyric video",
        "visualizer", "video", "mv", "m/v", "audio", "lyric", "lyrics",
        "高清", "高画质", "高畫質", "完整版", "完整", "现场版", "原唱", "无损", "无损音质",
        "动态歌词", "動態歌詞", "中文字幕", "中英字幕", "双语字幕", "英文字幕", "字幕",
        "1080p", "4k", "8k", "2k", "hq", "hd", "音乐", "音乐分享", "音乐推荐", "热门",
        "推荐", "抖音", "神曲", "纯享版", "纯享", "官方版", "官方mv", "高音质", "高音質",
    ]

    /// 去掉纯噪声括号和尾部噪声词；保留括号里的歌名（如「【千里之外】」）。
    static func stripNoise(_ raw: String) -> String {
        var text = raw
        for bracket in outerBrackets(text).reversed() {
            let inner = bracket.inner.lowercased()
            if noiseWords.contains(where: { inner.contains($0) }),
               noiseRemainder(inner).isEmpty {
                text.replaceSubrange(bracket.range, with: " ")
            }
        }

        // 话题标签：`#周杰伦：七里香` 里的 `#` 去掉但保留正文，
        // 否则整条最关键的「歌手：歌名」会被当成噪声丢掉。
        let tokens = text.split(whereSeparator: { $0 == " " || $0 == "\t" })
            .map { token -> String in
                var value = String(token).trimmingCharacters(in: CharacterSet(charactersIn: "#＃"))
                let lower = value.lowercased()
                if noiseWords.contains(where: { lower == $0 }) { value = "" }
                return value
            }
            .filter { !$0.isEmpty }
        text = tokens.joined(separator: " ")

        // 尾部可能连着好几个噪声词（「… Official Video」），削到削不动为止。
        var trimmed = true
        while trimmed {
            trimmed = false
            let lower = text.lowercased()
            for word in noiseWords where lower.hasSuffix(word) {
                text = String(text.dropLast(word.count))
                trimmed = true
                break
            }
        }
        return text
            .replacingOccurrences(of: "官方", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: " -–—·|"))
            .trimmingCharacters(in: .whitespaces)
    }

    /// 展示用歌名：去噪声括号、表情符号、歌词频道装饰；削完为空时回退原串。
    static func cleanTitle(_ raw: String) -> String {
        let cleaned = cleanName(stripNoise(raw))
        let fallback = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? fallback : cleaned
    }

    /// 展示用歌手：去掉噪声词和表情符号；空则 nil。
    static func cleanArtist(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let cleaned = cleanName(raw)
        return cleaned.isEmpty ? nil : cleaned
    }

    /// 副标题用歌手：空、或与歌名重复时返回 nil，避免「歌名 · 歌名」。
    static func displayArtist(_ raw: String?, title: String) -> String? {
        guard let artist = cleanArtist(raw) else { return nil }
        let normalized = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard artist.caseInsensitiveCompare(normalized) != .orderedSame else { return nil }
        return artist
    }

    // MARK: - 内部

    private static func cleanName(_ raw: String) -> String {
        var value = raw
        // 引号里的副歌不是歌名，整段删掉。
        for pattern in ["『[^』]*』", "「[^」]*」", "“[^”]*”"] {
            value = value.replacingOccurrences(of: pattern, with: " ",
                                               options: [.regularExpression, .caseInsensitive])
        }
        for word in ["完整版", "官方", "原唱", "高音質", "高音质", "動態歌詞", "动态歌词",
                     "歌詞版", "歌词版", "Official", "Lyrics", "MV"] {
            value = value.replacingOccurrences(of: word, with: " ", options: .caseInsensitive)
        }
        value = value.replacingOccurrences(of: "《", with: " ")
            .replacingOccurrences(of: "》", with: " ")
        // 清掉只剩装饰符号的碎片（♪ ♫ | ·），再剥掉表情符号，最后压空白。
        value = value.replacingOccurrences(of: "[♪♫|｜·•]+", with: " ", options: .regularExpression)
        value = stripEmoji(value)
        value = value.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return value
            .trimmingCharacters(in: CharacterSet(charactersIn: " -—|：:"))
            .trimmingCharacters(in: .whitespaces)
    }

    private static func stripEmoji(_ text: String) -> String {
        var result = ""
        for scalar in text.unicodeScalars {
            let value = scalar.value
            let isEmojiRange = (0x2600...0x27BF).contains(value)
                || (0x1F000...0x1FAFF).contains(value)
                || (0x1F1E6...0x1F1FF).contains(value)
            if scalar.properties.isEmojiPresentation
                || isEmojiRange
                || value == 0xFE0F || value == 0x200D || value == 0x20E3 {
                continue
            }
            result.unicodeScalars.append(scalar)
        }
        return result
    }

    /// 括号内容去掉噪声词后还剩什么。只剩空白的才算「整个括号都是噪声」；
    /// 「千里之外 官方MV」这种括号里有真正歌名的必须留下，否则会把歌名一起删掉。
    private static func noiseRemainder(_ text: String) -> String {
        var lower = text.lowercased()
        for word in noiseWords {
            lower = lower.replacingOccurrences(of: word, with: "")
        }
        lower = lower.replacingOccurrences(of: "官方", with: "")
        return lower.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
    }

    /// 最外层括号里的内容（`【】` / `[]` / `（）` / `()`），支持嵌套。
    static func outerBrackets(_ text: String) -> [(range: Range<String.Index>, inner: String)] {
        let pairs: [Character: Character] = ["【": "】", "[": "]", "（": "）", "(": ")"]
        var stack: [(close: Character, start: String.Index)] = []
        var result: [(range: Range<String.Index>, inner: String)] = []
        var index = text.startIndex

        while index < text.endIndex {
            let character = text[index]
            if let close = pairs[character] {
                stack.append((close, index))
            } else if let top = stack.last, character == top.close {
                stack.removeLast()
                if stack.isEmpty {
                    let innerStart = text.index(after: top.start)
                    let end = text.index(after: index)
                    result.append((top.start..<end, String(text[innerStart..<index])))
                }
            }
            index = text.index(after: index)
        }
        return result
    }
}

extension MediaItem {
    /// 展示用歌名：优先用入库时识别出的歌名，再兜底清洗原标题。
    var displayTitle: String {
        let track = trackTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return MediaMetadata.cleanTitle(track.isEmpty ? title : track)
    }

    /// 展示用歌手：空或与歌名重复时返回 nil。
    var displayArtist: String? {
        MediaMetadata.displayArtist(artist, title: displayTitle)
    }
}
