import ActivityKit
import Foundation
import SwiftUI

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
        var accentHex: String    // 앨범 커버에서 뽑은 대표 색
    }

    var appName: String
}

extension Color {
    /// "FF8800" 같은 16진수 문자열로 색 만들기
    init(hex: String) {
        var value: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&value)
        self.init(red: Double((value >> 16) & 0xFF) / 255,
                  green: Double((value >> 8) & 0xFF) / 255,
                  blue: Double(value & 0xFF) / 255)
    }
}
