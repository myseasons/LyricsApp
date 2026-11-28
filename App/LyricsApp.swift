import SwiftUI
import UIKit

@main
struct LyricsApp: App {
    init() {
        // 이전 실행에서 남은 잠금화면 가사 정리
        Task { await LiveActivityManager.endAllStale() }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

/// Apple Music과 같은 SF Pro 서체
enum Theme {
    static func font(_ size: CGFloat, _ weight: Font.Weight = .bold) -> Font {
        .system(size: size, weight: weight)
    }
}

struct ContentView: View {
    @StateObject private var auth = SpotifyAuth()
    @StateObject private var engine = LyricsEngine()
    @ObservedObject private var pip = LyricsPiPManager.shared
    @Environment(\.scenePhase) private var scenePhase

    @State private var hasClientID = !Config.clientID.isEmpty
    @State private var clientIDInput = Config.clientID
    @State private var loginError: String?
    @State private var showSettings = false
    @State private var showSearch = false

    var body: some View {
        ZStack {
            LivingBackground(image: engine.backdrop, accent: Color(uiColor: engine.accent))
                .animation(.easeInOut(duration: 1.0), value: engine.accentHex)
            if !hasClientID {
                setupScreen
            } else if !auth.isLoggedIn {
                loginScreen
            } else {
                lyricsScreen
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            if hasClientID && auth.isLoggedIn { engine.start(auth: auth) }
        }
        .onChange(of: scenePhase) { _, phase in
            engine.log("화면 상태: \(phase == .active ? "앱화면" : phase == .background ? "백그라운드" : "전환중")")
            if phase == .active, hasClientID, auth.isLoggedIn { engine.start(auth: auth) }
        }
        .onChange(of: auth.isLoggedIn) { _, loggedIn in
            if !loggedIn { engine.stop() }
        }
        .sheet(isPresented: $showSettings) {
            settingsSheet
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showSearch) {
            LyricsSearchSheet(engine: engine,
                              initialQuery: searchQuery)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
    }

    private var searchQuery: String {
        guard let np = engine.nowPlaying else { return "" }
        let artist = np.artist.components(separatedBy: ", ").first ?? np.artist
        return "\(LyricsAPI.clean(np.title)) \(artist)"
    }

    private var logo: some View {
        Image("Logo")
            .resizable()
            .frame(width: 96, height: 96)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .shadow(color: Color.black.opacity(0.45), radius: 20, y: 10)
    }

    // MARK: 처음 설정 (Client ID)

    private var setupScreen: some View {
        VStack(spacing: 18) {
            logo
            Text("가사").font(Theme.font(34, .heavy))
            Text("Spotify 개발자 대시보드의\nClient ID를 붙여넣어 주세요")
                .font(Theme.font(15, .medium))
                .foregroundStyle(Color.white.opacity(0.7))
                .multilineTextAlignment(.center)
            TextField("Client ID", text: $clientIDInput)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.system(.body, design: .monospaced))
                .padding(14)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            Text("Redirect URI: \(Config.redirectURI)")
                .font(.caption)
                .foregroundStyle(Color.white.opacity(0.5))
            Button {
                let v = clientIDInput.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !v.isEmpty else { return }
                Config.clientID = v
                hasClientID = true
            } label: {
                Text("저장")
                    .font(Theme.font(17, .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
                    .background(Color.white, in: Capsule())
                    .foregroundStyle(Color.black)
            }
        }
        .padding(28)
    }

    // MARK: 로그인

    private var loginScreen: some View {
        VStack(spacing: 18) {
            Spacer()
            logo
            Text("가사").font(Theme.font(40, .heavy))
            Text("듣는 노래의 가사를\n아일랜드와 플로팅 창에 띄워드려요")
                .font(Theme.font(16, .medium))
                .foregroundStyle(Color.white.opacity(0.7))
                .multilineTextAlignment(.center)
            Spacer()
            Button {
                Task {
                    do {
                        loginError = nil
                        try await auth.login()
                        engine.start(auth: auth)
                    } catch {
                        loginError = "로그인 실패: \(error.localizedDescription)"
                    }
                }
            } label: {
                Text("Spotify로 로그인")
                    .font(Theme.font(17, .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(Color(red: 0.12, green: 0.84, blue: 0.38), in: Capsule())
                    .foregroundStyle(Color.black)
            }
            if let loginError {
                Text(loginError)
                    .font(.footnote)
                    .foregroundStyle(Color.red)
                    .multilineTextAlignment(.center)
            }
            Button("Client ID 다시 입력") { hasClientID = false }
                .font(.footnote)
                .foregroundStyle(Color.white.opacity(0.5))
        }
        .padding(28)
    }

    // MARK: 가사 화면

    private var lyricsScreen: some View {
        VStack(spacing: 0) {
            header
            Group {
                switch engine.lyricsState {
                case .synced:
                    AppleMusicLyricsView(engine: engine)
                case .plain:
                    plainLyricsView
                case .instrumental:
                    instrumentalView
                case .notFound:
                    notFoundView
                case .loading:
                    loadingView
                case .idle:
                    idleView
                }
            }
            .frame(maxHeight: .infinity)
            .transition(.opacity)
            .animation(.easeInOut(duration: 0.35), value: engine.lyricsState)
            bottomBar
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            artworkView(size: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text(engine.nowPlaying?.title ?? "재생 중인 곡 없음")
                    .font(Theme.font(17, .semibold))
                    .lineLimit(1)
                Text(engine.nowPlaying?.artist ?? "Spotify에서 노래를 틀어주세요")
                    .font(Theme.font(15, .regular))
                    .foregroundStyle(Color.white.opacity(0.6))
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            circleButton("text.magnifyingglass") { showSearch = true }
                .opacity(engine.nowPlaying == nil ? 0 : 1)
            circleButton("ellipsis") { showSettings = true }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    private func circleButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 38, height: 38)
                .background(Color.white.opacity(0.14), in: Circle())
        }
        .foregroundStyle(Color.white)
    }

    private func artworkView(size: CGFloat) -> some View {
        Group {
            if let art = engine.artwork {
                Image(uiImage: art).resizable().scaledToFill()
            } else {
                ZStack {
                    Color.white.opacity(0.1)
                    Image(systemName: "music.note")
                        .font(.system(size: size * 0.4, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.5))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.18, style: .continuous))
        .shadow(color: Color.black.opacity(0.3), radius: 10, y: 5)
    }

    // MARK: 가사 상태별 화면

    private var idleView: some View {
        stateMessage(symbol: "play.circle",
                     title: engine.status.isEmpty ? "Spotify에서 노래를 틀어주세요" : engine.status,
                     subtitle: "재생을 시작하면 가사가 자동으로 나와요")
    }

    private var loadingView: some View {
        VStack(spacing: 18) {
            Spacer()
            BreathingDots(progress: nil)
            Text("가사를 불러오는 중")
                .font(Theme.font(17, .semibold))
                .foregroundStyle(Color.white.opacity(0.6))
            Spacer()
        }
    }

    private var instrumentalView: some View {
        VStack(spacing: 22) {
            Spacer()
            EqualizerBars(playing: engine.nowPlaying?.isPlaying ?? false)
                .frame(width: 120, height: 70)
            Text("연주곡이에요")
                .font(Theme.font(28, .bold))
            Text("가사 없이 음악을 즐겨보세요")
                .font(Theme.font(16, .regular))
                .foregroundStyle(Color.white.opacity(0.6))
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private var notFoundView: some View {
        VStack(spacing: 16) {
            Spacer()
            artworkView(size: 170)
                .shadow(color: Color.black.opacity(0.35), radius: 24, y: 12)
            VStack(spacing: 6) {
                Text("가사가 아직 등록되지 않은 곡이에요")
                    .font(Theme.font(20, .bold))
                    .multilineTextAlignment(.center)
                Text("직접 검색해서 맞는 가사를 골라주면\n다음부터는 이 곡에 자동으로 붙어요")
                    .font(Theme.font(15, .regular))
                    .foregroundStyle(Color.white.opacity(0.6))
                    .multilineTextAlignment(.center)
            }
            .padding(.top, 6)
            HStack(spacing: 10) {
                Button { showSearch = true } label: {
                    Label("직접 찾기", systemImage: "magnifyingglass")
                        .font(Theme.font(16, .semibold))
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                        .background(Color.white, in: Capsule())
                        .foregroundStyle(Color.black)
                }
                Button { engine.reloadLyrics() } label: {
                    Label("다시 시도", systemImage: "arrow.clockwise")
                        .font(Theme.font(16, .semibold))
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                        .background(Color.white.opacity(0.16), in: Capsule())
                        .foregroundStyle(Color.white)
                }
            }
            .padding(.top, 4)
            Spacer()
        }
        .padding(.horizontal, 24)
    }

    private var plainLyricsView: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                Label("싱크 정보가 없어서 전체 가사만 보여드려요", systemImage: "info.circle")
                    .font(Theme.font(13, .medium))
                    .foregroundStyle(Color.white.opacity(0.6))
                    .padding(.bottom, 8)
                ForEach(engine.rows) { row in
                    Text(row.text.isEmpty ? " " : row.text)
                        .font(Theme.font(24, .bold))
                        .foregroundStyle(Color.white.opacity(0.85))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 20)
        }
        .mask(edgeFade)
    }

    private func stateMessage(symbol: String, title: String, subtitle: String) -> some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: symbol)
                .font(.system(size: 46, weight: .light))
                .foregroundStyle(Color.white.opacity(0.5))
            Text(title)
                .font(Theme.font(19, .bold))
                .multilineTextAlignment(.center)
            Text(subtitle)
                .font(Theme.font(15, .regular))
                .foregroundStyle(Color.white.opacity(0.55))
                .multilineTextAlignment(.center)
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
    }

    private var edgeFade: some View {
        LinearGradient(stops: [
            .init(color: Color.clear, location: 0),
            .init(color: Color.black, location: 0.06),
            .init(color: Color.black, location: 0.88),
            .init(color: Color.clear, location: 1)
        ], startPoint: .top, endPoint: .bottom)
    }

    // MARK: 아래쪽: 진행바 + 플로팅 가사

    private var bottomBar: some View {
        VStack(spacing: 14) {
            if engine.nowPlaying != nil {
                progressBar
            }
            pipCard
        }
        .padding(.horizontal, 20)
        .padding(.top, 6)
        .padding(.bottom, 10)
    }

    private var progressBar: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            let pos = engine.currentPosition
            let dur = Double(engine.nowPlaying?.durationMs ?? 0) / 1000
            let ratio = dur > 0 ? min(1, max(0, pos / dur)) : 0
            VStack(spacing: 6) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.2))
                        Capsule().fill(Color.white.opacity(0.85)).frame(width: geo.size.width * ratio)
                    }
                }
                .frame(height: 4)
                HStack {
                    Text(timeString(pos))
                    Spacer()
                    Text("-" + timeString(max(0, dur - pos)))
                }
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .foregroundStyle(Color.white.opacity(0.5))
            }
        }
    }

    private func timeString(_ t: Double) -> String {
        let s = max(0, Int(t))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    private var pipCard: some View {
        HStack(spacing: 12) {
            PiPLayerView()
                .frame(width: 150, height: 50)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text("플로팅 가사").font(Theme.font(15, .semibold))
                Text(pip.isActive ? "화면 위에 떠 있어요" : "나가면 자동으로 떠요")
                    .font(Theme.font(12, .regular))
                    .foregroundStyle(Color.white.opacity(0.6))
            }
            Spacer(minLength: 0)
            Button {
                if pip.isActive { pip.stop() } else { pip.start() }
            } label: {
                Image(systemName: pip.isActive ? "pip.exit" : "pip.enter")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 40, height: 40)
                    .background(Color.white, in: Circle())
                    .foregroundStyle(Color.black)
            }
            .disabled(!pip.isPossible && !pip.isActive)
            .opacity(!pip.isPossible && !pip.isActive ? 0.4 : 1)
        }
        .padding(10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    // MARK: 설정

    private var settingsSheet: some View {
        NavigationStack {
            Form {
                Section("싱크") {
                    Stepper(value: $engine.offset, in: -3...3, step: 0.1) {
                        Text("가사 타이밍: \(engine.offset, specifier: "%+.1f")초")
                    }
                    Text("가사가 늦게 바뀌면 +, 빨리 바뀌면 − 로 조절하세요.")
                        .font(.footnote).foregroundStyle(Color.secondary)
                }
                if engine.nowPlaying != nil {
                    Section("이 곡의 가사") {
                        Button("가사 직접 찾기") {
                            showSettings = false
                            showSearch = true
                        }
                        Button("가사 다시 불러오기") {
                            engine.reloadLyrics()
                            showSettings = false
                        }
                        if engine.hasManualLyrics {
                            Button("직접 고른 가사 해제", role: .destructive) {
                                engine.clearManualLyrics()
                                showSettings = false
                            }
                        }
                    }
                }
                Section("표시") {
                    Toggle("잠금화면 · 다이내믹 아일랜드 가사", isOn: $engine.liveActivityOn)
                    Toggle("백그라운드에서 계속 실행", isOn: $engine.keepAliveOn)
                    Text("백그라운드 실행을 끄면 앱을 나갔을 때 가사 갱신이 멈춰요. 켜두면 배터리를 조금 더 써요.")
                        .font(.footnote).foregroundStyle(Color.secondary)
                }
                Section("진단 기록") {
                    Button("기록 복사하기") {
                        UIPasteboard.general.string = engine.debugLog.joined(separator: "\n")
                    }
                    ForEach(Array(engine.debugLog.suffix(40).reversed().enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.system(size: 11, design: .monospaced))
                    }
                }
                Section("계정") {
                    Button("Client ID 바꾸기") {
                        showSettings = false
                        auth.logout()
                        hasClientID = false
                    }
                    Button("로그아웃", role: .destructive) {
                        showSettings = false
                        auth.logout()
                    }
                }
            }
            .navigationTitle("설정")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("닫기") { showSettings = false }
                }
            }
        }
    }
}

