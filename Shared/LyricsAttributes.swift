import ActivityKit
import Foundation

/// 잠금화면 · 다이내믹 아일랜드(Live Activity)에 보내는 데이터
struct LyricsAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        var title: String
        var artist: String
        var currentLine: String
        var nextLine: String
        var isPlaying: Bool
        var trackStart: Date     // 곡이 시작된 (추정) 시각
        var trackEnd: Date       // 곡이 끝나는 (추정) 시각
        var progress: Double     // 일시정지일 때 보여줄 진행률 0...1
    }

    var appName: String
}
