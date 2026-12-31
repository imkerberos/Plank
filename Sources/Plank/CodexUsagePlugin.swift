import AppKit
import SwiftUI

@MainActor
final class CodexUsageState: ObservableObject {
    @Published var usage: CodexUsageResponse?
    @Published var updatedAt: Date?
    @Published var error: String?
    @Published var loading = false
}

@MainActor
final class CodexUsagePlugin: NSObject, PanelPlugin, NSPopoverDelegate {
    let id: String
    private let button = CodexUsageButton()
    private let state = CodexUsageState()
    private let popover = NSPopover()
    private var timer: Timer?
    private var task: Task<Void, Never>?
    private var localMouseMonitor: Any?
    private var globalMouseMonitor: Any?
    private var wakeObserver: NSObjectProtocol?
    private var active = false
    private var path: String?
    private var failures = 0
    private var width: NSLayoutConstraint!
    private var height: NSLayoutConstraint!
    var view: NSView { button }

    init(id: String) {
        self.id = id
        super.init()
        button.isBordered = false
        button.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        button.title = ""
        button.target = self
        button.action = #selector(togglePopover)
        button.translatesAutoresizingMaskIntoConstraints = false
        height = button.heightAnchor.constraint(equalToConstant: 44)
        width = button.widthAnchor.constraint(equalToConstant: 126)
        NSLayoutConstraint.activate([width, height])
        button.setAccessibilityLabel("Codex usage details")
        popover.animates = false
        popover.behavior = .applicationDefined
        popover.delegate = self
        popover.contentViewController = NSHostingController(rootView: CodexUsageDetails(state: state) { [weak self] in self?.fetch() })
    }

    func setPanelHeight(_ value: CGFloat) {
        height.constant = PanelMetrics.buttonSize(for: value)
        updateWidth()
    }

    private func updateWidth() {
        width.constant = button.ringRemaining == nil ? 126 : height.constant
    }

