/// AppDelegate.swift — status item, menu wiring, and refresh cadence.
///
/// Plain AppKit; no SwiftUI. The status item hosts a custom StatusBarView subview
/// so we get pixel-precise Stats-style layout. The NSMenu is rebuilt on every open
/// (menuNeedsUpdate delegate) so the dropdown always shows fresh data: one drawn
/// card per provider (MenuCardView, fed by ClusageCore.UsageCard), then actions.
///
/// Five refresh lanes share one cadence: the Claude usage fetch (UsageFetcher),
/// the Claude Code log scan (ClaudeScanner), the Codex local session-log scan
/// (CodexScanner), the ChatGPT monthly spend-control fetch (CodexPlanFetcher), and
/// the LiteLLM price book (PricingStore: at most one successful download per 24
/// hours, a failed download is retried at most hourly, and only while a provider's
/// cost extras are showing). The Codex lanes are no-ops on Macs
/// without a Codex install — the scanner degrades before touching the network,
/// and the plan fetcher stops at the missing ~/.codex/auth.json.

import AppKit
import ClusageCore
import ServiceManagement
import Sparkle

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {

    // MARK: - Ivars

    private var statusItem: NSStatusItem!
    private var statusView: StatusBarView!
    private let fetcher = UsageFetcher()
    private let planFetcher = CodexPlanFetcher()
    private var latestState: FetchState?
    private var latestCodexState: CodexScanState?
    private var latestPlanState: CodexPlanState?
    /// Whether the last successful Claude fetch was a usage-based (spend-only) org. Kept
    /// across degraded fetches so the Working Days setting does not vanish on a transient
    /// error while the last budget is still on screen.
    private var lastClaudeWasSpendOnly = false
    private var refreshTimer: Timer?
    /// Minute tick that repaints the countdowns in the Remaining and Center Dash
    /// layouts; display only.
    private var countdownTimer: Timer?
    /// Guards against overlapping scans. A cold scan runs for tens of seconds
    /// while the timer, wake, ⌘R and every provider toggle all call refreshAll(),
    /// so without this two scans parse the same files, each occupy a utility
    /// thread in synchronous file I/O, and can land out of order — a slow older
    /// scan overwriting latestCodexState with staler data than is on screen.
    private var scanInFlight = false
    private var latestClaudeScanState: ClaudeScanState?
    /// Same guard as `scanInFlight`, for the Claude log scan.
    private var claudeScanInFlight = false

    // MARK: Pricing
    private let pricingStore = PricingStore()
    /// Prices used to turn logged tokens into dollars; nil until the cache loads
    /// or the first fetch lands. There is no built-in fallback.
    private var priceBook: PriceBook?
    private var pricingInFlight = false
    /// When the last download attempt failed; `shouldAttemptPricingRefresh` holds
    /// further attempts for an hour so a persistent failure does not re-download
    /// ~5 MB on every refresh tick.
    private var lastPricingFailureAt: Date?
    /// What the last refresh attempt did, nil before the first finishes. Read by
    /// the issues framework.
    private(set) var lastPricingOutcome: PricingOutcome?

    // MARK: Issues
    /// Every lane reports here after each attempt; the menu bar badge and the
    /// dropdown's Issues section both read it, so they cannot disagree.
    private var issueCenter = IssueCenter()
    /// Sparkle. nil when the process has no SUFeedURL, which means it is running unbundled
    /// (`swift run`): there SPUStandardUpdaterController reports a misconfigured updater
    /// in an alert a few seconds after launch.
    private var updaterController: SPUStandardUpdaterController?
    /// Display version of an update that a scheduled check found without the user asking.
    /// Sparkle opens that alert behind other windows for a dockless app, so the menu names it.
    private var pendingUpdateVersion: String?

    // MARK: - applicationDidFinishLaunching

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMainMenu()
        setupUpdater()
        setupStatusItem()
        setupFetcher()
        setupRefreshTimer()
        setupWakeObserver()

        // Initial fetch — menu bar shows "–" until the first response arrives.
        refreshAll()
        // First run with no way to read usage (no Claude Code, no cookie) → open the paste
        // dialog once, after launch settles.
        // WHY DispatchQueue.main.async: gives AppKit time to finish setting up the status
        // item before we show an alert; calling runModal() during launch can hang the app.
        if CookieStore.load() == nil && claudeCLIPath == nil && statusView.visibility.claude {
            DispatchQueue.main.async { self.promptForCookie() }
        }
    }

    // MARK: - Main menu

    private func setupMainMenu() {
        // WHY: LSUIElement apps have no main menu by default. Without one, key
        // equivalents like ⌘V have no NSMenuItem to route through, so paste is
        // silently swallowed even when an NSTextField has keyboard focus.
        // A minimal Edit menu with the standard text actions fixes this.
        let mainMenu = NSMenu()

        // macOS requires a first item whose submenu is the application menu.
        let appItem = NSMenuItem()
        appItem.submenu = NSMenu()
        mainMenu.addItem(appItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(NSMenuItem(title: "Cut",        action: #selector(NSText.cut(_:)),       keyEquivalent: "x"))
        editMenu.addItem(NSMenuItem(title: "Copy",       action: #selector(NSText.copy(_:)),      keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: "Paste",      action: #selector(NSText.paste(_:)),     keyEquivalent: "v"))
        editMenu.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        NSApp.mainMenu = mainMenu
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

        guard let button = statusItem.button else { return }

        // Custom view: draw inside the button's bounds. hitTest returns nil so
        // clicks fall through to the button → opens the menu.
        statusView = StatusBarView(frame: button.bounds)
        statusView.style = MenuBarStyleStore.load()
        setupCountdownTimer()
        statusView.visibility = ProviderVisibilityStore.load()
        statusView.codexShowsDollars = CodexDisplayStore.showsDollars()
        statusView.codexBudget = CodexBudgetStore.load()
        statusView.autoresizingMask = [.width, .height]
        button.addSubview(statusView)

        // Menu opens on click (standard NSStatusItem behaviour).
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    // MARK: - Fetcher wiring

    private func setupFetcher() {
        fetcher.onUpdate = { [weak self] state in
            // Called on main thread by UsageFetcher.fetchNow().
            // A result that lands after the provider was hidden would badge it again.
            guard let self, ProviderVisibilityStore.load().claude else { return }
            self.reportClaude(state)
            if self.issueCenter.isDebouncing(.claudeUsage) { return }
            self.latestState = state
            if case .ok(let snap, _) = state { self.lastClaudeWasSpendOnly = snap.spendOnly != nil }
            self.applyState(state)
        }
        planFetcher.onUpdate = { [weak self] state in
            guard let self, self.codexEnabled else { return }
            self.reportCodexLimit(state)
            if self.issueCenter.isDebouncing(.codexLimit) { return }
            self.latestPlanState = state
            switch state {
            case .ok(let plan, let limits, _):
                self.statusView.codexPlan = plan
                self.statusView.codexAccountLimits = limits
            case .degraded(_, _, let limits):
                self.statusView.codexPlan = nil
                self.statusView.codexAccountLimits = limits
            }
            self.redraw()
        }
    }

    /// Kick the lanes for visible providers only. A hidden provider costs
    /// nothing: no Claude usage check, and no filesystem scan (the expensive one).
    /// Re-enabling a provider refreshes it immediately, so the pause is invisible.
    ///
    /// The Codex lanes also require an actual install. Without that gate, a Mac
    /// with ~/.codex/auth.json but no sessions (signed in, logs cleaned up) would
    /// send a Bearer-authenticated request to an undocumented endpoint on every
    /// refresh, forever, while the UI never shows the result.
    private func refreshAll() {
        let visibility = ProviderVisibilityStore.load()
        if visibility.claude {
            fetcher.fetchNow()
        } else {
            // A hidden provider is not fetched, so its last failure would never
            // clear; drop it rather than badge something the user turned off.
            issueCenter.reportSuccess(.claudeUsage)
        }
        let codexOn = codexEnabled
        let claudeExtrasOn = claudeExtrasEnabled
        // Prices serve both providers' cost extras; start the fetch with the other
        // lanes so it never waits behind a scan.
        if codexOn || claudeExtrasOn {
            refreshPricingIfNeeded()
        } else {
            issueCenter.reportSuccess(.pricing)
        }
        if codexOn {
            planFetcher.fetchNow()
            scanCodexNow()
        } else {
            issueCenter.reportSuccess(.codexLimit)
            issueCenter.reportSuccess(.codexScan)
        }
        if claudeExtrasOn {
            scanClaudeNow()
        } else {
            issueCenter.reportSuccess(.claudeScan)
        }
        if !codexOn || !claudeExtrasOn { redraw() }
    }

    /// The Codex lanes need the column to be visible and an install to read.
    private var codexEnabled: Bool {
        ProviderVisibilityStore.load().codex && CodexScanner.isCodexInstalled()
    }

    /// Cost extras on the Claude card need the card to be visible and a Claude
    /// projects folder to read, the same rule the Codex column follows.
    private var claudeExtrasEnabled: Bool {
        ProviderVisibilityStore.load().claude && ClaudeScanner.hasLogs()
    }

    // MARK: Issue reporting

    private func reportClaude(_ state: FetchState) {
        switch state {
        case .ok:
            issueCenter.reportSuccess(.claudeUsage)
        case .degraded(let reason, let at):
            let text = claudeFailureText(reason)
            // Error: a failed fetch leaves the card and menu bar with no data at all.
            issueCenter.reportFailure(.claudeUsage, transient: isTransientFailure(reason), severity: .error,
                                      title: text.title, detail: text.detail, now: at)
        }
    }

    private func reportCodexLimit(_ state: CodexPlanState) {
        switch state {
        case .ok:
            issueCenter.reportSuccess(.codexLimit)
        case .degraded(let reason, let at, _):
            let text = codexLimitFailureText(reason)
            issueCenter.reportFailure(.codexLimit, transient: isTransientFailure(reason), severity: text.severity,
                                      title: text.title, detail: text.detail, now: at)
        }
    }

    private func reportCodexScan(_ state: CodexScanState) {
        switch state {
        case .ok:
            issueCenter.reportSuccess(.codexScan)
        case .degraded(let reason, let at):
            let text = codexScanFailureText(reason)
            // The scan only runs when an install exists, so a failure is a local
            // filesystem problem that a retry will not fix by itself.
            issueCenter.reportFailure(.codexScan, transient: false, severity: .warning,
                                      title: text.title, detail: text.detail, now: at)
        }
    }

    private func reportClaudeScan(_ state: ClaudeScanState) {
        switch state {
        case .ok:
            issueCenter.reportSuccess(.claudeScan)
        case .degraded(let reason, let at, _):
            let text = claudeScanFailureText(reason)
            // A local filesystem problem that a retry will not fix by itself.
            issueCenter.reportFailure(.claudeScan, transient: false, severity: .warning,
                                      title: text.title, detail: text.detail, now: at)
        }
    }

    /// Load the cached price book, then ask the server if the cache is over 24
    /// hours old. Everything blocking (file read, 5 MB download, JSON filter)
    /// runs off the main thread; only the results are applied here.
    private func refreshPricingIfNeeded() {
        guard !pricingInFlight,
              shouldAttemptPricingRefresh(book: priceBook, lastFailureAt: lastPricingFailureAt, now: Date())
        else { return }
        pricingInFlight = true
        let store = pricingStore
        Task.detached(priority: .utility) { [weak self] in
            // Cached prices first, so a stale-but-present cache prices the cards
            // while the refresh is still on the wire.
            let cached = store.load()
            await MainActor.run { [weak self] in self?.adoptPriceBook(cached) }
            let refresh = await store.refreshIfNeeded()
            let outcome = refresh.outcome
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.pricingInFlight = false
                self.lastPricingOutcome = outcome
                if case .failed = outcome { self.lastPricingFailureAt = Date() }
                else { self.lastPricingFailureAt = nil }
                self.adoptPriceBook(refresh.book)
                // Every price consumer may have been hidden during the download.
                if self.codexEnabled || self.claudeExtrasEnabled {
                    self.issueCenter.reportPricing(outcome, fetchedAt: self.priceBook?.fetchedAt, now: Date())
                }
                self.redraw()
            }
        }
    }

    /// Use `book` when it differs from the current one and re-price the Codex and
    /// Claude history. The per-file scan caches make those re-scans cheap.
    private func adoptPriceBook(_ book: PriceBook?) {
        guard let book, book != priceBook else { return }
        priceBook = book
        if codexEnabled { scanCodexNow() }
        if claudeExtrasEnabled { scanClaudeNow() }
    }

    private var pricingStatus: PricingStatus {
        if priceBook != nil { return .ready }
        if case .failed? = lastPricingOutcome { return .unavailable }
        return .loading
    }

    /// Run the blocking filesystem scan off the main thread, then apply on main.
    /// WHY Task.detached: the first-ever scan reads hundreds of MB of session
    /// logs; inheriting the main actor would freeze the menu bar for seconds.
    private func scanCodexNow() {
        guard !scanInFlight else { return }
        scanInFlight = true
        let book = priceBook
        Task.detached(priority: .utility) {
            let state = CodexScanner.shared.scan(priceBook: book)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.scanInFlight = false
                guard self.codexEnabled else { return }
                self.latestCodexState = state
                self.applyCodexState(state)
                // Prices landed while this scan ran (the guard above dropped that
                // request), so the result is unpriced or stale-priced: go again.
                if self.priceBook != book { self.scanCodexNow() }
            }
        }
    }

    /// Same shape as `scanCodexNow`: the scan reads hundreds of MB on first run, so
    /// it never runs on the main actor.
    private func scanClaudeNow() {
        guard !claudeScanInFlight else { return }
        claudeScanInFlight = true
        let book = priceBook
        Task.detached(priority: .utility) {
            let state = ClaudeScanner.shared.scan(priceBook: book)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.claudeScanInFlight = false
                guard self.claudeExtrasEnabled else { return }
                self.latestClaudeScanState = state
                self.reportClaudeScan(state)
                self.redraw()
                // Prices landed while this scan ran: this result is stale-priced.
                if self.priceBook != book { self.scanClaudeNow() }
            }
        }
    }

    private func applyState(_ state: FetchState) {
        switch state {
        case .ok(let snap, _):
            statusView.snapshot = snap
            statusView.resetDate = snap.session?.resetsAt
            statusView.isDegraded = false
        case .degraded:
            statusView.snapshot = nil
            statusView.isDegraded = true
        }
        redraw()
    }

    private func applyCodexState(_ state: CodexScanState) {
        reportCodexScan(state)
        switch state {
        case .ok(let summary, _):
            statusView.codexSummary = summary
        case .degraded:
            statusView.codexSummary = nil
        }
        redraw()
    }

    private func redraw() {
        // One reference date per repaint: preferredWidth() measures the countdown
        // text and draw() renders it, so two separate Date() reads could straddle
        // a minute boundary and clip "1h" into "59m".
        statusView.renderDate = Date()
        statusView.issueSeverity = issueCenter.worst
        statusView.needsDisplay = true
        statusItem.length = statusView.preferredWidth()
    }

    // MARK: - Refresh cadence

    private func setupRefreshTimer() {
        // Cadence comes from RefreshIntervalStore (user-selectable via the
        // "Refresh Every" submenu); it defaults to the historical 5-min value.
        // WHY invalidate() first: this is also called from setRefreshInterval(_:)
        // when the user picks a new interval, so it must be safe to re-enter.
        refreshTimer?.invalidate()
        let seconds = TimeInterval(RefreshIntervalStore.load() * 60)
        // WHY Task { @MainActor in }: Timer callbacks are nonisolated from Swift 6's static
        // perspective even though scheduledTimer runs on the main run loop. The Task hop is
        // a no-op at runtime (already on main) but satisfies the type system without using
        // DispatchQueue.main.async (which is unstructured and harder to reason about).
        let timer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.refreshAll() }
        }
        // Proportional slack lets the OS batch with other timers (saves battery);
        // 10% preserves the previous 30s-at-5-min ratio at every interval.
        timer.tolerance = seconds * 0.1
        refreshTimer = timer
    }

    /// The Remaining and Center Dash layouts show "↻19m" countdowns, which go
    /// stale between data refreshes; repaint each minute while either is active.
    /// No I/O.
    private func setupCountdownTimer() {
        countdownTimer?.invalidate()
        guard statusView.style == .remaining || statusView.style == .centerDash else {
            countdownTimer = nil
            return
        }
        let timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.redraw() }
        }
        timer.tolerance = 5
        countdownTimer = timer
    }

    private func setupWakeObserver() {
        // Re-fetch immediately after wake: usage data is likely stale post-sleep.
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(onWake),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
    }

    @objc private func onWake() {
        refreshAll()
    }

    // MARK: - NSMenuDelegate

    /// Rebuild the menu every time the user opens it so everything is fresh.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        // Cards mirror the menu bar: a hidden provider is absent here too.
        // Codex additionally needs an install to have anything to report, so a
        // Claude-only Mac sees a single Claude card and no Codex items.
        let visibility = ProviderVisibilityStore.load()
        let showCodexSection = visibility.codex && CodexScanner.isCodexInstalled()
        let showClaudeSection = visibility.claude || !showCodexSection
        let now = Date()
        // The working-days setting only means something when a monthly budget is on screen.
        let showWorkingDays = (showClaudeSection && hasClaudeSpendBudget) || (showCodexSection && hasCodexSpendLimit)

        // Above the provider cards, and only while something is wrong.
        if let issues = issuesCard(issueCenter.issues, now: now) {
            addView(MenuCardView(card: issues), to: menu)
            menu.addItem(.separator())
        }
        if showClaudeSection {
            addCollapsibleCard(provider: .claude, to: menu) { [unowned self] in claudeCard(now: $0) }
            // Center Dash overlays two windows on one track, so it needs a key.
            if statusView.style == .centerDash {
                addView(MenuBarKeyView(dashedLabel: centerDashDashedLabel(showCodex: showCodexSection)), to: menu)
            }
        }
        if showCodexSection {
            if showClaudeSection { menu.addItem(.separator()) }
            addCollapsibleCard(provider: .codex, to: menu) { [unowned self] in codexCard(now: $0) }
        }

        menu.addItem(.separator())
        addRefreshItem(to: menu)
        if showClaudeSection { addOpenURLItem(to: menu, title: "Open Claude Usage", url: Self.claudeUsageURL) }
        if showCodexSection { addOpenURLItem(to: menu, title: "Open Codex Usage", url: Self.codexUsageURL) }
        // Settings shares this section rather than Quit's: macOS 26 gives Quit
        // an automatic icon, and an icon indents every item in its section.
        addSettingsItem(to: menu, showClaude: showClaudeSection, showCodex: showCodexSection,
                        showWorkingDays: showWorkingDays)
        menu.addItem(.separator())
        // Quit's section, not the actions above: macOS 26 gives some standard items an
        // automatic icon, and an icon indents every item in its section.
        addCheckForUpdatesItem(to: menu)
        addQuitItem(to: menu)
    }

    /// What the Center Dash dashes mean right now. Codex can report a five-hour window beside
    /// a Claude plan that has none, so both readings are named then.
    private func centerDashDashedLabel(showCodex: Bool) -> String {
        guard statusView.claudeWeeklyOnly else { return "5-hour" }
        if showCodex, statusView.codexLimits?.primaryUsedPercent != nil {
            return "even pace (CLD) · 5-hour (GPT)"
        }
        return "even pace"
    }

    /// Preferences sit one level down so the top level is usage plus actions,
    /// the split dedicated trackers use: with the cards on top, six preference
    /// rows at the top level pushed the menu toward the height of a laptop
    /// screen. Each group keeps its own submenu, so every path is unchanged
    /// apart from the Settings prefix (Settings → Menu Bar Layout → …).
    private func addSettingsItem(to menu: NSMenu, showClaude: Bool, showCodex: Bool, showWorkingDays: Bool) {
        let parent = NSMenuItem(title: "Settings", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        addRefreshIntervalItem(to: submenu)
        addMenuBarLayoutItem(to: submenu)
        addShowInMenuBarItem(to: submenu)
        if showCodex { addCodexColumnItem(to: submenu) }
        if showWorkingDays { addWorkingDaysItem(to: submenu) }
        submenu.addItem(.separator())
        if showClaude { addSetCookieItem(to: submenu) }
        addLaunchAtLoginItem(to: submenu)
        addAutomaticUpdateChecksItem(to: submenu)
        parent.submenu = submenu
        menu.addItem(parent)
    }

    // MARK: - Menu helpers

    private static let claudeUsageURL = URL(string: "https://claude.ai/settings/usage")!
    private static let codexUsageURL = URL(string: "https://chatgpt.com/codex/settings/usage")!

    private func addDisabledRow(to menu: NSMenu, title: String) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        menu.addItem(item)
    }

    /// A drawn item (card or key). Disabled so arrow-key navigation skips
    /// straight to the actions; the view draws the same either way.
    private func addView(_ view: NSView, to menu: NSMenu) {
        let item = NSMenuItem()
        item.view = view
        item.isEnabled = false
        menu.addItem(item)
    }

    /// A provider card whose stats area collapses on click. The rebuild closure
    /// reads the persisted collapse state itself (claudeCard / codexCard), so a
    /// toggle is: save, rebuild, resize.
    private func addCollapsibleCard(provider: Provider, to menu: NSMenu, build: @escaping (Date) -> UsageCard) {
        let view = MenuCardView(card: build(Date()))
        let item = NSMenuItem()
        item.view = view
        item.isEnabled = false
        menu.addItem(item)
        view.onToggle = { [weak view, weak item, weak menu] section in
            let collapsed = SectionCollapseStore.isCollapsed(provider: provider, section: section)
            SectionCollapseStore.setCollapsed(!collapsed, provider: provider, section: section)
            guard let view else { return }
            view.update(card: build(Date()))   // resizes the view itself
            // Live resize is a best effort: itemChanged is public API that asks the
            // open menu to re-measure the item. If the menu ignores it, the saved
            // state still applies the next time the menu opens (menuNeedsUpdate
            // rebuilds every card), and the view has already resized itself, so
            // nothing draws outside its bounds.
            if let item, let menu { menu.itemChanged(item) }
        }
    }

    private func claudeCard(now: Date) -> UsageCard {
        var summary: ClaudeSummary?
        var scanFailed = false
        switch latestClaudeScanState {
        case .ok(let s, _)?:  summary = s
        case .degraded(_, _, let partial?)?: summary = partial   // issue shows the warning
        case .degraded?:      scanFailed = true
        case nil:             break
        }
        let enabled = claudeExtrasEnabled
        let pricing = pricingStatus
        let collapsed = SectionCollapseStore.collapsedSections(for: .claude)
        switch latestState {
        case .ok(let snap, let updatedAt)?:
            return claudeUsageCard(snapshot: snap, failureReason: nil, updatedAt: updatedAt, now: now,
                                   workingDays: WorkingDaysStore.load(), extrasEnabled: enabled,
                                   summary: summary, scanFailed: scanFailed, pricing: pricing, collapsed: collapsed)
        case .degraded(let reason, let updatedAt)?:
            return claudeUsageCard(snapshot: nil, failureReason: reason, updatedAt: updatedAt, now: now,
                                   extrasEnabled: enabled, summary: summary, scanFailed: scanFailed, pricing: pricing, collapsed: collapsed)
        case nil:
            return claudeUsageCard(snapshot: nil, failureReason: nil, updatedAt: nil, now: now,
                                   extrasEnabled: enabled, summary: summary, scanFailed: scanFailed, pricing: pricing, collapsed: collapsed)
        }
    }

    /// Joins the two Codex lanes: the session-log scan owns the freshness line,
    /// since it is what the cost tiles and chart come from.
    private func codexCard(now: Date) -> UsageCard {
        var summary: CodexSummary?
        var scanFailed = false
        var updatedAt: Date?
        switch latestCodexState {
        case .ok(let s, let at)?:   summary = s; updatedAt = at
        case .degraded(_, let at)?: scanFailed = true; updatedAt = at
        case nil:                   break
        }
        return codexUsageCard(summary: summary, scanFailed: scanFailed, plan: statusView.codexPlan,
                              accountLimits: statusView.codexAccountLimits,
                              budget: CodexBudgetStore.load(),
                              updatedAt: updatedAt, now: now, workingDays: WorkingDaysStore.load(),
                              pricing: pricingStatus,
                              collapsed: SectionCollapseStore.collapsedSections(for: .codex))
    }

    private func addOpenURLItem(to menu: NSMenu, title: String, url: URL) {
        let item = NSMenuItem(title: title, action: #selector(openURLItem(_:)), keyEquivalent: "")
        item.representedObject = url
        item.target = self
        menu.addItem(item)
    }

    @objc private func openURLItem(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        NSWorkspace.shared.open(url)
    }

    private func addRefreshItem(to menu: NSMenu) {
        let item = NSMenuItem(title: "Refresh Now", action: #selector(refreshNow), keyEquivalent: "r")
        item.keyEquivalentModifierMask = .command
        item.target = self
        menu.addItem(item)
    }

    @objc private func refreshNow() {
        refreshAll()
    }

    private func addRefreshIntervalItem(to menu: NSMenu) {
        // Menu is rebuilt on every open (menuNeedsUpdate), so the checkmark
        // re-reads the stored value here and needs no separate state sync.
        let parent = NSMenuItem(title: "Refresh Every", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        let current = RefreshIntervalStore.load()
        for minutes in RefreshInterval.allowedMinutes {
            let title = minutes == 1 ? "1 minute" : "\(minutes) minutes"
            let item = NSMenuItem(title: title, action: #selector(setRefreshInterval(_:)), keyEquivalent: "")
            item.tag = minutes   // carries the chosen value to the action
            item.state = minutes == current ? .on : .off
            item.target = self
            submenu.addItem(item)
        }
        parent.submenu = submenu
        menu.addItem(parent)
    }

    @objc private func setRefreshInterval(_ sender: NSMenuItem) {
        RefreshIntervalStore.save(sender.tag)
        setupRefreshTimer()   // restart the cadence immediately at the new interval
    }

    // MARK: Menu bar layout

    private func addMenuBarLayoutItem(to menu: NSMenu) {
        // Menu is rebuilt on every open, so the checkmark re-reads the stored value.
        let parent = NSMenuItem(title: "Menu Bar Layout", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        let current = MenuBarStyleStore.load()
        for (i, style) in MenuBarStyle.allCases.enumerated() {
            let item = NSMenuItem(title: style.displayName, action: #selector(setMenuBarStyle(_:)), keyEquivalent: "")
            item.tag = i   // index into MenuBarStyle.allCases
            item.state = style == current ? .on : .off
            item.target = self
            submenu.addItem(item)
        }
        parent.submenu = submenu
        menu.addItem(parent)
    }

    @objc private func setMenuBarStyle(_ sender: NSMenuItem) {
        let styles = MenuBarStyle.allCases
        guard styles.indices.contains(sender.tag) else { return }
        MenuBarStyleStore.save(styles[sender.tag])
        statusView.style = styles[sender.tag]
        setupCountdownTimer()
        redraw()
    }

    // MARK: Codex column settings

    /// Per-provider visibility. Either can be hidden, never both: the last
    /// visible provider's item is drawn checked but disabled (action nil) so the
    /// rule is visible in the menu rather than a click that silently does
    /// nothing. Hiding Claude is also blocked when Codex has no install to
    /// report on, which would otherwise leave a menu bar of dashes.
    private func addShowInMenuBarItem(to menu: NSMenu) {
        let parent = NSMenuItem(title: "Show in Menu Bar", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        let visibility = ProviderVisibilityStore.load()
        let codexUsable = CodexScanner.isCodexInstalled()

        for (i, provider) in Provider.allCases.enumerated() {
            let shown = visibility.isVisible(provider)
            var allowed = visibility.canToggle(provider)
            // Claude can't be hidden when Codex has nothing to show, and the
            // Codex row itself is inert on a Mac without Codex — leaving it
            // checked and clickable would promise a column that never appears.
            if !codexUsable { allowed = false }
            let item = NSMenuItem(title: provider.displayName,
                                  action: allowed ? #selector(toggleProvider(_:)) : nil,
                                  keyEquivalent: "")
            item.tag = i   // index into Provider.allCases
            item.state = shown ? .on : .off
            if allowed { item.target = self }
            submenu.addItem(item)
        }
        if !codexUsable {
            addDisabledRow(to: submenu, title: "No Codex install detected (~/.codex/sessions or archived_sessions)")
        }

        parent.submenu = submenu
        menu.addItem(parent)
    }

    @objc private func toggleProvider(_ sender: NSMenuItem) {
        let providers = Provider.allCases
        guard providers.indices.contains(sender.tag),
              let next = ProviderVisibilityStore.load().toggling(providers[sender.tag])
        else { return }
        ProviderVisibilityStore.save(next)
        statusView.visibility = next
        // A provider just turned back on has stale (or no) data — refresh now so
        // it doesn't sit on dashes until the next tick.
        refreshAll()
        redraw()
    }

    /// One "Codex Column" submenu holds the remaining Codex preferences:
    /// $ vs tokens, and the fallback budget.
    private func addCodexColumnItem(to menu: NSMenu) {
        let parent = NSMenuItem(title: "Codex Column", action: nil, keyEquivalent: "")
        let submenu = NSMenu()

        let dollars = CodexDisplayStore.showsDollars()
        let dollarItem = NSMenuItem(title: "Estimated Cost ($)", action: #selector(setCodexDisplay(_:)), keyEquivalent: "")
        dollarItem.tag = 1
        dollarItem.state = dollars ? .on : .off
        dollarItem.target = self
        submenu.addItem(dollarItem)
        let tokenItem = NSMenuItem(title: "Token Counts", action: #selector(setCodexDisplay(_:)), keyEquivalent: "")
        tokenItem.tag = 0
        tokenItem.state = dollars ? .off : .on
        tokenItem.target = self
        submenu.addItem(tokenItem)

        submenu.addItem(.separator())
        let budgetParent = NSMenuItem(title: "Monthly Budget", action: nil, keyEquivalent: "")
        let budgetMenu = NSMenu()
        let current = CodexBudgetStore.load()
        for amount in CodexBudgetStore.options {
            let item = NSMenuItem(title: String(format: "$%.0f / month", amount),
                                  action: #selector(setCodexBudget(_:)), keyEquivalent: "")
            item.tag = Int(amount)
            item.state = amount == current ? .on : .off
            item.target = self
            budgetMenu.addItem(item)
        }
        budgetParent.submenu = budgetMenu
        submenu.addItem(budgetParent)

        parent.submenu = submenu
        menu.addItem(parent)
    }

    @objc private func setCodexDisplay(_ sender: NSMenuItem) {
        CodexDisplayStore.save(showsDollars: sender.tag == 1)
        statusView.codexShowsDollars = sender.tag == 1
        redraw()
    }

    @objc private func setCodexBudget(_ sender: NSMenuItem) {
        CodexBudgetStore.save(Double(sender.tag))
        statusView.codexBudget = Double(sender.tag)
        redraw()
    }

    // MARK: Working days

    /// A usage-based Claude org: the snapshot is only a monthly spend budget.
    private var hasClaudeSpendBudget: Bool {
        lastClaudeWasSpendOnly
    }

    /// Codex reports a monthly limit (credits or dollars; ChatGPT spend control) that
    /// resets on a calendar month boundary: a billing-anniversary reset keeps the calendar pace,
    /// so offering the setting there would do nothing.
    private var hasCodexSpendLimit: Bool {
        if case .ok(let plan?, _, _)? = latestPlanState { return isMonthBoundaryReset(plan.resetsAt) }
        return false
    }

    /// Optional pace by working days, off by default. One view holds the on/off switch and the
    /// month grid so toggling never closes the menu; the cards use the choices the next time
    /// the menu opens.
    private func addWorkingDaysItem(to menu: NSMenu) {
        let parent = NSMenuItem(title: "Working Days", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        let settings = WorkingDaysStore.load()

        let grid = WorkingDaysGridView(settings: settings, now: Date()) { updated in
            WorkingDaysStore.save(updated)
        }
        let item = NSMenuItem()
        item.view = grid
        submenu.addItem(item)
        parent.submenu = submenu
        menu.addItem(parent)
    }

    // MARK: Cookie

    private var claudeCLIPath: String? {
        locateClaudeCLI(environment: ProcessInfo.processInfo.environment, home: NSHomeDirectory())
    }

    private func addSetCookieItem(to menu: NSMenu) {
        let item = NSMenuItem(title: "Set Session Cookie…", action: #selector(promptForCookie as () -> Void), keyEquivalent: "")
        item.target = self
        menu.addItem(item)
    }

    @objc func promptForCookie() { promptForCookie(prefill: "") }

    private func promptForCookie(prefill: String) {
        // LSUIElement app: the app has no Dock icon, so NSAlert won't front without this.
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Set Claude session cookie"
        let note = claudeCLIPath == nil
            ? "The Claude Code CLI isn't installed. If you install it and sign in, Clusage reads your usage from it and needs no cookie. To use a cookie instead:\n\n"
            : "Clusage reads your usage from Claude Code. A cookie is used only when that doesn't work.\n\n"
        alert.informativeText = note + """
            1. Open claude.ai/settings/usage in your browser
            2. Open DevTools (⌘⌥I) → Network tab
            3. Refresh the page, click the "usage" request
            4. In Request Headers, copy the full "Cookie" value
            5. Paste it below
            """
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 420, height: 24))
        field.placeholderString = "anthropic-device-id=…; lastActiveOrg=…; sessionKey=…"
        field.stringValue = prefill
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")                           // .alertFirstButtonReturn
        alert.addButton(withTitle: "Open claude.ai/settings/usage") // .alertSecondButtonReturn
        alert.addButton(withTitle: "Cancel")                        // .alertThirdButtonReturn
        // WHY layout() + makeFirstResponder: initialFirstResponder alone is not enough
        // for NSAlert accessoryViews in LSUIElement apps — AppKit won't focus the field
        // until the window is laid out, so ⌘V paste is swallowed. layout() finalises
        // the view hierarchy; makeFirstResponder() then gives the field keyboard focus.
        alert.layout()
        alert.window.makeFirstResponder(field)

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            let cookie = sanitizeCookie(field.stringValue)
            guard !cookie.isEmpty else { return }  // empty Save == Cancel; never clears
            CookieStore.save(cookie)
            fetcher.fetchNow(cookieChanged: true)
        case .alertSecondButtonReturn:
            NSWorkspace.shared.open(Self.claudeUsageURL)
            promptForCookie(prefill: field.stringValue)  // reopen; keep typed text
        default:
            break
        }
    }

    // MARK: Launch at login / quit

    private func addLaunchAtLoginItem(to menu: NSMenu) {
        // WHY: SMAppService.mainApp only works when the app is installed as a proper
        // .app bundle (not via `swift run`). We wrap in try/catch and show an error
        // item if the service call fails, which it will during development.
        let service = SMAppService.mainApp
        let isEnabled: Bool
        do {
            isEnabled = service.status == .enabled
        }

        let item = NSMenuItem(
            title: "Launch at Login",
            action: #selector(toggleLaunchAtLogin),
            keyEquivalent: ""
        )
        item.state = isEnabled ? .on : .off
        item.target = self
        menu.addItem(item)
    }

    @objc private func toggleLaunchAtLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled {
                try service.unregister()
            } else {
                try service.register()
            }
        } catch {
            // Show one-line error item on next menu open; state hasn't changed.
            let errItem = NSMenuItem(title: "Login item error: \(error.localizedDescription)", action: nil, keyEquivalent: "")
            errItem.isEnabled = false
            statusItem.menu?.insertItem(errItem, at: 0)
        }
    }

    private func addQuitItem(to menu: NSMenu) {
        let item = NSMenuItem(title: "Quit Clusage", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.keyEquivalentModifierMask = .command
        menu.addItem(item)
    }

    // MARK: Updates

    private func setupUpdater() {
        guard Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil else { return }
        updaterController = SPUStandardUpdaterController(
            startingUpdater: true, updaterDelegate: nil, userDriverDelegate: self)
    }

    private func addCheckForUpdatesItem(to menu: NSMenu) {
        guard updaterController != nil else { return }
        let title = pendingUpdateVersion.map { "Update Available (v\($0))…" } ?? "Check for Updates…"
        let item = NSMenuItem(title: title, action: #selector(checkForUpdates(_:)), keyEquivalent: "")
        item.target = self
        menu.addItem(item)
    }

    @objc private func checkForUpdates(_ sender: Any?) {
        // LSUIElement app: a status-menu click does not activate the app, so without this
        // Sparkle's windows can open behind the frontmost app (same reason as promptForCookie).
        NSApp.activate(ignoringOtherApps: true)
        // Also brings an already-found update's alert to the front.
        updaterController?.checkForUpdates(sender)
    }

    private func addAutomaticUpdateChecksItem(to menu: NSMenu) {
        guard let updater = updaterController?.updater else { return }
        // Menu is rebuilt on every open, so the checkmark re-reads Sparkle's own setting,
        // which its second-launch permission prompt also writes.
        let item = NSMenuItem(title: "Automatically Check for Updates",
                              action: #selector(toggleAutomaticUpdateChecks), keyEquivalent: "")
        item.state = updater.automaticallyChecksForUpdates ? .on : .off
        item.target = self
        menu.addItem(item)
    }

    @objc private func toggleAutomaticUpdateChecks() {
        guard let updater = updaterController?.updater else { return }
        updater.automaticallyChecksForUpdates.toggle()
    }
}

// MARK: - Sparkle gentle reminders

// Sparkle's delegate protocol carries no actor annotation, though Sparkle only calls it
// on the main thread; @preconcurrency lets the main-actor AppDelegate conform.
extension AppDelegate: @preconcurrency SPUStandardUserDriverDelegate {
    /// Without this, Sparkle logs that a dockless app's scheduled alerts may go unnoticed.
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState
    ) {
        if !state.userInitiated { pendingUpdateVersion = update.displayVersionString }
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        pendingUpdateVersion = nil
    }

    func standardUserDriverWillFinishUpdateSession() {
        pendingUpdateVersion = nil
    }
}
