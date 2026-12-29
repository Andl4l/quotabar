import Cocoa
import SwiftUI
import Combine

// MARK: - Store

final class QuotaStore: ObservableObject {
    @Published var sections: [ProviderSection] = []
    @Published var isLoading = false
    @Published var lastUpdated: Date?
    @Published var showingSettings = false

    @Published var barDisplayMode: BarDisplayMode {
        didSet {
            UserDefaults.standard.set(barDisplayMode.rawValue, forKey: "barDisplayMode")
            onBarUpdate?()
        }
    }
    @Published var refreshInterval: RefreshInterval {
        didSet {
            UserDefaults.standard.set(refreshInterval.rawValue, forKey: "refreshInterval")
            onScheduleUpdate?()
        }
    }
    @Published var lowQuotaAlerts: Bool {
        didSet {
            UserDefaults.standard.set(lowQuotaAlerts, forKey: "lowQuotaAlerts")
        }
    }
    @Published var launchAtLogin: Bool {
        didSet {
            updateLaunchAgent(enabled: launchAtLogin)
        }
    }
    @Published var keepAwake: Bool = false
    @Published var keepAwakeLidClosed: Bool = false
    @Published var sleepStatusError: String?

    // Editable settings buffers (synced with Keychain on save)
    @Published var openRouterKey: String = ""
    @Published var openAIKey: String = ""
    @Published var openAIBudget: String = "20"
    @Published var anthropicKey: String = ""
    @Published var anthropicBudget: String = "20"
    @Published var deepSeekKey: String = ""

    var onBarUpdate: (() -> Void)?
    var onLayoutUpdate: (() -> Void)?
    var onScheduleUpdate: (() -> Void)?

    private var caffeinateProcess: Process?
    private var lastFetchAttempt: Date?
    private var notifiedLowIds: Set<String> = []
    private let launchAgentURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/LaunchAgents/com.andl4l.quotabar.plist")

    // MARK: - Sleep Prevention

    func setKeepAwake(_ enabled: Bool) {
        sleepStatusError = nil
        if enabled {
            startCaffeinate()
            keepAwake = true
        } else {
            if keepAwakeLidClosed {
                // Best-effort restore system sleep before disabling keep-awake
                if !runPmsetDisableSleep(false) {
                    sleepStatusError = "Run: sudo pmset -a disablesleep 0"
                }
                keepAwakeLidClosed = false
            }
            stopCaffeinate()
            keepAwake = false
        }
        onLayoutUpdate?()
    }

    func setKeepAwakeLidClosed(_ enabled: Bool) {
        sleepStatusError = nil
        if !keepAwake && enabled {
            startCaffeinate()
            keepAwake = true
        }
        if runPmsetDisableSleep(enabled) {
            keepAwakeLidClosed = enabled
        } else {
            // User cancelled admin prompt or pmset failed — keep truthful state
            keepAwakeLidClosed = !enabled ? keepAwakeLidClosed : false
            if enabled {
                sleepStatusError = "Admin prompt cancelled"
            }
        }
        onLayoutUpdate?()
    }

    private func startCaffeinate() {
        stopCaffeinate()
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/caffeinate")
        let pid = ProcessInfo.processInfo.processIdentifier
        proc.arguments = ["-i", "-s", "-w", "\(pid)"]
        do {
            try proc.run()
            caffeinateProcess = proc
        } catch {
            sleepStatusError = "Failed to start caffeinate"
        }
    }

    private func stopCaffeinate() {
        if let proc = caffeinateProcess, proc.isRunning {
            proc.terminate()
        }
        caffeinateProcess = nil
    }