    func refresh() {
        let configuration = PluginPreferences.configuration(id)
        let newPath = configuration?.codexHomePath
        button.showsCredits = configuration?.codexShowsCredits ?? true
        let changed = path != newPath
        path = newPath
        if changed {
            task?.cancel(); task = nil
            state.loading = false; state.usage = nil; state.updatedAt = nil; state.error = nil
            failures = 0
        }
        updateLabel()
        guard !active || changed else { return }
        active = true
        if wakeObserver == nil {
            wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.active else { return }
                    if self.state.updatedAt.map({ Date().timeIntervalSince($0) >= 300 }) ?? true { self.fetch() }
                }
            }
        }
        fetch()
    }

    func stop() {
        active = false
        timer?.invalidate(); timer = nil
        task?.cancel(); task = nil
        state.loading = false
        closePopover()
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        wakeObserver = nil
    }

    private func fetch() {
        guard active, task == nil else { return }
        timer?.invalidate(); timer = nil
        state.loading = true
        let currentPath = path
        task = Task { [weak self] in
            let result: Result<CodexUsageResponse, Error>
            do { result = .success(try await CodexUsageClient().fetch(homePath: currentPath)) }
            catch { result = .failure(error) }
            guard !Task.isCancelled, let self, self.active else { return }
            self.state.loading = false
            self.task = nil
            switch result {
            case .success(let usage):
                self.state.usage = usage
                self.state.updatedAt = Date()
                self.state.error = nil
                self.failures = 0
            case .failure(let error):
                self.state.error = (error as? CodexUsageError)?.errorDescription ?? CodexUsageError.network.errorDescription
                self.failures = min(4, self.failures + 1)
            }
            self.updateLabel()
            let delay = min(3600, 300 * pow(2, Double(self.failures)))
            let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
                Task { @MainActor [weak self] in self?.fetch() }
            }
            timer.tolerance = 30
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
    }

    private func updateLabel() {
        button.ringRemaining = state.usage?.proWeeklyWindow?.remaining
        updateWidth()
        button.hasError = state.error != nil
        button.needsDisplay = true
        if let remaining = button.ringRemaining {
            let summary = "Weekly \(Int(remaining.rounded()))% remaining"
            button.setAccessibilityValue(summary)
            button.toolTip = "Codex · " + summary + (state.error.map { " · \($0)" } ?? "")
            return
        }
        button.primaryRemaining = state.usage?.rateLimit?.primaryWindow?.remaining
        button.weeklyRemaining = state.usage?.rateLimit?.secondaryWindow?.remaining
        button.creditsText = creditsPanelText
        let primary = button.primaryRemaining.map { "\(Int($0.rounded()))%" } ?? "unavailable"
        let weekly = button.weeklyRemaining.map { "\(Int($0.rounded()))%" } ?? "unavailable"
        let credits = creditsSummaryText
        button.setAccessibilityValue("5h \(primary) remaining, Weekly \(weekly) remaining" + (button.showsCredits ? ", Credits \(credits)" : ""))
        button.toolTip = "Codex · Remaining quota" + (button.showsCredits ? " · Credits \(credits)" : "") + (state.error.map { " · \($0)" } ?? "")
    }

    private var creditsPanelText: String {
        let credits = state.usage?.credits ?? state.usage?.rateLimit?.credits
        guard let credits else { return "—" }
        if credits.unlimited == true { return "∞" }
        if let balance = credits.displayBalance, !balance.isEmpty { return balance }
        return credits.hasCredits == false ? "0" : "—"
    }

    private var creditsSummaryText: String {
        let credits = state.usage?.credits ?? state.usage?.rateLimit?.credits
        let balance = credits?.displayBalance.flatMap { $0.isEmpty ? nil : $0 } ?? "Unavailable"
        let total = credits?.displayTotal.flatMap { $0.isEmpty ? nil : $0 } ?? "Unavailable"
        return "\(balance)/\(total)"
    }

    @objc private func togglePopover() {
        if popover.isShown { closePopover(); return }
        let event = NSApp.currentEvent.flatMap {
            $0.type == .leftMouseUp || $0.type == .leftMouseDown ? $0 : nil
        }
        if let host = popover.contentViewController?.view {
            host.layoutSubtreeIfNeeded()
            popover.contentSize = host.fittingSize
        }
        PanelPopover.show(popover, from: button, event: event)
        startMouseTracking()
    }

    private func closePopover() {
        popover.close()
        stopMouseTracking()
    }

    private func startMouseTracking() {
        guard localMouseMonitor == nil, globalMouseMonitor == nil else { return }
        let mouseEvents: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: mouseEvents) { [weak self] event in
            guard let self, self.popover.isShown else { return event }
            if self.isInsidePopover(event) { return event }
            if self.isInsideButton(event) {
                self.closePopover()
                return nil
            }
            self.closePopover()
            return event
        }
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: mouseEvents) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.popover.isShown else { return }
                self.closePopover()
            }
        }
    }

    private func stopMouseTracking() {
        if let localMouseMonitor { NSEvent.removeMonitor(localMouseMonitor) }
        if let globalMouseMonitor { NSEvent.removeMonitor(globalMouseMonitor) }
        localMouseMonitor = nil
        globalMouseMonitor = nil
    }

    private func isInsidePopover(_ event: NSEvent) -> Bool {
        if let popoverWindow = popover.contentViewController?.view.window,
           event.window === popoverWindow { return true }
        return false
    }

    private func isInsideButton(_ event: NSEvent) -> Bool {
        if let panelWindow = button.window, event.window === panelWindow {
            let point = button.convert(event.locationInWindow, from: nil)
            return button.bounds.contains(point)
        }
        return false
    }

    func popoverDidClose(_ notification: Notification) { stopMouseTracking() }

    @objc private func manualRefresh() { fetch() }
    func addMenuItems(to menu: NSMenu) {
        let item = menu.addItem(withTitle: "Refresh Codex Usage", action: #selector(manualRefresh), keyEquivalent: "")
        item.target = self
        menu.addItem(.separator())
    }

    static func makeSettings(configuration: PluginConfiguration) -> PluginSettingsContent {
        CodexUsageSettings(configuration: configuration)
    }
}