// MARK: - Apple Music 스타일 가사

/// 줄마다 시간차를 두고 물결처럼 올라가는 가사.
/// 현재 줄은 또렷하게, 멀어질수록 흐리게. 손으로 끌면 잠깐 자유롭게 볼 수 있음.
struct AppleMusicLyricsView: View {
    @ObservedObject var engine: LyricsEngine

    @State private var heights: [UUID: CGFloat] = [:]
    @State private var dragOffset: CGFloat = 0
    @State private var baseOffset: CGFloat = 0
    @State private var browsing = false
    @State private var lastInteraction = Date()

    private let spacing: CGFloat = 30
    private let defaultHeight: CGFloat = 42

    var body: some View {
        GeometryReader { geo in
            let rows = engine.rows
            let current = engine.currentRow ?? -1
            let tops = topPositions(rows)
            let anchor = geo.size.height * 0.30
            let currentTop = current >= 0 && current < tops.count ? tops[current] : -spacing

            ZStack(alignment: .topLeading) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    let distance = current >= 0 ? index - current : index + 1
                    rowView(row, index: index, distance: distance)
                        .frame(width: geo.size.width - 52, alignment: .leading)
                        .background(
                            GeometryReader { g in
                                Color.clear.preference(key: RowHeightKey.self, value: [row.id: g.size.height])
                            }
                        )
                        .offset(x: 26, y: anchor + tops[index] - currentTop)
                        .animation(.spring(response: 0.72, dampingFraction: 0.86)
                                    .delay(delay(for: distance)),
                                   value: current)
                }
            }
            .offset(y: dragOffset)
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 6)
                    .onChanged { value in
                        browsing = true
                        lastInteraction = Date()
                        dragOffset = baseOffset + value.translation.height
                    }
                    .onEnded { value in
                        let projected = baseOffset + value.predictedEndTranslation.height
                        withAnimation(.spring(response: 0.5, dampingFraction: 0.9)) {
                            dragOffset = projected
                        }
                        baseOffset = projected
                        lastInteraction = Date()
                        scheduleReturn()
                    }
            )
            .onPreferenceChange(RowHeightKey.self) { value in
                heights.merge(value) { _, new in new }
            }
            .clipped()
            .mask(
                LinearGradient(stops: [
                    .init(color: Color.clear, location: 0),
                    .init(color: Color.black, location: 0.1),
                    .init(color: Color.black, location: 0.82),
                    .init(color: Color.clear, location: 1)
                ], startPoint: .top, endPoint: .bottom)
            )
        }
        .onChange(of: engine.rows) { _, _ in
            heights = [:]
            dragOffset = 0
            baseOffset = 0
            browsing = false
        }
    }

    // 현재 줄 아래쪽 줄일수록 조금씩 늦게 움직여서 물결처럼 보이게
    private func delay(for distance: Int) -> Double {
        guard distance > 0 else { return 0 }
        return min(Double(distance) * 0.045, 0.35)
    }

    private func topPositions(_ rows: [LyricRow]) -> [CGFloat] {
        var tops: [CGFloat] = []
        var y: CGFloat = 0
        for row in rows {
            tops.append(y)
            y += (heights[row.id] ?? (row.isGap ? 24 : defaultHeight)) + spacing
        }
        return tops
    }

    @ViewBuilder
    private func rowView(_ row: LyricRow, index: Int, distance: Int) -> some View {
        let isCurrent = distance == 0
        let far = Double(min(abs(distance), 5))
        if row.isGap {
            BreathingDots(progress: dotsProgress(row, active: isCurrent))
                .opacity(isCurrent ? 1 : (browsing ? 0.5 : 0.0))
                .scaleEffect(isCurrent ? 1 : 0.6, anchor: .leading)
                .frame(height: isCurrent ? 24 : 0, alignment: .leading)
                .animation(.spring(response: 0.6, dampingFraction: 0.85), value: isCurrent)
        } else {
            Text(row.text)
                .font(.system(size: 31, weight: .bold))
                .kerning(-0.4)
                .lineSpacing(2)
                .foregroundStyle(Color.white)
                .opacity(isCurrent ? 1 : (browsing ? 0.6 : max(0.18, 0.42 - far * 0.04)))
                .blur(radius: isCurrent || browsing ? 0 : far * 0.75)
                .scaleEffect(isCurrent ? 1 : 0.955, anchor: .leading)
                .shadow(color: Color.white.opacity(isCurrent ? 0.25 : 0), radius: 14)
                .animation(.spring(response: 0.55, dampingFraction: 0.85), value: isCurrent)
                .animation(.easeOut(duration: 0.3), value: browsing)
        }
    }

    private func dotsProgress(_ row: LyricRow, active: Bool) -> (() -> Double)? {
        guard active else { return nil }
        return { gapProgress(row) }
    }

    private func gapProgress(_ row: LyricRow) -> Double {
        let length = max(row.end - row.start, 0.1)
        return min(1, max(0, (engine.lyricTime - row.start) / length))
    }

    // 손을 뗀 뒤 3초가 지나면 현재 줄로 돌아오기
    private func scheduleReturn() {
        let stamp = lastInteraction
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard stamp == lastInteraction else { return }
            withAnimation(.spring(response: 0.8, dampingFraction: 0.9)) {
                dragOffset = 0
                browsing = false
            }
            baseOffset = 0
        }
    }
}

