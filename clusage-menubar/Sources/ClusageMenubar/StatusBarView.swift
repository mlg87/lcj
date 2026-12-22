/// StatusBarView.swift — Stats-style compact usage display for the macOS menu bar.
///
/// Custom NSView subclass that draws a 2-row grid of usage cells:
///   Left column:  5H gauge (top)    /  RESETS <time> (bottom)
///   Right column: WK gauge  (top)   /  F gauge        (bottom)
///   Codex column: 1D cost · 7D cost (top) / MO gauge · RST date (bottom)
/// Columns are separated by a vertical rule. 7pt labels / 9pt monospaced-digit values.
///
/// Either provider can be hidden (never both — see ClusageCore.ProviderVisibility),
/// and the Codex column additionally stays hidden when no Codex install is
/// detected, so Claude-only users see the original two-column layout unchanged. Claude cells are percent-of-limit gauges; Codex 1D/7D are dollar
/// estimates (or token counts) because Codex plans expose no 5h/weekly windows.
/// The MO cell is a real percent-of-limit gauge when ChatGPT reports a monthly
/// spend control, otherwise a month-to-date $ against the user's budget.
///
/// A second layout, MenuBarStyle.remaining, answers "how much room is left and
/// when do I get more?" directly: two provider blocks (✻ Claude / ✿ Codex), each
/// limit as a draining segmented bar with "N% left · ↻countdown", dollars kept
/// in the dropdown. Neutral bars; amber when capacity is low; red when nearly
/// exhausted — colour means "needs attention", not "how much was consumed".
///
/// A third, MenuBarStyle.centerDash, gives each provider one long track: the
/// weekly limit as a solid fill, the five-hour limit as a dashed overlay, then
/// compact W/H values and a reset countdown.
///
/// A Claude plan with no five-hour limit (claudeWeeklyOnly) builds every layout
/// around the week instead: the 5h cells give way to a weekly pace verdict, and
/// Center Dash's dashes mark where an even burn through the week would be.
///
/// Rendering is pure NSColor / NSBezierPath so it adapts automatically to light/dark
/// menu bar appearance (all colors are dynamic NSColor semantics).

import AppKit
import ClusageCore

final class StatusBarView: NSView {

    // MARK: - Layout constants

    /// Full content height (22pt = standard macOS menu bar content area).
    private static let barHeight: CGFloat = 22
    /// Half-spacing between the two row centers: rows sit at midY ± rowOffset.
    private static let rowOffset: CGFloat = 5.5

