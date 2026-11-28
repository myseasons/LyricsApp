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

enum LyricsAPI {
    private struct Result: Decodable {
        let syncedLyrics: String?
        let plainLyrics: String?
    }

    static func fetch(for np: NowPlaying) async -> [LyricLine] {
        let mainArtist = np.artist.components(separatedBy: ", ").first ?? np.artist

        var exact = URLComponents(string: "https://lrclib.net/api/get")!
        exact.queryItems = [
            URLQueryItem(name: "track_name", value: np.title),
            URLQueryItem(name: "artist_name", value: mainArtist),
            URLQueryItem(name: "album_name", value: np.album),
            URLQueryItem(name: "duration", value: String(np.durationMs / 1000))
        ]
        let exactResult: Result? = try? await get(exact.url!)
        if let synced = exactResult?.syncedLyrics { return parseLRC(synced) }

        var search = URLComponents(string: "https://lrclib.net/api/search")!
        search.queryItems = [
            URLQueryItem(name: "track_name", value: np.title),
            URLQueryItem(name: "artist_name", value: mainArtist)
        ]
        let results: [Result] = (try? await get(search.url!)) ?? []
        if let synced = results.first(where: { $0.syncedLyrics != nil })?.syncedLyrics {
            return parseLRC(synced)
        }
        let plain = exactResult?.plainLyrics ?? results.first(where: { $0.plainLyrics != nil })?.plainLyrics
        if let plain {
            return plain.components(separatedBy: .newlines).map { LyricLine(time: -1, text: $0) }
        }
        return []
    }

    private static func get<T: Decodable>(_ url: URL) async throws -> T {
        var req = URLRequest(url: url)
        req.setValue("DynLyricsClone/1.0 (personal use)", forHTTPHeaderField: "User-Agent")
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
                lines.append(LyricLine(time: minutes * 60 + seconds, text: lyric.isEmpty ? "♪" : lyric))
            }
        }
        return lines.sorted { $0.time < $1.time }
    }
}