private struct RowHeightKey: PreferenceKey {
    static let defaultValue: [UUID: CGFloat] = [:]
    static func reduce(value: inout [UUID: CGFloat], nextValue: () -> [UUID: CGFloat]) {
        value.merge(nextValue()) { _, new in new }
    }
}

// MARK: - 간주 구간 점 (• • •)

/// Apple Music처럼 점 3개가 차례로 차오르며 숨 쉬듯 커졌다 작아짐.
/// progress가 nil이면 계속 반복(로딩용)
struct BreathingDots: View {
    let progress: (() -> Double)?

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let p = progress?() ?? (t.truncatingRemainder(dividingBy: 2.4) / 2.4)
            let breathe = 1 + 0.09 * sin(t * 2.6)
            // 끝나갈 때는 쏙 들어가며 사라짐
            let ending = p > 0.9 ? max(0, 1 - (p - 0.9) * 10) : 1
            HStack(spacing: 9) {
                ForEach(0..<3, id: \.self) { k in
                    let fill = min(1, max(0, p * 3 - Double(k)))
                    Circle()
                        .fill(Color.white)
                        .frame(width: 13, height: 13)
                        .opacity(0.25 + 0.75 * fill)
                }
            }
            .scaleEffect(breathe * (0.4 + 0.6 * ending), anchor: .leading)
            .opacity(0.3 + 0.7 * ending)
        }
    }
}

