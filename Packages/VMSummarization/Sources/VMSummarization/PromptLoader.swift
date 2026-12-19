import Foundation
import VMCore

/// Loads the system prompts from the bundle, falling back to a baked-in default if the
/// bundled resource is missing (so tests can exercise this without app resources).
public enum PromptLoader {
    /// Returns the system prompt for the LLM. If `customPrompt` is non-empty it is
    /// used instead of the bundled or fallback prompt, giving users full control
    /// over the summarization instructions.
    public static func systemPrompt(style: SummaryStyle, bundle: Bundle? = nil, customPrompt: String? = nil) -> String {
        if let custom = customPrompt?.trimmingCharacters(in: .whitespacesAndNewlines),
           !custom.isEmpty {
            return custom
        }

        let resourceName: String = {
            switch style {
            case .standard, .brief, .verbatimNotes: return "summary.system"
            case .decisionsAndActions: return "action_items.system"
            }
        }()

        if let bundle, let url = bundle.url(forResource: resourceName, withExtension: "md"),
           let data = try? String(contentsOf: url, encoding: .utf8), !data.isEmpty {
            return data
        }
        return Self.fallbackPrompt
    }

    public static let fallbackPrompt = """
You are a meeting-notes assistant. The transcript below was produced by a local
speech-to-text model on a 2-channel recording. Speaker "You" was on the user's
microphone. Everyone else was on system audio: they appear either as "Others"
(all remote participants together) or as individual speakers — "Speaker 1",
"Speaker 2" … or names the user has given them. The "Speakers:" line lists them.
Treat the speaker labels as ground truth for who said what. Do not invent speakers,
and do not guess which attendee a numbered "Speaker N" is.

Produce Markdown with these sections in order, omitting any that are empty:
1. ## TL;DR        — at most 3 sentences.
2. ## Decisions    — bullets, terse, only things explicitly decided.
3. ## Action items — checkbox bullets `- [ ] **<assignee>** — <action>. _Due: <when or "unspecified">._`.
4. ## Open questions — bullets.

Rules:
- Only use facts present in the transcript (and user notes, if provided). If unclear, write "unspecified".
- If the user provided their own notes at the end of the transcript, incorporate them: they may clarify decisions, add context, or highlight things the transcription missed.
- Every action item must name a clear, single assignee — never leave it vague ("someone", "the team", "TBD"). Look for the person who said "I'll do it", was asked directly to do it, or owns the related topic.
- If the assignee genuinely cannot be determined from the transcript, default to **You** (the meeting owner/note-taker) rather than writing "Unassigned" — most undecided action items end up owned by whoever is running the meeting.
- Do not include preamble, apologies, or restatements of these instructions.
- Output Markdown only, no code fences around the whole document.
"""

    /// The "Meeting info" block that precedes a transcript: title, date, type, people, duration.
    public static func renderMeetingInfo(_ m: Meeting) -> String {
        var out = ""
        out += "## Meeting info\n"
        out += "- **Title:** \(m.title)\n"
        out += "- **Date:** \(m.startedAt.formatted(date: .abbreviated, time: .shortened))\n"
        if let type = m.meetingType {
            out += "- **Type:** \(type == .oneOnOne ? "1:1" : "Group meeting")\n"
        }
        if let org = m.org {
            out += "- **Organisation:** \(org)\n"
        }
        if let attendees = m.attendees, !attendees.isEmpty {
            out += "- **Attendees:** \(attendees.joined(separator: ", "))\n"
        }
        if let labels = m.labels, !labels.isEmpty {
            out += "- **Labels:** \(labels.joined(separator: ", "))\n"
        }
        if let dur = m.duration {
            out += "- **Duration:** \(dur.formattedDuration)\n"
        }
        if !m.participants.isEmpty {
            out += "- **Speakers:** \(m.participants.map(\.displayName).joined(separator: ", "))\n"
        }
        out += "\n---\n\n"
        return out
    }

    /// Renders a transcript as the user message: speaker-labelled blocks with timestamps,
    /// matching the body of `transcript.md` (no front-matter).
    /// Includes meeting metadata and user notes as context for the LLM.
    public static func renderTranscript(
        _ segments: [TranscriptSegment],
        speakerNames: [String: String],
        meeting: Meeting? = nil,
        userNotes: String? = nil
    ) -> String {
        var out = ""

        // Prepend meeting metadata so the LLM has context.
        if let m = meeting { out += renderMeetingInfo(m) }

        out += "## Transcript\n\n"

        for seg in segments {
            let name = speakerNames[seg.speakerId] ?? seg.speakerId.capitalized
            let text = seg.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            guard !isNoiseSegment(text) else { continue }
            out += "**[\(seg.start.formattedTimestamp)] \(name)**\n"
            out += "\(text)\n\n"
        }
        if let notes = userNotes?.trimmingCharacters(in: .whitespacesAndNewlines),
           !notes.isEmpty {
            out += "---\n\n"
            out += "## User's own notes\n\n"
            out += notes + "\n"
        }
        return out
    }

    // MARK: Long meetings

    /// System prompt for condensing one part of a transcript that is too long to send whole.
    public static func chunkNotesPrompt(part: Int, of total: Int) -> String {
        """
        You are condensing part \(part) of \(total) of a long meeting transcript, in order, so that a later step can \
        write the meeting's summary from all the parts. Speakers are labelled as in the transcript ("You" is the \
        user's microphone; everyone else is on system audio). Keep the labels.

        Write terse Markdown bullets that keep, with who said or owns each: every decision, commitment and action \
        item (and who it's for), every number, date, name and deadline, every open question, and the main points \
        of each topic. Drop greetings, filler and repetition. Only use what is in the transcript.

        Do not summarise the meeting as a whole, and do not add a preamble or a conclusion.
        """
    }

    /// The user message for the final step of a long meeting: the condensed parts stand in for the transcript.
    public static func renderCondensedNotes(
        meeting: Meeting?,
        parts: [(range: String, notes: String)],
        userNotes: String?
    ) -> String {
        var out = ""
        if let meeting { out += renderMeetingInfo(meeting) }
        out += "## Notes condensed from the transcript\n\n"
        out += "The transcript was too long to send in one piece, so it was condensed, in order, into the notes below. "
        out += "Write the summary as you would from the full transcript.\n\n"
        for (i, part) in parts.enumerated() {
            out += "### Part \(i + 1) of \(parts.count) (\(part.range))\n\n"
            out += part.notes.trimmingCharacters(in: .whitespacesAndNewlines) + "\n\n"
        }
        if let notes = userNotes?.trimmingCharacters(in: .whitespacesAndNewlines), !notes.isEmpty {
            out += "---\n\n## User's own notes\n\n" + notes + "\n"
        }
        return out
    }

    /// Returns true if the segment text is a noise artifact from the
    /// speech-to-text model (silence markers, non-speech sounds, music cues)
    /// that should be stripped before sending to the LLM.
    private static func isNoiseSegment(_ text: String) -> Bool {
        let lower = text.lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "[]()"))
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return noisePatterns.contains(lower)
    }

    private static let noisePatterns: Set<String> = [
        "silence",
        "music",
        "laughter",
        "applause",
        "keyboard clicking",
        "keyboard tapping",
        "typing",
        "phone ringing",
        "ringing",
        "bubbling",
        "light wind",
        "wind",
        "coughing",
        "sneezing",
        "breathing",
        "inaudible",
        "unintelligible",
        "background noise",
        "static",
        "beep",
        "beeping",
        "click",
        "clicking",
        "rustling",
        "shuffling",
        "door closing",
        "door opening",
        "footsteps",
    ]
}
