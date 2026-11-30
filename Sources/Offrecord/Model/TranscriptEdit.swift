import Foundation

/// A correction the user makes to a finished transcript.
enum TranscriptEdit: Sendable {
    case text(UUID, String)
    case speaker(UUID, Speaker)
    case delete(UUID)

    /// The transcript with the edit applied. Clearing a line's text deletes the line.
    func applied(to segments: [TranscriptSegment]) -> [TranscriptSegment] {
        switch self {
        case .text(let id, let text):
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return TranscriptEdit.delete(id).applied(to: segments) }
            return segments.map { $0.id == id ? $0.with { $0.text = trimmed } : $0 }
        case .speaker(let id, let speaker):
            return segments.map { $0.id == id ? $0.with { $0.speaker = speaker } : $0 }
        case .delete(let id):
            return segments.filter { $0.id != id }
        }
    }
}

private extension TranscriptSegment {
    func with(_ change: (inout TranscriptSegment) -> Void) -> TranscriptSegment {
        var copy = self
        change(&copy)
        return copy
    }
}
