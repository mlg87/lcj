/// SectionCollapseStore.swift — UserDefaults persistence for which card sections
/// (the stats area: cost tiles, daily chart, top models) are collapsed. Absent keys mean expanded.
/// The key format lives in ClusageCore.sectionCollapseKey so tests pin it.

import ClusageCore
import Foundation

enum SectionCollapseStore {
    static func isCollapsed(provider: Provider, section: String) -> Bool {
        UserDefaults.standard.bool(forKey: sectionCollapseKey(provider: provider, section: section))
    }

    static func setCollapsed(_ collapsed: Bool, provider: Provider, section: String) {
        UserDefaults.standard.set(collapsed, forKey: sectionCollapseKey(provider: provider, section: section))
    }

    /// Input for the card builders.
    static func collapsedSections(for provider: Provider) -> Set<String> {
        Set(CardSection.all.filter { isCollapsed(provider: provider, section: $0) })
    }
}