// MARK: - 연주곡 이퀄라이저

struct EqualizerBars: View {
    let playing: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !playing)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(0..<5, id: \.self) { i in
                    let phase = Double(i) * 1.3
                    let h = playing ? 0.35 + 0.65 * abs(sin(t * (2.2 + Double(i) * 0.35) + phase)) : 0.25
                    GeometryReader { geo in
                        VStack {
                            Spacer(minLength: 0)
                            Capsule()
                                .fill(Color.white)
                                .frame(height: geo.size.height * h)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - 살아 움직이는 배경 (앨범 색이 천천히 흐름)

struct LivingBackground: View {
    let image: UIImage?
    let accent: Color

    var body: some View {
        GeometryReader { geo in
            let side = max(geo.size.width, geo.size.height) * 1.5
            TimelineView(.animation(minimumInterval: 1.0 / 20)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                ZStack {
                    Color.black
                    accent.opacity(0.85)
                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: side, height: side)
                            .rotationEffect(.degrees((t * 4).truncatingRemainder(dividingBy: 360)))
                            .position(x: geo.size.width * 0.25, y: geo.size.height * 0.2)
                        Image(uiImage: image)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: side, height: side)
                            .rotationEffect(.degrees(-(t * 5.5).truncatingRemainder(dividingBy: 360)))
                            .position(x: geo.size.width * 0.8, y: geo.size.height * 0.85)
                            .opacity(0.75)
                    }
                    LinearGradient(colors: [Color.black.opacity(0.15), Color.black.opacity(0.55)],
                                   startPoint: .top, endPoint: .bottom)
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()
            }
        }
        .ignoresSafeArea()
    }
}

// MARK: - 가사 직접 찾기

struct LyricsSearchSheet: View {
    @ObservedObject var engine: LyricsEngine
    @Environment(\.dismiss) private var dismiss

    @State private var query: String
    @State private var results: [LyricsCandidate] = []
    @State private var loading = false
    @State private var searched = false

    init(engine: LyricsEngine, initialQuery: String) {
        self.engine = engine
        _query = State(initialValue: initialQuery)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundStyle(Color.secondary)
                        TextField("곡 제목, 가수", text: $query)
                            .submitLabel(.search)
                            .onSubmit(search)
                        if loading { ProgressView() }
                    }
                } footer: {
                    Text("맞는 가사를 고르면 이 곡에 저장돼서 다음부터 자동으로 나와요.")
                }

                if searched && !loading && results.isEmpty {
                    Text("검색 결과가 없어요. 제목만 넣거나 영어 제목으로 다시 찾아보세요.")
                        .foregroundStyle(Color.secondary)
                }

                ForEach(results) { c in
                    Button {
                        engine.applyCandidate(c)
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(c.trackName ?? "제목 없음")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(Color.primary)
                                    .lineLimit(1)
                                Text("\(c.artistName ?? "") · \(duration(c.duration))")
                                    .font(.system(size: 13))
                                    .foregroundStyle(Color.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            tag(for: c)
                        }
                    }
                }
            }
            .navigationTitle("가사 직접 찾기")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기") { dismiss() }
                }
            }
            .task { search() }
        }
    }

    private func tag(for c: LyricsCandidate) -> some View {
        let (text, color): (String, Color) = c.syncedLyrics != nil
            ? ("싱크", Color.green)
            : (c.instrumental == true ? ("연주곡", Color.blue) : ("가사만", Color.orange))
        return Text(text)
            .font(.system(size: 12, weight: .bold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(color.opacity(0.18), in: Capsule())
            .foregroundStyle(color)
    }

    private func duration(_ d: Double?) -> String {
        guard let d else { return "-" }
        let s = Int(d)
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    private func search() {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        loading = true
        Task {
            let found = await LyricsAPI.search(query: q)
            results = found.sorted { a, b in
                (a.syncedLyrics != nil ? 0 : 1) < (b.syncedLyrics != nil ? 0 : 1)
            }
            loading = false
            searched = true
        }
    }
}
