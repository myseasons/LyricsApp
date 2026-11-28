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
                .activityBackgroundTint(Color.black.opacity(0.75))
                .activitySystemActionForegroundColor(Color.white)
        } dynamicIsland: { context in
            DynamicIsland {
                // 길게 눌렀을 때 펼쳐지는 화면
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: "music.note")
                        .font(.title2)
                        .foregroundStyle(Color.green)
                        .padding(.leading, 6)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(spacing: 0) {
                        Text(context.state.title)
                            .font(.subheadline.bold())
                            .lineLimit(1)
                        Text(context.state.artist)
                            .font(.caption)
                            .foregroundStyle(Color.secondary)
                            .lineLimit(1)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(context.state.currentLine)
                            .font(.title3.bold())
                            .lineLimit(2)
                            .minimumScaleFactor(0.7)
                        if !context.state.nextLine.isEmpty {
                            Text(context.state.nextLine)
                                .font(.subheadline)
                                .foregroundStyle(Color.white.opacity(0.55))
                                .lineLimit(1)
                        }
                        LyricsProgressBar(state: context.state)
                            .padding(.top, 4)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 6)
                }
            } compactLeading: {
                // 평소(작은 상태): 가사를 섬 양쪽에 나눠서 표시
                Text(splitLine(context.state.currentLine).0)
                    .font(.caption.bold())
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            } compactTrailing: {
                Text(splitLine(context.state.currentLine).1)
                    .font(.caption.bold())
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } minimal: {
                Image(systemName: "music.note")
                    .foregroundStyle(Color.green)
            }
        }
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
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "music.note")
                    .foregroundStyle(Color.green)
                Text(state.title)
                    .font(.subheadline.bold())
                    .lineLimit(1)
                Text(state.artist)
                    .font(.subheadline)
                    .foregroundStyle(Color.white.opacity(0.6))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            Text(state.currentLine)
                .font(.title3.bold())
                .foregroundStyle(Color.white)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
            if !state.nextLine.isEmpty {
                Text(state.nextLine)
                    .font(.subheadline)
                    .foregroundStyle(Color.white.opacity(0.55))
                    .lineLimit(1)
            }
            LyricsProgressBar(state: state)
                .padding(.top, 2)
        }
        .padding(16)
    }
}

struct LyricsProgressBar: View {
    let state: LyricsAttributes.ContentState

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
        .tint(Color.white)
    }
}
