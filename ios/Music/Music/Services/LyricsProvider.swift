// 用途：按歌名去 LRCLIB 找歌词，并落盘缓存。
//
// 为什么是 LRCLIB：免费、不用 key、中文歌覆盖够用，而且直接给逐行时间轴（LRC）。
// 库里的标题是抖音/YouTube 原标题（带「(Official Music Video)」这类噪声），
// 所以先把噪声削掉再搜，否则同一个歌名会被拼成匹配不上的长串。
import CryptoKit
import Foundation

enum LyricsProvider {
    private static let endpoint = URL(string: "https://lrclib.net/api/search")!
    private static let cacheFolder = "Lyrics"
    /// 换过选词规则就要 +1：缓存按歌名存，不带上版本会把「旧规则挑错的歌词」一直读回来。
    private static let cacheVersion = "v4"

    struct Row: Decodable {
        let trackName: String
        let artistName: String
        let duration: Double?
        let instrumental: Bool
        let plainLyrics: String?
        let syncedLyrics: String?
        let lyricsfile: String?

        func timed(_ seconds: Double) -> Lyrics? {
            if let lyricsfile, lyricsfile.contains("words:"),
               let result = WordLyricsFile.parse(lyricsfile, duration: seconds) { return result }
            guard let body = syncedLyrics, body.contains("<"), body.utf8.count <= 1_048_576 else { return nil }
            return Lyrics.parse(synced: body, plain: nil, sourceDuration: seconds)
        }
    }

    /// 找歌词。失败/没找到都返回 nil —— 调用方只关心「有没有得显示」。
    static func fetch(title: String, duration: Double) async -> Lyrics? {
        let query = Query(rawTitle: title)
        guard !query.candidates.isEmpty else { return nil }
        if let cached = readCache(query) { return cached }
        for candidate in query.candidates {
            let rows: [Row]
            switch await search(candidate) {
            case .rows(let value):
                rows = value
            case .notFound:
                continue
            case .unavailable:
                return await plainFallback(query)
            }
            guard let best = pick(rows, duration: duration, rawTitle: title) else { continue }
            // 版本对不上时，靠这条日志能直接看出「选中的是哪个时长的 LRC」。
            // 这里不平移：同一份 LRC 可能被多首歌复用；平移放在播放页按本曲音频时长算。
            MusicDebug.log("歌词：选中 \(best.trackName) 时长 \(best.duration.map { String(format: "%.0f", $0) } ?? "?")s / 本曲 \(String(format: "%.0f", duration))s")
            guard let lyrics = Lyrics.parse(synced: best.syncedLyrics, plain: best.plainLyrics,
                                            sourceDuration: best.duration) ?? best.timed(best.duration ?? duration)
            else { continue }
            let selected = preferredWords(rows, matching: lyrics, duration: duration,
                                          title: best.trackName, artist: best.artistName) ?? lyrics
            writeCache(selected, for: query)
            return selected
        }
        return await plainFallback(query)
    }

    // 复用同一次搜索结果。不能为了逐字效果换成同名翻唱、现场版或不完整的片段。
    static func preferredWords(_ rows: [Row], matching base: Lyrics, duration: Double,
                               title: String, artist: String?) -> Lyrics? {
        guard !base.hasWords, duration > 0, !normalized(title).isEmpty else { return nil }
        let expected = base.sourceDuration ?? duration
        let reference = key(base.lines.map(\.text).joined())
        guard !reference.isEmpty else { return nil }
        var result: Lyrics?
        var bestGap = Double.infinity
        for row in rows {
            guard !row.instrumental, matches(row.trackName, row.artistName, title, artist),
                  let seconds = row.duration, seconds > 0,
                  abs(seconds - expected) <= 2, abs(seconds - expected) < bestGap,
                  let parsed = row.timed(seconds),
                  parsed.lines.contains(where: { ($0.words?.count ?? 0) > 1 }),
                  parsed.lines.allSatisfy({ $0.time + ($0.words?.last?.end ?? 0) <= seconds + 1 })
            else { continue }
            if key(parsed.lines.map(\.text).joined()) == reference {
                result = parsed
            } else if let merged = mergeCues(parsed, into: base) {
                result = merged
            } else {
                continue
            }
            bestGap = abs(seconds - expected)
        }
        return result
    }

