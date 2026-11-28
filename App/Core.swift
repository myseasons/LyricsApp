import AuthenticationServices
import Combine
import CryptoKit
import Foundation
import UIKit

// MARK: - 설정

enum Config {
    static let redirectURI = "dynlyrics://callback"
    static let callbackScheme = "dynlyrics"
    static let scopes = "user-read-currently-playing user-read-playback-state"
    static let pollInterval: Double = 3   // Spotify에 재생 상태를 묻는 간격(초)

    /// Client ID는 코드에 넣지 않고 앱 화면에서 입력 → 기기에 저장
    static var clientID: String {
        get { UserDefaults.standard.string(forKey: "client_id") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "client_id") }
    }
}

// MARK: - 모델

struct LyricLine: Identifiable, Equatable {
    let id = UUID()
    let time: Double      // 초. 싱크 없는 가사는 -1
    let text: String
}

struct NowPlaying: Equatable {
    let trackID: String
    let title: String
    let artist: String
    let album: String
    let durationMs: Int
    let progressMs: Int
    let isPlaying: Bool
    let artworkURL: URL?
}

// MARK: - Spotify 로그인 (PKCE)

@MainActor
final class SpotifyAuth: ObservableObject {
    @Published private(set) var isLoggedIn = false

    private var accessToken: String?
    private var expiry: Date = .distantPast
    private var authSession: ASWebAuthenticationSession?
    private var anchorProvider: AuthAnchorProvider?

    private var refreshToken: String? {
        get { UserDefaults.standard.string(forKey: "sp_refresh_token") }
        set { UserDefaults.standard.set(newValue, forKey: "sp_refresh_token") }
    }

    init() {
        isLoggedIn = refreshToken != nil
    }

    func login() async throws {
        let verifier = Self.randomString(length: 64)
        var comps = URLComponents(string: "https://accounts.spotify.com/authorize")!
        comps.queryItems = [
            URLQueryItem(name: "client_id", value: Config.clientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: Config.redirectURI),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: Self.codeChallenge(for: verifier)),
            URLQueryItem(name: "scope", value: Config.scopes)
        ]

        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first { $0.isKeyWindow } ?? ASPresentationAnchor()
        let provider = AuthAnchorProvider(anchor: window)
        anchorProvider = provider

        defer {
            authSession = nil
            anchorProvider = nil
        }

        let callbackURL: URL = try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: comps.url!,
                                                     callbackURLScheme: Config.callbackScheme) { url, error in
                if let url {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(throwing: error ?? URLError(.cancelled))
                }
            }
            session.presentationContextProvider = provider
            session.prefersEphemeralWebBrowserSession = false
            self.authSession = session
            session.start()
        }

        let items = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if let err = items.first(where: { $0.name == "error" })?.value {
            throw NSError(domain: "Spotify", code: 1, userInfo: [NSLocalizedDescriptionKey: "Spotify 로그인 거부: \(err)"])
        }
        guard let code = items.first(where: { $0.name == "code" })?.value else {
            throw URLError(.badServerResponse)
        }

        try await requestToken([
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": Config.redirectURI,
            "client_id": Config.clientID,
            "code_verifier": verifier
        ])
        isLoggedIn = true
    }

    func logout() {
        accessToken = nil
        expiry = .distantPast
        refreshToken = nil
        isLoggedIn = false
    }

    func invalidateAccessToken() {
        expiry = .distantPast
    }

    func validToken() async throws -> String {
        if let token = accessToken, Date() < expiry { return token }
        guard let refresh = refreshToken else { throw URLError(.userAuthenticationRequired) }
        try await requestToken([
            "grant_type": "refresh_token",
            "refresh_token": refresh,
            "client_id": Config.clientID
        ])
        guard let token = accessToken else { throw URLError(.userAuthenticationRequired) }
        return token
    }

    private struct TokenResponse: Decodable {
        let access_token: String
        let expires_in: Int
        let refresh_token: String?
    }

    private func requestToken(_ params: [String: String]) async throws {
        var req = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = Self.formEncode(params).data(using: .utf8)

        let (data, response) = try await URLSession.shared.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            if status == 400 || status == 401 { logout() }
            let detail = String(data: data, encoding: .utf8) ?? ""
            throw NSError(domain: "Spotify", code: status,
                          userInfo: [NSLocalizedDescriptionKey: "토큰 오류 \(status) \(detail)"])
        }
        let token = try JSONDecoder().decode(TokenResponse.self, from: data)
        accessToken = token.access_token
        expiry = Date().addingTimeInterval(Double(token.expires_in - 60))
        if let newRefresh = token.refresh_token { refreshToken = newRefresh }
    }

    private static func randomString(length: Int) -> String {
        let chars = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return String((0..<length).map { _ in chars.randomElement()! })
    }

    private static func codeChallenge(for verifier: String) -> String {
        let hash = SHA256.hash(data: Data(verifier.utf8))
        return Data(hash).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func formEncode(_ params: [String: String]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return params.map { key, value in
            "\(key)=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value)"
        }.joined(separator: "&")
    }
}

