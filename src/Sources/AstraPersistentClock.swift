import CryptoKit
import Foundation

/// Codex's task deadline is guidance for the model, not a transport timeout.
/// https://github.com/openai/codex/blob/547196451d6f22f1cca932183b7d549ab3008a1c/codex-rs/models-manager/models.json#L124-L128
final class AstraPersistentClock {
    struct Boundary {
        let end: String.Index
        let isUser: Bool
    }

    private final class Stamp {
        let time: Date
        let start: Date
        let beginsTurn: Bool

        init(time: Date, start: Date, beginsTurn: Bool) {
            self.time = time
            self.start = start
            self.beginsTurn = beginsTurn
        }

        var message: String {
            let guidance = beginsTurn
                ? "Persistent mode: pursue the requested goal thoroughly. Before finishing, check whether another in-scope step would materially improve or verify the result. Respect user limits, permissions and stopping conditions. Finish when done; do not wait out the budget. "
                : ""
            let deadline = start.addingTimeInterval(24 * 3600)
            let text = "\(guidance)Current UTC time: \(time.ISO8601Format()). Task deadline: \(deadline.ISO8601Format()). This replaces any earlier deadline."
            return #",{"role":"developer","content":[{"type":"input_text","text":"\#(text)"}]}"#
        }
    }

    private let lock = NSLock()
    private let stamps = NSCache<NSData, Stamp>()

    init() {
        stamps.countLimit = 4096
    }

    /// A client replays its own input, not proxy-added messages. Attach each timestamp to
    /// the same prefix on replay, keeping only digests and times, never conversation text.
    func annotate(_ input: String, boundaries: [Boundary], session: String?, now: Date) -> String {
        guard let last = boundaries.last else { return input }
        guard let session, !session.isEmpty else {
            var result = input
            result.insert(contentsOf: Stamp(time: now, start: now, beginsTurn: true).message, at: last.end)
            return result
        }
        var hash = SHA256()
        hash.update(data: Data(session.utf8))
        hash.update(data: Data([0]))
        var cursor = input.startIndex
        let keys = boundaries.map { boundary in
            hash.update(data: Data(input[cursor..<boundary.end].utf8))
            cursor = boundary.end
            return Data(hash.finalize()) as NSData
        }
        guard let lastKey = keys.last else { return input }
        let reminders = lock.withLock {
            var entries: [(String.Index, Stamp)] = []
            var latest: Stamp?
            for (boundary, key) in zip(boundaries, keys) {
                if boundary.isUser { latest = nil }
                if let stamp = stamps.object(forKey: key) {
                    latest = stamp
                    entries.append((boundary.end, stamp))
                }
            }

            let stamp: Stamp
            if let latest {
                let renew = now.timeIntervalSince(latest.start) >= 12 * 3600
                let retry = entries.last?.0 == last.end
                guard renew || (!retry && now.timeIntervalSince(latest.time) >= 300) else { return entries }
                if retry { entries.removeLast() }
                stamp = Stamp(time: now, start: renew ? now : latest.start, beginsTurn: retry && latest.beginsTurn)
            } else {
                stamp = Stamp(time: now, start: now, beginsTurn: true)
            }
            entries.append((last.end, stamp))
            stamps.setObject(stamp, forKey: lastKey)
            return entries
        }
        var result = ""
        cursor = input.startIndex
        for (end, stamp) in reminders {
            result += input[cursor..<end]
            result += stamp.message
            cursor = end
        }
        result += input[cursor...]
        return result
    }
}