    // 署名和翻译可能不同。按时间顺序匹配，防止重复副歌借用另一段的时间。
    private static func mergeCues(_ source: Lyrics, into base: Lyrics) -> Lyrics? {
        guard base.isSynced else { return nil }
        var lines = base.lines
        var cursor = 0, matched = 0, count = 0
        for (index, line) in base.lines.enumerated() {
            let text = key(line.text)
            guard !text.isEmpty else { continue }
            count += 1
            while cursor < source.lines.count && source.lines[cursor].time < line.time - 1.5 {
                cursor += 1
            }
            var candidate = cursor
            while candidate < source.lines.count {
                let other = source.lines[candidate]
                if other.time > line.time + 1.5 { break }
                candidate += 1
                guard let words = other.words, let last = words.last, key(other.text) == text,
                      index == 0 || other.time > lines[index - 1].time,
                      index + 1 == lines.count || other.time + last.end <= lines[index + 1].time
                else { continue }
                lines[index] = LyricLine(id: line.id, time: other.time, text: other.text, words: words)
                cursor = candidate
                matched += 1
                break
            }
        }
        guard matched >= 3, matched * 10 >= count * 7 else { return nil }
        return Lyrics(lines: lines, isSynced: true, sourceDuration: base.sourceDuration)
    }

