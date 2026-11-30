import AVFoundation
import Foundation

/// `--transcript-test`: checks echo removal, speaker attribution, the language
/// decision rule and the language setting migration. Prints PASS/FAIL per case.
@MainActor
enum TranscriptCleanupTest {
    static func run() {
        var failures = 0
        func check(_ condition: Bool, _ label: String) {
            print(condition ? "  PASS" : "  FAIL", label)
            if !condition { failures += 1 }
        }
        func line(_ speaker: Speaker, _ start: TimeInterval, _ end: TimeInterval, _ text: String) -> TranscriptSegment {
            TranscriptSegment(speaker: speaker, start: start, end: end, text: text)
        }

        print("== Echo filter")
        let transcript = [
            line(.others, 34.6, 35.4, "Karşıya."),
            line(.me, 34.6, 35.5, "Karşıya."),
            line(.others, 162.5, 164.0, "Coming uçak okay."),
            line(.me, 162.8, 164.1, "Uçak okay."),
            line(.me, 40.0, 42.0, "I will send the deck tomorrow."),
            line(.others, 40.5, 42.5, "Sounds good, thanks."),
            line(.me, 90.0, 91.0, "Karşıya."),
        ]
        let cleaned = EchoFilter.removingEchoes(from: transcript)
        check(!cleaned.contains { $0.speaker == .me && $0.start == 34.6 }, "identical line at the same time removed")
        check(!cleaned.contains { $0.speaker == .me && $0.start == 162.8 }, "partial repeat removed")
        check(cleaned.contains { $0.start == 40.0 }, "my own different words kept")
        check(cleaned.contains { $0.start == 90.0 }, "same words much later kept")
        check(cleaned.filter { $0.speaker == .others }.count == 3, "other side untouched")
        check(EchoFilter.isEcho(line(.me, 1, 2, "ÇOK İYİ!"), of: line(.others, 1.2, 2, "çok iyi")), "case, accents and punctuation ignored")

        print("== Speaker attribution")
        let previous = [
            line(.others, 0, 10, "garbled"), line(.me, 0.2, 10, "garbled echo"),
            line(.me, 12, 15, "garbled"),
            line(.others, 20, 20, "zero length"),
        ]
        let fresh = [
            line(.room, 1, 9, "It's called Bastion."),
            line(.room, 12.5, 14, "Let me check."),
            line(.room, 19.8, 20.3, "Okay."),
            line(.room, 30, 31, "Bye."),
        ]
        let assigned = SpeakerAttribution.assign(fresh, from: previous).map(\.speaker)
        check(assigned == [.others, .me, .others, .others], "speakers from overlap, echo goes to the other side (\(assigned))")
        let inPerson = SpeakerAttribution.assign(fresh, from: [line(.room, 0, 40, "x")]).map(\.speaker)
        check(inPerson.allSatisfy { $0 == .room }, "room recordings keep one speaker")

        print("== Voice activity")
        let activity = VoiceActivity()
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
        // 2 s of silence, 1 s of speech-level tone, 2 s of faint hiss (-70 dBFS).
        for (seconds, amplitude) in [(2.0, Float(0)), (1.0, 0.1), (2.0, 0.000_3)] {
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(seconds * 48_000))!
            buffer.frameLength = buffer.frameCapacity
            for i in 0..<Int(buffer.frameLength) { buffer.floatChannelData![0][i] = amplitude * sin(Float(i) * 0.06) }
            activity.add(buffer)
        }
        func range(_ start: Double, _ end: Double) -> CMTimeRange {
            CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600), end: CMTime(seconds: end, preferredTimescale: 600))
        }
        check(!activity.containsSound(in: range(0, 1.9)), "silence has no sound")
        check(!activity.containsSound(in: range(3.2, 4.9)), "faint hiss has no sound")
        check(activity.containsSound(in: range(2.1, 2.9)), "speech level has sound")
        check(activity.containsSound(in: range(0.5, 2.4)), "a result reaching into speech keeps it")
        check(activity.containsSound(in: range(4.5, 9)), "audio not seen yet counts as sound")
        check(activity.containsSound(in: .invalid), "unknown range kept")
        var stretched = TranscriptionChunk(text: "Hi there", range: range(0.5, 2.6), isFinal: true)
        stretched.words = [.init(text: "Hi", start: 0.5, end: 2.3), .init(text: "there", start: 2.3, end: 2.6)]
        let trimmed = stretched.trimmingLeadingSilence(using: activity)
        check(abs(trimmed.range.start.seconds - 2) < 0.01 && trimmed.words.first?.start.map { abs($0 - 2) < 0.01 } == true,
              "first word moved past the silence before it (\(trimmed.range.start.seconds))")
        check(trimmed.words.last?.start == 2.3, "later words keep their timing")
        let inSpeech = TranscriptionChunk(text: "Hi", range: range(2.2, 2.8), isFinal: true)
        check(inSpeech.trimmingLeadingSilence(using: activity).range.start.seconds == inSpeech.range.start.seconds, "result inside speech unchanged")

        print("== Notes: spoken text")
        let en = Locale(identifier: "en_US")
        check(Disfluency.tidy("Uh, we, we, we will send the, the report.", locale: en) == "We will send the report.", "fillers and stammers removed")
        check(Disfluency.tidy("The, the clear, the clear picture is here.", locale: en) == "The clear picture is here.", "repeated phrase collapsed")
        check(Disfluency.tidy("Um...", locale: en).isEmpty, "filler-only sentence dropped")
        check(Disfluency.isFragment("and how we will proceed the,", locale: en), "broken-off sentence detected")
        check(!Disfluency.isFragment("I will send it tomorrow.", locale: en), "complete sentence kept")

        print("== Notes: tasks and decisions")
        let call = [
            line(.others, 0, 3, "I will send you the invoice by Friday."),
            line(.me, 4, 6, "Uh, I'll, I'll check the logs."),
            line(.others, 7, 9, "We will not have a language problem."),
            line(.others, 10, 12, "That's why I want to speak to you next week."),
            line(.others, 13, 15, "We will talk about boxes."),
            line(.others, 16, 18, "It requires some degree of decision making."),
            line(.others, 19, 21, "We decided to ship on Monday."),
            line(.others, 22, 24, "I will show you the dashboard."),
        ]
        let notes = HeuristicNotes.generate(transcript: call, manualNotes: [], locale: en)
        check(notes.actionItems == ["Them: I will send you the invoice by Friday.", "Me: I'll check the logs."], "only real commitments are tasks (\(notes.actionItems))")
        check(notes.decisions == ["We decided to ship on Monday."], "only stated decisions (\(notes.decisions))")
        let tr = Locale(identifier: "tr_TR")
        let turkish = HeuristicNotes.generate(transcript: [
            line(.room, 0, 3, "Ahmet test sonuçlarını cuma gününe kadar paylaşacak."),
            line(.room, 4, 6, "Kararımız şu sürüm pazartesi yayınlanacak."),
            line(.room, 7, 9, "Bunu yapmayacağız."),
        ], manualNotes: [], locale: tr)
        check(turkish.actionItems == ["Ahmet test sonuçlarını cuma gününe kadar paylaşacak."], "Turkish task kept, negative and decision not listed as tasks (\(turkish.actionItems))")
        check(turkish.decisions == ["Kararımız şu sürüm pazartesi yayınlanacak."], "Turkish decision (\(turkish.decisions))")

        print("== Transcript corrections")
        let lines = [line(.me, 0, 1, "Helo"), line(.others, 2, 3, "Fine."), line(.others, 4, 5, "Bye.")]
        let fixed = TranscriptEdit.text(lines[0].id, "  Hello ").applied(to: lines)
        check(fixed[0].text == "Hello" && fixed[0].start == 0 && fixed.count == 3, "text corrected, timing kept")
        check(TranscriptEdit.speaker(lines[1].id, .me).applied(to: lines)[1].speaker == .me, "speaker changed")
        check(TranscriptEdit.text(lines[2].id, " ").applied(to: lines).map(\.text) == ["Helo", "Fine."], "emptied line removed")
        check(TranscriptEdit.delete(lines[1].id).applied(to: lines).count == 2, "line deleted")
        var rewritten = GeneratedNotes(summary: [], keyPoints: [], decisions: [], actionItems: ["Send deck", "Book room"],
                                       questions: [], engine: "", createdAt: .now)
        let old = GeneratedNotes(summary: [], keyPoints: [], decisions: [], actionItems: ["Send deck", "Call Ali"],
                                 questions: [], engine: "", createdAt: .now, completedActions: ["Send deck", "Call Ali"])
        rewritten.keepCompletedActions(from: old)
        check(rewritten.completedActions == ["Send deck"], "ticks kept for to-dos still listed")

        print("== Subtitles")
        let meta = SessionMeta(id: UUID(), title: "t", kind: .call, startedAt: .now, duration: 70,
                               options: SessionKind.call.defaultOptions, localeIdentifier: "en_US", othersName: "Ali")
        let captions = [line(.others, 62.5, 63, "Hi."), line(.me, 1.25, 3.5, "Hello, can you hear me?")]
        let srt = SubtitleRenderer.render(captions, meta: meta, format: .srt)
        check(srt == "1\n00:00:01,250 --> 00:00:03,500\nMe: Hello, can you hear me?\n\n2\n00:01:02,500 --> 00:01:03,700\nAli: Hi.\n",
              "SRT in time order, named speaker, short line kept readable")
        check(SubtitleRenderer.render(captions, meta: meta, format: .vtt).hasPrefix("WEBVTT\n\n00:00:01.250 --> 00:00:03.500\nMe: "), "WebVTT header and timing")

        print("== Language decision")
        func score(_ confidence: Double, _ characters: Int) -> LanguageScore {
            var score = LanguageScore()
            var chunk = TranscriptionChunk(text: AttributedString(String(repeating: "a", count: characters)), range: .zero, isFinal: true)
            chunk.confidence = confidence
            chunk.scoredCharacters = characters
            score.add(chunk)
            return score
        }
        check(LanguageScore.winner(of: [score(0.12, 80), score(0.9, 60)], force: false) == 1, "clear winner")
        check(LanguageScore.winner(of: [score(0.2, 80), score(0, 0)], force: false) == nil, "waits for every language to produce text")
        check(LanguageScore.winner(of: [score(0.9, 20), score(0.1, 20)], force: false) == nil, "waits for enough text")
        check(LanguageScore.winner(of: [score(0.4, 80), score(0.05, 40)], force: false) == nil, "low confidence never wins early")
        check(LanguageScore.winner(of: [score(0.2, 80), score(0, 0)], force: true) == 0, "forced: best so far")
        check(LanguageScore.winner(of: [LanguageScore(), LanguageScore()], force: true) == 0, "forced without speech: first language")

        print("== Language setting")
        let defaults = UserDefaults.standard
        let saved = (defaults.object(forKey: SettingsKeys.localeIdentifier), defaults.object(forKey: "speechLanguageMigratedToAutomatic"))
        let system = SettingsKeys.defaultSpeechLocale
        let other = system.hasPrefix("de") ? "fr_FR" : "de_DE"
        for (stored, expected) in [(system, SpeechLanguage.automaticIdentifier), (other, other)] {
            defaults.set(stored, forKey: SettingsKeys.localeIdentifier)
            defaults.removeObject(forKey: "speechLanguageMigratedToAutomatic")
            SpeechLanguage.migrateDefaultChoice()
            check(SpeechLanguage.saved.identifier == expected, "stored \(stored) becomes \(expected)")
        }
        defaults.set(system, forKey: SettingsKeys.localeIdentifier)
        SpeechLanguage.migrateDefaultChoice()
        check(SpeechLanguage.saved.identifier == system, "migration runs only once")
        defaults.set(saved.0, forKey: SettingsKeys.localeIdentifier)
        defaults.set(saved.1, forKey: "speechLanguageMigratedToAutomatic")
        check(SpeechLanguage.automatic.candidates.count <= 2, "automatic tries at most two languages")

        print(failures == 0 ? "ALL PASS" : "\(failures) FAILED")
    }
}
