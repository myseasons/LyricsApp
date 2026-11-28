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

enum Theme {
    static func rounded(_ size: CGFloat, _ weight: Font.Weight = .bold) -> Font {
        .system(size: size, weight: weight, design: .rounded)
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

    var body: some View {
        ZStack {
            background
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
    }

    // MARK: 배경 — 앨범 색 그라데이션 + 흐린 앨범 아트

    private var background: some View {
        let accent = Color(uiColor: engine.accent)
        return ZStack {
            Color.black
            LinearGradient(colors: [accent.opacity(0.95), accent.opacity(0.35), Color.black],
                           startPoint: .top, endPoint: .bottom)
            Color.clear
                .overlay {
                    if let art = engine.artwork {
                        Image(uiImage: art)
                            .resizable()
                            .scaledToFill()
                            .blur(radius: 70)
                            .opacity(0.45)
                    }
                }
                .clipped()
            LinearGradient(colors: [Color.clear, Color.black.opacity(0.55)],
                           startPoint: .center, endPoint: .bottom)
        }
        .animation(.easeInOut(duration: 0.8), value: engine.accentHex)
        .ignoresSafeArea()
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
            Text("가사").font(Theme.rounded(34, .heavy))
            Text("Spotify 개발자 대시보드의\nClient ID를 붙여넣어 주세요")
                .font(Theme.rounded(15, .medium))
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
                    .font(Theme.rounded(17, .bold))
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
            Text("가사").font(Theme.rounded(40, .heavy))
            Text("듣는 노래의 가사를\n아일랜드와 플로팅 창에 띄워드려요")
                .font(Theme.rounded(16, .medium))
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
                    .font(Theme.rounded(17, .bold))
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
            if engine.lines.isEmpty {
                emptyState
            } else {
                lyricsList
            }
            bottomBar
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            artworkView(size: 58)
            VStack(alignment: .leading, spacing: 3) {
                Text(engine.nowPlaying?.title ?? "재생 중인 곡 없음")
                    .font(Theme.rounded(19, .bold))
                    .lineLimit(1)
                Text(engine.nowPlaying?.artist ?? "Spotify에서 노래를 틀어주세요")
                    .font(Theme.rounded(15, .medium))
                    .foregroundStyle(Color.white.opacity(0.65))
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button {
                showSettings = true
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 42, height: 42)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .foregroundStyle(Color.white)
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 4)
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
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .shadow(color: Color.black.opacity(0.35), radius: 12, y: 6)
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: engine.nowPlaying == nil ? "play.circle" : "text.quote")
                .font(.system(size: 46, weight: .light))
                .foregroundStyle(Color.white.opacity(0.5))
            Text(engine.status)
                .font(Theme.rounded(17, .semibold))
                .foregroundStyle(Color.white.opacity(0.7))
                .multilineTextAlignment(.center)
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding()
    }

    private var lyricsList: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 22) {
                    ForEach(Array(engine.lines.enumerated()), id: \.element.id) { index, line in
                        lyricRow(line, index: index)
                            .id(line.id)
                    }
                }
                .padding(.horizontal, 26)
                .padding(.vertical, engine.isSynced ? 260 : 20)
            }
            .mask(
                LinearGradient(stops: [
                    .init(color: Color.clear, location: 0),
                    .init(color: Color.black, location: 0.08),
                    .init(color: Color.black, location: 0.86),
                    .init(color: Color.clear, location: 1)
                ], startPoint: .top, endPoint: .bottom)
            )
            .onChange(of: engine.currentIndex) { _, index in
                guard let index, engine.lines.indices.contains(index) else { return }
                withAnimation(.spring(response: 0.55, dampingFraction: 0.9)) {
                    proxy.scrollTo(engine.lines[index].id, anchor: .center)
                }
            }
        }
    }

    private func lyricRow(_ line: LyricLine, index: Int) -> some View {
        let synced = engine.isSynced
        let current = engine.currentIndex
        let isCurrent = index == current
        let isPast = synced && current != nil && index < (current ?? 0)
        let opacity: Double = !synced ? 0.9 : (isCurrent ? 1 : (isPast ? 0.28 : 0.42))
        return Text(line.text)
            .font(Theme.rounded(synced ? 31 : 22, .heavy))
            .foregroundStyle(Color.white.opacity(opacity))
            .shadow(color: Color.white.opacity(isCurrent ? 0.35 : 0), radius: 12)
            .blur(radius: synced && !isCurrent ? 0.6 : 0)
            .scaleEffect(isCurrent ? 1.0 : 0.97, anchor: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(.spring(response: 0.45, dampingFraction: 0.85), value: current)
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
                        Capsule().fill(Color.white.opacity(0.18))
                        Capsule().fill(Color.white).frame(width: geo.size.width * ratio)
                    }
                }
                .frame(height: 4)
                HStack {
                    Text(timeString(pos))
                    Spacer()
                    Text("-" + timeString(max(0, dur - pos)))
                }
                .font(.caption2.monospacedDigit().weight(.semibold))
                .foregroundStyle(Color.white.opacity(0.55))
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
                Text("플로팅 가사").font(Theme.rounded(15, .bold))
                Text(pip.isActive ? "화면 위에 떠 있어요" : "나가면 자동으로 떠요")
                    .font(Theme.rounded(12, .medium))
                    .foregroundStyle(Color.white.opacity(0.6))
            }
            Spacer(minLength: 0)
            Button {
                if pip.isActive { pip.stop() } else { pip.start() }
            } label: {
                Image(systemName: pip.isActive ? "pip.exit" : "pip.enter")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 42, height: 42)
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
