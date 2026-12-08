import Foundation

/// Read additional attributes from Spotlight's index without opening result files.
@MainActor final class IndexedMetadataSearch {
    private let query = NSMetadataQuery()
    private var completion: CheckedContinuation<Set<String>, Error>?
    private var observer: NSObjectProtocol?
    private var timeout: Task<Void, Never>?

    static func paths(
        for rules: [SearchRule], scope: String, now: Date, calendar: Calendar
    ) async throws -> [UUID: Set<String>] {
        var matches: [UUID: Set<String>] = [:]
        for rule in rules {
            try Task.checkCancellation()
            guard let predicate = rule.metadataPredicate(now: now, calendar: calendar) else { continue }
            matches[rule.id] = try await IndexedMetadataSearch().start(predicate, scope: scope)
        }
        return matches
    }

    private func start(_ predicate: NSPredicate, scope: String) async throws -> Set<String> {
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                completion = continuation
                query.predicate = predicate
                query.searchScopes = scope.isEmpty ? [NSMetadataQueryLocalComputerScope] : [scope]
                observer = NotificationCenter.default.addObserver(
                    forName: .NSMetadataQueryDidFinishGathering, object: query, queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated { self?.collect() }
                }
                timeout = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(15)) } catch { return }
                    self?.finish(.failure(Engine.Failure.message("The Spotlight attribute search timed out.")))
                }
                if !query.start() {
                    finish(.failure(Engine.Failure.message("The Spotlight attribute search could not start.")))
                }
            }
        } onCancel: {
            Task { @MainActor in self.finish(.failure(CancellationError())) }
        }
    }

    private func collect() {
        query.disableUpdates()
        let paths = query.results.compactMap {
            ($0 as? NSMetadataItem)?.value(forAttribute: NSMetadataItemPathKey) as? String
        }
        finish(.success(Set(paths.map(Hit.indexPath))))
    }

    private func finish(_ result: Result<Set<String>, Error>) {
        guard let completion else { return }
        self.completion = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        timeout?.cancel()
        timeout = nil
        query.stop()
        completion.resume(with: result)
    }
}

extension SearchRule {
    func metadataPredicate(now: Date, calendar: Calendar) -> NSPredicate? {
        guard let key = spotlightKey else { return nil }
        if comparison == .withinDays {
            guard let days = Self.dayCount(text), let start = calendar.date(byAdding: .day, value: -days, to: now)
            else { return nil }
            return NSPredicate(format: "%K >= %@ && %K <= %@", key, start as NSDate, key, now as NSDate)
        }
        if comparison.usesDatePicker {
            guard let day = calendar.dateInterval(of: .day, for: date) else { return nil }
            switch comparison {
            case .before: return NSPredicate(format: "%K < %@", key, day.start as NSDate)
            case .after: return NSPredicate(format: "%K >= %@", key, day.end as NSDate)
            default:
                return NSPredicate(format: "%K >= %@ && %K < %@", key, day.start as NSDate, key, day.end as NSDate)
            }
        }
        if usesNumericMetadataValue {
            guard let number = Double(text), number.isFinite else { return nil }
            let format: String
            switch comparison {
            case .greaterThan: format = "%K > %@"
            case .lessThan: format = "%K < %@"
            default: format = "%K == %@"
            }
            return NSPredicate(format: format, key, NSNumber(value: number))
        }
        switch comparison {
        case .is, .isNot: return NSPredicate(format: "%K ==[c] %@", key, text)
        case .beginsWith: return NSPredicate(format: "%K BEGINSWITH[c] %@", key, text)
        case .endsWith: return NSPredicate(format: "%K ENDSWITH[c] %@", key, text)
        default: return NSPredicate(format: "%K CONTAINS[c] %@", key, text)
        }
    }
}
