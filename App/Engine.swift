import ActivityKit
import AVFoundation
import Combine
import Foundation
import UIKit

// MARK: - 백그라운드 유지 (무음 오디오)
// 앱이 백그라운드에서도 계속 돌아야 잠금화면/아일랜드 가사를 바꿀 수 있어요.
// 소리 없는 오디오를 "다른 앱과 섞어서" 재생하므로 Spotify 소리는 그대로 나와요.

final class BackgroundKeeper {
    static let shared = BackgroundKeeper()
    private var player: AVAudioPlayer?
    private(set) var lastError: String?
    var isPlaying: Bool { player?.isPlaying ?? false }

    private init() {
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification,
                                               object: nil, queue: .main) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .ended else { return }
            self?.ensurePlaying()   // 전화 등이 끝나면 다시 시작
        }
    }

    func start() {
        guard player == nil else { ensurePlaying(); return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            let p = try AVAudioPlayer(data: Self.silentWAV())
            p.numberOfLoops = -1
            p.volume = 1   // 샘플 자체가 무음이라 소리는 안 나요
            p.prepareToPlay()
            p.play()
            player = p
            lastError = nil
        } catch {
            lastError = error.localizedDescription
            print("BackgroundKeeper error:", error)
        }
    }

    func ensurePlaying() {
        guard let p = player, !p.isPlaying else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        p.play()
    }

    func stop() {
        player?.stop()
        player = nil
        try? AVAudioSession.sharedInstance().setActive(false)
    }

    /// 1초짜리 무음 WAV를 메모리에서 생성
    private static func silentWAV(seconds: Int = 1, sampleRate: Int = 8000) -> Data {
        let dataSize = seconds * sampleRate * 2
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + dataSize))
        d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1)
        u32(UInt32(sampleRate)); u32(UInt32(sampleRate * 2)); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(UInt32(dataSize))
        d.append(Data(count: dataSize))
        return d
    }
}

// MARK: - Live Activity (잠금화면 · 다이내믹 아일랜드)

@MainActor
final class LiveActivityManager {
    private var activity: Activity<LyricsAttributes>?
    private var lastState: LyricsAttributes.ContentState?

    static func endAllStale() async {
        for a in Activity<LyricsAttributes>.activities {
            await a.end(nil, dismissalPolicy: .immediate)
        }
    }

    @discardableResult
    func update(_ state: LyricsAttributes.ContentState) async -> String? {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return "실시간 현황이 꺼져 있음" }
        if state == lastState { return nil }
        lastState = state
        let content = ActivityContent(state: state, staleDate: nil)

        if let activity, activity.activityState == .active || activity.activityState == .stale {
            await activity.update(content)
            return "아일랜드 갱신"
        } else {
            // 새로 시작하는 건 앱이 화면에 떠 있을 때만 가능
            do {
                activity = try Activity.request(attributes: LyricsAttributes(appName: "가사"),
                                                content: content, pushType: nil)
                return "아일랜드 시작"
            } catch {
                activity = nil
                lastState = nil
                return "아일랜드 시작 실패: \(error.localizedDescription)"
            }
        }
    }

    func end() async {
        lastState = nil
        guard let activity else { return }
        self.activity = nil
        await activity.end(nil, dismissalPolicy: .immediate)
    }
}

// MARK: - 가사 엔진: 재생 위치 추적 + 현재 줄 계산 + 아일랜드 갱신

@MainActor
final class LyricsEngine: ObservableObject {
    @Published var nowPlaying: NowPlaying?
    @Published var lines: [LyricLine] = []
    @Published var currentIndex: Int?
    @Published var status = "Spotify에서 음악을 재생해 주세요"

    @Published var offset: Double {
        didSet { UserDefaults.standard.set(offset, forKey: "offset") }
    }
    @Published var liveActivityOn: Bool {
        didSet {
            UserDefaults.standard.set(liveActivityOn, forKey: "live_on")
            if liveActivityOn { pushLiveActivity() } else { Task { await live.end() } }
        }
    }
    @Published var keepAliveOn: Bool {
        didSet {
            UserDefaults.standard.set(keepAliveOn, forKey: "keep_alive")
            if keepAliveOn { BackgroundKeeper.shared.start() } else { BackgroundKeeper.shared.stop() }
        }
    }

