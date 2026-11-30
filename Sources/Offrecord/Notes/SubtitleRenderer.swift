import Foundation

/// Subtitles from a transcript, so a screen recording can be watched with captions
/// (IINA and VLC load `screen.srt` next to `screen.mov` on their own) or edited in
/// a video editor.
enum SubtitleRenderer {
    enum Format: String, CaseIterable, Sendable {
        case srt, vtt

        var fileExtension: String { rawValue }
    }

    /// Lines shorter than this stay on screen this long, so they can be read.
    static let minimumDuration: TimeInterval = 1.2

    static func render(_ segments: [TranscriptSegment], meta: SessionMeta, format: Format) -> String {
        let cues = segments.sorted { $0.start < $1.start }.enumerated().map { index, segment in
            let end = max(segment.end, segment.start + minimumDuration)
            let speaker = segment.speaker == .room ? "" : "\(meta.label(for: segment.speaker)): "
            let timing = "\(timestamp(segment.start, format)) --> \(timestamp(end, format))"
            let text = speaker + segment.text
            return format == .srt ? "\(index + 1)\n\(timing)\n\(text)\n" : "\(timing)\n\(text)\n"
        }
        let body = cues.joined(separator: "\n")
        return format == .vtt ? "WEBVTT\n\n" + body : body
    }

    /// "00:01:02,345" (SubRip) or "00:01:02.345" (WebVTT).
    private static func timestamp(_ seconds: TimeInterval, _ format: Format) -> String {
        let milliseconds = Int((max(0, seconds) * 1000).rounded())
        let (hours, rest) = milliseconds.quotientAndRemainder(dividingBy: 3_600_000)
        let (minutes, rest2) = rest.quotientAndRemainder(dividingBy: 60_000)
        let (secs, millis) = rest2.quotientAndRemainder(dividingBy: 1000)
        let separator = format == .srt ? "," : "."
        return String(format: "%02d:%02d:%02d%@%03d", hours, minutes, secs, separator, millis)
    }
}
