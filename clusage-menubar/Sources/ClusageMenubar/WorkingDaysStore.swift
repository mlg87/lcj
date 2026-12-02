/// WorkingDaysStore.swift — UserDefaults persistence for the optional working-days pace.
///
/// Same per-user domain/pattern as RefreshIntervalStore. The model and its rules live in
/// ClusageCore.WorkingDaysSettings so they stay unit-testable; this only reads and writes.

import ClusageCore
import Foundation

enum WorkingDaysStore {
    static let enabledKey = "working_days_enabled"
    static let toggledKey = "working_days_toggled"

    /// Disabled until the user turns it on (the key is absent → false).
    static func load() -> WorkingDaysSettings {
        let defaults = UserDefaults.standard
        var byMonth: [String: Set<Int>] = [:]
        if let stored = defaults.dictionary(forKey: toggledKey) as? [String: [Int]] {
            byMonth = stored.mapValues(Set.init)
        }
        return WorkingDaysSettings(enabled: defaults.bool(forKey: enabledKey), toggledByMonth: byMonth)
    }

    static func save(_ settings: WorkingDaysSettings) {
        let month = WorkingDaysSettings.budgetMonth(containing: Date())
        let kept = settings.pruned(keepingFromYear: month.year, month: month.month)
        let defaults = UserDefaults.standard
        defaults.set(kept.enabled, forKey: enabledKey)
        defaults.set(kept.toggledByMonth.mapValues { $0.sorted() }, forKey: toggledKey)
    }
}
