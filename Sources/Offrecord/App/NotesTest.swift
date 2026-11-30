import Foundation

/// `--notes-test <session folder>`: prints the rule-based notes for a recording's
/// transcript without changing anything in the folder.
enum NotesTest {
    static func run(folder: URL) {
        guard let data = try? Data(contentsOf: folder.appending(path: SessionFiles.transcript)),
              let transcript = try? JSONDecoder().decode([TranscriptSegment].self, from: data)
        else { print("no transcript in \(folder.path)"); return }
        let meta = (try? Data(contentsOf: folder.appending(path: SessionFiles.meta)))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let locale = Locale(identifier: meta?["localeIdentifier"] as? String ?? "en_US")
        let notes = HeuristicNotes.generate(transcript: transcript, manualNotes: [], locale: locale)
        func section(_ title: String, _ items: [String]) {
            print("## \(title) (\(items.count))")
            items.forEach { print("- \($0)") }
        }
        section("Summary", notes.summary)
        section("Topics", notes.keyPoints)
        section("Decisions", notes.decisions)
        section("Actions", notes.actionItems)
        section("Questions", notes.questions)
    }
}
