// 逐字歌词独立缓存。只取文本和索引，曲目筛选在设备上完成。
import Foundation

actor WordLyrics {
    static let shared = WordLyrics()
    static let enabledKey = "lyrics.autoWordTiming"
    static var enabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }
    private static let base = URL(string: "https://raw.githubusercontent.com/amll-dev/amll-ttml-db/main/")!
    private var catalog: WordCatalog?
    private var nextRefresh = Date.distantPast
    private var fetching: Task<WordCatalog?, Never>?
    private var active: [String: Task<Lyrics?, Never>] = [:]
    private var retry: [String: Date] = [:]

    private struct Saved: Codable {
        let filename: String
        let size: Int?
        let duration: Double?
        let lyrics: Lyrics
    }

    static func cached(_ item: MediaItem) -> Lyrics? {
        guard let file = LyricsSync.wordURL(item.id), let data = try? Data(contentsOf: file),
              let value = try? JSONDecoder().decode(Saved.self, from: data),
              value.filename == item.fileName, value.size == item.sizeBytes,
              abs((item.durationSec ?? 0) - (value.duration ?? 0)) < 1,
              value.lyrics.hasWords else { return nil }
        return value.lyrics
    }

    func backfill(_ items: [MediaItem]) async {
        for item in items where !item.isBilibili {
            if Task.isCancelled { return }
            _ = await find(item)
        }
    }

    func find(_ item: MediaItem) async -> Lyrics? {
        guard !item.isBilibili, LyricsSync.imported(id: item.id) == nil else { return nil }
        if let cached = Self.cached(item) { return cached }
        if let pending = active[item.id] { return await pending.value }
        let task = Task { await self.lookup(item) }
        active[item.id] = task
        defer { active[item.id] = nil }
        return await task.value
    }

    private func lookup(_ item: MediaItem) async -> Lyrics? {
        let duration = item.durationSec ?? 0
        let existing = LyricsSync.load(id: item.id, duration: duration)
        if existing?.hasWords == true { return existing }
        if let lyrics = Self.sidecar(item) {
            return Self.persist(lyrics, item)
        }
        guard Self.enabled, duration > 0,
              retry[item.id, default: .distantPast] <= Date(),
              let catalog = await index() else { return nil }
        let files = catalog.candidates(title: item.displayTitle, artist: item.displayArtist, original: item.title)
        var failed = false
        for file in files.prefix(2) {
            guard Self.enabled else { return nil }
            guard let data = await Self.get("raw-lyrics/" + file, limit: 1_048_576) else {
                failed = true
                continue
            }
            guard let parsed = TimedText.parse(data),
                  let match = WordCatalog.verified(parsed, duration: duration, reference: existing) else { continue }
            guard Self.enabled, LyricsSync.imported(id: item.id) == nil else { return nil }
            return Self.persist(match, item)
        }
        retry[item.id] = Date().addingTimeInterval(failed ? 600 : 86400)
        return nil
    }

    private static func sidecar(_ item: MediaItem) -> Lyrics? {
        guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
              !item.fileName.contains("/") else { return nil }
        let base = docs.appendingPathComponent("Video").appendingPathComponent(item.fileName).deletingPathExtension()
        for ext in ["ttml", "lrcx", "lrc"] {
            let url = base.appendingPathExtension(ext)
            guard let file = try? FileHandle(forReadingFrom: url) else { continue }
            defer { try? file.close() }
            guard let data = try? file.read(upToCount: 1_048_577), data.count <= 1_048_576 else { continue }
            let result = ext == "ttml" ? TimedText.parse(data) : Lyrics.parse(synced: String(data: data, encoding: .utf8), plain: nil)
            if let result, result.hasWords { return result }
        }
        return nil
    }

    private static func persist(_ lyrics: Lyrics, _ item: MediaItem) -> Lyrics {
        let value = Saved(filename: item.fileName, size: item.sizeBytes, duration: item.durationSec, lyrics: lyrics)
        if let file = LyricsSync.wordURL(item.id) {
            try? JSONEncoder().encode(value).write(to: file, options: .atomic)
        }
        return lyrics
    }

    private func index() async -> WordCatalog? {
        if let fetching { return await fetching.value }
        if Date() < nextRefresh { return catalog }
        let task = Task { await Self.readCatalog() }
        fetching = task
        let result = await task.value
        fetching = nil
        if let result { catalog = result }
        nextRefresh = Date().addingTimeInterval(result == nil ? 600 : 86400)
        return catalog
    }

    private static func readCatalog() async -> WordCatalog? {
        guard let file = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("amll-index-v1.jsonl") else { return nil }
        let date = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        let local = try? Data(contentsOf: file)
        if let date, Date().timeIntervalSince(date) < 86400, let local, let index = WordCatalog(local) { return index }
        if let data = await get("metadata/raw-lyrics-index.jsonl", limit: 16_777_216),
           let index = WordCatalog(data) {
            try? data.write(to: file, options: .atomic)
            return index
        }
        return local.flatMap(WordCatalog.init)
    }

    private static func get(_ path: String, limit: Int) async -> Data? {
        let request = URLRequest(url: base.appendingPathComponent(path), timeoutInterval: 12)
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url?.host == base.host, data.count <= limit else { return nil }
        return data
    }
}
