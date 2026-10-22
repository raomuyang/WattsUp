import Foundation
import WattsUpCore

/// Everything the UI needs for one refresh, already computed off the main thread.
struct ReaderSnapshot: Equatable {
    var latestSample: PowerSample?
    var summary1h: EnergySummary?
    var summary24h: EnergySummary?
    var summary7d: EnergySummary?
    var summary30d: EnergySummary?
    var chartPoints: [SamplePoint]
    var retainedCount: Int

    static let empty = ReaderSnapshot(
        latestSample: nil, summary1h: nil, summary24h: nil, summary7d: nil,
        summary30d: nil, chartPoints: [], retainedCount: 0
    )

    // PowerSample is not Equatable; compare the identity that the UI actually reads.
    static func == (lhs: ReaderSnapshot, rhs: ReaderSnapshot) -> Bool {
        func key(_ s: PowerSample?) -> TimeInterval? { s?.timestamp.timeIntervalSince1970 }
        return key(lhs.latestSample) == key(rhs.latestSample)
            && lhs.summary1h == rhs.summary1h
            && lhs.summary24h == rhs.summary24h
            && lhs.summary7d == rhs.summary7d
            && lhs.summary30d == rhs.summary30d
            && lhs.chartPoints == rhs.chartPoints
            && lhs.retainedCount == rhs.retainedCount
    }
}

/// Owns the in-memory sample buffer and performs all disk I/O off the main thread.
///
/// The previous design re-read and re-decoded every JSONL file in range on every
/// 2-second tick — five separate reads, ~126k `JSONDecoder` calls, all on the
/// main actor, which is what froze the popover. This instead:
///
///   1. bulk-loads the retention window once, decoding straight into compact
///      `SamplePoint`s rather than dictionary-heavy `PowerSample`s;
///   2. tails the day's file by byte offset afterwards, so a tick parses the one
///      or two lines the daemon just appended;
///   3. derives every summary and the chart from the in-memory buffer.
actor SampleReader {
    private let store: PowerStore

    private var points: [SamplePoint] = []
    private var latestSample: PowerSample?

    /// Day file we are currently tailing, and how far into it we have read.
    private var tailedDayKey: String?
    private var byteOffset: Int64 = 0
    private var isPrimed = false

    init(store: PowerStore) {
        self.store = store
    }

    // MARK: - Control

    /// Drop the buffer; the next refresh re-reads from disk. Called when the
    /// data directory or retention window changes, or the user clears history.
    func invalidate() {
        points = []
        latestSample = nil
        tailedDayKey = nil
        byteOffset = 0
        isPrimed = false
    }

    // MARK: - Refresh

    /// Pull new samples and recompute everything the UI shows.
    ///
    /// - Parameters:
    ///   - ranges: ranges to summarise. Only selected ones are computed — the
    ///     30-day pass alone touches 47k points, so skipping it when the card
    ///     is hidden is worth the small amount of extra plumbing.
    ///   - chartRangeSeconds: window to bucket for the Detail chart.
    func refresh(now: Date, ranges: Set<DataService.TimeRange>,
                 chartRangeSeconds: TimeInterval) -> ReaderSnapshot {
        let retentionSeconds = TimeInterval(store.retentionDays) * 86400

        if isPrimed {
            ingestIncremental(now: now)
        } else {
            prime(now: now, retentionSeconds: retentionSeconds)
        }

        trim(olderThan: now.addingTimeInterval(-retentionSeconds))

        var snapshot = ReaderSnapshot.empty
        snapshot.latestSample = latestSample
        snapshot.retainedCount = points.count

        if ranges.contains(.hour) {
            snapshot.summary1h = summary(endingNow: now, seconds: 3600)
        }
        if ranges.contains(.day) {
            snapshot.summary24h = summary(endingNow: now, seconds: 86400)
        }
        if ranges.contains(.week) {
            snapshot.summary7d = summary(endingNow: now, seconds: 604800)
        }
        if ranges.contains(.month) {
            snapshot.summary30d = summary(endingNow: now, seconds: 2_592_000)
        }

        snapshot.chartPoints = chartPoints(
            endingNow: now, rangeSeconds: chartRangeSeconds
        )
        return snapshot
    }

    // MARK: - Ingest

    private func prime(now: Date, retentionSeconds: TimeInterval) {
        let from = now.addingTimeInterval(-retentionSeconds)
        points = store.readPoints(from: from, to: now)

        let key = store.dayKey(for: now)
        tailedDayKey = key
        byteOffset = store.fileSize(dayKey: key)

        // The component breakdown needs one full sample; fetch just the recent tail.
        latestSample = (try? store.readSamples(
            from: now.addingTimeInterval(-600), to: now
        ))?.last

        isPrimed = true
    }

    private func ingestIncremental(now: Date) {
        let today = store.dayKey(for: now)

        if tailedDayKey != today {
            // Midnight rollover: drain the previous day's tail, then switch files.
            if let yesterday = tailedDayKey {
                ingest(store.readAppendedSamples(dayKey: yesterday, sinceOffset: byteOffset))
            }
            tailedDayKey = today
            byteOffset = 0
        }

        guard let key = tailedDayKey else {
            invalidate()
            return
        }
        ingest(store.readAppendedSamples(dayKey: key, sinceOffset: byteOffset))
    }

    private func ingest(_ incoming: (samples: [PowerSample], offset: Int64)) {
        byteOffset = incoming.offset
        guard !incoming.samples.isEmpty else { return }

        for sample in incoming.samples {
            appendSorted(SamplePoint(sample))
        }
        latestSample = incoming.samples.last
    }

    /// Append, falling back to an ordered insert if the daemon ever hands back
    /// an out-of-order timestamp (clock jump, NTP correction, log restore).
    ///
    /// The binary search in `EnergyCalculator.window` and `trim` assumes the
    /// buffer is sorted; silently violating that would drop whole days from a
    /// summary rather than crash, so the invariant is worth maintaining here.
    private func appendSorted(_ point: SamplePoint) {
        if let last = points.last, last.timestamp <= point.timestamp {
            points.append(point)
            return
        }
        let idx = EnergyCalculator.startIndex(of: points, onOrAfter: point.timestamp)
        points.insert(point, at: idx)
    }

    private func trim(olderThan cutoff: Date) {
        guard let first = points.first, first.timestamp < cutoff else { return }
        let drop = EnergyCalculator.startIndex(of: points, onOrAfter: cutoff)
        guard drop > 0 else { return }
        points.removeSubrange(0..<drop)
    }

    // MARK: - Derivation

    private func summary(endingNow now: Date, seconds: TimeInterval) -> EnergySummary? {
        let from = now.addingTimeInterval(-seconds)
        let window = EnergyCalculator.window(points, from: from, to: now)
        return EnergyCalculator.summary(
            of: window, periodStart: from, periodEnd: now,
            psuEfficiency: store.psuEfficiency
        )
    }

    private func chartPoints(endingNow now: Date, rangeSeconds: TimeInterval) -> [SamplePoint] {
        let window = EnergyCalculator.window(
            points, from: now.addingTimeInterval(-rangeSeconds), to: now
        )
        guard !window.isEmpty else { return [] }
        return EnergyCalculator.bucketed(
            window, bucketSeconds: EnergyCalculator.bucketSeconds(for: rangeSeconds)
        )
    }
}