final class AuthAnchorProvider: NSObject, ASWebAuthenticationPresentationContextProviding {
    let anchor: ASPresentationAnchor
    init(anchor: ASPresentationAnchor) { self.anchor = anchor }
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor { anchor }
}

// MARK: - Spotify 현재 재생 곡

enum SpotifyAPI {
    private struct Response: Decodable {
        let progress_ms: Int?
        let is_playing: Bool
        let item: Item?

        struct Item: Decodable {
            let id: String?
            let name: String
            let duration_ms: Int
            let artists: [Artist]?
            let album: Album?
        }
        struct Artist: Decodable { let name: String }
        struct Album: Decodable { let name: String; let images: [Image] }
        struct Image: Decodable { let url: String }
    }

    static func currentlyPlaying(token: String) async throws -> NowPlaying? {
        var req = URLRequest(url: URL(string: "https://api.spotify.com/v1/me/player/currently-playing")!)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await URLSession.shared.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 204 { return nil }
        if status == 401 { throw URLError(.userAuthenticationRequired) }
        guard status == 200 else {
            throw NSError(domain: "Spotify", code: status,
                          userInfo: [NSLocalizedDescriptionKey: "Spotify 오류 \(status)"])
        }

        let r = try JSONDecoder().decode(Response.self, from: data)
        guard let item = r.item else { return nil }

        return NowPlaying(
            trackID: item.id ?? "\(item.name)-\(item.duration_ms)",
            title: item.name,
            artist: item.artists?.map(\.name).joined(separator: ", ") ?? "",
            album: item.album?.name ?? "",
            durationMs: item.duration_ms,
            progressMs: r.progress_ms ?? 0,
            isPlaying: r.is_playing,
            artworkURL: item.album?.images.first.flatMap { URL(string: $0.url) }
        )
    }
}

// MARK: - LRCLIB 가사

enum LyricsResult {
    case synced([LyricLine])
    case plain([LyricLine])
    case instrumental
    case notFound
}

/// LRCLIB 검색 결과 한 건
struct LyricsCandidate: Identifiable, Decodable, Hashable {
    let id: Int
    let trackName: String?
    let artistName: String?
    let albumName: String?
    let duration: Double?
    let instrumental: Bool?
    let plainLyrics: String?
    let syncedLyrics: String?
}

enum LyricsAPI {
    // MARK: 자동 검색

    static func fetch(for np: NowPlaying) async -> LyricsResult {
        // 0) 사용자가 직접 골라둔 가사가 있으면 그걸 사용
        if let id = UserDefaults.standard.object(forKey: overrideKey(np.trackID)) as? Int,
           let picked: LyricsCandidate = try? await get(URL(string: "https://lrclib.net/api/get/\(id)")!) {
            return result(from: picked)
        }

        let artist = np.artist.components(separatedBy: ", ").first ?? np.artist
        let duration = Double(np.durationMs) / 1000
        let cleanTitle = clean(np.title)
        var plainFallback: LyricsCandidate?

        // 1) 정확히 일치 (원래 제목 → 꼬리 뗀 제목)
        for title in Array(Set([np.title, cleanTitle])) {
            if let c = await exact(title: title, artist: artist, album: np.album, duration: duration) {
                if c.syncedLyrics != nil || c.instrumental == true { return result(from: c) }
                if c.plainLyrics != nil { plainFallback = plainFallback ?? c }
            }
        }

        // 2) 제목+가수 검색 → 자유 검색 순서로 넓혀가며 찾기
        var candidates = await search(track: cleanTitle, artist: artist)
        if !candidates.contains(where: { $0.syncedLyrics != nil }) {
            candidates += await search(query: "\(cleanTitle) \(artist)")
        }
        if let best = pickBest(candidates, duration: duration) {
            if best.syncedLyrics != nil || best.instrumental == true || plainFallback == nil {
                return result(from: best)
            }
        }
        if let plainFallback { return result(from: plainFallback) }
        return .notFound
    }

