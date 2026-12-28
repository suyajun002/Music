// 用途：B站音频取流。支持番剧合集/单集（ss/ep）和普通投稿视频（BV/av），
// 只取 DASH 音频流（不下载画面），优先 Hi-Res / 杜比 / 高码率 AAC，落成 m4a 后按歌曲展示。
// 登录态来自 App 内 WKWebView 登录后存进钥匙串的 cookie。
import AVFoundation
import CryptoKit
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
        case .linkFormat: return "链接里没认出番剧、单集或视频编号"
        case .shortLinkFailed: return "短链接解析失败，链接可能已失效"
        case .notLoggedIn: return "还没登录 B 站：去设置 → B 站登录，登录后再试"
        case .noPermission(let detail): return "这个内容当前账号看不了：\(detail)"
        case .noAudio: return "这个内容没有可下载的音频流"
        case .apiFailed(let detail): return "B 站接口返回异常：\(detail)"
        case .downloadFailed(let detail): return "音频下载失败：\(detail)"
        }
    }
}

enum BilibiliTarget {
    case season(BangumiSeason)
    case episode(URL)
    case video(URL)
}

actor BilibiliExtractor: MediaExtracting {
    private let config = BilibiliConfig()
    private var wbiKeyCache: (key: String, date: Date)?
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

    /// 从链接里抠普通投稿视频的 BV 号。支持 `/video/BV1qD4y1U7fs/` 和 `?bvid=`。
    nonisolated static func videoID(of url: URL) -> String? {
        if let match = firstMatch(in: url.path, pattern: #"/video/(BV[0-9A-Za-z]{10})"#) {
            return match
        }
        if let value = queryValue("bvid", in: url), value.hasPrefix("BV"), value.count == 12 {
            return value
        }
        return nil
    }

    /// 从链接里抠普通投稿视频的 av 号。支持 `/video/av123` 和 `?aid=123`。
    nonisolated static func aid(of url: URL) -> Int? {
        if let match = firstMatch(in: url.path, pattern: #"/video/av(\d+)"#) {
            return Int(match)
        }
        if let value = queryValue("aid", in: url), let id = Int(value) {
            return id
        }
        return nil
    }

    /// 普通视频的分 P 号；没有 `?p=` 时返回 nil，调用方按 P1 处理。
    nonisolated static func page(of url: URL) -> Int? {
        guard let value = queryValue("p", in: url), let page = Int(value), page > 0 else {
            return nil
        }
        return page
    }

    private nonisolated static func queryValue(_ name: String, in url: URL) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == name })?.value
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

    nonisolated static func canonicalVideoURL(bvid: String, page: Int?) -> URL {
        let page = page ?? 1
        let suffix = page > 1 ? "?p=\(page)" : ""
        return URL(string: "https://www.bilibili.com/video/\(bvid)/\(suffix)")!
    }

    nonisolated static func canonicalVideoURL(aid: Int, page: Int?) -> URL {
        let page = page ?? 1
        let suffix = page > 1 ? "?p=\(page)" : ""
        return URL(string: "https://www.bilibili.com/video/av\(aid)/\(suffix)")!
    }

    // MARK: - 提交入口

    /// 粘贴的 B 站链接先在这里分流：合集返回剧集列表，单集/普通视频返回规范链接。
    func resolveTarget(url: URL) async throws -> BilibiliTarget {
        let resolved = try await resolveRedirectIfNeeded(url)
        if let seasonID = Self.seasonID(of: resolved) {
            let season = try await fetchSeason(seasonID: seasonID, episodeID: nil)
            return .season(season)
        }
        if let episodeID = Self.episodeID(of: resolved) {
            return .episode(Self.canonicalEpisodeURL(episodeID))
        }
        if let bvid = Self.videoID(of: resolved) {
            return .video(Self.canonicalVideoURL(bvid: bvid, page: Self.page(of: resolved)))
        }
        if let aid = Self.aid(of: resolved) {
            let video = try await fetchVideoInfo(url: resolved)
            return .video(Self.canonicalVideoURL(bvid: video.bvid, page: Self.page(of: resolved)))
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
        let resolved = try await resolveRedirectIfNeeded(url)
        if let episodeID = Self.episodeID(of: resolved) {
            return try await fetchBangumi(episodeID: episodeID, to: destination, onStage: onStage)
        }
        if Self.videoID(of: resolved) != nil || Self.aid(of: resolved) != nil {
            return try await fetchRegularVideo(url: resolved, to: destination, onStage: onStage)
        }
        throw BilibiliError.linkFormat
    }

    private func fetchBangumi(
        episodeID: Int,
        to destination: URL,
        onStage: @Sendable @escaping (String, FetchProgress) -> Void
    ) async throws -> ExtractedMedia {
        onStage("解析番剧信息", .at(0.02))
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
                MusicDebug.log("B站番剧：ep\(episodeID) 选中 \(candidate.label)，已落盘")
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

    private func fetchRegularVideo(
        url: URL,
        to destination: URL,
        onStage: @Sendable @escaping (String, FetchProgress) -> Void
    ) async throws -> ExtractedMedia {
        onStage("解析视频信息", .at(0.02))
        let video = try await fetchVideoInfo(url: url)
        onStage("获取音频流", .at(0.05))
        let candidates = try await fetchVideoAudioCandidates(for: video)
        guard !candidates.isEmpty else { throw BilibiliError.noAudio }

        var lastError: Error?
        for candidate in candidates {
            do {
                onStage("下载音频", .at(0.1))
                try await download(candidate, to: destination, onStage: onStage)
                try await validateAudio(at: destination)
                let artwork = await fetchArtwork(url: video.coverURL)
                let identity = LyricsProvider.identify(video.displayTitle)
                let artist = identity.artist ?? video.owner
                let track = identity.artist != nil ? identity.track : video.displayTitle
                MusicDebug.log("B站视频：\(video.bvid) P\(video.page) 选中 \(candidate.label)，已落盘")
                return ExtractedMedia(
                    videoID: "bili_\(video.bvid)_p\(video.page)",
                    title: video.displayTitle,
                    artworkData: artwork,
                    artist: artist,
                    trackTitle: track,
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

    private func fetchVideoInfo(url: URL) async throws -> BilibiliVideo {
        var components = URLComponents(string: "\(config.apiBase)/x/web-interface/view")
        if let bvid = Self.videoID(of: url) {
            components?.queryItems = [URLQueryItem(name: "bvid", value: bvid)]
        } else if let aid = Self.aid(of: url) {
            components?.queryItems = [URLQueryItem(name: "aid", value: "\(aid)")]
        } else {
            throw BilibiliError.linkFormat
        }
        guard let apiURL = components?.url else { throw BilibiliError.apiFailed("地址无效") }
        let response: VideoViewResponse = try await getJSON(apiURL)
        if response.code != 0 {
            throw videoError(code: response.code, message: response.message)
        }
        guard let data = response.data else {
            throw BilibiliError.apiFailed("没有返回视频信息")
        }

        let pages = data.pages ?? []
        let requestedPage = Self.page(of: url) ?? 1
        if requestedPage > 1, pages.count <= 1 {
            throw BilibiliError.apiFailed("这个视频没有第 \(requestedPage) P")
        }
        let selectedPage: VideoPageDTO?
        if pages.count > 1 {
            guard let match = pages.first(where: { ($0.page ?? 0) == requestedPage }) else {
                throw BilibiliError.apiFailed("这个视频没有第 \(requestedPage) P")
            }
            selectedPage = match
        } else {
            selectedPage = pages.first
        }
        let cid = selectedPage?.cid ?? data.cid ?? 0
        guard cid > 0 else { throw BilibiliError.apiFailed("没有找到视频的 cid") }
        let bvid = data.bvid ?? Self.videoID(of: url) ?? ""
        guard !bvid.isEmpty else { throw BilibiliError.apiFailed("没有找到 BV 号") }

        return BilibiliVideo(
            bvid: bvid,
            aid: data.aid ?? Self.aid(of: url) ?? 0,
            cid: cid,
            page: pages.count > 1 ? requestedPage : 1,
            pageCount: max(pages.count, 1),
            title: data.title ?? "",
            partTitle: selectedPage?.part ?? "",
            owner: data.owner?.name ?? "B站",
            coverURL: Self.absoluteURL(data.pic),
            durationSec: selectedPage?.duration ?? data.duration
        )
    }

    private func fetchVideoAudioCandidates(for video: BilibiliVideo) async throws -> [AudioCandidate] {
        let key = try await wbiKey()
        let params: [String: String] = [
            "bvid": video.bvid,
            "cid": "\(video.cid)",
            "qn": "127",
            "fnval": "4048",
            "fnver": "0",
            "fourk": "1",
            "dm_img_list": "[]",
            "dm_img_str": Self.randomBase64(16),
            "dm_cover_img_str": Self.randomBase64(32),
            "dm_img_inter": #"{"ds":[],"wh":[3000,2100,0],"of":[10,10,0]}"#,
        ]
        let query = Self.wbiQuery(params: params, mixinKey: key)
        guard let url = URL(string: "\(config.apiBase)/x/player/wbi/playurl?\(query)") else {
            throw BilibiliError.apiFailed("地址无效")
        }
        let response: PlayerPlayURLResponse = try await getJSON(url)
        if response.code != 0 {
            throw videoError(code: response.code, message: response.message)
        }
        guard let dash = response.data?.dash else {
            throw BilibiliError.noPermission(response.message ?? "没有返回音频流")
        }
        return Self.audioCandidates(from: dash)
    }

    private func videoError(code: Int, message: String?) -> BilibiliError {
        switch code {
        case -101: return .notLoggedIn
        case -404: return .apiFailed("视频不存在或已删除")
        case -403: return .noPermission("这个视频当前账号看不了")
        case -352: return .noPermission("B站风控拦截（-352），稍后重试或重新登录")
        default: return .noPermission(message ?? "code \(code)")
        }
    }

    // MARK: - WBI 签名

    private func wbiKey() async throws -> String {
        if let cached = wbiKeyCache, Date().timeIntervalSince(cached.date) < 3600 {
            return cached.key
        }
        guard let url = URL(string: "\(config.apiBase)/x/web-interface/nav") else {
            throw BilibiliError.apiFailed("地址无效")
        }
        let response: WbiNavResponse = try await getJSON(url)
        guard let image = response.data?.wbiImg?.imgURL,
              let sub = response.data?.wbiImg?.subURL
        else {
            throw BilibiliError.apiFailed("没有拿到 WBI 签名参数")
        }
        let key = Self.mixinKey(imgURL: image, subURL: sub)
        guard key.count == 32 else {
            throw BilibiliError.apiFailed("WBI 签名参数格式异常")
        }
        wbiKeyCache = (key, Date())
        return key
    }

    private static func mixinKey(imgURL: String, subURL: String) -> String {
        let lookup = Array(stem(imgURL) + stem(subURL))
        let table = [
            46, 47, 18, 2, 53, 8, 23, 32, 15, 50, 10, 31, 58, 3, 45, 35, 27, 43, 5, 49,
            33, 9, 42, 19, 29, 28, 14, 39, 12, 38, 41, 13, 37, 48, 7, 16, 24, 55, 40,
            61, 26, 17, 0, 1, 60, 51, 30, 4, 22, 25, 54, 21, 56, 59, 6, 63, 57, 62, 11,
            36, 20, 34, 44, 52,
        ]
        let chars = table.compactMap { index in index < lookup.count ? lookup[index] : nil }
        return String(chars.prefix(32))
    }

    private static func stem(_ url: String) -> String {
        let name = url.split(separator: "/").last.map(String.init) ?? url
        return name.split(separator: ".").first.map(String.init) ?? name
    }

    private static func wbiQuery(params: [String: String], mixinKey: String) -> String {
        var filtered: [String: String] = [:]
        for (key, value) in params {
            filtered[key] = String(value.filter { !"!'()*".contains($0) })
        }
        filtered["wts"] = String(Int(Date().timeIntervalSince1970))
        let sorted = filtered.sorted { $0.key < $1.key }
        let query = sorted
            .map { "\(percentEncode($0.key))=\(percentEncode($0.value))" }
            .joined(separator: "&")
        let rid = md5Hex(query + mixinKey)
        return query + "&w_rid=" + rid
    }

    private static func percentEncode(_ value: String) -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed)?
            .replacingOccurrences(of: "%20", with: "+") ?? value
    }

    private static func md5Hex(_ text: String) -> String {
        let digest = Insecure.MD5.hash(data: Data(text.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func randomBase64(_ count: Int) -> String {
        let bytes = (0..<count).map { _ in UInt8.random(in: 0...255) }
        return Data(bytes).base64EncodedString().replacingOccurrences(of: "=", with: "")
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

    private struct BilibiliVideo {
        let bvid: String
        let aid: Int
        let cid: Int
        let page: Int
        let pageCount: Int
        let title: String
        let partTitle: String
        let owner: String
        let coverURL: URL?
        let durationSec: Double?

        var displayTitle: String {
            let main = title.trimmingCharacters(in: .whitespacesAndNewlines)
            let part = partTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            if pageCount > 1 {
                let base = part.isEmpty ? main : part
                return base.isEmpty ? "P\(page)" : "\(base) (P\(page))"
            }
            if !part.isEmpty, part != main, part.contains(" - ") {
                return part
            }
            return main.isEmpty ? "B站视频" : main
        }
    }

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
        await fetchArtwork(url: episode.coverURL ?? season.coverURL)
    }

    /// 给已有条目补封面：只取封面，不下载音频。
    func artworkData(for url: URL) async -> Data? {
        if let episodeID = Self.episodeID(of: url) {
            guard let season = try? await fetchSeason(seasonID: nil, episodeID: episodeID),
                  let episode = season.episodes.first(where: { $0.id == episodeID })
            else { return nil }
            return await fetchArtwork(url: episode.coverURL ?? season.coverURL)
        }
        if Self.videoID(of: url) != nil || Self.aid(of: url) != nil {
            guard let video = try? await fetchVideoInfo(url: url) else { return nil }
            return await fetchArtwork(url: video.coverURL)
        }
        return nil
    }

    private func fetchArtwork(url: URL?) async -> Data? {
        guard let url else { return nil }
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
        if raw.hasPrefix("http://") { return URL(string: "https://" + raw.dropFirst(7)) }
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
        if raw.hasPrefix("http://") { return URL(string: "https://" + raw.dropFirst(7)) }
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

private struct VideoViewResponse: Decodable {
    let code: Int
    let message: String?
    let data: VideoViewData?
}

private struct VideoViewData: Decodable {
    let bvid: String?
    let aid: Int?
    let title: String?
    let pic: String?
    let duration: Double?
    let cid: Int?
    let owner: VideoOwnerDTO?
    let pages: [VideoPageDTO]?
}

private struct VideoOwnerDTO: Decodable {
    let name: String?
}

private struct VideoPageDTO: Decodable {
    let cid: Int?
    let page: Int?
    let part: String?
    let duration: Double?
}

private struct PlayerPlayURLResponse: Decodable {
    let code: Int
    let message: String?
    let data: PlayerPlayURLData?
}

private struct PlayerPlayURLData: Decodable {
    let dash: DashDTO?
}

private struct WbiNavResponse: Decodable {
    let code: Int
    let data: WbiNavData?
}

private struct WbiNavData: Decodable {
    let wbiImg: WbiImgDTO?

    enum CodingKeys: String, CodingKey {
        case wbiImg = "wbi_img"
    }
}

private struct WbiImgDTO: Decodable {
    let imgURL: String?
    let subURL: String?

    enum CodingKeys: String, CodingKey {
        case imgURL = "img_url"
        case subURL = "sub_url"
    }
}