    var isSynced: Bool { (lines.first?.time ?? -1) >= 0 }

    // MARK: 앨범 아트 · 대표 색
    static let defaultAccent = UIColor(red: 0.42, green: 0.26, blue: 0.78, alpha: 1)
    @Published var artwork: UIImage?
    @Published var accent: UIColor = LyricsEngine.defaultAccent
    var accentHex: String { accent.hexString }
    var currentPosition: Double { songPosition }

    private func loadArtwork(for np: NowPlaying) {
        guard let url = np.artworkURL else {
            artwork = nil
            accent = Self.defaultAccent
            LyricsPiPManager.shared.setArtwork(nil, accent: accent)
            return
        }
        Task {
            guard let result = try? await URLSession.shared.data(from: url),
                  let image = UIImage(data: result.0) else { return }
            guard self.loadedTrackID == np.trackID else { return }
            let color = (image.averageColor() ?? Self.defaultAccent).tunedAccent()
            self.artwork = image
            self.accent = color
            LyricsPiPManager.shared.setArtwork(image, accent: color)
            self.pushLiveActivity()
        }
    }

    // MARK: 진단 기록
    @Published var debugLog: [String] = []
    private let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    func log(_ message: String) {
        debugLog.append("\(timeFormatter.string(from: Date())) \(message)")
        if debugLog.count > 80 { debugLog.removeFirst(debugLog.count - 80) }
    }

    private var appStateText: String {
        let app = UIApplication.shared
        switch app.applicationState {
        case .active: return "앱화면"
        case .inactive: return "전환중"
        case .background:
            let t = app.backgroundTimeRemaining
            return t > 100_000 ? "백그라운드(무제한)" : "백그라운드(\(Int(t))초 남음)"
        @unknown default: return "?"
        }
    }

    private let live = LiveActivityManager()
    private var lastFetch = Date()
    private var loadedTrackID: String?
    private var pollTask: Task<Void, Never>?
    private var tickTask: Task<Void, Never>?

    init() {
        let d = UserDefaults.standard
        offset = d.object(forKey: "offset") as? Double ?? 0.3
        liveActivityOn = d.object(forKey: "live_on") as? Bool ?? true
        keepAliveOn = d.object(forKey: "keep_alive") as? Bool ?? true
        LyricsPiPManager.shared.onLog = { [weak self] msg in
            Task { @MainActor in self?.log(msg) }
        }
    }

