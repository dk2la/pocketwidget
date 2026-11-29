import AppKit
import ApplicationServices
import os

/// Reads the frontmost app through Accessibility for voice control. Each
/// snapshot walks the focused window (with its sheets and popovers), the
/// menu bar and any open menu, keeps what can be acted on, and records the
/// id → AXUIElement map in the shared registry for the performer.
@MainActor
final class AccessibilityScreenReader: ScreenReading {
    let registry: AXElementRegistry

    /// Wall-time budget for one walk.
    private static let walkBudget: TimeInterval = 1.5
    /// Chromium needs a moment to build its tree the first time it is asked.
    private static let chromiumWarmup: Duration = .milliseconds(500)
    private static let appCacheLifetime: TimeInterval = 5 * 60
    nonisolated private static let ownBundleID = Bundle.main.bundleIdentifier ?? ""

    private let log = Logger(subsystem: "com.dk2la.pocket", category: "voice")
    /// Apps already asked to expose their tree, by pid.
    private var preparedPIDs: Set<pid_t> = []
    private var appCache: (date: Date, apps: [LaunchableApp])?
    /// The folder scan in flight, off the main actor.
    private var appScan: Task<[LaunchableApp], Never>?

    init(registry: AXElementRegistry = AXElementRegistry()) {
        self.registry = registry
    }

    func snapshot() async -> ScreenSnapshot {
        let running = Self.runningAppNames()
        guard let app = Self.frontmostApp() else {
            registry.clear()
            return ScreenSnapshot(frontmostApp: nil, frontmostBundleID: nil, windowTitle: nil, elements: [], runningApps: running)
        }
        var snapshot = ScreenSnapshot(
            frontmostApp: app.localizedName,
            frontmostBundleID: app.bundleIdentifier,
            windowTitle: nil,
            elements: [],
            runningApps: running
        )
        guard AXIsProcessTrusted() else {
            registry.clear()
            return snapshot
        }

        let pid = app.processIdentifier
        let appElement = AXHandle(element: AXUIElementCreateApplication(pid))
        await prepareIfChromium(app, element: appElement.element)

        let screens = Self.screenFrames()
        let budget = Self.walkBudget
        let started = Date()
        // Off the main actor; Esc cancels the caller, which stops the walk.
        let walk = Task.detached(priority: .userInitiated) {
            AXTreeWalker.walk(app: appElement, screens: screens, budget: budget) { Task.isCancelled }
        }
        let result = await withTaskCancellationHandler {
            await walk.value
        } onCancel: {
            walk.cancel()
        }

        let ordered = ScreenElementRules.ordered(result.candidates.map(\.element))
        var handles: [Int: AXHandle] = [:]
        snapshot.elements = ordered.enumerated().map { index, element in
            handles[index] = result.candidates[element.id].handle
            var renumbered = element
            renumbered.id = index
            return renumbered
        }
        snapshot.windowTitle = result.windowTitle
        registry.replace(with: handles, pid: pid)
        let elapsed = Int(Date().timeIntervalSince(started) * 1000)
        log.debug("Snapshot: \(result.candidates.count) candidates, \(snapshot.elements.count) kept, \(elapsed) ms")
        return snapshot
    }

    /// Installed apps, cached for five minutes. The folder scan runs off the
    /// main actor; a stale list is served while a fresh one is scanned.
    func installedApps() async -> [LaunchableApp] {
        if let cache = appCache {
            if Date().timeIntervalSince(cache.date) >= Self.appCacheLifetime { warmInstalledApps() }
            return cache.apps
        }
        return await scan().value
    }

    /// Starts the scan ahead of the first command (switching voice control
    /// on, the first hotkey press) unless a fresh list is cached.
    func warmInstalledApps() {
        if let cache = appCache, Date().timeIntervalSince(cache.date) < Self.appCacheLifetime { return }
        _ = scan()
    }

    private func scan() -> Task<[LaunchableApp], Never> {
        if let appScan { return appScan }
        let task = Task.detached(priority: .utility) { Self.scanApplications() }
        appScan = task
        Task { [weak self] in
            let apps = await task.value
            self?.appCache = (Date(), apps)
            self?.appScan = nil
        }
        return task
    }

