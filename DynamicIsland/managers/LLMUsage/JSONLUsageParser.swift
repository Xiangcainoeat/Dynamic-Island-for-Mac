import Foundation
import Darwin

struct UsageRecord {
    let timestamp: Date
    let model: String
    let inputTokens: Int
    let outputTokens: Int
    let dedupKey: String?
}

struct JSONLUsageParser {
    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let isoPlain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static func parseDate(_ s: String) -> Date? {
        if let d = iso.date(from: s) { return d }
        return isoPlain.date(from: s)
    }

    static func parseLine(_ line: String) -> UsageRecord? {
        parseData(Data(line.utf8))
    }

    private static let usageKey = Data(#""usage""#.utf8)
    private static let escapedKey = Data(#"\u"#.utf8)

    private static func parseData(_ data: Data) -> UsageRecord? {
        // Ignore chat text, tool output and attachments before creating JSON objects.
        guard data.range(of: usageKey) != nil || data.range(of: escapedKey) != nil,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let message = obj["message"] as? [String: Any]
        let usage = (message?["usage"] as? [String: Any]) ?? (obj["usage"] as? [String: Any])
        guard let usage else { return nil }
        let input = (usage["input_tokens"] as? Int ?? 0)
            + (usage["cache_creation_input_tokens"] as? Int ?? 0)
            + (usage["cache_read_input_tokens"] as? Int ?? 0)
        let output = usage["output_tokens"] as? Int ?? 0
        guard input + output > 0 else { return nil }
        let model = (message?["model"] as? String) ?? (obj["model"] as? String) ?? "unknown"
        let tsString = (obj["timestamp"] as? String) ?? (message?["timestamp"] as? String) ?? ""
        guard let ts = parseDate(tsString) else { return nil }
        let messageId = message?["id"] as? String
        let requestId = (obj["requestId"] as? String) ?? (obj["request_id"] as? String)
        let dedupKey = (messageId != nil || requestId != nil) ? "\(messageId ?? "")-\(requestId ?? "")" : nil
        return UsageRecord(timestamp: ts, model: model, inputTokens: input, outputTokens: output, dedupKey: dedupKey)
    }

    // Store only small normalized records. Never cache raw lines or message contents.
    private final class FileRecords {
        let records: [UsageRecord]
        init(_ records: [UsageRecord]) { self.records = records }
    }
    private static let cache: NSCache<NSString, FileRecords> = {
        let cache = NSCache<NSString, FileRecords>()
        cache.countLimit = 256
        cache.totalCostLimit = 4 * 1024 * 1024
        return cache
    }()

    private static func cacheKey(_ file: URL) -> NSString? {
        var info = stat()
        guard stat(file.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        let m = info.st_mtimespec
        let c = info.st_ctimespec
        return "\(info.st_dev):\(info.st_ino):\(info.st_size):\(m.tv_sec):\(m.tv_nsec):\(c.tv_sec):\(c.tv_nsec)" as NSString
    }

    private static func visitRecords(in file: URL, _ visit: (UsageRecord) -> Void) {
        guard let key = cacheKey(file) else { return }
        if let saved = cache.object(forKey: key) {
            for record in saved.records { visit(record) }
            return
        }
        guard let stream = fopen(file.path, "rb") else { return }
        defer { fclose(stream) }

        var saved: [UsageRecord] = []
        var cost = 128
        let fileCacheLimit = 256 * 1024
        func consume(_ data: Data) {
            // Swift task executors may otherwise keep Foundation's autoreleased JSON
            // object graph alive until every file for the provider has been read.
            guard let record = autoreleasepool(invoking: { parseData(data) }) else { return }
            visit(record)
            if cost <= fileCacheLimit {
                cost += 128 + record.model.utf8.count + (record.dedupKey?.utf8.count ?? 0)
                if cost <= fileCacheLimit { saved.append(record) }
                else { saved.removeAll() }
            }
        }

        // Byte-based framing preserves UTF-8 sequences split across two reads.
        // Bound even a single unterminated attachment and resync at the next LF.
        let maxLine = 16 * 1024 * 1024
        let capacity = 128 * 1024
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: capacity, alignment: 16)
        defer { buffer.deallocate() }
        var partial = Data()
        var discarding = false
        while !Task.isCancelled {
            let count = fread(buffer, 1, capacity, stream)
            if count == 0 { break }
            var start = buffer
            let end = buffer + count
            while start < end {
                let lf = memchr(start, 10, end - start)
                let length = (lf ?? end) - start
                if !discarding {
                    if length + partial.count > maxLine {
                        partial = Data()
                        discarding = true
                    } else if partial.isEmpty && lf != nil {
                        if length > 0 {
                            consume(Data(bytesNoCopy: start, count: length, deallocator: .none))
                        }
                    } else {
                        partial.append(start.assumingMemoryBound(to: UInt8.self), count: length)
                    }
                }
                guard let lf else { break }
                if !partial.isEmpty {
                    consume(partial)
                    partial = Data()
                }
                discarding = false
                start = lf + 1
            }
        }
        guard !Task.isCancelled, ferror(stream) == 0 else { return }
        if !partial.isEmpty { consume(partial) }
        // A writer may append a line during the scan. Never cache a partial snapshot.
        if cost <= fileCacheLimit, key == cacheKey(file) {
            cache.setObject(FileRecords(saved), forKey: key, cost: cost)
        }
    }

    static func aggregate(files: [URL], now: Date) -> UsageSnapshot {
        var snapshot = UsageSnapshot()
        var perModel: [String: UsageTotals] = [:]
        var seen = Set<String>()
        let cal = Calendar.current
        let sessionStart = now.addingTimeInterval(-5 * 3600)
        let weekStart = now.addingTimeInterval(-7 * 86400)

        for file in files {
            if Task.isCancelled { break }
            visitRecords(in: file) { rec in
                guard rec.timestamp >= weekStart else { return }
                if let key = rec.dedupKey, !seen.insert(key).inserted { return }
                let cost = ModelPricing.cost(model: rec.model, inputTokens: rec.inputTokens, outputTokens: rec.outputTokens)
                func add(_ t: inout UsageTotals) {
                    t.inputTokens += rec.inputTokens
                    t.outputTokens += rec.outputTokens
                    if let cost { t.costUSD += cost } else { t.hasUnpricedModel = true }
                }
                add(&snapshot.week)
                if cal.isDate(rec.timestamp, inSameDayAs: now) { add(&snapshot.today) }
                if rec.timestamp >= sessionStart { add(&snapshot.session) }
                var mt = perModel[rec.model] ?? UsageTotals()
                add(&mt)
                perModel[rec.model] = mt
            }
        }
        snapshot.models = perModel
            .map { ModelUsage(model: $0.key, totals: $0.value) }
            .sorted { $0.totals.costUSD > $1.totals.costUSD }
        snapshot.lastUpdated = now
        return snapshot
    }
}