    // MARK: 직접 검색 · 지정

    static func search(query: String) async -> [LyricsCandidate] {
        var c = URLComponents(string: "https://lrclib.net/api/search")!
        c.queryItems = [URLQueryItem(name: "q", value: query)]
        return (try? await get(c.url!)) ?? []
    }

    static func setOverride(trackID: String, id: Int) {
        UserDefaults.standard.set(id, forKey: overrideKey(trackID))
    }

    static func clearOverride(trackID: String) {
        UserDefaults.standard.removeObject(forKey: overrideKey(trackID))
    }

    static func hasOverride(trackID: String) -> Bool {
        UserDefaults.standard.object(forKey: overrideKey(trackID)) != nil
    }

    static func result(from c: LyricsCandidate) -> LyricsResult {
        if let synced = c.syncedLyrics, !synced.isEmpty {
            let lines = parseLRC(synced)
            if !lines.isEmpty { return .synced(lines) }
        }
        if c.instrumental == true { return .instrumental }
        if let plain = c.plainLyrics, !plain.isEmpty {
            return .plain(plain.components(separatedBy: .newlines).map { LyricLine(time: -1, text: $0) })
        }
        return .notFound
    }

    // MARK: 내부

    private static func overrideKey(_ trackID: String) -> String { "lyrics_override_\(trackID)" }

    /// "(feat. ~)", "[Remastered]", " - Live" 같은 꼬리 떼기
    static func clean(_ title: String) -> String {
        var t = title.replacingOccurrences(of: #"\s*[\(\[\{][^\)\]\}]*[\)\]\}]"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\s+-\s+.*$"#, with: "", options: .regularExpression)
        t = t.trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? title : t
    }

    private static func exact(title: String, artist: String, album: String, duration: Double) async -> LyricsCandidate? {
        var c = URLComponents(string: "https://lrclib.net/api/get")!
        c.queryItems = [
            URLQueryItem(name: "track_name", value: title),
            URLQueryItem(name: "artist_name", value: artist),
            URLQueryItem(name: "album_name", value: album),
            URLQueryItem(name: "duration", value: String(Int(duration.rounded())))
        ]
        return try? await get(c.url!)
    }

    private static func search(track: String, artist: String) async -> [LyricsCandidate] {
        var c = URLComponents(string: "https://lrclib.net/api/search")!
        c.queryItems = [
            URLQueryItem(name: "track_name", value: track),
            URLQueryItem(name: "artist_name", value: artist)
        ]
        return (try? await get(c.url!)) ?? []
    }

    /// 길이가 비슷한 것 중 싱크 가사 > 연주곡 > 일반 가사 순으로 고르기
    private static func pickBest(_ list: [LyricsCandidate], duration: Double) -> LyricsCandidate? {
        let close = list.filter { c in
            guard let d = c.duration, duration > 0 else { return true }
            return abs(d - duration) <= 5
        }
        let pool = close.isEmpty ? [] : close
        return pool.first(where: { $0.syncedLyrics != nil })
            ?? pool.first(where: { $0.instrumental == true })
            ?? pool.first(where: { $0.plainLyrics != nil })
    }

    private static func get<T: Decodable>(_ url: URL) async throws -> T {
        var req = URLRequest(url: url)
        req.setValue("DynLyricsClone/1.1 (personal use)", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 10
        let (data, response) = try await URLSession.shared.data(for: req)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw URLError(.fileDoesNotExist)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    static func parseLRC(_ text: String) -> [LyricLine] {
        let regex = try! NSRegularExpression(pattern: #"\[(\d+):(\d+(?:\.\d+)?)\]"#)
        var lines: [LyricLine] = []
        for raw in text.components(separatedBy: .newlines) {
            let ns = raw as NSString
            let matches = regex.matches(in: raw, range: NSRange(location: 0, length: ns.length))
            guard let last = matches.last else { continue }
            let lyric = ns.substring(from: last.range.location + last.range.length)
                .trimmingCharacters(in: .whitespaces)
            for m in matches {
                let minutes = Double(ns.substring(with: m.range(at: 1))) ?? 0
                let seconds = Double(ns.substring(with: m.range(at: 2))) ?? 0
                lines.append(LyricLine(time: minutes * 60 + seconds, text: lyric))
            }
        }
        return lines.sorted { $0.time < $1.time }
    }
}