    // Fonts. Two rows split 22pt, so labels can be larger than the old 3-row stack:
    // 7pt labels / 9pt monospaced-digit values (two-column update 2026-07-11).
    private static let labelFont   = NSFont.systemFont(ofSize: 7, weight: .bold)
    private static let percentFont = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .medium)
    /// Full-strength, bold 7pt labels match the Remaining and Center Dash views; secondaryLabelColor
    /// (~55%) was unreadable on a wallpaper-tinted bar.
    private static let labelTextColor = NSColor.labelColor
    private static let timeFont    = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .medium)

    // Mini progress bar dimensions
    private static let barW: CGFloat = 20
    private static let barH: CGFloat = 4
    private static let barCorner: CGFloat = 2

    // Horizontal gaps inside a row
    private static let labelBarGap: CGFloat = 3   // label column → bar
    private static let barTextGap: CGFloat  = 3   // bar → percent column
    private static let cellGap: CGFloat     = 8   // between label/cell pairs in the Codex block

    // Vertical separator dimensions
    private static let sepW: CGFloat   = 1
    private static let sepH: CGFloat   = 16   // spans both rows
    private static let sepPad: CGFloat = 6

    /// Hardcoded label for the reset-time row (wider than "5H", sets the left label column width).
    private static let resetLabel = "RESETS"

    // MARK: - State

    var snapshot: UsageSnapshot? {
        didSet { if let snapshot { claudeWeeklyOnly = snapshot.isWeeklyOnly } }
    }
    /// Whether the last successful response described a plan with no 5-hour limit. Held through
    /// failed fetches (snapshot nil) so a network blip does not bring the 5h dashes back; the next
    /// successful response decides again, which is all a plan change needs.
    private(set) var claudeWeeklyOnly = false
    var resetDate: Date?   // session.resetsAt — shown in the bottom-left cell
    var isDegraded = false

    /// Usage-based orgs have no 5-hour/weekly windows; their monthly budget stands in for
    /// them in every menu bar style. Same condition as the dropdown card.
    private var spendOnly: Spend? {
        isDegraded ? nil : snapshot?.spendOnly
    }

    /// The snapshot the layouts may read values from: none while the last fetch failed.
    private var liveSnapshot: UsageSnapshot? {
        isDegraded ? nil : snapshot
    }

    // Codex column state (see CodexScanner / CodexPlanFetcher / CodexDisplayStore)
    var codexSummary: CodexSummary?
    /// true → 1D/7D show estimated dollars; false → compact token counts.
    var codexShowsDollars = true
    /// Green/yellow boundary for the month-to-date barometer (fallback MO cell).
    var codexBudget: Double = CodexBudgetStore.defaultBudget
    /// Monthly spend-control state from ChatGPT; when present the MO cell is a
    /// true percent-of-limit gauge instead of the $-budget barometer.
    var codexPlan: CodexPlanUsage?
    /// Rate-limit state from ChatGPT; nil when the last fetch failed.
    var codexAccountLimits: CodexLimitStatus?
    /// ChatGPT's limits, else the ones in the newest local session log (stale once the account
    /// is used elsewhere, so only a fallback).
    var codexLimits: CodexLimitStatus? { codexAccountLimits ?? codexSummary?.limitStatus }
    /// Which providers the user wants shown (ProviderVisibilityStore).
    var visibility: ProviderVisibility = .both
    /// Reference "now" for countdown text, set by AppDelegate once per repaint so
    /// measurement and drawing cannot straddle a minute boundary.
    var renderDate = Date()
    /// Which layout to draw (MenuBarStyleStore). AppDelegate repaints every
    /// minute in .remaining and .centerDash so the countdowns stay current.
    var style: MenuBarStyle = .grid
    /// Worst current issue (IssueCenter.worst); nil draws no badge.
    var issueSeverity: IssueSeverity?

    /// Codex renders when the user wants it AND either it has data or it is the
    /// only provider selected. The data condition keeps Claude-only Macs from
    /// growing a dashed-out third column (codexSummary stays nil when ~/.codex
    /// has no sessions); the "only provider" condition means someone who hid
    /// Claude still sees a Codex block from launch instead of an empty bar that
    /// fills in a second later.
    var showsCodexColumn: Bool {
        guard visibility.codex else { return false }
        return codexSummary != nil || codexPlan != nil || codexAccountLimits != nil || !visibility.claude
    }

    /// Claude renders when the user wants it, and also whenever Codex ends up
    /// drawing nothing — the status item must never be blank, even if Codex is
    /// uninstalled while Claude is hidden.
    var showsClaudeColumn: Bool {
        visibility.claude || !showsCodexColumn
    }

    // MARK: - Init

    override init(frame: NSRect) {
        super.init(frame: frame)
        // Opaque = false so the menu bar's translucent background shows through.
        wantsLayer = false
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = false
    }

    // MARK: - Hit testing

    /// Return nil so clicks fall through to the status item's button,
    /// which opens the NSMenu. Without this the view swallows the click.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    // MARK: - Appearance

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    // MARK: - Layout measurement

    /// Compute the total drawing width for the current content.
    /// Called externally by AppDelegate to set statusItem.length.
    func preferredWidth() -> CGFloat {
        let layoutWidth: CGFloat
        switch style {
        case .grid:       layoutWidth = gridPreferredWidth()
        case .remaining:  layoutWidth = remainingPreferredWidth()
        case .centerDash: layoutWidth = centerDashPreferredWidth()
        }
        return layoutWidth + (issueSeverity == nil ? 0 : Self.badgeStripW)
    }

    private func gridPreferredWidth() -> CGFloat {
        let sepUnit = Self.sepPad + Self.sepW + Self.sepPad
        var w: CGFloat = 4   // 2pt inset on each side
        if showsClaudeColumn {
            w += glyphBlockW
            if let cols = claudeCellGridColumns() {
                w += cellGridWidth(cols)
            } else {
                let m = gridMetrics()
                w += m.leftColW + sepUnit + m.rightColW
            }
            if showsCodexColumn { w += sepUnit }
        }
        if showsCodexColumn { w += glyphBlockW + cellGridWidth(codexGridColumns()) }
        return w
    }

    /// Provider mark at the left of each grid block, so the two blocks are told apart
    /// without relying on labels (both can read "MO").
    private var glyphBlockW: CGFloat { iconColumnW() + Self.iconRowGap }

    // MARK: - Grid metrics

    private struct GridMetrics {
        let leftLabelW: CGFloat    // max("5H"-entry label, "RESETS") at labelFont
        let rightLabelW: CGFloat   // max(week label, fable label) at labelFont
        let pctW: CGFloat          // max percentText over all 3 entries at percentFont
        let leftColW: CGFloat
        let rightColW: CGFloat
    }

    private func gridMetrics() -> GridMetrics {
        let e = entriesForDisplay()

        let leftLabelW  = max(measured(e.session.label, font: Self.labelFont),
                              measured(Self.resetLabel, font: Self.labelFont))
        let rightLabelW = max(measured(e.week.label, font: Self.labelFont),
                              measured(e.fable.label, font: Self.labelFont))
        let allPctW     = max(measured(e.session.percentText, font: Self.percentFont),
                          max(measured(e.fable.percentText, font: Self.percentFont),
                              measured(e.week.percentText, font: Self.percentFont)))

        func gaugeRowW(_ lw: CGFloat) -> CGFloat {
            lw + Self.labelBarGap + Self.barW + Self.barTextGap + allPctW
        }
        let timeStrW = measured(timeText(), font: Self.timeFont)
        let timeRowW = leftLabelW + Self.labelBarGap + timeStrW

        let leftColW  = max(gaugeRowW(leftLabelW), timeRowW)
        let rightColW = gaugeRowW(rightLabelW)

        return GridMetrics(
            leftLabelW: leftLabelW,
            rightLabelW: rightLabelW,
            pctW: allPctW,
            leftColW: leftColW,
            rightColW: rightColW
        )
    }

    private func measured(_ s: String, font: NSFont) -> CGFloat {
        ceil((s as NSString).size(withAttributes: [.font: font]).width)
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        // WHY resolve against the status button's appearance: the menu bar tints itself from
        // the wallpaper, so its text can be light-on-dark while the app is in Light mode.
        // Dynamic colors (labelColor) must resolve against what the menu bar is rendering,
        // not the app's appearance, or labels come out dark gray on a dark bar.
        (superview?.effectiveAppearance ?? effectiveAppearance).performAsCurrentDrawingAppearance {
            switch style {
            case .grid:      drawGrid()
            case .remaining: drawRemaining()
            case .centerDash: drawCenterDash()
            }
            drawIssueBadge()
        }
    }

    // MARK: - Issue badge

    /// The badge gets its own strip at the right edge (added to preferredWidth) so it
    /// never overlaps text in any of the three layouts.
    private static let badgeStripW: CGFloat = 9
    private static let badgeSize: CGFloat = 7

    /// Shape as well as colour tells the severity: a yellow triangle for a warning,
    /// a red circle for an error, so it reads without colour vision. A thin dark
    /// edge keeps the yellow legible on a light menu bar and the red on a dark one.
    private func drawIssueBadge() {
        guard let severity = issueSeverity else { return }
        let size = Self.badgeSize
        let center = NSPoint(x: bounds.maxX - Self.badgeStripW / 2 - 0.5, y: bounds.midY)
        let rect = NSRect(x: center.x - size / 2, y: center.y - size / 2, width: size, height: size)
        let path: NSBezierPath
        let fill: NSColor
        switch severity {
        case .warning:
            path = NSBezierPath()
            path.move(to: NSPoint(x: rect.midX, y: rect.maxY))
            path.line(to: NSPoint(x: rect.maxX, y: rect.minY))
            path.line(to: NSPoint(x: rect.minX, y: rect.minY))
            path.close()
            fill = NSColor(srgbRed: 0xFA / 255, green: 0xB2 / 255, blue: 0x19 / 255, alpha: 1)
        case .error:
            path = NSBezierPath(ovalIn: rect)
            fill = NSColor(srgbRed: 0xE5 / 255, green: 0x48 / 255, blue: 0x48 / 255, alpha: 1)
        }
        path.lineJoinStyle = .round
        fill.setFill()
        path.fill()
        NSColor.black.withAlphaComponent(0.45).setStroke()
        path.lineWidth = 0.75
        path.stroke()
    }

    private func drawGrid() {
        let midY = bounds.midY
        let topY = midY + Self.rowOffset
        let botY = midY - Self.rowOffset
        var x: CGFloat = 2

        if showsClaudeColumn {
            drawClaudeIcon(center: NSPoint(x: x + iconColumnW() / 2, y: midY))
            x += glyphBlockW
            if let cols = claudeCellGridColumns() {
                x = drawCellGrid(cols, x: x, topY: topY, botY: botY)
            } else {
                let e = entriesForDisplay()
                let m = gridMetrics()
                drawRow(entry: e.session, x: x, centerY: topY, labelW: m.leftLabelW, pctW: m.pctW)
                drawTimeRow(x: x, centerY: botY, labelW: m.leftLabelW)

                x = drawSeparator(x: x + m.leftColW, midY: midY)
                drawRow(entry: e.week,  x: x, centerY: topY, labelW: m.rightLabelW, pctW: m.pctW)
                drawRow(entry: e.fable, x: x, centerY: botY, labelW: m.rightLabelW, pctW: m.pctW)
                x += m.rightColW
            }

            if showsCodexColumn { x = drawSeparator(x: x, midY: midY) }
        }

        if showsCodexColumn {
            drawCodexIcon(center: NSPoint(x: x + iconColumnW() / 2, y: midY))
            x += glyphBlockW
            drawCellGrid(codexGridColumns(), x: x, topY: topY, botY: botY)
        }
    }

    // MARK: - Row drawing

    private func drawRow(entry: SegmentEntry, x: CGFloat, centerY: CGFloat, labelW: CGFloat, pctW: CGFloat) {
        // -- Label: right-aligned in its column, vertically centered on the row --
        drawRightAlignedLabel(entry.label, x: x, labelW: labelW, centerY: centerY)

        // -- Mini progress bar (track + fill), reusing fillColor(for:) --
        let barX = x + labelW + Self.labelBarGap
        drawMiniBar(percent: entry.percent, color: fillColor(for: entry.percent), x: barX, centerY: centerY)

        // -- Percent: right-aligned in its column so digits line up --
        drawRightAlignedValue(entry.percentText, tint: .labelColor,
                              rightEdge: barX + Self.barW + Self.barTextGap + pctW, centerY: centerY)
    }

    /// Draw the RESETS label and reset-time string in the bottom-left cell.
    private func drawTimeRow(x: CGFloat, centerY: CGFloat, labelW: CGFloat) {
        // "RESETS" — right-aligned in labelW, secondary label color (same style as gauge labels)
        drawRightAlignedLabel(Self.resetLabel, x: x, labelW: labelW, centerY: centerY)

        // Reset time — left-aligned after label gap, primary label color
        let timeAttrs: [NSAttributedString.Key: Any] = [
            .font: Self.timeFont,
            .foregroundColor: NSColor.labelColor,
        ]
        let tStr  = timeText() as NSString
        let tSize = tStr.size(withAttributes: timeAttrs)
        tStr.draw(at: NSPoint(x: x + labelW + Self.labelBarGap,
                              y: centerY - tSize.height / 2),
                  withAttributes: timeAttrs)
    }

    @discardableResult
    private func drawSeparator(x: CGFloat, midY: CGFloat) -> CGFloat {
        let sepRect = NSRect(
            x: x + Self.sepPad,
            y: midY - Self.sepH / 2,
            width: Self.sepW,
            height: Self.sepH
        )
        NSColor.labelColor.withAlphaComponent(0.4).setFill()
        NSBezierPath(rect: sepRect).fill()
        return x + Self.sepPad + Self.sepW + Self.sepPad
    }

    // MARK: - Drawing primitives (shared by the Claude rows and the Codex block)

    /// 7pt secondary label, right-aligned to x + labelW.
    private func drawRightAlignedLabel(_ label: String, x: CGFloat, labelW: CGFloat, centerY: CGFloat) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: Self.labelFont,
            .foregroundColor: Self.labelTextColor,
        ]
        let str  = label as NSString
        let size = str.size(withAttributes: attrs)
        str.draw(at: NSPoint(x: x + labelW - size.width, y: centerY - size.height / 2),
                 withAttributes: attrs)
    }

    /// 9pt monospaced-digit value, starting at leftEdge.
    private func drawLeftAlignedValue(_ value: String, tint: NSColor, leftEdge: CGFloat, centerY: CGFloat) {
        let attrs: [NSAttributedString.Key: Any] = [.font: Self.percentFont, .foregroundColor: tint]
        let str  = value as NSString
        let size = str.size(withAttributes: attrs)
        str.draw(at: NSPoint(x: leftEdge, y: centerY - size.height / 2), withAttributes: attrs)
    }

    /// 9pt monospaced-digit value, right-aligned to rightEdge so digits line up.
    private func drawRightAlignedValue(_ value: String, tint: NSColor, rightEdge: CGFloat, centerY: CGFloat) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: Self.percentFont,
            .foregroundColor: tint,
        ]
        let str  = value as NSString
        let size = str.size(withAttributes: attrs)
        str.draw(at: NSPoint(x: rightEdge - size.width, y: centerY - size.height / 2),
                 withAttributes: attrs)
    }

    /// Horizontal mini gauge (track + fill) starting at x.
    private func drawMiniBar(percent: Int, color: NSColor, x: CGFloat, centerY: CGFloat) {
        let trackRect = NSRect(x: x, y: centerY - Self.barH / 2, width: Self.barW, height: Self.barH)
        NSColor.labelColor.withAlphaComponent(0.3).setFill()
        NSBezierPath(roundedRect: trackRect, xRadius: Self.barCorner, yRadius: Self.barCorner).fill()
        let fillW = CGFloat(percent) / 100 * Self.barW
        if fillW > 0 {
            let fillRect = NSRect(x: x, y: centerY - Self.barH / 2, width: fillW, height: Self.barH)
            color.setFill()
            NSBezierPath(roundedRect: fillRect, xRadius: Self.barCorner, yRadius: Self.barCorner).fill()
        }
    }

    // MARK: - Codex block: a 2-row cell grid
    //
    //   1D $16.2   7D $30.1          5H     ▓▓░ 32%   WK ▓░░ 15%
    //   MO ▓▓░ 84%  RST 8/31         RESETS 2:39 AM   7D  $30.1
    //
    // Left: plans without rate-limit windows. Right: Plus/Pro, whose 5-hour and weekly
    // windows are what stop usage, laid out like the Claude block.
    //
    // A column = one label + one cell per row. Label widths and content widths
    // are shared across both rows, so labels right-align to a common edge and
    // values right-align so digits line up — the same discipline as the Claude
    // columns, expressed as data so the block can vary (RST only with a real limit).

    /// One cell: a gauge (bar left, value right) or a plain value (right-aligned).
    private enum GridCell {
        case gauge(percent: Int, text: String, color: NSColor)
        case text(String, tint: NSColor)
        case empty
    }

    private struct GridColumn {
        let topLabel: String
        let bottomLabel: String
        let top: GridCell
        let bottom: GridCell
        /// true → cells hug the left edge (bar then % right after it) instead of right-aligning
        /// digits. Used for the monthly budget, whose two rows differ a lot in width.
        var leading = false
    }

    private func cellContentW(_ cell: GridCell) -> CGFloat {
        switch cell {
        case .gauge(_, let text, _):
            return Self.barW + Self.barTextGap + measured(text, font: Self.percentFont)
        case .text(let value, _):
            return measured(value, font: Self.percentFont)
        case .empty:
            return 0
        }
    }

    private func cellGridMetrics(_ cols: [GridColumn]) -> [(labelW: CGFloat, contentW: CGFloat)] {
        cols.map { col in
            (labelW: max(measured(col.topLabel, font: Self.labelFont),
                         measured(col.bottomLabel, font: Self.labelFont)),
             contentW: max(cellContentW(col.top), cellContentW(col.bottom)))
        }
    }

    private func cellGridWidth(_ cols: [GridColumn]) -> CGFloat {
        let metrics = cellGridMetrics(cols)
        var w: CGFloat = 0
        for (i, m) in metrics.enumerated() {
            w += m.labelW + Self.labelBarGap + m.contentW
            if i < metrics.count - 1 { w += Self.cellGap }
        }
        return w
    }

    private func drawCell(_ cell: GridCell, x: CGFloat, contentW: CGFloat, centerY: CGFloat, leading: Bool = false) {
        switch cell {
        case .gauge(let percent, let text, let color):
            drawMiniBar(percent: percent, color: color, x: x, centerY: centerY)
            if leading {
                drawLeftAlignedValue(text, tint: .labelColor, leftEdge: x + Self.barW + Self.barTextGap, centerY: centerY)
            } else {
                drawRightAlignedValue(text, tint: .labelColor, rightEdge: x + contentW, centerY: centerY)
            }
        case .text(let value, let tint):
            if leading {
                drawLeftAlignedValue(value, tint: tint, leftEdge: x, centerY: centerY)
            } else {
                drawRightAlignedValue(value, tint: tint, rightEdge: x + contentW, centerY: centerY)
            }
        case .empty:
            break
        }
    }

    /// Draw a cell grid starting at x; returns the x after the grid.
    @discardableResult
    private func drawCellGrid(_ cols: [GridColumn], x: CGFloat, topY: CGFloat, botY: CGFloat) -> CGFloat {
        let metrics = cellGridMetrics(cols)
        var cx = x
        for i in 0..<cols.count {
            let m = metrics[i]
            if case .empty = cols[i].top {} else {
                drawRightAlignedLabel(cols[i].topLabel, x: cx, labelW: m.labelW, centerY: topY)
            }
            if case .empty = cols[i].bottom {} else {
                drawRightAlignedLabel(cols[i].bottomLabel, x: cx, labelW: m.labelW, centerY: botY)
            }
            let contentX = cx + m.labelW + Self.labelBarGap
            drawCell(cols[i].top, x: contentX, contentW: m.contentW, centerY: topY, leading: cols[i].leading)
            drawCell(cols[i].bottom, x: contentX, contentW: m.contentW, centerY: botY, leading: cols[i].leading)
            cx = contentX + m.contentW + Self.cellGap
        }
        return cx - Self.cellGap
    }

    /// Whole units in the budget's currency: cents are noise at menu bar size ("$10.6" reads
    /// as a typo for "$11"). The dropdown keeps exact amounts.
    private func wholeAmount(_ spend: Spend, _ minor: Int) -> String {
        spend.formatted(minor, wholeUnits: true)
    }

    /// Claude's usage-based budget in its currency; same cells as the Codex monthly limit.
    private func spendGridColumns() -> [GridColumn] {
        guard let spend = spendOnly else { return [] }
        return monthlyBudgetColumns(
            month: budgetMonthLabel(resetsAt: spend.nextReset(after: renderDate), calendar: spend.periodCalendar),
            percent: spend.percent, color: fillColor(for: spend.percent),
            used: "\(wholeAmount(spend, spend.usedMinor)) / \(wholeAmount(spend, spend.limitMinor))")
    }

    /// Claude blocks drawn as a generic cell grid instead of the bespoke 5H/RESETS │ WK/F grid:
    /// the usage-based budget, or the week on a plan with no five-hour limit. nil → bespoke grid.
    private func claudeCellGridColumns() -> [GridColumn]? {
        if spendOnly != nil { return spendGridColumns() }
        if claudeWeeklyOnly { return weeklyOnlyGridColumns() }
        return nil
    }

    /// WK gauge over RESETS, then the model-scoped week over PACE (or PACE alone).
    /// Pace text stays label colour: the grid never tints text, the words carry the state.
    private func weeklyOnlyGridColumns() -> [GridColumn] {
        let snap = liveSnapshot
        let binding = snap?.bindingWeekly
        func gauge(_ bucket: Bucket?) -> GridCell {
            guard let b = bucket else { return .gauge(percent: 0, text: "–", color: .labelColor) }
            return .gauge(percent: b.percent, text: "\(b.percent)%", color: fillColor(for: b.percent))
        }
        let reset = binding?.resetsAt.map { menuDetailTime($0) } ?? "–"
        let pace = GridCell.text(menuBarWeeklyPace(binding, now: renderDate).text, tint: .labelColor)
        var cols = [GridColumn(topLabel: menuBarShortLabel("WEEK"), bottomLabel: Self.resetLabel,
                               top: gauge(snap?.weeklyAll), bottom: .text(reset, tint: .labelColor),
                               leading: true)]
        if let scoped = snap?.weeklyScoped {
            cols.append(GridColumn(topLabel: menuBarShortLabel(scoped.label), bottomLabel: "PACE",
                                   top: gauge(scoped), bottom: pace, leading: true))
        } else {
            cols.append(GridColumn(topLabel: "PACE", bottomLabel: "", top: pace, bottom: .empty, leading: true))
        }
        return cols
    }

    /// Monthly budget as one column: month gauge over "USED x / limit". No LEFT cell: the limit
    /// makes what is left readable. The reset cell (`reset`) appears only when the period is not
    /// a calendar month, since then the month label can't say when it rolls over.
    private func monthlyBudgetColumns(month: String, percent: Int, color: NSColor, used: String,
                                      reset: String? = nil) -> [GridColumn] {
        var cols = [GridColumn(topLabel: month, bottomLabel: "USED",
                               top: .gauge(percent: percent, text: "\(percent)%", color: color),
                               bottom: .text(used, tint: .labelColor), leading: true)]
        if let reset {
            cols.append(GridColumn(topLabel: "RST", bottomLabel: "",
                                   top: .text(reset, tint: .labelColor), bottom: .empty))
        }
        return cols
    }

    /// The Codex 2×2 block. With rate-limit windows: 5H/RESETS on the left, WK/7D on the
    /// right. Otherwise 1D/MO on the left, 7D/RST on the right; RST (the monthly reset date)
    /// only exists when ChatGPT reports a real limit.
    private func codexGridColumns() -> [GridColumn] {
        let c = codexDisplay()
        if let limits = codexLimits, limits.sessionBucket != nil || limits.weeklyBucket != nil {
            func gauge(_ bucket: Bucket?) -> GridCell {
                guard let b = bucket else { return .gauge(percent: 0, text: "–", color: .labelColor) }
                return .gauge(percent: b.percent, text: "\(b.percent)%", color: fillColor(for: b.percent))
            }
            return [
                GridColumn(topLabel: menuBarShortLabel("5H"), bottomLabel: Self.resetLabel,
                           top: gauge(limits.sessionBucket),
                           bottom: .text(menuBarTime(limits.primaryResetsAt), tint: .labelColor)),
                GridColumn(topLabel: menuBarShortLabel("WEEK"), bottomLabel: "7D",
                           top: gauge(limits.weeklyBucket), bottom: .text(c.week, tint: .labelColor)),
            ]
        }
        // With a real limit, show it in the limit's own unit (credits, or dollars when it is in
        // USD). The 1D/7D cells are API-equivalent dollar estimates and have no equivalent in
        // the limit's unit.
        if let plan = codexPlan {
            // `reset_at` is whatever ChatGPT sends (a workspace can reset on its billing day),
            // so keep the reset date unless it is a UTC calendar-month boundary.
            return monthlyBudgetColumns(
                month: budgetMonthLabel(resetsAt: plan.resetsAt),
                percent: plan.usedPercent, color: c.monthColor,
                used: "\(plan.formatAmount(plan.usedAmount, whole: true)) / \(plan.formatAmount(plan.limitAmount, whole: true))",
                reset: isMonthBoundaryReset(plan.resetsAt) ? nil : (c.monthReset ?? "–"))
        }
        return [
            GridColumn(topLabel: "1D", bottomLabel: "MO",
                       top: .text(c.day, tint: .labelColor),
                       bottom: .gauge(percent: c.monthPercent, text: c.month, color: c.monthColor)),
            GridColumn(topLabel: "7D", bottomLabel: c.monthReset != nil ? "RST" : "",
                       top: .text(c.week, tint: .labelColor),
                       bottom: c.monthReset.map { .text($0, tint: .labelColor) } ?? .empty),
        ]
    }

    // MARK: - Remaining-capacity style
    //
    //   ✻  5h  ▰▱▱▱▱ 24% left · ↻19m   │  ✿  Mo  ▰▱▱▱▱ 21% left · ↻19d
    //      Wk  ▰▰▰▱▱ 56% left · ↻3d    │
    //
    // One block per provider, marked by an icon spanning both rows. Each row is
    // one limit: label · draining segmented bar · "% left" · reset countdown.
    // The model-scoped weekly limit replaces the all-models one only when it is
    // the tighter of the two (labelled "Wk(F)"). Codex shows its 5-hour and weekly
    // windows when ChatGPT reports them (Plus/Pro), else the real monthly limit when
    // ChatGPT reports one, otherwise the personal $ budget, labelled "Budget" so it
    // is never mistaken for a provider limit.

    private static let segCount = 5
    private static let segW: CGFloat = 4
    private static let segGap: CGFloat = 1
    private static var segTrackW: CGFloat { CGFloat(segCount) * segW + CGFloat(segCount - 1) * segGap }
    /// Labels carry the meaning of each row, so they get full label colour and
    /// bold weight here (the grid's secondaryLabelColor reads faint on tinted bars).
    private static let remLabelFont = NSFont.systemFont(ofSize: 7, weight: .bold)
    private static let iconFont = NSFont.systemFont(ofSize: 13, weight: .medium)
    private static let claudeIcon = "✻"
    private static let blossomSize: CGFloat = 10
    private static let iconRowGap: CGFloat = 4    // icon → first label

    private struct RemainingRow {
        let label: String
        /// 0–100 fill for the bar; nil draws an empty track ("no data").
        let remaining: Int?
        let text: String
        /// nil → neutral.
        let band: Band?
        /// false → label + text only, the text starting where the bar would.
        var showsBar = true
    }

    private func remainingRow(label: String, bucket: Bucket?, now: Date) -> RemainingRow {
        guard let b = bucket else {
            return RemainingRow(label: label, remaining: nil, text: "– · ↻–", band: nil)
        }
        let left = 100 - b.percent
        return RemainingRow(label: label, remaining: left,
                            text: "\(left)% left · ↻\(menuBarCountdown(to: b.resetsAt, from: now))",
                            band: band(forPercent: b.percent))
    }

    /// Only surface the model-scoped week when it's what will actually stop you first
    /// (`bindingWeekly`); otherwise the all-models week is the one that matters. Either way
    /// the label names which bucket is on screen — a scoped bucket shown as a bare "Wk"
    /// would overstate how much of the week is left.
    private func weeklyRemainingRow(_ snap: UsageSnapshot?, now: Date) -> RemainingRow {
        guard let bucket = snap?.bindingWeekly else { return remainingRow(label: "Wk", bucket: nil, now: now) }
        let label = bucket.label == "WEEK" ? "Wk" : "Wk(\(menuBarShortLabel(bucket.label)))"
        return remainingRow(label: label, bucket: bucket, now: now)
    }

    private func claudeRemainingRows(now: Date) -> [RemainingRow] {
        if let spend = spendOnly {
            let left = 100 - spend.percent
            let month = budgetMonthLabel(resetsAt: spend.nextReset(after: now), calendar: spend.periodCalendar).capitalized
            return [RemainingRow(label: month, remaining: left,
                                 text: "\(left)% left",
                                 band: band(forPercent: spend.percent))]
        }
        let snap = liveSnapshot
        let weekly = weeklyRemainingRow(snap, now: now)
        if claudeWeeklyOnly {
            let pace = menuBarWeeklyPace(snap?.bindingWeekly, now: now)
            let paceBand: Band? = switch pace.severity {
            case .normal:   nil
            case .warning:  .warn
            case .critical: .critical
            }
            return [weekly, RemainingRow(label: "Pace", remaining: nil, text: pace.text, band: paceBand, showsBar: false)]
        }
        return [remainingRow(label: "5h", bucket: snap?.session, now: now), weekly]
    }

    private func codexRemainingRows(now: Date) -> [RemainingRow] {
        if let limits = codexLimits {
            let rows = [limits.sessionBucket.map { remainingRow(label: "5h", bucket: $0, now: now) },
                        limits.weeklyBucket.map { remainingRow(label: "Wk", bucket: $0, now: now) }]
                .compactMap { $0 }
            if !rows.isEmpty { return rows }
        }
        if let plan = codexPlan {
            let left = 100 - plan.usedPercent
            // Countdown only when the month label can't imply the reset (see codexGridColumns).
            let reset = isMonthBoundaryReset(plan.resetsAt)
                ? "" : " · ↻\(menuBarCountdown(to: plan.resetsAt, from: now))"
            return [RemainingRow(label: budgetMonthLabel(resetsAt: plan.resetsAt).capitalized, remaining: left,
                                 text: "\(left)% left\(reset)",
                                 band: band(forPercent: plan.usedPercent))]
        }
        // No prices (still loading, or unavailable): there is no dollar spend to compare to the budget.
        guard let s = codexSummary, s.pricesAvailable else {
            return [RemainingRow(label: "Mo", remaining: nil, text: "– · ↻–", band: nil)]
        }
        let mtd = s.monthToDateCost
        let reset = menuBarCountdown(to: startOfNextMonth(after: now), from: now)
        let r = budgetRemaining(monthCost: mtd, budget: codexBudget, monthHasUnpriced: s.monthToDateHasUnpriced)
        return [RemainingRow(label: "Budget", remaining: r.remaining, text: "\(r.text) · ↻\(reset)",
                             band: budgetBand(monthCost: mtd, budget: codexBudget))]
    }

    private func remainingColor(_ band: Band?) -> NSColor {
        switch band {
        case .ok?, nil:  return NSColor.labelColor.withAlphaComponent(0.85)
        case .warn?:     return .systemOrange
        case .critical?: return .systemRed
        }
    }

    private func iconColumnW() -> CGFloat {
        max(measured(Self.claudeIcon, font: Self.iconFont), Self.blossomSize)
    }

    /// Width right of the label column: bar + gap + text, or the text alone for a bar-less row.
    private func remainingContentW(_ row: RemainingRow) -> CGFloat {
        measured(row.text, font: Self.percentFont) + (row.showsBar ? Self.segTrackW + Self.barTextGap : 0)
    }

    private func remainingBlockWidth(_ rows: [RemainingRow]) -> CGFloat {
        let labelW = rows.map { measured($0.label, font: Self.remLabelFont) }.max() ?? 0
        return iconColumnW() + Self.iconRowGap + labelW + Self.labelBarGap
            + (rows.map(remainingContentW).max() ?? 0)
    }

    private func remainingPreferredWidth() -> CGFloat {
        let now = renderDate
        var w: CGFloat = 4   // 2pt inset on each side
        if showsClaudeColumn {
            w += remainingBlockWidth(claudeRemainingRows(now: now))
            if showsCodexColumn { w += Self.sepPad + Self.sepW + Self.sepPad }
        }
        if showsCodexColumn { w += remainingBlockWidth(codexRemainingRows(now: now)) }
        return w
    }

    private func drawRemaining() {
        let now = renderDate
        let midY = bounds.midY
        var x: CGFloat = 2
        if showsClaudeColumn {
            x = drawRemainingBlock(claudeRemainingRows(now: now), x: x, midY: midY) { center in
                self.drawClaudeIcon(center: center)
            }
            if showsCodexColumn { x = drawSeparator(x: x, midY: midY) }
        }
        if showsCodexColumn {
            drawRemainingBlock(codexRemainingRows(now: now), x: x, midY: midY) { center in
                self.drawCodexIcon(center: center)
            }
        }
    }

    /// Icon spanning both rows, then one row per limit; a single row sits on the
    /// centre line so a one-limit block doesn't look half-empty. Returns end x.
    @discardableResult
    private func drawRemainingBlock(_ rows: [RemainingRow], x: CGFloat, midY: CGFloat,
                                    icon: (NSPoint) -> Void) -> CGFloat {
        let iconW = iconColumnW()
        icon(NSPoint(x: x + iconW / 2, y: midY))
        let labelW = rows.map { measured($0.label, font: Self.remLabelFont) }.max() ?? 0
        let labelX = x + iconW + Self.iconRowGap
        let barX   = labelX + labelW + Self.labelBarGap

        let centers: [CGFloat] = rows.count == 1
            ? [midY]
            : rows.indices.map { midY + Self.rowOffset - CGFloat($0) * 2 * Self.rowOffset }
        for (row, cy) in zip(rows, centers) {
            let lAttrs: [NSAttributedString.Key: Any] = [
                .font: Self.remLabelFont, .foregroundColor: NSColor.labelColor]
            let lStr = row.label as NSString
            let lSize = lStr.size(withAttributes: lAttrs)
            lStr.draw(at: NSPoint(x: labelX, y: cy - lSize.height / 2), withAttributes: lAttrs)

            let color = remainingColor(row.band)
            if row.showsBar { drawSegmentedBar(remaining: row.remaining, color: color, x: barX, centerY: cy) }

            // Attention colours carry into the text; neutral rows stay plain.
            let tint: NSColor = (row.band == .warn || row.band == .critical) ? color : .labelColor
            let tAttrs: [NSAttributedString.Key: Any] = [.font: Self.percentFont, .foregroundColor: tint]
            let tStr = row.text as NSString
            let tSize = tStr.size(withAttributes: tAttrs)
            let textX = row.showsBar ? barX + Self.segTrackW + Self.barTextGap : barX
            tStr.draw(at: NSPoint(x: textX, y: cy - tSize.height / 2), withAttributes: tAttrs)
        }
        return barX + (rows.map(remainingContentW).max() ?? 0)
    }

    /// Five segments that drain from the right as capacity is used up; the fill
    /// is clipped to the segment shapes so partial segments read correctly.
    private func drawSegmentedBar(remaining: Int?, color: NSColor, x: CGFloat, centerY: CGFloat) {
        let y = centerY - Self.barH / 2
        let segments = NSBezierPath()
        for i in 0..<Self.segCount {
            let r = NSRect(x: x + CGFloat(i) * (Self.segW + Self.segGap), y: y, width: Self.segW, height: Self.barH)
            segments.appendRoundedRect(r, xRadius: 1, yRadius: 1)
        }
        NSColor.labelColor.withAlphaComponent(0.3).setFill()
        segments.fill()
        guard let remaining, remaining > 0 else { return }
        NSGraphicsContext.saveGraphicsState()
        segments.addClip()
        color.setFill()
        NSRect(x: x, y: y, width: Self.segTrackW * CGFloat(min(100, remaining)) / 100, height: Self.barH).fill()
        NSGraphicsContext.restoreGraphicsState()
    }

    // MARK: - Center-dash style

    private static let dashNameFont = NSFont.systemFont(ofSize: 8, weight: .bold)
    private static let dashTrackW: CGFloat = 84   // 25% narrower than 112 to cut the item width
    private static let dashTrackH: CGFloat = 8
    private static let dashNameGap: CGFloat = 5
    private static let dashValueGap: CGFloat = 6
    private static let dashResetGap: CGFloat = 8
    private static let dashLength: CGFloat = 4
    private static let dashGap: CGFloat = 2.5
    private static let dashThickness: CGFloat = 2

    private struct CenterDashRow {
        let name: String
        /// Long window, drawn as the solid fill: weekly, or monthly on Codex
        /// plans that report no rate-limit windows.
        let week: Int?
        /// Dashed overlay: five-hour usage, or the even-burn point on a plan with no
        /// five-hour limit.
        let dashed: Int?
        let valueText: String
        let resetsAt: Date?
        /// false for monthly-budget rows that reset at a UTC month boundary: the month label
        /// already says when. Distinct from `resetsAt == nil`, which means "reset unknown" and draws "↻ –".
        var resetApplies = true
    }

    private func centerDashRows() -> [CenterDashRow] {
        var rows: [CenterDashRow] = []
        if showsCodexColumn {
            let limits = codexLimits
            let primary = limits?.primaryUsedPercent
            let secondary = limits?.secondaryUsedPercent
            if primary != nil || secondary != nil {
                rows.append(CenterDashRow(
                    name: "GPT", week: secondary, dashed: primary,
                    valueText: "\(dashValue("Wk", secondary)) · \(dashValue("5h", primary))",
                    resetsAt: primary != nil ? limits?.primaryResetsAt : limits?.secondaryResetsAt))
            } else if let plan = codexPlan {
                // Monthly is the long window, so it takes the solid fill.
                // The limit's own unit (credits, or dollars when it is in USD), not the
                // API-equivalent estimate. The 7-day dollar estimate has no equivalent in that
                // unit.
                let used = plan.unit == .credits
                    ? "\(formatTokens(Int(plan.usedAmount.rounded()))) cr"
                    : plan.formatAmount(plan.usedAmount, whole: true)
                rows.append(CenterDashRow(
                    name: "GPT", week: plan.usedPercent, dashed: nil,
                    valueText: "\(budgetMonthLabel(resetsAt: plan.resetsAt)) \(plan.usedPercent)% · \(used)",
                    resetsAt: plan.resetsAt, resetApplies: !isMonthBoundaryReset(plan.resetsAt)))
            } else if let summary = codexSummary, summary.pricesAvailable {
                // Unknown month-to-date spend (unpriced models) shows no percent and no bar.
                let month = budgetRemaining(monthCost: summary.monthToDateCost, budget: codexBudget,
                                            monthHasUnpriced: summary.monthToDateHasUnpriced)
                    .remaining.map { 100 - $0 }
                let sevenDay = formatCost(summary.last7DaysCost, lowerBound: summary.last7DaysHasUnpriced)
                rows.append(CenterDashRow(
                    name: "GPT", week: month, dashed: nil,
                    valueText: "MO\(month.map(String.init) ?? "–") · 7D\(sevenDay)",
                    resetsAt: startOfNextMonth(after: renderDate)))
            } else {
                rows.append(CenterDashRow(name: "GPT", week: nil, dashed: nil,
                                          valueText: "MO– · 7D–", resetsAt: nil))
            }
        }
        if showsClaudeColumn, let spend = spendOnly {
            // Solid track = monthly budget; no five-hour dash.
            rows.append(CenterDashRow(name: "CLD", week: spend.percent, dashed: nil,
                                      valueText: "\(budgetMonthLabel(resetsAt: spend.nextReset(after: renderDate), calendar: spend.periodCalendar)) \(spend.percent)% · \(wholeAmount(spend, spend.usedMinor))",
                                      resetsAt: nil, resetApplies: false))
        } else if showsClaudeColumn, claudeWeeklyOnly {
            // No five-hour limit: the dashes mark where an even burn through the week would be,
            // so dashes past the fill are reserve and fill past the dashes is ahead of pace.
            let snap = liveSnapshot
            let week = snap?.weeklyAll
            let evenBurn = usagePace(usedPercent: Double(week?.percent ?? 0), resetsAt: week?.resetsAt,
                                     windowLength: UsageWindow.week, now: renderDate)
                .map { Int($0.expectedPercent.rounded()) }
            var value = dashValue("Wk", week?.percent)
            if let scoped = snap?.weeklyScoped {
                value += " · \(dashValue(menuBarShortLabel(scoped.label), scoped.percent))"
            }
            rows.append(CenterDashRow(name: "CLD", week: week?.percent, dashed: evenBurn,
                                      valueText: value, resetsAt: week?.resetsAt))
        } else if showsClaudeColumn {
            let hour = isDegraded ? nil : snapshot?.session?.percent
            let week = isDegraded ? nil : snapshot?.weeklyAll?.percent
            rows.append(CenterDashRow(name: "CLD",
                                      week: week,
                                      dashed: hour,
                                      valueText: "\(dashValue("Wk", week)) · \(dashValue("5h", hour))",
                                      resetsAt: isDegraded ? nil : snapshot?.session?.resetsAt))
        }
        return rows
    }

    /// One Center Dash limit value, named the way the Remaining layout names it: "Wk 15%",
    /// "5h –". Bare letters ("W15 · H32") did not say which number was which.
    private func dashValue(_ label: String, _ percent: Int?) -> String {
        "\(label) \(percent.map { "\($0)%" } ?? "–")"
    }

    private func centerDashPreferredWidth() -> CGFloat {
        let rows = centerDashRows()
        let nameW = rows.map { measured($0.name, font: Self.dashNameFont) }.max() ?? 0
        let valueW = rows.map { measured($0.valueText, font: Self.percentFont) }.max() ?? 0
        // Monthly budget rows carry no reset; the column disappears when no row has one.
        let hasReset = rows.contains { $0.resetApplies }
        let resetW = rows.filter(\.resetApplies).map {
            measured("↻ \(menuBarCountdown(to: $0.resetsAt, from: renderDate))", font: Self.percentFont)
        }.max() ?? 0
        return 4 + nameW + Self.dashNameGap + Self.dashTrackW + Self.dashValueGap
            + valueW + (hasReset ? Self.dashResetGap + resetW : 0)
    }

    private func drawCenterDash() {
        let rows = centerDashRows()
        guard !rows.isEmpty else { return }
        let hasReset = rows.contains { $0.resetApplies }
        let midY = bounds.midY
        let centers: [CGFloat] = rows.count == 1
            ? [midY]
            : rows.indices.map { midY + Self.rowOffset - CGFloat($0) * 2 * Self.rowOffset }
        let nameW = rows.map { measured($0.name, font: Self.dashNameFont) }.max() ?? 0
        let valueW = rows.map { measured($0.valueText, font: Self.percentFont) }.max() ?? 0
        let nameX: CGFloat = 2
        let trackX = nameX + nameW + Self.dashNameGap
        let valueX = trackX + Self.dashTrackW + Self.dashValueGap

        for (row, cy) in zip(rows, centers) {
            let nameAttrs: [NSAttributedString.Key: Any] = [
                .font: Self.dashNameFont, .foregroundColor: NSColor.labelColor]
            let name = row.name as NSString
            let nameSize = name.size(withAttributes: nameAttrs)
            name.draw(at: NSPoint(x: nameX, y: cy - nameSize.height / 2), withAttributes: nameAttrs)
            drawCenterDashTrack(week: row.week, dashed: row.dashed, x: trackX, centerY: cy)
            let valueAttrs: [NSAttributedString.Key: Any] = [
                .font: Self.percentFont, .foregroundColor: NSColor.labelColor]
            let value = row.valueText as NSString
            let valueSize = value.size(withAttributes: valueAttrs)
            value.draw(at: NSPoint(x: valueX, y: cy - valueSize.height / 2), withAttributes: valueAttrs)

            guard hasReset, row.resetApplies else { continue }
            let resetText = "↻ \(menuBarCountdown(to: row.resetsAt, from: renderDate))"
            let reset = resetText as NSString
            let resetSize = reset.size(withAttributes: valueAttrs)
            reset.draw(at: NSPoint(x: valueX + valueW + Self.dashResetGap,
                                   y: cy - resetSize.height / 2), withAttributes: valueAttrs)
        }

        if hasReset {
            let resetX = valueX + valueW + Self.dashResetGap
            NSColor.labelColor.withAlphaComponent(0.65).setFill()
            NSBezierPath(rect: NSRect(x: resetX - Self.dashResetGap / 2, y: midY - 8,
                                      width: 1, height: 16)).fill()
        }
    }

    /// Solid fill = weekly (or monthly), dashed overlay = five-hour (or the even-burn point).
    ///
    /// WHY the dashes are cut out of the fill instead of stroked over it: the
    /// weekly fill usually runs past the dashed mark, and same-ink dashes on
    /// top of it disappear. Punching them out (even-odd clip) keeps the dashed extent
    /// readable wherever it sits, in both menu bar appearances, without adding a
    /// colour to a monochrome menu bar. Past the end of the fill they are ink.
    private func drawCenterDashTrack(week: Int?, dashed: Int?, x: CGFloat, centerY: CGFloat) {
        let track = NSRect(x: x, y: centerY - Self.dashTrackH / 2,
                           width: Self.dashTrackW, height: Self.dashTrackH)
        let radius = Self.dashTrackH / 2
        NSColor.labelColor.withAlphaComponent(0.3).setFill()
        NSBezierPath(roundedRect: track, xRadius: radius, yRadius: radius).fill()

        let dashes = NSBezierPath()
        if let dashed, dashed > 0 {
            let endX = x + Self.dashTrackW * CGFloat(dashed) / 100
            let r = Self.dashThickness / 2
            var dashX = x + 1
            while dashX < endX {
                let w = min(Self.dashLength, endX - dashX)
                dashes.appendRoundedRect(NSRect(x: dashX, y: centerY - r, width: w, height: Self.dashThickness),
                                         xRadius: min(r, w / 2), yRadius: r)
                dashX += Self.dashLength + Self.dashGap
            }
        }

        var fill: NSBezierPath?
        if let week, week > 0 {
            let fillRect = NSRect(x: x, y: track.minY,
                                  width: Self.dashTrackW * CGFloat(week) / 100, height: Self.dashTrackH)
            let path = NSBezierPath(roundedRect: fillRect, xRadius: radius, yRadius: radius)
            NSGraphicsContext.saveGraphicsState()
            if !dashes.isEmpty {
                let knockout = NSBezierPath(rect: track)
                knockout.append(dashes)
                knockout.windingRule = .evenOdd
                knockout.addClip()
            }
            NSColor.labelColor.withAlphaComponent(0.48).setFill()
            path.fill()
            NSGraphicsContext.restoreGraphicsState()
            fill = path
        }

        guard !dashes.isEmpty else { return }
        NSGraphicsContext.saveGraphicsState()
        if let fill {
            let outsideFill = NSBezierPath(rect: track)
            outsideFill.append(fill)
            outsideFill.windingRule = .evenOdd
            outsideFill.addClip()
        }
        NSColor.labelColor.setFill()
        dashes.fill()
        NSGraphicsContext.restoreGraphicsState()
    }

    private func drawClaudeIcon(center: NSPoint) {
        ProviderGlyph.drawClaude(center: center, fontSize: Self.iconFont.pointSize, color: .labelColor)
    }

    private func drawCodexIcon(center: NSPoint) {
        ProviderGlyph.drawCodex(center: center, diameter: Self.blossomSize, color: .labelColor)
    }

    // MARK: - Fill color

    private func fillColor(for percent: Int) -> NSColor {
        color(for: band(forPercent: percent))
    }

    private func color(for band: Band) -> NSColor {
        switch band {
        case .ok:       return .systemGreen
        case .warn:     return .systemYellow
        case .critical: return .systemRed
        }
    }

    // MARK: - Data helpers

    private struct SegmentEntry {
        let label: String
        let percent: Int
        let percentText: String
    }

    private func entriesForDisplay() -> (session: SegmentEntry, fable: SegmentEntry, week: SegmentEntry) {
        if isDegraded || snapshot == nil {
            return (
                session: SegmentEntry(label: menuBarShortLabel("5H"),    percent: 0, percentText: "–"),
                fable:   SegmentEntry(label: menuBarShortLabel("FABLE"), percent: 0, percentText: "–"),
                week:    SegmentEntry(label: menuBarShortLabel("WEEK"),  percent: 0, percentText: "–")
            )
        }
        let snap = snapshot!
        func entry(_ bucket: Bucket?, fallbackLabel: String) -> SegmentEntry {
            guard let b = bucket else {
                return SegmentEntry(label: menuBarShortLabel(fallbackLabel), percent: 0, percentText: "–")
            }
            return SegmentEntry(label: menuBarShortLabel(b.label), percent: b.percent, percentText: "\(b.percent)%")
        }
        return (
            session: entry(snap.session,      fallbackLabel: "5H"),
            fable:   entry(snap.weeklyScoped, fallbackLabel: "FABLE"),
            week:    entry(snap.weeklyAll,    fallbackLabel: "WEEK")
        )
    }

    private func timeText() -> String {
        if isDegraded { return "–:–" }
        return menuBarTime(resetDate)
    }

    /// Codex cell values; dashes when the scan hasn't produced a summary yet.
    private struct CodexDisplay {
        let day: String
        let week: String
        let month: String
        let monthPercent: Int
        let monthColor: NSColor
        /// Short monthly-reset date ("8/31") — only when the real spend-control
        /// limit is reported; nil drops the RST cell.
        let monthReset: String?
    }

    private func codexDisplay() -> CodexDisplay {
        // MO cell: prefer the real monthly limit percent (ChatGPT spend control,
        // standard limit bands); fall back to the local $-budget barometer.
        let month: String
        let monthPercent: Int
        let monthColor: NSColor
        let monthReset: String?
        if let plan = codexPlan {
            month = "\(plan.usedPercent)%"
            monthPercent = plan.usedPercent
            monthColor = fillColor(for: plan.usedPercent)
            monthReset = menuBarShortDate(plan.resetsAt)
        } else if let s = codexSummary, s.pricesAvailable {
            let mtd = s.monthToDateCost
            month = codexShowsDollars
                ? formatCost(mtd, lowerBound: s.monthToDateHasUnpriced) : formatTokens(s.monthToDateTotal)
            monthPercent = budgetFillPercent(monthCost: mtd, budget: codexBudget)
            monthColor = color(for: budgetBand(monthCost: mtd, budget: codexBudget))
            monthReset = nil
        } else if let s = codexSummary, !codexShowsDollars {
            // Token counts need no prices; only the budget gauge does.
            month = formatTokens(s.monthToDateTotal)
            monthPercent = 0
            monthColor = .labelColor
            monthReset = nil
        } else {
            month = "–"
            monthPercent = 0
            monthColor = .labelColor
            monthReset = nil
        }

        guard let s = codexSummary else {
            return CodexDisplay(day: "–", week: "–", month: month,
                                monthPercent: monthPercent, monthColor: monthColor,
                                monthReset: monthReset)
        }
        // Without prices a dollar column would read $0.00; token counts stay true.
        let dollars = codexShowsDollars && s.pricesAvailable
        return CodexDisplay(
            day:  dollars ? formatCost(s.todayCost, lowerBound: s.todayHasUnpriced)
                          : formatTokens(s.todayTotal),
            week: dollars ? formatCost(s.last7DaysCost, lowerBound: s.last7DaysHasUnpriced)
                          : formatTokens(s.last7DaysTotal),
            month: month,
            monthPercent: monthPercent, monthColor: monthColor,
            monthReset: monthReset)
    }

}
