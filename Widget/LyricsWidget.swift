import ActivityKit
import SwiftUI
import WidgetKit

@main
struct LyricsWidgetBundle: WidgetBundle {
    var body: some Widget {
        LyricsLiveActivity()
    }
}

struct LyricsLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: LyricsAttributes.self) { context in
            // 잠금화면 / 알림 배너
            LockScreenLyricsView(state: context.state)
                .activityBackgroundTint(Color.black.opacity(0.55))
                .activitySystemActionForegroundColor(Color.white)
        } dynamicIsland: { context in
            let state = context.state
            let accent = Color(hex: state.accentHex)
            return DynamicIsland {
                // 길게 눌렀을 때 펼쳐지는 화면
                DynamicIslandExpandedRegion(.leading) {
                    AccentBadge(accent: accent, size: 40)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(state.title)
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                            .lineLimit(1)
                        Text(state.artist)
                            .font(.system(size: 13, weight: .medium, design: .rounded))
                            .foregroundStyle(Color.white.opacity(0.6))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Image(systemName: state.isPlaying ? "waveform" : "pause.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(accent)
                        .padding(.trailing, 6)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(state.currentLine)
                            .font(.system(size: 21, weight: .heavy, design: .rounded))
                            .lineLimit(2)
                            .minimumScaleFactor(0.7)
                        if !state.nextLine.isEmpty {
                            Text(state.nextLine)
                                .font(.system(size: 15, weight: .semibold, design: .rounded))
                                .foregroundStyle(Color.white.opacity(0.45))
                                .lineLimit(1)
                        }
                        LyricsProgressBar(state: state, tint: accent)
                            .padding(.top, 4)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 6)
                }
            } compactLeading: {
                // 평소(작은 상태): 가사를 섬 양쪽에 나눠서 표시
                Text(splitLine(state.currentLine).0)
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            } compactTrailing: {
                Text(splitLine(state.currentLine).1)
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } minimal: {
                Image(systemName: "waveform")
                    .foregroundStyle(accent)
            }
            .keylineTint(accent)
        }
    }
}

/// 앨범 색으로 칠한 작은 음표 배지
struct AccentBadge: View {
    let accent: Color
    let size: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(LinearGradient(colors: [accent, accent.opacity(0.55)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: size, height: size)
            .overlay(
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.45, weight: .bold))
                    .foregroundStyle(Color.white)
            )
    }
}

/// 가사 한 줄을 띄어쓰기 기준으로 반으로 나눔 (짧은 줄은 오른쪽에만)
func splitLine(_ s: String) -> (String, String) {
    let chars = Array(s)
    guard chars.count > 6 else { return ("♪", s) }
    let mid = chars.count / 2
    var best: Int?
    for (i, c) in chars.enumerated() where c == " " {
        if let b = best {
            if abs(i - mid) < abs(b - mid) { best = i }
        } else {
            best = i
        }
    }
    let cut = best ?? mid
    let left = String(chars[..<cut]).trimmingCharacters(in: .whitespaces)
    let right = String(chars[cut...]).trimmingCharacters(in: .whitespaces)
    return (left.isEmpty ? "♪" : left, right)
}

struct LockScreenLyricsView: View {
    let state: LyricsAttributes.ContentState

    var body: some View {
        let accent = Color(hex: state.accentHex)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                AccentBadge(accent: accent, size: 34)
                VStack(alignment: .leading, spacing: 0) {
                    Text(state.title)
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .lineLimit(1)
                    Text(state.artist)
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(Color.white.opacity(0.6))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: state.isPlaying ? "waveform" : "pause.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(accent)
            }
            Text(state.currentLine)
                .font(.system(size: 22, weight: .heavy, design: .rounded))
                .foregroundStyle(Color.white)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
            if !state.nextLine.isEmpty {
                Text(state.nextLine)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.white.opacity(0.45))
                    .lineLimit(1)
            }
            LyricsProgressBar(state: state, tint: Color.white)
                .padding(.top, 2)
        }
        .padding(16)
        .background(
            LinearGradient(colors: [accent.opacity(0.55), Color.black.opacity(0.2)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        )
    }
}

struct LyricsProgressBar: View {
    let state: LyricsAttributes.ContentState
    let tint: Color

    var body: some View {
        Group {
            if state.isPlaying && state.trackEnd > state.trackStart {
                // 시스템이 알아서 부드럽게 채워주는 진행바
                ProgressView(timerInterval: state.trackStart...state.trackEnd,
                             countsDown: false,
                             label: { EmptyView() },
                             currentValueLabel: { EmptyView() })
            } else {
                ProgressView(value: min(max(state.progress, 0), 1))
            }
        }
        .progressViewStyle(.linear)
        .tint(tint)
    }
}
