// 用途：B站番剧取音频。只取 DASH 音频流（不下载画面），优先 Hi-Res / 杜比 / 高码率 AAC，
// 落成 m4a 后交给资料库按歌曲展示。登录态来自 App 内 WKWebView 登录后存进钥匙串的 cookie。
import AVFoundation
import Foundation
import UIKit

enum BilibiliError: LocalizedError {
    case linkFormat
    case shortLinkFailed
    case notLoggedIn
    case noPermission(String)
    case noAudio
    case apiFailed(String)
    case downloadFailed(String)

    var errorDescription: String? {
        switch self {
        case .linkFormat: return "链接里没认出番剧合集或单集编号"
        case .shortLinkFailed: return "短链接解析失败，链接可能已失效"
        case .notLoggedIn: return "还没登录 B 站：去设置 → B 站登录，登录后再试"
        case .noPermission(let detail): return "这一集当前账号看不了：\(detail)"
        case .noAudio: return "这一集没有可下载的音频流"
        case .apiFailed(let detail): return "B 站接口返回异常：\(detail)"
        case .downloadFailed(let detail): return "音频下载失败：\(detail)"
        }
    }
}

enum BilibiliTarget {
    case season(BangumiSeason)
    case episode(URL)
}

actor BilibiliExtractor: MediaExtracting {
    private let config = BilibiliConfig()
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 120
        return URLSession(configuration: configuration)
    }()

    // MARK: - URL 解析

    /// 从链接里抠 ep_id。支持 `/bangumi/play/ep123` 和 `?ep_id=123`。
    nonisolated static func episodeID(of url: URL) -> Int? {
        if let match = firstMatch(in: url.path, pattern: #"/bangumi/play/ep(\d+)"#) {
            return Int(match)
        }
        if let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "ep_id" })?.value,
           let id = Int(value) { return id }
        return nil
    }

    /// 从链接里抠 ss_id。支持 `/bangumi/play/ss123` 和 `?season_id=123`。
    nonisolated static func seasonID(of url: URL) -> Int? {
        if let match = firstMatch(in: url.path, pattern: #"/bangumi/play/ss(\d+)"#) {
            return Int(match)
        }
        if let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "season_id" })?.value,
           let id = Int(value) { return id }
        return nil
    }

    private nonisolated static func firstMatch(in text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1,
              let range = Range(match.range(at: 1), in: text)
        else { return nil }
        return String(text[range])
    }

    nonisolated static func canonicalEpisodeURL(_ episodeID: Int) -> URL {
        URL(string: "https://www.bilibili.com/bangumi/play/ep\(episodeID)")!
    }

    // MARK: - 提交入口

    /// 粘贴的 B 站链接先在这里分流：合集返回剧集列表让用户选，单集直接返回规范链接。
    func resolveTarget(url: URL) async throws -> BilibiliTarget {
        let resolved = try await resolveRedirectIfNeeded(url)
        if let seasonID = Self.seasonID(of: resolved) {
            let season = try await fetchSeason(seasonID: seasonID, episodeID: nil)
            return .season(season)
        }
        if let episodeID = Self.episodeID(of: resolved) {
            return .episode(Self.canonicalEpisodeURL(episodeID))
        }
        throw BilibiliError.linkFormat
    }

    /// b23.tv 短链要跟一次跳转才能拿到真正的 ss / ep 链接。
    private func resolveRedirectIfNeeded(_ url: URL) async throws -> URL {
        let host = (url.host ?? "").lowercased()
        let isShort = host == "b23.tv" || host.hasSuffix(".b23.tv")
        guard isShort else { return url }

        var request = URLRequest(url: url)
        request.timeoutInterval = config.requestTimeout
        request.setValue(config.userAgent, forHTTPHeaderField: "User-Agent")
        let (_, response) = try await session.data(for: request)
        guard let final = response.url, final != url else {
            throw BilibiliError.shortLinkFailed
        }
        return final
    }

    // MARK: - MediaExtracting

    func fetch(
        url: URL,
        to destination: URL,
        onStage: @Sendable @escaping (String, FetchProgress) -> Void
    ) async throws -> ExtractedMedia {
        guard BilibiliCookieStore.hasCookies else { throw BilibiliError.notLoggedIn }

        onStage("解析番剧信息", .at(0.02))
        let resolved = try await resolveRedirectIfNeeded(url)
        guard let episodeID = Self.episodeID(of: resolved) else {
            throw BilibiliError.linkFormat
        }
        let season = try await fetchSeason(seasonID: nil, episodeID: episodeID)
        guard let episode = season.episodes.first(where: { $0.id == episodeID }) else {
            throw BilibiliError.apiFailed("没有找到这一集")
        }

        onStage("获取音频流", .at(0.05))
        let candidates = try await fetchAudioCandidates(for: episode)
        guard !candidates.isEmpty else { throw BilibiliError.noAudio }

        var lastError: Error?
        for candidate in candidates {
            do {
                onStage("下载音频", .at(0.1))
                try await download(candidate, to: destination, onStage: onStage)
                try await validateAudio(at: destination)
                let artwork = await fetchArtwork(season: season, episode: episode)
                MusicDebug.log("B站音频：ep\(episodeID) 选中 \(candidate.label)，已落盘")
                return ExtractedMedia(
                    videoID: "bili_ep\(episode.id)",
                    title: episode.displayTitle,
                    artworkData: artwork,
                    artist: season.title,
                    trackTitle: episode.displayTitle,
                    skipLyrics: true
                )
            } catch {
                lastError = error
                try? FileManager.default.removeItem(at: destination)
            }
        }
        throw lastError ?? BilibiliError.noAudio
    }

    // MARK: - 接口

    private func fetchSeason(seasonID: Int?, episodeID: Int?) async throws -> BangumiSeason {
        var components = URLComponents(string: "\(config.apiBase)/pgc/view/web/season")
        if let seasonID {
            components?.queryItems = [URLQueryItem(name: "season_id", value: "\(seasonID)")]
        } else if let episodeID {
            components?.queryItems = [URLQueryItem(name: "ep_id", value: "\(episodeID)")]
        }
        guard let url = components?.url else { throw BilibiliError.apiFailed("地址无效") }
        let response: SeasonResponse = try await getJSON(url)
        guard response.code == 0, let result = response.result else {
            throw BilibiliError.apiFailed(response.message ?? "code \(response.code)")
        }
        let episodes = result.allEpisodes.compactMap { $0.makeEpisode() }
        guard !episodes.isEmpty else {
            throw BilibiliError.apiFailed("这个合集没有可下载的集")
        }
        let seasonTitle = (result.seasonTitle?.isEmpty == false ? result.seasonTitle : result.title)
            ?? "B站番剧"
        let resolvedSeasonID = result.seasonID ?? episodes.first?.id ?? 0
        return BangumiSeason(
            id: resolvedSeasonID,
            title: seasonTitle,
            coverURL: Self.absoluteURL(result.cover),
            episodes: episodes
        )
    }

    private func fetchAudioCandidates(for episode: BangumiEpisode) async throws -> [AudioCandidate] {
        var components = URLComponents(string: "\(config.apiBase)/pgc/player/web/playurl")
        components?.queryItems = [
            URLQueryItem(name: "avid", value: "\(episode.aid)"),
            URLQueryItem(name: "cid", value: "\(episode.cid)"),
            URLQueryItem(name: "ep_id", value: "\(episode.id)"),
            URLQueryItem(name: "qn", value: "127"),
            URLQueryItem(name: "fnval", value: "4048"),
            URLQueryItem(name: "fnver", value: "0"),
            URLQueryItem(name: "fourk", value: "1"),
        ]
        guard let url = components?.url else { throw BilibiliError.apiFailed("地址无效") }
        let response: PlayURLResponse = try await getJSON(url)
        if response.code != 0 {
            if response.code == -101 { throw BilibiliError.notLoggedIn }
            throw BilibiliError.noPermission(response.message ?? "code \(response.code)")
        }
        guard let dash = response.result?.dash else {
            throw BilibiliError.noPermission(response.message ?? "没有返回音频流")
        }
        return Self.audioCandidates(from: dash)
    }

    private func getJSON<T: Decodable>(_ url: URL) async throws -> T {
        var request = URLRequest(url: url)
        request.timeoutInterval = config.requestTimeout
        request.setValue(config.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(config.referer, forHTTPHeaderField: "Referer")
        if let cookie = BilibiliCookieStore.header() {
            request.setValue(cookie, forHTTPHeaderField: "Cookie")
        }
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw BilibiliError.apiFailed("HTTP \(http.statusCode)")
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    // MARK: - 音质选择

    private struct AudioCandidate {
        let label: String
        let urls: [URL]
        let bandwidth: Int
    }

    private static func audioCandidates(from dash: DashDTO) -> [AudioCandidate] {
        var result: [AudioCandidate] = []
        if let flac = dash.flac?.audio {
            append(&result, flac, label: "Hi-Res")
        }
        for dolby in dash.dolby?.audio ?? [] {
            append(&result, dolby, label: "杜比")
        }
        let aac = (dash.audio ?? []).sorted { ($0.bandwidth ?? 0) > ($1.bandwidth ?? 0) }
        for item in aac {
            append(&result, item, label: label(for: item))
        }
        return result
    }

    private static func append(_ result: inout [AudioCandidate], _ audio: AudioDTO, label: String) {
        let urls = ([audio.baseUrl] + (audio.backupUrl ?? []))
            .compactMap { raw -> URL? in
                // ATS 只放行 HTTPS；B站 CDN 偶尔给 http 地址，升级后再试。
                let value = raw.hasPrefix("http://") ? "https://" + raw.dropFirst(7) : raw
                return URL(string: value)
            }
        guard !urls.isEmpty else { return }
        if result.contains(where: { $0.urls.first == urls.first }) { return }
        result.append(AudioCandidate(label: label, urls: urls, bandwidth: audio.bandwidth ?? 0))
    }

    private static func label(for audio: AudioDTO) -> String {
        switch audio.id ?? 0 {
        case 30280: return "192k"
        case 30232: return "132k"
        case 30216: return "64k"
        default:
            let kbps = (audio.bandwidth ?? 0) / 1000
            return kbps > 0 ? "\(kbps)k" : "AAC"
        }
    }

    // MARK: - 下载与校验

    private func download(
        _ candidate: AudioCandidate,
        to destination: URL,
        onStage: @Sendable @escaping (String, FetchProgress) -> Void
    ) async throws {
        var lastError: Error?
        for url in candidate.urls {
            var request = URLRequest(url: url)
            request.timeoutInterval = config.requestTimeout
            request.setValue(config.userAgent, forHTTPHeaderField: "User-Agent")
            request.setValue(config.referer, forHTTPHeaderField: "Referer")
            request.setValue("https://www.bilibili.com", forHTTPHeaderField: "Origin")
            if let cookie = BilibiliCookieStore.header() {
                request.setValue(cookie, forHTTPHeaderField: "Cookie")
            }
            do {
                try await MediaDownloader.shared.download(request, to: destination) { written, expected in
                    onStage("下载音频", FetchProgress.fromBytes(totalWritten: written, expected: expected))
                }
                return
            } catch {
                lastError = error
                try? FileManager.default.removeItem(at: destination)
            }
        }
        throw lastError ?? BilibiliError.downloadFailed("没有可用地址")
    }

    private func validateAudio(at url: URL) async throws {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard !tracks.isEmpty else { throw BilibiliError.noAudio }
        let duration = try await asset.load(.duration)
        guard duration.seconds.isFinite, duration.seconds > 1 else {
            throw BilibiliError.downloadFailed("音频时长异常")
        }
    }

    private func fetchArtwork(season: BangumiSeason, episode: BangumiEpisode) async -> Data? {
        guard let url = episode.coverURL ?? season.coverURL else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = config.requestTimeout
        request.setValue(config.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(config.referer, forHTTPHeaderField: "Referer")
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              UIImage(data: data) != nil
        else { return nil }
        return data
    }

    private nonisolated static func absoluteURL(_ raw: String?) -> URL? {
        guard let raw, !raw.isEmpty else { return nil }
        if raw.hasPrefix("//") { return URL(string: "https:" + raw) }
        return URL(string: raw)
    }
}

// MARK: - 接口 DTO

private struct SeasonResponse: Decodable {
    let code: Int
    let message: String?
    let result: SeasonResult?
}

private struct SeasonResult: Decodable {
    let seasonID: Int?
    let seasonTitle: String?
    let title: String?
    let cover: String?
    let episodes: [EpisodeDTO]?
    let section: [SeasonSectionDTO]?

    var allEpisodes: [EpisodeDTO] {
        (episodes ?? []) + (section ?? []).flatMap { $0.episodes ?? [] }
    }

    enum CodingKeys: String, CodingKey {
        case seasonID = "season_id"
        case seasonTitle = "season_title"
        case title, cover, episodes, section
    }
}

private struct SeasonSectionDTO: Decodable {
    let episodes: [EpisodeDTO]?
}

private struct EpisodeDTO: Decodable {
    let epID: Int?
    let id: Int?
    let title: String?
    let longTitle: String?
    let duration: Double?
    let cover: String?
    let badge: String?
    let aid: Int?
    let cid: Int?

    func makeEpisode() -> BangumiEpisode? {
        guard let epID = epID ?? id else { return nil }
        let durationSec = duration.map { $0 > 10000 ? $0 / 1000 : $0 }
        return BangumiEpisode(
            id: epID,
            number: title ?? "",
            longTitle: longTitle ?? "",
            aid: aid ?? 0,
            cid: cid ?? 0,
            durationSec: durationSec,
            coverURL: EpisodeDTO.url(cover),
            badge: badge
        )
    }

    private static func url(_ raw: String?) -> URL? {
        guard let raw, !raw.isEmpty else { return nil }
        if raw.hasPrefix("//") { return URL(string: "https:" + raw) }
        return URL(string: raw)
    }

    enum CodingKeys: String, CodingKey {
        case epID = "ep_id"
        case id, title
        case longTitle = "long_title"
        case duration, cover, badge, aid, cid
    }
}

private struct PlayURLResponse: Decodable {
    let code: Int
    let message: String?
    let result: PlayURLResult?
}

private struct PlayURLResult: Decodable {
    let dash: DashDTO?
}

private struct DashDTO: Decodable {
    let audio: [AudioDTO]?
    let flac: FlacDTO?
    let dolby: DolbyDTO?
}

private struct FlacDTO: Decodable {
    let audio: AudioDTO?
}

private struct DolbyDTO: Decodable {
    let audio: [AudioDTO]?

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let list = try? container.decode([AudioDTO].self, forKey: .audio) {
            audio = list
        } else if let one = try? container.decode(AudioDTO.self, forKey: .audio) {
            audio = [one]
        } else {
            audio = nil
        }
    }

    enum CodingKeys: String, CodingKey {
        case audio
    }
}

private struct AudioDTO: Decodable {
    let id: Int?
    let baseUrl: String
    let backupUrl: [String]?
    let bandwidth: Int?
    let codecs: String?

    enum CodingKeys: String, CodingKey {
        case id, bandwidth, codecs
        case baseUrl
        case baseUrlSnake = "base_url"
        case backupUrl
        case backupUrlSnake = "backup_url"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(Int.self, forKey: .id)
        bandwidth = try container.decodeIfPresent(Int.self, forKey: .bandwidth)
        codecs = try container.decodeIfPresent(String.self, forKey: .codecs)
        // B站 web playurl 同时返回 baseUrl 和 base_url；只取一个，避免重复键报错。
        if let value = try container.decodeIfPresent(String.self, forKey: .baseUrl) {
            baseUrl = value
        } else if let value = try container.decodeIfPresent(String.self, forKey: .baseUrlSnake) {
            baseUrl = value
        } else {
            throw DecodingError.keyNotFound(
                CodingKeys.baseUrl,
                .init(codingPath: decoder.codingPath, debugDescription: "缺少 baseUrl")
            )
        }
        let camel = try container.decodeIfPresent([String].self, forKey: .backupUrl)
        let snake = try container.decodeIfPresent([String].self, forKey: .backupUrlSnake)
        backupUrl = camel ?? snake
    }
}
