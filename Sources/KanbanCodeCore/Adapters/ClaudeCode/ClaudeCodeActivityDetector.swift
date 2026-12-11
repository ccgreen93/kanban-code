import Foundation

/// Detects Claude Code session activity from hook events and .jsonl file polling.
public actor ClaudeCodeActivityDetector: ActivityDetector {
    /// Stores the last known event per session.
    private var lastEvents: [String: HookEvent] = [:]
    /// Stores the last known mtime per session (for polling fallback).
    private var lastMtimes: [String: Date] = [:]
    /// Stores the last polled activity state per session.
    private var polledStates: [String: ActivityState] = [:]
    /// Session transcript paths (populated by pollActivity, used for direct mtime checks).
    private var sessionPaths: [String: String] = [:]
    /// The newest conversation entry of each transcript, keyed by path and
    /// valid while the file's size and mtime stay the same.
    private var conversationStamps: [String: (size: UInt64, mtime: Date, stamp: Date?)] = [:]
    /// Sessions that received a Stop but might get a follow-up prompt.
    private var pendingStops: [String: Date] = [:]
    /// Last time UserPromptSubmit was seen per session — survives later Stop/Notification events.
    /// Used by Stop/Notification handlers to tell "mid-conversation" from "dormant session".
    private var lastUserPromptTimes: [String: Date] = [:]
    /// Delay before treating a Stop as final (seconds).
    private let stopDelay: TimeInterval
    /// When each subagent still running under a session was started.
    ///
    /// A subagent sent to the background outlives the turn that started it:
    /// the main agent goes back to the prompt, Stop fires, and the work
    /// carries on. Nothing else reports it, because the transcript gets no
    /// lines while a subagent works.
    private var runningSubagents: [String: [Date]] = [:]
    /// How long a subagent counts as running without its stop event.
    ///
    /// A session killed while its subagents work never sends them, and the
    /// card would show work that nothing is doing.
    private let subagentTimeout: TimeInterval

    public init(
        stopDelay: TimeInterval = 3.0,
        activeTimeout: TimeInterval = 300,
        subagentTimeout: TimeInterval = 2 * 60 * 60
    ) {
        self.stopDelay = stopDelay
        self.activeTimeout = activeTimeout
        self.subagentTimeout = subagentTimeout
    }

    public func handleHookEvent(_ event: HookEvent) async {
        // Drop events whose transcriptPath is clearly owned by another assistant.
        // The composite detector forwards every event to every detector, and
        // without this check a Gemini UserPromptSubmit would stamp
        // `.activelyWorking` into Claude's lastEvents for a non-Claude session.
        // Paths that aren't under any known assistant dir (e.g. test fixtures)
        // still pass through, so tests don't need to mirror the real layout.
        if let path = event.transcriptPath,
           !path.isEmpty,
           CodingAssistant.claude.ownedByOther(sessionPath: path) {
            return
        }

        // Subagent events say what runs under the session, not what the
        // session itself is doing, so they must not become its last event.
        if event.eventName == "SubagentStart" {
            runningSubagents[event.sessionId, default: []].append(event.timestamp)
            return
        }
        if event.eventName == "SubagentStop" {
            var running = runningSubagents[event.sessionId] ?? []
            if !running.isEmpty { running.removeFirst() }
            runningSubagents[event.sessionId] = running.isEmpty ? nil : running
            return
        }

        // A compaction fires SessionStart inside the same living process:
        // the turn, its pending stop, and its background subagents all carry
        // on through it, so it must not touch any of the session's state.
        if event.eventName == "SessionStart", event.source == "compact" {
            return
        }

        lastEvents[event.sessionId] = event

        if event.eventName == "Stop" {
            // Record stop — will be resolved after stopDelay if no follow-up prompt
            pendingStops[event.sessionId] = event.timestamp
        } else if event.eventName == "UserPromptSubmit" {
            // Clear pending stops on any new activity
            pendingStops.removeValue(forKey: event.sessionId)
            lastUserPromptTimes[event.sessionId] = event.timestamp
        } else if event.eventName == "SessionStart" {
            pendingStops.removeValue(forKey: event.sessionId)
            runningSubagents.removeValue(forKey: event.sessionId)
        } else if event.eventName == "SessionEnd" {
            runningSubagents.removeValue(forKey: event.sessionId)
        }
    }

    /// Whether the session still has subagents working under it.
    private func hasRunningSubagents(_ sessionId: String) -> Bool {
        guard let started = runningSubagents[sessionId], !started.isEmpty else { return false }
        let cutoff = Date.now.addingTimeInterval(-subagentTimeout)
        let live = started.filter { $0 > cutoff }
        if live.count != started.count {
            runningSubagents[sessionId] = live.isEmpty ? nil : live
        }
        guard !live.isEmpty else { return false }
        // A start the app saw without its stop (a stop hook that never ran,
        // or events read back after a relaunch) must not hold the card for
        // the whole timeout. A working subagent writes its own transcript, so
        // once every one of them has gone quiet, none is running.
        let recent = Date.now.addingTimeInterval(-activeTimeout)
        if live.contains(where: { $0 > recent }) { return true }
        guard let path = sessionPaths[sessionId],
              let quietFor = Self.subagentTranscriptsQuietFor(sessionPath: path) else { return true }
        if quietFor > activeTimeout {
            runningSubagents.removeValue(forKey: sessionId)
            return false
        }
        return true
    }

    /// Seconds since any subagent transcript of the session was written, or
    /// nil when it has none to read. Claude Code keeps them in a folder named
    /// after the session's transcript: `<session>/subagents/agent-*.jsonl`.
    static func subagentTranscriptsQuietFor(sessionPath: String) -> TimeInterval? {
        let dir = ((sessionPath as NSString).deletingPathExtension as NSString).appendingPathComponent("subagents")
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return nil }
        let ages = names.filter { $0.hasSuffix(".jsonl") }.compactMap {
            fileAge((dir as NSString).appendingPathComponent($0))
        }
        return ages.min()
    }

    /// Timeout (seconds) before treating a hook-active session as timed out.
    /// Matches Claude Code's own ~5-minute timeout for long-running tool calls.
    private let activeTimeout: TimeInterval

    public func pollActivity(sessionPaths: [String: String]) async -> [String: ActivityState] {
        // Drop session paths clearly owned by another assistant (Gemini, Codex).
        // See handleHookEvent for rationale. Unowned paths (test fixtures) pass
        // through so existing tests don't need to mirror the real directory layout.
        let filtered = sessionPaths.filter { !CodingAssistant.claude.ownedByOther(sessionPath: $0.value) }

        // Cache paths for direct mtime checks in activityState()
        for (id, path) in filtered {
            self.sessionPaths[id] = path
        }

        let fileManager = FileManager.default
        var states: [String: ActivityState] = [:]

        for (sessionId, path) in filtered {
            guard let attrs = try? fileManager.attributesOfItem(atPath: path),
                  let mtime = attrs[.modificationDate] as? Date else {
                states[sessionId] = .ended
                continue
            }

            lastMtimes[sessionId] = mtime

            let timeSinceModified = Date.now.timeIntervalSince(mtime)

            // Polling NEVER returns .activelyWorking — only hooks can confirm active work.
            // This prevents false "In Progress" cards for sessions started externally.
            if timeSinceModified < activeTimeout {
                // Modified within timeout window — session might be active but unconfirmed by hooks
                states[sessionId] = .idleWaiting
            } else if timeSinceModified < 3600 {
                // No activity for 5min-1hr — likely needs attention
                states[sessionId] = .needsAttention
            } else if timeSinceModified < 86400 {
                states[sessionId] = .ended
            } else {
                states[sessionId] = .stale
            }
        }

        // Store poll results for use by activityState(for:)
        for (id, state) in states {
            polledStates[id] = state
        }

        return states
    }

    public func activityState(for sessionId: String) async -> ActivityState {
        // Subagents still running keep the session at work, whatever its own
        // last event says. The main agent can be back at the prompt with the
        // Stop hook already fired while they carry on.
        if hasRunningSubagents(sessionId), lastEvents[sessionId]?.eventName != "SessionEnd" {
            return .activelyWorking
        }

        // Check hook-based detection first
        guard let lastEvent = lastEvents[sessionId] else {
            // No hook events — use polled state if available.
            // Polling never returns .activelyWorking, so sessions without hooks
            // never appear in "In Progress".
            return polledStates[sessionId] ?? .stale
        }

        switch lastEvent.eventName {
        case "UserPromptSubmit":
            // After a prompt, Claude is actively working. Stay in this state until:
            // 1. A Stop hook fires (handled by the "Stop" case below)
            // 2. File stale >3s AND last jsonl line is "[Request interrupted by user]"
            //    → Ctrl+C detected instantly without waiting for 5-minute timeout
            // 3. File hasn't been modified for >5 minutes (safety net timeout)
            //    Handles: killed process, Claude's own tool timeout, abandoned sessions
            // 4. No file path cached (shouldn't happen) — fall back to hook age
            guard let path = sessionPaths[sessionId] else {
                let timeSince = Date.now.timeIntervalSince(lastEvent.timestamp)
                if timeSince > activeTimeout {
                    return polledStates[sessionId] ?? .needsAttention
                }
                return .activelyWorking
            }

            guard let fileAge = Self.fileAge(path) else {
                return .activelyWorking
            }

            // Safety net: 5-minute timeout for killed processes / abandoned sessions
            if fileAge > activeTimeout {
                return .needsAttention
            }

            // Fast Ctrl+C detection: file stopped changing >3s ago, check last line
            if fileAge > 3, Self.lastLineContainsInterrupt(path) {
                return .needsAttention
            }

            return .activelyWorking

        case "SessionStart":
            // Session opened or resumed — Claude is at the prompt waiting for input.
            // NOT actively working yet (that requires UserPromptSubmit).
            return .idleWaiting

        case "Stop":
            // Stop is the authoritative "turn ended" signal from Claude Code.
            // BUT: ralph loops and fast human replies fire a new UserPromptSubmit
            // within 1-2 seconds of Stop, and demoting for a few hundred ms
            // before the next prompt causes a visible Waiting ↔ In Progress
            // flicker. Use a short grace period (`stopDelay`) where we keep
            // showing activelyWorking; after that, snap to needsAttention.
            let sinceStop = Date.now.timeIntervalSince(lastEvent.timestamp)
            if sinceStop < stopDelay {
                return .activelyWorking
            }
            // Continuation detection: ralph-loop (and similar stop-hook
            // continuation frameworks) inject `additionalContext` on Stop,
            // so Claude runs another turn WITHOUT firing a new UserPromptSubmit.
            // The only signal we have is the transcript getting new messages
            // after the Stop event. Its mtime alone is no proof: waking the
            // Mac touches every open transcript without a new message.
            if let path = sessionPaths[sessionId],
               let fileAge = Self.fileAge(path),
               fileAge < activeTimeout,
               let stamp = lastConversationStamp(path),
               stamp.timeIntervalSince(lastEvent.timestamp) > Self.answeredAfter {
                return .activelyWorking
            }
            return .needsAttention
        case "SessionEnd":
            return .ended
        case "Notification":
            // Notification fires when Claude wants the user: a permission
            // prompt, a question, or the idle reminder. Claude writes the
            // tool call that asks before the notification and nothing while
            // it waits, and no hook fires when the user answers. So a
            // message written after the notification means the prompt was
            // answered and the turn goes on, until Stop, however long its
            // tools then run without writing. A message, not a newer mtime:
            // waking the Mac touches every open transcript.
            if let path = sessionPaths[sessionId], let fileAge = Self.fileAge(path),
               let stamp = lastConversationStamp(path) {
                // Hook stamps are cut to the second: the notification may
                // have come up to a second after its stamp.
                if stamp.timeIntervalSince(lastEvent.timestamp) > Self.answeredAfter {
                    // Safety net, as after UserPromptSubmit: a killed or
                    // abandoned turn stops reading as working.
                    return fileAge > activeTimeout ? .needsAttention : .activelyWorking
                }
            }
            return Self.isBlockingNotification(lastEvent) ? .blocked : .needsAttention
        default:
            // Unknown hook events — use polled state, never promote to activelyWorking
            return polledStates[sessionId] ?? .idleWaiting
        }
    }

    /// Quick mtime check — returns seconds since file was last modified, or nil on error.
    /// How long after a Notification's stamp a transcript write proves the
    /// prompt was answered: the stamp is cut to the second, plus margin.
    static let answeredAfter: TimeInterval = 1.5

    /// Whether a Notification hook means Claude is stuck on the user mid-turn
    /// (a permission prompt, a question) rather than idling after a turn.
    static func isBlockingNotification(_ event: HookEvent) -> Bool {
        switch event.notificationType {
        case "permission_prompt", "elicitation_dialog": return true
        case "idle_prompt", "auth_success": return false
        default:
            let message = event.message?.lowercased() ?? ""
            return message.contains("permission") || message.contains("approv")
        }
    }

    /// The timestamp of the newest user or assistant message in a
    /// transcript, cached until the file changes. System lines (turn
    /// summaries, away summaries), metadata lines and compaction summaries
    /// do not count: they are written while Claude waits.
    private func lastConversationStamp(_ path: String) -> Date? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let mtime = attrs[.modificationDate] as? Date,
              let size = (attrs[.size] as? NSNumber)?.uint64Value else { return nil }
        if let cached = conversationStamps[path], cached.size == size, cached.mtime == mtime {
            return cached.stamp
        }
        let stamp = Self.readLastConversationStamp(path)
        conversationStamps[path] = (size, mtime, stamp)
        return stamp
    }

    /// Scans a transcript backwards from its end, 64KB first and then 1MB
    /// when one large line fills the tail, for the newest message's stamp.
    static func readLastConversationStamp(_ path: String) -> Date? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        let fileSize = handle.seekToEndOfFile()
        for window in [UInt64(64 << 10), UInt64(1 << 20)] {
            let readSize = min(window, fileSize)
            handle.seek(toFileOffset: fileSize - readSize)
            let data = handle.readData(ofLength: Int(readSize))
            var lines = data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: true)
            // The first line is cut unless the read started at the top.
            if readSize < fileSize, !lines.isEmpty { lines.removeFirst() }
            for line in lines.reversed() {
                if let stamp = conversationStamp(of: line) { return stamp }
            }
            if readSize == fileSize { break }
        }
        return nil
    }

    private static let messageTypes: Set<String> = ["user", "assistant"]

    private static func conversationStamp(of line: Data.SubSequence) -> Date? {
        guard let obj = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
              let type = obj["type"] as? String, messageTypes.contains(type),
              // A compaction writes its summary as a user message, also on a
              // session idle at its prompt. It answers nothing: counted, it
              // made every later metadata touch read as a running turn.
              obj["isCompactSummary"] as? Bool != true,
              let text = obj["timestamp"] as? String else { return nil }
        return parseStamp(text)
    }

    private static func parseStamp(_ text: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: text) { return date }
        return ISO8601DateFormatter().date(from: text)
    }

    private static func fileAge(_ path: String) -> TimeInterval? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let mtime = attrs[.modificationDate] as? Date else { return nil }
        return Date.now.timeIntervalSince(mtime)
    }

    /// Check if the last line of a .jsonl file contains "[Request interrupted by user]".
    /// Claude Code writes this synthetic user message on Ctrl+C.
    /// Reads from the end of the file for efficiency (avoids reading entire file).
    private static func lastLineContainsInterrupt(_ path: String) -> Bool {
        guard let handle = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? handle.close() }

        // Read the last 4KB — enough for the last jsonl line
        let fileSize = handle.seekToEndOfFile()
        let readSize: UInt64 = min(4096, fileSize)
        handle.seek(toFileOffset: fileSize - readSize)
        let data = handle.availableData
        guard let tail = String(data: data, encoding: .utf8) else { return false }

        // Find the last non-empty line
        let lines = tail.split(separator: "\n", omittingEmptySubsequences: true)
        guard let lastLine = lines.last else { return false }

        return lastLine.contains("Request interrupted by user")
    }

    /// Resolve all pending stops (call periodically from background orchestrator).
    public func resolvePendingStops() -> [String] {
        let now = Date.now
        var resolved: [String] = []
        for (sessionId, stopTime) in pendingStops {
            if now.timeIntervalSince(stopTime) >= stopDelay {
                resolved.append(sessionId)
            }
        }
        for id in resolved {
            pendingStops.removeValue(forKey: id)
        }
        return resolved
    }
}