    private func runPmsetDisableSleep(_ disable: Bool) -> Bool {
        let val = disable ? "1" : "0"
        let script = "do shell script \"/usr/bin/pmset -a disablesleep \(val)\" with administrator privileges"
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", script]
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus == 0
        } catch {
            return false
        }
    }

    func cleanupSleepPrevention() {
        if keepAwakeLidClosed {
            _ = runPmsetDisableSleep(false)
            keepAwakeLidClosed = false
        }
        stopCaffeinate()
        keepAwake = false
    }

    init() {
        let modeRaw = UserDefaults.standard.string(forKey: "barDisplayMode") ?? BarDisplayMode.iconOnly.rawValue
        self.barDisplayMode = BarDisplayMode(rawValue: modeRaw) ?? .iconOnly

        let intRaw = UserDefaults.standard.object(forKey: "refreshInterval") as? Int ?? RefreshInterval.fiveMin.rawValue
        self.refreshInterval = RefreshInterval(rawValue: intRaw) ?? .fiveMin

        if UserDefaults.standard.object(forKey: "lowQuotaAlerts") == nil {
            self.lowQuotaAlerts = true
        } else {
            self.lowQuotaAlerts = UserDefaults.standard.bool(forKey: "lowQuotaAlerts")
        }

        self.launchAtLogin = FileManager.default.fileExists(atPath: launchAgentURL.path)
        loadProviderInputs()
    }

    private func loadProviderInputs() {
        openRouterKey = KeychainHelper.load(key: KeychainKeys.openRouter) ?? ""
        openAIKey = KeychainHelper.load(key: KeychainKeys.openAIAdmin) ?? ""
        anthropicKey = KeychainHelper.load(key: KeychainKeys.anthropicAdmin) ?? ""
        deepSeekKey = KeychainHelper.load(key: KeychainKeys.deepSeek) ?? ""

        let oaBudget = UserDefaults.standard.double(forKey: "openAIBudget")
        openAIBudget = oaBudget > 0 ? String(format: "%.0f", oaBudget) : "20"

        let anBudget = UserDefaults.standard.double(forKey: "anthropicBudget")
        anthropicBudget = anBudget > 0 ? String(format: "%.0f", anBudget) : "20"
    }

    func saveProviderSettingsAndRefresh() {
        KeychainHelper.save(key: KeychainKeys.openRouter, value: openRouterKey)
        KeychainHelper.save(key: KeychainKeys.openAIAdmin, value: openAIKey)
        KeychainHelper.save(key: KeychainKeys.anthropicAdmin, value: anthropicKey)
        KeychainHelper.save(key: KeychainKeys.deepSeek, value: deepSeekKey)

        let oaBudget = Double(openAIBudget.trimmingCharacters(in: .whitespaces)) ?? 20.0
        UserDefaults.standard.set(max(1.0, oaBudget), forKey: "openAIBudget")

        let anBudget = Double(anthropicBudget.trimmingCharacters(in: .whitespaces)) ?? 20.0
        UserDefaults.standard.set(max(1.0, anBudget), forKey: "anthropicBudget")

        showingSettings = false
        onLayoutUpdate?()
        refresh()
    }

    var primaryPercent: Int? {
        // Prefer Antigravity Gemini 5-Hour bucket if available
        if let agy = sections.first(where: { $0.id == "antigravity" }),
           let g5h = agy.metrics.first(where: { $0.id == "agy-gemini-5h" }),
           let pct = g5h.percent {
            return pct
        }
        return sections.flatMap { $0.metrics }.compactMap { $0.percent }.min()
    }

    func refreshIfStale(maxAge: TimeInterval = 30) {
        if isLoading { return }
        if let last = lastFetchAttempt, Date().timeIntervalSince(last) < maxAge {
            return
        }
        refresh()
    }

    func refresh() {
        guard !isLoading else { return }
        isLoading = true
        lastFetchAttempt = Date()

        let orKey = KeychainHelper.load(key: KeychainKeys.openRouter)
        let oaKey = KeychainHelper.load(key: KeychainKeys.openAIAdmin)
        let anKey = KeychainHelper.load(key: KeychainKeys.anthropicAdmin)
        let dsKey = KeychainHelper.load(key: KeychainKeys.deepSeek)
        let oaBudget = max(1.0, UserDefaults.standard.double(forKey: "openAIBudget") > 0 ? UserDefaults.standard.double(forKey: "openAIBudget") : 20.0)
        let anBudget = max(1.0, UserDefaults.standard.double(forKey: "anthropicBudget") > 0 ? UserDefaults.standard.double(forKey: "anthropicBudget") : 20.0)

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var results: [ProviderSection] = []
            let group = DispatchGroup()
            let lock = NSLock()

            func run(_ block: @escaping () -> ProviderSection) {
                group.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    let section = block()
                    lock.lock()
                    results.append(section)
                    lock.unlock()
                    group.leave()
                }
            }

            run { Providers.fetchAntigravity() }
            if let k = orKey { run { Providers.fetchOpenRouter(apiKey: k) } }
            if let k = oaKey { run { Providers.fetchOpenAI(adminKey: k, monthlyBudget: oaBudget) } }
            if let k = anKey { run { Providers.fetchAnthropic(adminKey: k, monthlyBudget: anBudget) } }
            if let k = dsKey { run { Providers.fetchDeepSeek(apiKey: k) } }

            group.wait()

            let order = ["antigravity", "openrouter", "openai", "anthropic", "deepseek"]
            results.sort { (order.firstIndex(of: $0.id) ?? 99) < (order.firstIndex(of: $1.id) ?? 99) }

            DispatchQueue.main.async {
                guard let self = self else { return }
                self.isLoading = false
                self.sections = results
                self.lastUpdated = Date()
                self.checkLowQuotaAlerts(results)
                self.onBarUpdate?()
                self.onLayoutUpdate?()
            }
        }
    }

    private func checkLowQuotaAlerts(_ sections: [ProviderSection]) {
        guard lowQuotaAlerts else { return }
        for section in sections {
            for metric in section.metrics {
                if let pct = metric.percent, pct < 20 {
                    if !notifiedLowIds.contains(metric.id) {
                        notifiedLowIds.insert(metric.id)
                        sendNotification(
                            title: "QuotaBar: Low Quota",
                            body: "\(section.name) — \(metric.label): \(metric.primaryValue) left"
                        )
                    }
                } else {
                    notifiedLowIds.remove(metric.id)
                }
            }
        }
    }

    private func sendNotification(title: String, body: String) {
        let escapedTitle = title.replacingOccurrences(of: "\"", with: "\\\"")
        let escapedBody = body.replacingOccurrences(of: "\"", with: "\\\"")
        let script = "display notification \"\(escapedBody)\" with title \"\(escapedTitle)\""
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", script]
        try? proc.run()
    }

    func openLoginInTerminal() {
        let cmd = "~/.local/bin/agy login"
        let ghosttyPath = "/Applications/Ghostty.app"
        if FileManager.default.fileExists(atPath: ghosttyPath) {
            let script = """
            tell application "Ghostty" to activate
            delay 0.3
            tell application "System Events" to keystroke "\(cmd)" & return
            """
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            proc.arguments = ["-e", script]
            if (try? proc.run()) != nil { return }
        }
        let appleScript = """
        tell application "Terminal"
            activate
            do script "\(cmd)"
        end tell
        """
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", appleScript]
        try? proc.run()
    }

    private func updateLaunchAgent(enabled: Bool) {
        let fm = FileManager.default
        if !enabled {
            try? fm.removeItem(at: launchAgentURL)
            return
        }
        let appExec = "/Applications/QuotaBar.app/Contents/MacOS/QuotaBar"
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
          <key>Label</key>
          <string>com.andl4l.quotabar</string>
          <key>ProgramArguments</key>
          <array>
            <string>\(appExec)</string>
          </array>
          <key>RunAtLoad</key>
          <true/>
          <key>KeepAlive</key>
          <false/>
        </dict>
        </plist>
        """
        try? fm.createDirectory(at: launchAgentURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? plist.write(to: launchAgentURL, atomically: true, encoding: .utf8)
    }
}

// MARK: - Formatting

private func barColor(for percent: Int) -> Color {
    if percent >= 50 { return Color(nsColor: .systemGreen) }
    if percent >= 20 { return Color(nsColor: .systemOrange) }
    return Color(nsColor: .systemRed)
}

private func formatUpdated(_ date: Date?) -> String {
    guard let date = date else { return "—" }
    let fmt = DateFormatter()
    fmt.dateFormat = "HH:mm"
    return fmt.string(from: date)
}

// MARK: - Floating Panel

final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

// MARK: - SwiftUI Views

struct QuotaPanelView: View {
    @ObservedObject var store: QuotaStore

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Header
            HStack(alignment: .center, spacing: 7) {
                Image(systemName: store.showingSettings ? "slider.horizontal.3" : "gauge.with.dots.needle.67percent")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.accentColor)
                Text(store.showingSettings ? "Settings" : "QuotaBar")
                    .font(.system(size: 13.5, weight: .semibold))
                Spacer()
                if !store.showingSettings {
                    Text(formatUpdated(store.lastUpdated))
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundColor(.secondary)
                    Button(action: { store.refresh() }) {
                        Group {
                            if store.isLoading {
                                ProgressView().controlSize(.small).scaleEffect(0.68)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 11.5, weight: .medium))
                            }
                        }
                        .frame(width: 20, height: 20)
                    }
                    .buttonStyle(.borderless)
                    .help("Refresh all providers")
                    .disabled(store.isLoading)
                }
                Button(action: {
                    store.showingSettings.toggle()
                    store.onLayoutUpdate?()
                }) {
                    Image(systemName: store.showingSettings ? "xmark.circle.fill" : "gearshape")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(store.showingSettings ? .secondary : .primary)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.borderless)
                .help(store.showingSettings ? "Back to quotas" : "Settings & API keys")
            }

            Divider()

            if store.showingSettings {
                settingsBody
            } else {
                quotasBody
            }
        }
        .padding(14)
        .frame(width: 288)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var quotasBody: some View {
        if store.sections.isEmpty {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Loading quotas…")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
            }
            .padding(.vertical, 8)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(store.sections) { section in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 5) {
                            Image(systemName: section.symbol)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(.secondary)
                            Text(section.name)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundColor(.secondary)
                                .textCase(.uppercase)
                        }

                        if section.needsLogin {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(section.error ?? "Sign-in required.")
                                    .font(.system(size: 11.5))
                                    .foregroundColor(.secondary)
                                HStack(spacing: 8) {
                                    Button("Sign in via Terminal") { store.openLoginInTerminal() }
                                        .controlSize(.small)
                                    Button("Check again") { store.refresh() }
                                        .controlSize(.small)
                                }
                            }
                        } else if let err = section.error, section.metrics.isEmpty {
                            Text(err)
                                .font(.system(size: 11))
                                .foregroundColor(.red)
                        } else {
                            ForEach(section.metrics) { metric in
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                                        Text(metric.label)
                                            .font(.system(size: 12, weight: .medium))
                                            .lineLimit(1)
                                        Spacer()
                                        Text(metric.primaryValue)
                                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                                            .foregroundColor(metric.isWarning ? Color(nsColor: .systemRed) : .primary)
                                            .lineLimit(1)
                                    }

                                    if let frac = metric.fraction, let pct = metric.percent {
                                        GeometryReader { geo in
                                            ZStack(alignment: .leading) {
                                                Capsule()
                                                    .fill(Color.primary.opacity(0.10))
                                                Capsule()
                                                    .fill(barColor(for: pct))
                                                    .frame(width: max(3, geo.size.width * CGFloat(max(0, min(1, frac)))))
                                            }
                                        }
                                        .frame(height: 5)
                                    }

                                    HStack {
                                        Spacer()
                                        Text(metric.subtitle)
                                            .font(.system(size: 10.5))
                                            .foregroundColor(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        Divider()

        // Sleep prevention controls (off by default — zero impact when disabled)
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                Image(systemName: store.keepAwake ? "cup.and.saucer.fill" : "cup.and.saucer")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(store.keepAwake ? Color(nsColor: .systemOrange) : .secondary)
                    .frame(width: 14)
                Text("Keep Mac awake")
                    .font(.system(size: 12, weight: .medium))
                Spacer()
                Toggle("", isOn: Binding(
                    get: { store.keepAwake },
                    set: { store.setKeepAwake($0) }
                ))
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
            }

            if store.keepAwake {
                VStack(alignment: .leading, spacing: 2) {
                    Toggle("Stay awake with lid closed", isOn: Binding(
                        get: { store.keepAwakeLidClosed },
                        set: { store.setKeepAwakeLidClosed($0) }
                    ))
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
                    .font(.system(size: 11))
                    .help("Requires admin password (pmset disablesleep 1). Turn off before putting your Mac in a bag.")

                    Text("Admin password · turn off before bagging Mac")
                        .font(.system(size: 9.5))
                        .foregroundColor(.secondary)
                        .padding(.leading, 18)
                }
                .padding(.top, 1)
            }

            if let err = store.sleepStatusError {
                Text(err)
                    .font(.system(size: 10))
                    .foregroundColor(Color(nsColor: .systemOrange))
            }
        }

        Divider()

        HStack(spacing: 8) {
            Button(action: {
                store.showingSettings = true
                store.onLayoutUpdate?()
            }) {
                HStack(spacing: 4) {
                    Image(systemName: "plus.circle")
                        .font(.system(size: 11))
                    Text("Add API keys")
                        .font(.system(size: 11.5))
                }
                .foregroundColor(.secondary)
            }
            .buttonStyle(.borderless)
            Spacer()
            Button("Quit") {
                NSApp.terminate(nil)
            }
            .buttonStyle(.borderless)
            .font(.system(size: 11.5))
            .foregroundColor(.secondary)
        }
    }

    private var settingsBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Bar display mode
            VStack(alignment: .leading, spacing: 4) {
                Text("Menu Bar Display")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(.secondary)
                    .textCase(.uppercase)
                Picker("", selection: $store.barDisplayMode) {
                    ForEach(BarDisplayMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            // Refresh interval
            HStack {
                Text("Auto-refresh")
                    .font(.system(size: 12))
                Spacer()
                Picker("", selection: $store.refreshInterval) {
                    ForEach(RefreshInterval.allCases) { iv in
                        Text(iv.title).tag(iv)
                    }
                }
                .labelsHidden()
                .frame(width: 78)
            }

            Toggle("Low-quota alerts (< 20%)", isOn: $store.lowQuotaAlerts)
                .toggleStyle(.checkbox)
                .font(.system(size: 12))
            Toggle("Launch at login", isOn: $store.launchAtLogin)
                .toggleStyle(.checkbox)
                .font(.system(size: 12))

            Divider()

            VStack(alignment: .leading, spacing: 7) {
                Text("AI Providers (stored in Keychain)")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(.secondary)
                    .textCase(.uppercase)

                providerKeyField(title: "OpenRouter Key", placeholder: "sk-or-v1-…", text: $store.openRouterKey)

                HStack(spacing: 6) {
                    providerKeyField(title: "OpenAI Admin Key", placeholder: "sk-admin-…", text: $store.openAIKey)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Budget $")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                        TextField("20", text: $store.openAIBudget)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5).monospacedDigit())
                            .frame(width: 52)
                    }
                }

                HStack(spacing: 6) {
                    providerKeyField(title: "Anthropic Admin Key", placeholder: "sk-ant-admin-…", text: $store.anthropicKey)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Budget $")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                        TextField("20", text: $store.anthropicBudget)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5).monospacedDigit())
                            .frame(width: 52)
                    }
                }

                providerKeyField(title: "DeepSeek Key", placeholder: "sk-…", text: $store.deepSeekKey)
            }

            HStack {
                Button("Cancel") {
                    store.showingSettings = false
                    store.onLayoutUpdate?()
                }
                .controlSize(.small)
                Spacer()
                Button("Save & Refresh") {
                    store.saveProviderSettingsAndRefresh()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .padding(.top, 4)
        }
    }

    private func providerKeyField(title: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 10))
                .foregroundColor(.secondary)
            SecureField(placeholder, text: text)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11.5))
        }
    }
}

// MARK: - AppDelegate

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var panel: FloatingPanel!
    private var hostingController: NSHostingController<QuotaPanelView>!
    private var visualEffectView: NSVisualEffectView!
    private let store = QuotaStore()
    private var timer: Timer?
    private var globalClickMonitor: Any?
    private var localKeyMonitor: Any?
    private var borderObserver: NSKeyValueObservation?

    private let panelWidth: CGFloat = 288
    private let topGap: CGFloat = 6

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.action = #selector(togglePanel(_:))
            button.target = self
            button.imagePosition = .imageLeading
        }

        setupPanel()

        store.onBarUpdate = { [weak self] in self?.updateStatusButton() }
        store.onLayoutUpdate = { [weak self] in
            guard let self = self, self.panel.isVisible else { return }
            DispatchQueue.main.async { self.repositionPanel() }
        }
        store.onScheduleUpdate = { [weak self] in self?.rescheduleTimer() }

        updateStatusButton()
        rescheduleTimer()
        store.refresh()
    }

    private func rescheduleTimer() {
        timer?.invalidate()
        timer = nil
        let seconds = TimeInterval(store.refreshInterval.rawValue)
        guard seconds > 0 else { return }
        timer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: true) { [weak self] _ in
            self?.store.refresh()
        }
    }

    private func setupPanel() {
        panel = FloatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: panelWidth, height: 220),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isMovableByWindowBackground = false

        visualEffectView = NSVisualEffectView()
        visualEffectView.material = .popover
        visualEffectView.blendingMode = .behindWindow
        visualEffectView.state = .active
        visualEffectView.wantsLayer = true
        visualEffectView.layer?.cornerRadius = 12
        visualEffectView.layer?.masksToBounds = true
        visualEffectView.layer?.borderWidth = 0.5
        visualEffectView.layer?.borderColor = NSColor.separatorColor.cgColor

        hostingController = NSHostingController(rootView: QuotaPanelView(store: store))
        hostingController.view.translatesAutoresizingMaskIntoConstraints = false
        visualEffectView.addSubview(hostingController.view)

        NSLayoutConstraint.activate([
            hostingController.view.topAnchor.constraint(equalTo: visualEffectView.topAnchor),
            hostingController.view.leadingAnchor.constraint(equalTo: visualEffectView.leadingAnchor),
            hostingController.view.trailingAnchor.constraint(equalTo: visualEffectView.trailingAnchor),
            hostingController.view.bottomAnchor.constraint(equalTo: visualEffectView.bottomAnchor),
        ])

        panel.contentView = visualEffectView

        borderObserver = NSApp.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async {
                self?.visualEffectView.layer?.borderColor = NSColor.separatorColor.cgColor
            }
        }
    }

    private func repositionPanel() {
        guard let button = statusItem.button,
              let btnWindow = button.window else { return }

        hostingController.view.layoutSubtreeIfNeeded()
        let fitted = hostingController.view.fittingSize
        let height = max(fitted.height, 120)

        let btnRectInWindow = button.convert(button.bounds, to: nil)
        let btnRectOnScreen = btnWindow.convertToScreen(btnRectInWindow)

        let screen = btnWindow.screen ?? NSScreen.main
        let visibleFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let topY = min(btnRectOnScreen.minY, visibleFrame.maxY) - topGap
        let originY = topY - height

        var originX = btnRectOnScreen.midX - panelWidth / 2
        let minX = visibleFrame.minX + 8
        let maxX = visibleFrame.maxX - panelWidth - 8
        originX = max(minX, min(originX, maxX))

        panel.setFrame(NSRect(x: originX, y: originY, width: panelWidth, height: height), display: true)
    }

    private func showPanel() {
        store.refreshIfStale(maxAge: 30)
        repositionPanel()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        installDismissMonitors()
    }

    private func hidePanel() {
        panel.orderOut(nil)
        removeDismissMonitors()
    }

    private func installDismissMonitors() {
        removeDismissMonitors()
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self = self, self.panel.isVisible else { return }
            let mouse = NSEvent.mouseLocation
            if self.panel.frame.contains(mouse) { return }
            if let button = self.statusItem.button, let btnWin = button.window {
                let btnScreen = btnWin.convertToScreen(button.convert(button.bounds, to: nil))
                if btnScreen.contains(mouse) { return }
            }
            self.hidePanel()
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 {
                self?.hidePanel()
                return nil
            }
            return event
        }
    }

    private func removeDismissMonitors() {
        if let m = globalClickMonitor {
            NSEvent.removeMonitor(m)
            globalClickMonitor = nil
        }
        if let m = localKeyMonitor {
            NSEvent.removeMonitor(m)
            localKeyMonitor = nil
        }
    }

    private func updateStatusButton() {
        guard let button = statusItem.button else { return }
        let pct = store.primaryPercent
        let symbolName: String
        if let p = pct {
            if p >= 70 { symbolName = "gauge.with.dots.needle.67percent" }
            else if p >= 35 { symbolName = "gauge.with.dots.needle.33percent" }
            else { symbolName = "gauge.with.dots.needle.0percent" }
        } else {
            symbolName = "gauge.with.dots.needle.50percent"
        }

        let cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
        let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: "QuotaBar")?
            .withSymbolConfiguration(cfg)
        img?.isTemplate = true

        let font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        switch store.barDisplayMode {
        case .iconOnly:
            button.image = img
            button.title = ""
        case .iconAndPercent:
            button.image = img
            button.attributedTitle = NSAttributedString(
                string: pct.map { " \($0)%" } ?? "",
                attributes: [.font: font]
            )
        case .percentOnly:
            button.image = pct == nil ? img : nil
            button.attributedTitle = NSAttributedString(
                string: pct.map { "\($0)%" } ?? "",
                attributes: [.font: font]
            )
        }

        button.toolTip = pct.map { "QuotaBar — \($0)% left" } ?? "QuotaBar"
    }

    @objc private func togglePanel(_ sender: AnyObject?) {
        if panel.isVisible {
            hidePanel()
        } else {
            showPanel()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        store.cleanupSleepPrevention()
        removeDismissMonitors()
        borderObserver?.invalidate()
        timer?.invalidate()
    }
}