/// Draw the quota and credits rows inside one native button so the whole display remains clickable.
@MainActor
private final class CodexUsageButton: PanelMenuButton {
    var ringRemaining: Double?
    var primaryRemaining: Double?
    var weeklyRemaining: Double?
    var creditsText: String?
    var showsCredits = true
    var hasError = false

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if let ringRemaining {
            drawRing(remaining: ringRemaining)
            return
        }
        let rowHeight = min(18, bounds.height / (showsCredits ? 3 : 2))
        let font = NSFont.monospacedDigitSystemFont(ofSize: rowHeight < 15 ? 9 : 11, weight: .medium)
        let direction: CGFloat = isFlipped ? -1 : 1
        if showsCredits {
            drawRow("5h", remaining: primaryRemaining, centerY: bounds.midY + direction * rowHeight, font: font)
            drawRow("W", remaining: weeklyRemaining, centerY: bounds.midY, font: font)
            drawTextRow("C", text: creditsText ?? "—", centerY: bounds.midY - direction * rowHeight, font: font)
        } else {
            drawRow("5h", remaining: primaryRemaining, centerY: bounds.midY + direction * rowHeight / 2, font: font)
            drawRow("W", remaining: weeklyRemaining, centerY: bounds.midY - direction * rowHeight / 2, font: font)
        }
    }

    private func progressColor(_ remaining: Double) -> NSColor {
        hasError ? .systemOrange : remaining <= 10 ? .systemRed : .controlAccentColor
    }

    private func drawRing(remaining: Double) {
        let diameter = PanelMetrics.utilityIconSize(for: min(bounds.width, bounds.height))
        let center = NSPoint(x: bounds.midX, y: bounds.midY)
        let stroke = max(2, diameter * 0.08)
        let radius = (diameter - stroke) / 2
        let track = NSBezierPath(ovalIn: NSRect(x: center.x - radius, y: center.y - radius,
                                                width: radius * 2, height: radius * 2))
        track.lineWidth = stroke
        NSColor.labelColor.withAlphaComponent(0.13).setStroke()
        track.stroke()
        if remaining > 0 {
            let arc = NSBezierPath()
            let start: CGFloat = isFlipped ? -90 : 90
            arc.appendArc(withCenter: center, radius: radius, startAngle: start,
                          endAngle: start + (isFlipped ? 1 : -1) * 3.6 * remaining, clockwise: !isFlipped)
            arc.lineWidth = stroke
            arc.lineCapStyle = .round
            progressColor(remaining).setStroke()
            arc.stroke()
        }

        let text = "\(Int(remaining.rounded()))%" as NSString
        let font = NSFont.monospacedDigitSystemFont(ofSize: diameter * (text.length == 4 ? 0.255 : 0.315), weight: .semibold)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: hasError ? NSColor.systemOrange : NSColor.labelColor]
        let size = text.size(withAttributes: attributes)
        text.draw(at: NSPoint(x: center.x - size.width / 2, y: center.y - size.height / 2), withAttributes: attributes)
    }

    private func drawRow(_ title: String, remaining: Double?, centerY: CGFloat, font: NSFont) {
        let color: NSColor = hasError ? .systemOrange : .labelColor
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let textHeight = (title as NSString).size(withAttributes: attributes).height
        (title as NSString).draw(at: NSPoint(x: 5, y: centerY - textHeight / 2), withAttributes: attributes)
        let bar = NSRect(x: 26, y: centerY - 3, width: 54, height: 6)
        NSColor.labelColor.withAlphaComponent(0.13).setFill()
        NSBezierPath(roundedRect: bar, xRadius: 3, yRadius: 3).fill()
        if let remaining {
            progressColor(remaining).setFill()
            let fill = NSRect(x: bar.minX, y: bar.minY, width: bar.width * min(100, max(0, remaining)) / 100, height: bar.height)
            NSBezierPath(roundedRect: fill, xRadius: 3, yRadius: 3).fill()
        }
        let percent = remaining.map { "\(Int($0.rounded()))%" } ?? "—"
        let size = (percent as NSString).size(withAttributes: attributes)
        (percent as NSString).draw(at: NSPoint(x: bounds.width - 5 - size.width, y: centerY - textHeight / 2), withAttributes: attributes)
    }

    private func drawTextRow(_ title: String, text: String, centerY: CGFloat, font: NSFont) {
        let color: NSColor = hasError ? .systemOrange : .labelColor
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let titleHeight = (title as NSString).size(withAttributes: attributes).height
        (title as NSString).draw(at: NSPoint(x: 5, y: centerY - titleHeight / 2), withAttributes: attributes)
        let size = (text as NSString).size(withAttributes: attributes)
        (text as NSString).draw(at: NSPoint(x: bounds.width - 5 - size.width, y: centerY - size.height / 2), withAttributes: attributes)
    }
}