    private static func key(_ text: String) -> String {
        let clean = normalized(text)
        return clean.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) ?? clean
    }

    // 旧条目可能把歌手和歌名存反。仅在两项都匹配时允许颠倒。
    static func matches(_ track: String, _ singer: String, _ title: String, _ artist: String?) -> Bool {
        let a = key(track), b = key(singer), x = key(title), y = key(artist ?? "")
        return (!a.isEmpty && a == x && (y.isEmpty || b == y)) ||
               (!y.isEmpty && a == y && b == x)
    }

    private struct Summary: Decodable {
        let id: Int
        let trackName: String?
        let artistName: String?
        let duration: Double?
        let hasWordSync: Bool?
        let instrumental: Bool?
    }

    private static func request<T: Decodable>(_ url: URL) async throws -> T {
        var request = URLRequest(url: url, timeoutInterval: 8)
        request.setValue("MusicApp/1.0 (iOS)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 2_097_152 else {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    // 先查元数据，只有标明逐字且版本一致的候选才读正文。网络失败不记作未命中。
    static func upgrade(_ base: Lyrics, title: String, artist: String?, duration: Double) async throws -> Lyrics? {
        let expected = base.sourceDuration ?? duration
        var query = URLComponents(string: "https://lrclib.net/api/v2/search")!
        let names = [title, artist].compactMap { $0 }
        for name in names {
            try Task.checkCancellation()
            query.queryItems = [URLQueryItem(name: "q", value: name)]
            guard let url = query.url else { return nil }
            let rows: [Summary] = try await request(url)
            let candidates = rows.filter { row in
                guard row.hasWordSync == true, row.instrumental != true, let seconds = row.duration,
                      abs(seconds - expected) <= 2, let track = row.trackName else { return false }
                return matches(track, row.artistName ?? "", title, artist)
            }
            let nearest = candidates.min {
                abs(($0.duration ?? 0) - expected) < abs(($1.duration ?? 0) - expected)
            }
            if let best = nearest,
               let detail = URL(string: "https://lrclib.net/api/get/\(best.id)") {
                try Task.checkCancellation()
                let row: Row = try await request(detail)
                return preferredWords([row], matching: base, duration: duration, title: title, artist: artist)
            }
            if rows.contains(where: { matches($0.trackName ?? "", $0.artistName ?? "", title, artist) }) {
                break
            }
        }
        return nil
    }

    /// 从标题里识别「歌手 + 歌名」。
    ///
    /// 复用 `Query` 已经做过的那套切分：`歌手 - 歌名`、`歌手：歌名`、
    /// `歌手【歌名 English】` 都能落到 `plainCandidates.first`。
    /// 识别不出来时至少把噪声削掉，歌名仍可用。
    static func identify(_ rawTitle: String) -> (artist: String?, track: String) {
        let query = Query(rawTitle: rawTitle)
        if let first = query.plainCandidates.first {
            let track = MediaMetadata.cleanTitle(first.title)
            let artist = MediaMetadata.cleanArtist(first.artist).flatMap {
                $0.caseInsensitiveCompare(track) == .orderedSame ? nil : $0
            }
            return (artist, track)
        }
        return (nil, MediaMetadata.cleanTitle(rawTitle))
    }

    // MARK: - 查询

    /// 把库里的标题变成「可以拿去搜的几个候选词」。
    ///
    /// 库里混着两种命名：
    ///   - YouTube：「B.o.B - Nothin' On You (feat. Bruno Mars) (Official Music Video)」
    ///   - 抖音：「#音乐 #音乐分享 #周杰伦：七里香（周杰伦）」
    /// 没有一种规则能同时削干净，所以按「从精确到宽松」排好几个候选，逐个试到有结果为止。
    struct Query {
        let candidates: [String]
        let plainCandidates: [(artist: String, title: String)]
        let key: String

        init(rawTitle: String) {
            let cleaned = MediaMetadata.stripNoise(rawTitle)
            var list: [String] = []
            var pairs: [(artist: String, title: String)] = []

            // 「歌手 - 歌名」
            let parts = cleaned.components(separatedBy: " - ")
            if parts.count > 1 {
                let artist = parts[0].trimmingCharacters(in: .whitespaces)
                let track = parts.dropFirst().joined(separator: " - ").trimmingCharacters(in: .whitespaces)
                list.append([artist, track].filter { !$0.isEmpty }.joined(separator: " "))
                list.append(track)
                pairs.append((artist, track))
            }

            // 「歌手：歌名」（抖音常用）
            if let colon = cleaned.lastIndex(where: { $0 == "：" || $0 == ":" }) {
                let artist = cleaned[..<colon].split(separator: " ").last.map(String.init) ?? ""
                let track = String(cleaned[cleaned.index(after: colon)...])
                list.append([artist, track].filter { !$0.isEmpty }.joined(separator: " "))
                let cleanTrack = Query.stripTrailingDuplicate(track, of: artist)
                list.append(cleanTrack)
                pairs.append((artist, cleanTrack))
            }

            // 「周杰伦 Jay Chou【千里之外 Far Away】」：真正的歌名在括号里，括号外只是
            // 中英文双写的歌手名。整串拿去搜会把英文别名也当成歌名的一部分，匹配不到。
            // 拆出括号里的中文部分，再分别配「括号外的第一个中文词」和单独歌名。
            //
            // 抖音那种「歌手：歌名（歌手）」不在这里拆：尾巴的括号是重复的歌手名，
            // 上面「歌手：歌名」那条已经处理过，再拆只会多出「歌手」这种无效检索词。
            let outside = Query.removingBrackets(cleaned)
            let hasSeparator = ["：", ":", " - "].contains { outside.contains($0) }
            if !hasSeparator {
                for inner in Query.bracketContents(cleaned) {
                    // 取括号里**第一段**汉字：`【千里之外 Far Away (feat.費玉清)】`
                    // 的歌名是千里之外，后面的 feat 是合作歌手，不能拼进检索词。
                    guard let track = Query.cjkRuns(inner).first(where: { $0.count >= 2 }) else { continue }
                    for artist in Query.artistGuesses(outside) where artist != track {
                        list.append("\(artist) \(track)")
                        pairs.append((artist, track))
                    }
                    list.append(track)
                }
            }

            // 抖音/翻唱标题常把真歌名放在《》里，前面一堆情绪文案和话题标签：
            // 「花田里犯了错。王力宏《花田错》#8090后」。整串搜必然搜不到，
            // 先把书名号里的短标题排到候选最前面。
            if let bookTitle = Query.bookTitle(cleaned) {
                list.insert(bookTitle, at: 0)
            }

            list.append(cleaned)
            list.append(Query.stripTrailingDuplicate(cleaned, of: ""))

            var seen = Set<String>()
            candidates = list
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && seen.insert($0).inserted }
            var seenPairs = Set<String>()
            plainCandidates = pairs.filter { pair in
                let artist = pair.artist.trimmingCharacters(in: .whitespaces)
                let title = pair.title.trimmingCharacters(in: .whitespaces)
                guard !artist.isEmpty, !title.isEmpty else { return false }
                return seenPairs.insert("\(artist)\u{1F}\(title)".lowercased()).inserted
            }
            key = Query.hash((candidates.first ?? cleaned).lowercased())
        }

        /// 「七里香（周杰伦）」这种尾部重复歌手的括号，去掉更好搜。
        static func stripTrailingDuplicate(_ text: String, of artist: String) -> String {
            guard let open = text.lastIndex(where: { $0 == "（" || $0 == "(" }),
                  let close = text.lastIndex(where: { $0 == "）" || $0 == ")" }),
                  open < close else { return text }
            let inner = String(text[text.index(after: open)..<close])
                .trimmingCharacters(in: .whitespaces)
            guard !artist.isEmpty ? inner == artist : inner.count <= 12 else { return text }
            let head = String(text[..<open]).trimmingCharacters(in: .whitespaces)
            return head.isEmpty ? text : head
        }

        /// 最外层括号里的内容（`【】` / `[]` / `（）` / `()`），支持嵌套。
        ///
        /// 不能用正则：`【千里之外 (feat.費玉清)】` 里还有一层圆括号，正则会停在
        /// 内层的 `)`，把歌名和歌手粘成「千里之外費玉清」。
        static func bracketContents(_ text: String) -> [String] {
            MediaMetadata.outerBrackets(text).map(\.inner)
        }

        /// 去掉括号及其中内容，留下「歌手 - 歌名」这层主干。
        static func removingBrackets(_ text: String) -> String {
            var result = text
            for bracket in MediaMetadata.outerBrackets(text).reversed() {
                result.replaceSubrange(bracket.range, with: " ")
            }
            return result.trimmingCharacters(in: .whitespaces)
        }

        /// 按非汉字切开的连续汉字段。
        static func cjkRuns(_ text: String) -> [String] {
            var runs: [String] = []
            var current = ""
            for character in text {
                if let scalar = character.unicodeScalars.first, isCJK(scalar) {
                    current.append(character)
                } else if !current.isEmpty {
                    runs.append(current)
                    current = ""
                }
            }
            if !current.isEmpty { runs.append(current) }
            return runs
        }

        /// 只保留汉字，用来从「千里之外 Far Away」里抠出可检索的歌名。
        static func cjkOnly(_ text: String) -> String {
            String(text.unicodeScalars.filter(isCJK))
        }

        private static func isCJK(_ scalar: Unicode.Scalar) -> Bool {
            (0x3400...0x4DBF).contains(scalar.value)
                || (0x4E00...0x9FFF).contains(scalar.value)
                || (0xF900...0xFAFF).contains(scalar.value)
        }

        /// 从括号外的主干里猜歌手：优先第一个含汉字的词（「周杰伦 Jay Chou」→「周杰伦」）；
        /// 全是英文姓名时取前两个词（「Jay Chou」）。
        static func artistGuesses(_ text: String) -> [String] {
            let tokens = text.split(whereSeparator: { $0 == " " || $0 == "\t" })
                .map(String.init)
                .filter { !$0.isEmpty }
            guard !tokens.isEmpty else { return [] }
            var list: [String] = []
            if let firstCJK = tokens.first(where: { !cjkOnly($0).isEmpty }) {
                list.append(firstCJK)
            }
            if tokens.count >= 2, tokens.prefix(2).allSatisfy({ cjkOnly($0).isEmpty }) {
                list.append(tokens.prefix(2).joined(separator: " "))
            }
            return list
        }

        /// 第一个书名号里的歌名（2–20 字），没有就返回 nil。
        static func bookTitle(_ text: String) -> String? {
            guard let open = text.firstIndex(of: "《"),
                  let close = text[text.index(after: open)...].firstIndex(of: "》") else { return nil }
            let value = String(text[text.index(after: open)..<close])
                .trimmingCharacters(in: .whitespaces)
            return (2...20).contains(value.count) ? value : nil
        }

        private static func hash(_ text: String) -> String {
            SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
        }
    }

    private enum SearchOutcome {
        case rows([Row])
        case notFound
        case unavailable
    }

    private static func search(_ text: String) async -> SearchOutcome {
        guard var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else { return .notFound }
        components.queryItems = [URLQueryItem(name: "q", value: text)]
        guard let url = components.url else { return .notFound }

        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        // LRCLIB 要求带能识别调用方的 UA，裸 URLSession 默认 UA 会被限流。
        request.setValue("MusicApp/1.0 (iOS)", forHTTPHeaderField: "User-Agent")

        // LRCLIB 免费接口在高频请求时会回 503/429。失败就换下一个候选词会让
        // 「服务过载」被误判成「这首歌没歌词」，还会继续加压；所以这里先退避重试，
        // 仍不可用就交给纯文本回退源。
        for attempt in 0..<3 {
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                if let http = response as? HTTPURLResponse {
                    if http.statusCode == 429 || (500...599).contains(http.statusCode) {
                        guard attempt < 2 else {
                            MusicDebug.log("歌词：搜索持续 \(http.statusCode)，改用回退源")
                            return .unavailable
                        }
                        MusicDebug.log("歌词：搜索 \(http.statusCode)，重试")
                        try? await Task.sleep(nanoseconds: attempt == 0 ? 700_000_000 : 1_800_000_000)
                        continue
                    }
                    guard (200..<300).contains(http.statusCode) else {
                        MusicDebug.log("歌词：搜索返回 \(http.statusCode)")
                        return .notFound
                    }
                }
                return .rows(try JSONDecoder().decode([Row].self, from: data))
            } catch {
                MusicDebug.log("歌词：搜索失败 \(error.localizedDescription)")
                return .unavailable
            }
        }
        return .unavailable
    }

    private struct PlainResponse: Decodable {
        let lyrics: String
    }

    /// LRCLIB 过载或确实没有记录时的回退：纯文本歌词，没有逐行时间轴。
    /// 宁可显示不带高亮的歌词，也比整块空白好；能拿到逐行时间轴时不会走这里。
    private static func plainFallback(_ query: Query) async -> Lyrics? {
        for candidate in query.plainCandidates.prefix(3) {
            var components = URLComponents()
            components.scheme = "https"
            components.host = "api.lyrics.ovh"
            components.path = "/v1/\(candidate.artist)/\(candidate.title)"
            guard let url = components.url else { continue }

            var request = URLRequest(url: url)
            request.timeoutInterval = 8
            request.setValue("MusicApp/1.0 (iOS)", forHTTPHeaderField: "User-Agent")

            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { continue }
                let row = try JSONDecoder().decode(PlainResponse.self, from: data)
                guard let lyrics = Lyrics.parse(synced: nil, plain: row.lyrics) else { continue }
                MusicDebug.log("歌词：LRCLIB 无结果，使用纯文本回退")
                return lyrics
            } catch {
                MusicDebug.log("歌词：回退源失败 \(error.localizedDescription)")
            }
        }
        return nil
    }

    /// 挑一条最像「这首」的，而不是只看时长。
    ///
    /// 只看时长会出事：`空心` 的 MV 是 296s，LRCLIB 上正好有一版 **296s 的他人现场翻唱**，
    /// 于是「时长完全一致」反而选中了别人的编曲，整首歌词自然对不上。
    /// 所以再加一档「原曲标题里是否出现这条候选的歌手名」——标题里本来就带着歌手，
    /// 只是从「歌手 - 歌名」这种格式里不一定切得出来。
    private static func pick(_ rows: [Row], duration: Double, rawTitle: String) -> Row? {
        let candidates = rows.filter { !$0.instrumental && ($0.syncedLyrics?.isEmpty == false || $0.lyricsfile?.contains("words:") == true) }
        let pool = candidates.isEmpty ? rows.filter { !$0.instrumental && $0.plainLyrics?.isEmpty == false } : candidates
        guard !pool.isEmpty else { return nil }

        let haystack = normalized(rawTitle)
        // 标题里一个歌手名都对不上时（比如纯歌名），就别用这条规则惩罚所有人。
        let canCheckArtist = pool.contains { !normalized($0.artistName).isEmpty && haystack.contains(normalized($0.artistName)) }

        func score(_ row: Row) -> Double {
            var value = 0.0
            if duration > 0 {
                // 封顶 120s：两个都差很多时，差别不再重要，交给歌手名决定。
                value += min(abs((row.duration ?? duration) - duration), 120)
            }
            // LRCLIB 有的行没写 duration，光凭它挑等于瞎猜；同分时优先有元数据的。
            if row.duration == nil { value += 10 }
            if canCheckArtist {
                let artist = normalized(row.artistName)
                if artist.isEmpty || !haystack.contains(artist) { value += 60 }
            }
            return value
        }

        return pool.min { score($0) < score($1) }
    }

    /// 只留字母和数字：`B.o.B` 与 `bob`、`G.Z` 与 `gz` 视为同一个词。
    private static func normalized(_ text: String) -> String {
        text.lowercased().unicodeScalars
            .filter { CharacterSet.alphanumerics.contains($0) }
            .map(String.init)
            .joined()
    }

    // MARK: - 缓存

    private static var folderURL: URL? {
        guard let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let folder = base.appendingPathComponent(cacheFolder, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private static func readCache(_ query: Query) -> Lyrics? {
        guard let url = folderURL?.appendingPathComponent("\(query.key)-\(cacheVersion).json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Lyrics.self, from: data)
    }

    private static func writeCache(_ lyrics: Lyrics, for query: Query) {
        guard let url = folderURL?.appendingPathComponent("\(query.key)-\(cacheVersion).json"),
              let data = try? JSONEncoder().encode(lyrics) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