    func start(auth: SpotifyAuth) {
        guard pollTask == nil else { return }
        if keepAliveOn { BackgroundKeeper.shared.start() }

        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.poll(auth: auth)
                try? await Task.sleep(nanoseconds: UInt64(Config.pollInterval * 1_000_000_000))
            }
        }
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.tick()
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }
    }

    func stop() {
        pollTask?.cancel()
        tickTask?.cancel()
        pollTask = nil
        tickTask = nil
        BackgroundKeeper.shared.stop()
        Task { await live.end() }
    }

    /// 지금 곡의 실제 재생 위치(초) 추정
    private var songPosition: Double {
        guard let np = nowPlaying else { return 0 }
        var p = Double(np.progressMs) / 1000
        if np.isPlaying { p += Date().timeIntervalSince(lastFetch) }
        return p
    }

    private func poll(auth: SpotifyAuth) async {
        do {
            let token = try await auth.validToken()
            let np = try await SpotifyAPI.currentlyPlaying(token: token)
            let wasPlaying = nowPlaying?.isPlaying
            nowPlaying = np
            lastFetch = Date()
            if keepAliveOn { BackgroundKeeper.shared.ensurePlaying() }
            LyricsPiPManager.shared.render()
            let keeper = BackgroundKeeper.shared
            log("poll \(np?.isPlaying == true ? "▶" : "⏸") \(appStateText) 무음:\(keeper.isPlaying ? "on" : "off")\(keeper.lastError.map { " 오류:" + $0 } ?? "")")

            guard let np else {
                status = "Spotify에서 음악을 재생해 주세요"
                if loadedTrackID != nil {
                    loadedTrackID = nil
                    lines = []
                    currentIndex = nil
                    await live.end()
                }
                return
            }

            if np.trackID != loadedTrackID {
                loadedTrackID = np.trackID
                lines = []
                currentIndex = nil
                status = "가사 찾는 중…"
                loadArtwork(for: np)
                pushLiveActivity()
                let found = await LyricsAPI.fetch(for: np)
                guard loadedTrackID == np.trackID else { return }
                lines = found
                status = found.isEmpty ? "가사를 찾지 못했어요" : ""
                pushLiveActivity()
            } else if wasPlaying != np.isPlaying {
                pushLiveActivity()
            }
        } catch {
            if (error as? URLError)?.code == .userAuthenticationRequired {
                auth.invalidateAccessToken()
            }
            status = "연결 오류: \(error.localizedDescription)"
            log("오류: \(error.localizedDescription)")
        }
    }

    private func tick() {
        guard isSynced else { return }
        let p = songPosition + offset
        let idx = lines.lastIndex(where: { $0.time <= p })
        if idx != currentIndex {
            currentIndex = idx
            pushLiveActivity()
        }
    }

    private func pushLiveActivity() {
        guard let np = nowPlaying else { return }

        var cur = "♪"
        var nxt = ""
        if lines.isEmpty {
            cur = status.isEmpty ? "♪" : status
        } else if !isSynced {
            cur = "싱크 가사가 없는 곡이에요"
        } else if let i = currentIndex {
            cur = lines[i].text
            nxt = i + 1 < lines.count ? lines[i + 1].text : ""
        } else {
            nxt = lines[0].text
        }

        LyricsPiPManager.shared.update(title: np.title, artist: np.artist, current: cur, next: nxt)
        guard liveActivityOn else { return }

        let pos = songPosition
        let duration = Double(np.durationMs) / 1000
        let start = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 - pos).rounded())
        let state = LyricsAttributes.ContentState(
            title: np.title,
            artist: np.artist,
            currentLine: cur,
            nextLine: nxt,
            isPlaying: np.isPlaying,
            trackStart: start,
            trackEnd: start.addingTimeInterval(max(duration, 1)),
            progress: duration > 0 ? pos / duration : 0,
            accentHex: accent.hexString
        )
        let preview = String(cur.prefix(10))
        Task {
            if let result = await live.update(state) {
                self.log("\(result) · \(preview)")
            }
        }
    }
}


// MARK: - 앨범 색 뽑기

extension UIImage {
    /// 앨범 아트를 16x16으로 줄여서 평균 색 계산
    func averageColor() -> UIColor? {
        guard let cg = cgImage else { return nil }
        let n = 16
        var px = [UInt8](repeating: 0, count: n * n * 4)
        let ok: Bool = px.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: n, height: n, bitsPerComponent: 8,
                                      bytesPerRow: n * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        guard ok else { return nil }
        var r = 0.0, g = 0.0, b = 0.0, weightSum = 0.0
        for i in stride(from: 0, to: px.count, by: 4) {
            let pr = Double(px[i]) / 255, pg = Double(px[i + 1]) / 255, pb = Double(px[i + 2]) / 255
            // 채도가 높은 픽셀에 가중치를 더 줘서 칙칙한 색을 피함
            let maxC = max(pr, pg, pb), minC = min(pr, pg, pb)
            let w = 0.15 + (maxC - minC) * 2
            r += pr * w; g += pg * w; b += pb * w; weightSum += w
        }
        guard weightSum > 0 else { return nil }
        return UIColor(red: r / weightSum, green: g / weightSum, blue: b / weightSum, alpha: 1)
    }
}

extension UIColor {
    /// 배경으로 쓰기 좋게 채도·밝기 보정
    func tunedAccent() -> UIColor {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return UIColor(hue: h, saturation: min(1, max(s, 0.45) * 1.1),
                       brightness: min(max(b, 0.45), 0.72), alpha: 1)
    }

    var hexString: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "%02X%02X%02X",
                      Int(max(0, min(1, r)) * 255), Int(max(0, min(1, g)) * 255), Int(max(0, min(1, b)) * 255))
    }
}