private struct CodexUsageDetails: View {
    @ObservedObject var state: CodexUsageState
    let refresh: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let weekly = state.usage?.proWeeklyWindow {
                if let primary = state.usage?.rateLimit?.primaryWindow, primary.limitWindowSeconds == 18000 {
                    quotaRow("5h", window: primary, weekly: false)
                }
                quotaRow("Weekly", window: weekly, weekly: true)
            } else {
                quotaRow("5h", window: state.usage?.rateLimit?.primaryWindow, weekly: false)
                quotaRow("Weekly", window: state.usage?.rateLimit?.secondaryWindow, weekly: true)
            }
            Divider()
            HStack {
                Text("Usage limit resets")
                Spacer()
                Text(state.usage?.rateLimitResetCredits?.availableCount.map { "\($0) available" } ?? "Unavailable")
                    .foregroundStyle(.secondary)
            }
            .font(.system(size: 12))
            HStack {
                Text("Credits")
                Spacer()
                Text(creditsSummaryText)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .font(.system(size: 12))
            if let error = state.error {
                Text((state.usage == nil ? "" : "Last successful data · ") + error)
                    .font(.system(size: 12)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button(action: refresh) {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .disabled(state.loading)
                if state.loading { ProgressView().controlSize(.small) }
            }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 20).padding(.vertical, 14).frame(width: 320)
    }

    private var creditsSummaryText: String {
        let credits = state.usage?.credits ?? state.usage?.rateLimit?.credits
        let balance = credits?.displayBalance.flatMap { $0.isEmpty ? nil : $0 } ?? "Unavailable"
        let total = credits?.displayTotal.flatMap { $0.isEmpty ? nil : $0 } ?? "Unavailable"
        return "\(balance)/\(total)"
    }

    private func quotaRow(_ title: String, window: CodexUsageResponse.Window?, weekly: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
            Spacer(minLength: 12)
            Text(window.map { "\(Int($0.remaining.rounded()))%" } ?? "—")
                .foregroundStyle(.secondary).monospacedDigit()
            Text(resetText(window, weekly: weekly))
                .foregroundStyle(.secondary).monospacedDigit()
        }
        .font(.system(size: 12))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(window.map { "\(Int($0.remaining.rounded())) percent remaining" } ?? "unavailable"), resets \(resetText(window, weekly: weekly))")
        .help("Remaining quota · Reset time")
    }

    private func resetText(_ window: CodexUsageResponse.Window?, weekly: Bool) -> String {
        guard let received = state.updatedAt, let reset = window?.resetDate(receivedAt: received) else { return "—" }
        let formatter = DateFormatter()
        formatter.locale = .current
        formatter.timeZone = .current
        formatter.dateFormat = weekly ? "M月d日" : "HH:mm"
        return formatter.string(from: reset)
    }
}

@MainActor
private final class CodexUsageSettings: PluginSettingsContent {
    private let path = NSTextField()
    private let showCredits = NSButton(checkboxWithTitle: "Show credits in Panel", target: nil, action: nil)
    init(configuration: PluginConfiguration) {
        super.init(sectionTitle: "Codex Usage", windowHeight: 480)
        showCredits.state = (configuration.codexShowsCredits ?? true) ? .on : .off
        showCredits.target = self
        showCredits.action = #selector(requestSave)
        path.stringValue = configuration.codexHomePath ?? ""
        path.placeholderString = "CODEX_HOME or ~/.codex"
        path.target = self
        path.action = #selector(requestSave)
        path.widthAnchor.constraint(equalToConstant: 250).isActive = true
        options = [showCredits,
                   SettingsUI.help("Show or hide credits beneath W in the two-bar layout. The Pro ring shows weekly quota only. Credits remain available in the usage popover."),
                   SettingsUI.row("Codex home", control: path),
                   SettingsUI.help("Optional directory containing auth.json. Press Return to apply. Otherwise uses Plank’s CODEX_HOME environment or ~/.codex. Apps launched from Finder may not inherit your shell environment."),
                   SettingsUI.help("Reads existing OAuth credentials before each request. Refreshes every 5 minutes, with backoff on errors. No Codex process is started. Sign in again through Codex if authentication expires.")]
    }
    override func save(to configuration: inout PluginConfiguration) {
        configuration.codexShowsCredits = showCredits.state == .on
        let value = path.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        configuration.codexHomePath = value.isEmpty ? nil : value
    }
}
