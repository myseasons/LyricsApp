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
        .sheet(isPresented: $showSettings) { settingsSheet }
    }

    // MARK: 배경 (앨범 아트 흐리게)

    private var background: some View {
        Color.black
            .overlay {
                if let url = engine.nowPlaying?.artworkURL {
                    AsyncImage(url: url) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        Color.black
                    }
                    .blur(radius: 60)
                    .opacity(0.55)
                }
            }
            .clipped()
            .ignoresSafeArea()
    }

    // MARK: 처음 설정 (Client ID)

    private var setupScreen: some View {
        VStack(spacing: 16) {
            Image(systemName: "music.note.list").font(.system(size: 50))
            Text("처음 설정").font(.title.bold())
            Text("Spotify 개발자 대시보드의 Client ID를 붙여넣어 주세요.")
                .foregroundStyle(Color.secondary)
                .multilineTextAlignment(.center)
            TextField("Client ID", text: $clientIDInput)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding()
                .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
            Text("대시보드 Redirect URIs에 \(Config.redirectURI) 가 등록돼 있어야 해요.")
                .font(.footnote)
                .foregroundStyle(Color.secondary)
                .multilineTextAlignment(.center)
            Button("저장") {
                let v = clientIDInput.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !v.isEmpty else { return }
                Config.clientID = v
                hasClientID = true
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.green)
        }
        .padding(24)
    }

    // MARK: 로그인

    private var loginScreen: some View {
        VStack(spacing: 20) {
            Image(systemName: "music.note.list").font(.system(size: 60))
            Text("가사").font(.largeTitle.bold())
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
                Label("Spotify로 로그인", systemImage: "person.crop.circle")
                    .font(.headline)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 12)
                    .background(Color.green, in: Capsule())
                    .foregroundStyle(Color.black)
            }
            if let loginError {
                Text(loginError)
                    .font(.footnote)
                    .foregroundStyle(Color.red)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
            }
            Button("Client ID 다시 입력") { hasClientID = false }
                .font(.footnote)
                .foregroundStyle(Color.secondary)
        }
    }

    // MARK: 가사 화면

    private var lyricsScreen: some View {
        VStack(spacing: 0) {
            header
            if engine.lines.isEmpty {
                Spacer()
                Text(engine.status).foregroundStyle(Color.secondary).padding()
                Spacer()
            } else {
                lyricsList
            }
            pipBar
        }
    }

    // MARK: 플로팅(PiP) 가사

    private var pipBar: some View {
        HStack(spacing: 12) {
            PiPLayerView()
                .frame(width: 168, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 2) {
                Text("플로팅 가사").font(.subheadline.bold())
                Text(pip.isActive ? "화면 위에 떠 있어요" : "홈으로 나가면 자동으로 떠요")
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
            }
            Spacer(minLength: 0)
            Button(pip.isActive ? "끄기" : "띄우기") {
                if pip.isActive { pip.stop() } else { pip.start() }
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.green)
            .disabled(!pip.isPossible && !pip.isActive)
        }
        .padding(12)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal)
        .padding(.bottom, 8)
    }

    private var header: some View {
        HStack(spacing: 12) {
            AsyncImage(url: engine.nowPlaying?.artworkURL) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Color.gray.opacity(0.3)
            }
            .frame(width: 56, height: 56)
            .clipShape(RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 2) {
                Text(engine.nowPlaying?.title ?? "재생 중인 곡 없음")
                    .font(.headline).lineLimit(1)
                Text(engine.nowPlaying?.artist ?? "")
                    .font(.subheadline).foregroundStyle(Color.secondary).lineLimit(1)
            }
            Spacer()
            Button { showSettings = true } label: {
                Image(systemName: "gearshape.fill").font(.title2)
            }
            .foregroundStyle(Color.white)
        }
        .padding()
    }

    private var lyricsList: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 20) {
                    ForEach(Array(engine.lines.enumerated()), id: \.element.id) { index, line in
                        let isCurrent = index == engine.currentIndex
                        Text(line.text)
                            .font(.system(size: engine.isSynced ? 28 : 22, weight: .bold))
                            .foregroundStyle(Color.white.opacity(isCurrent || !engine.isSynced ? 1 : 0.35))
                            .scaleEffect(isCurrent ? 1.0 : 0.96, anchor: .leading)
                            .animation(.easeOut(duration: 0.25), value: engine.currentIndex)
                            .id(line.id)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, engine.isSynced ? 240 : 16)
            }
            .onChange(of: engine.currentIndex) { _, index in
                guard let index, engine.lines.indices.contains(index) else { return }
                withAnimation(.easeInOut(duration: 0.4)) {
                    proxy.scrollTo(engine.lines[index].id, anchor: .center)
                }
            }
        }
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
                    Text("백그라운드 실행을 끄면 앱을 나갔을 때 아일랜드 가사가 멈춰요. 켜두면 배터리를 조금 더 써요.")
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
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("닫기") { showSettings = false }
                }
            }
        }
    }
}