    // MARK: - Apps

    /// The frontmost app, skipping Pocket itself: when Pocket is in front
    /// (its capsule or Settings), the app behind it by window order.
    static func frontmostApp() -> NSRunningApplication? {
        if let front = NSWorkspace.shared.frontmostApplication, front.bundleIdentifier != ownBundleID {
            return front
        }
        // Front-to-back on-screen windows; owner pids need no screen-recording grant.
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        for window in windows {
            guard (window[kCGWindowLayer as String] as? Int) == 0,
                  let pid = window[kCGWindowOwnerPID as String] as? pid_t, pid != ownPID,
                  let app = NSRunningApplication(processIdentifier: pid),
                  app.activationPolicy == .regular, app.bundleIdentifier != ownBundleID
            else { continue }
            return app
        }
        return nil
    }

    static func runningAppNames() -> [String] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != ownBundleID }
            .compactMap(\.localizedName)
    }

    /// One level of the usual app folders, plus .app bundles one folder
    /// down (/Applications/Vendor/App.app). The first copy of a bundle id wins.
    nonisolated private static func scanApplications() -> [LaunchableApp] {
        let fileManager = FileManager.default
        let home = fileManager.homeDirectoryForCurrentUser
        let roots = [
            URL(fileURLWithPath: "/Applications"),
            URL(fileURLWithPath: "/Applications/Utilities"),
            URL(fileURLWithPath: "/System/Applications"),
            URL(fileURLWithPath: "/System/Applications/Utilities"),
            home.appendingPathComponent("Applications"),
        ]
        var apps: [LaunchableApp] = []
        var seenIDs: Set<String> = []
        var seenPaths: Set<String> = []

        func add(_ url: URL) {
            guard seenPaths.insert(url.standardizedFileURL.path).inserted else { return }
            let bundleID = Bundle(url: url)?.bundleIdentifier
            if let bundleID {
                guard bundleID != ownBundleID, seenIDs.insert(bundleID).inserted else { return }
            }
            var name = fileManager.displayName(atPath: url.path)
            if name.hasSuffix(".app") { name = String(name.dropLast(4)) }
            apps.append(LaunchableApp(name: name, bundleID: bundleID, url: url))
        }

        func contents(_ url: URL) -> [URL] {
            (try? fileManager.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        }

        for root in roots {
            for item in contents(root) {
                if item.pathExtension == "app" {
                    add(item)
                } else if (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                    for nested in contents(item) where nested.pathExtension == "app" {
                        add(nested)
                    }
                }
            }
        }
        return apps
    }

    // MARK: - Accessibility

    /// Chromium and Electron build their tree only on request. Asked once
    /// per process; the first time we wait a moment for the tree to appear.
    private func prepareIfChromium(_ app: NSRunningApplication, element: AXUIElement) async {
        let pid = app.processIdentifier
        guard !preparedPIDs.contains(pid) else { return }
        preparedPIDs.insert(pid)
        let frameworks = app.bundleURL.map { url in
            (try? FileManager.default.contentsOfDirectory(atPath: url.appendingPathComponent("Contents/Frameworks").path)) ?? []
        } ?? []
        guard ScreenElementRules.isChromiumLike(bundleID: app.bundleIdentifier, frameworkNames: frameworks) else { return }
        // AXEnhancedUserInterface also builds the tree but breaks the app's
        // window animations: only when AXManualAccessibility is not taken.
        if AXCall.set(element, "AXManualAccessibility", kCFBooleanTrue) {
            log.info("Asked a Chromium-based app for its tree (AXManualAccessibility)")
        } else {
            let enhanced = AXCall.set(element, "AXEnhancedUserInterface", kCFBooleanTrue)
            log.info("AXManualAccessibility not supported; AXEnhancedUserInterface: \(enhanced)")
        }
        try? await Task.sleep(for: Self.chromiumWarmup)
    }

    /// Every screen's frame in AX space (top-left origin of the primary screen).
    private static func screenFrames() -> [CGRect] {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return NSScreen.screens.map { ScreenElementRules.axFrame(cocoa: $0.frame, primaryHeight: primaryHeight) }
    }
}
