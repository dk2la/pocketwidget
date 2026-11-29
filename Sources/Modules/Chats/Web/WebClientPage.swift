import AppKit
import AVFoundation
import OSLog
import WebKit

/// One messenger's embedded web client: one WKWebView on its account's own
/// persistent data store, plus everything a browser window would do around
/// it — links, downloads, file pickers, permission requests. What differs
/// between messengers is in `WebClientProfile`.
///
/// The page is used as-is. Pocket reads only its title and what the
/// injected script reports (`WebClientBridge`), never its DOM.
@MainActor
final class WebClientPage: NSObject {
    enum LoadState: Equatable {
        case loading
        case loaded
        case failed(String)
    }

    let webView: WebClientWebView
    let profile: WebClientProfile

    var onTitleChange: ((String?) -> Void)?
    var onURLChange: ((URL?) -> Void)?
    var onNotification: ((WebClientBridge.Notification) -> Void)?
    var onBadge: ((Int) -> Void)?
    var onLoadState: ((LoadState) -> Void)?
    /// The user clicked or typed in the page.
    var onUserActivity: (() -> Void)? {
        get { webView.onUserActivity }
        set { webView.onUserActivity = newValue }
    }

    /// A second crash within this long is a loop, not a one-off.
    private static let crashLoopWindow: TimeInterval = 15

    private var titleObservation: NSKeyValueObservation?
    private var urlObservation: NSKeyValueObservation?
    private var microphoneObservation: NSKeyValueObservation?
    private var lastTermination: Date?
    private let messages: WeakScriptHandler
    private let log = Logger(subsystem: "com.dk2la.pocket", category: "chats.web")

    init(profile: WebClientProfile, dataStoreID: UUID) {
        let messages = WeakScriptHandler()
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = WKWebsiteDataStore(forIdentifier: dataStoreID)
        configuration.applicationNameForUserAgent = WebClientUserAgent.applicationName(for: profile)
        configuration.userContentController.addUserScript(WKUserScript(
            source: WebClientBridge.notificationScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true,
            in: .page
        ))
        configuration.userContentController.add(messages, contentWorld: .page, name: WebClientBridge.handlerName)

        let webView = WebClientWebView(frame: .zero, configuration: configuration)
        // Let the glass show through until the page paints, instead of a
        // white flash.
        webView.setValue(false, forKey: "drawsBackground")
        // The panel is dark glass; pages that follow the system appearance
        // (WhatsApp's and Telegram's "System" theme) get the panel's.
        webView.appearance = NSAppearance(named: .darkAqua)
        webView.allowsBackForwardNavigationGestures = false
        webView.allowsMagnification = false
        #if DEBUG
        webView.isInspectable = true
        #endif
        self.webView = webView
        self.profile = profile
        self.messages = messages
        super.init()

        messages.target = self
        webView.navigationDelegate = self
        webView.uiDelegate = self
        titleObservation = webView.observe(\.title, options: [.initial, .new]) { [weak self] webView, _ in
            Task { @MainActor in self?.onTitleChange?(webView.title) }
        }
        urlObservation = webView.observe(\.url, options: [.initial, .new]) { [weak self] webView, _ in
            Task { @MainActor in self?.onURLChange?(webView.url) }
        }
        // The page stops its track when a recording ends, and the state
        // goes back to `.none` by itself; logged so a microphone that stays
        // open can be told from one that closed.
        microphoneObservation = webView.observe(\.microphoneCaptureState) { [weak self] webView, _ in
            Task { @MainActor in
                self?.log.info("microphone capture state: \(webView.microphoneCaptureState.rawValue, privacy: .public)")
            }
        }
        // Off screen (the panel closed, another account or module shown):
        // no page keeps recording.
        webView.onLeftWindow = { [weak self] in self?.stopMicrophone() }
    }

    func load() {
        onLoadState?(.loading)
        webView.load(URLRequest(url: profile.startURL))
    }

    func reload() {
        if webView.url == nil {
            load()
        } else {
            onLoadState?(.loading)
            webView.reload()
        }
    }

    /// Frees the page: the web content process ends with the web view. The
    /// data store stays on disk, so the next `load()` is already signed in.
    func tearDown() {
        stopMicrophone()
        microphoneObservation?.invalidate()
        microphoneObservation = nil
        webView.onLeftWindow = nil
        titleObservation?.invalidate()
        titleObservation = nil
        urlObservation?.invalidate()
        urlObservation = nil
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        let controller = webView.configuration.userContentController
        controller.removeScriptMessageHandler(forName: WebClientBridge.handlerName, contentWorld: .page)
        controller.removeAllUserScripts()
        webView.removeFromSuperview()
        onTitleChange = nil
        onURLChange = nil
        onNotification = nil
        onBadge = nil
        onLoadState = nil
        onUserActivity = nil
    }

    /// Closes the microphone if the page still has it: the safety net for
    /// a page that never stops its own track. An input left open keeps
    /// Bluetooth headphones in their call profile and other audio flat.
    func stopMicrophone() {
        guard webView.microphoneCaptureState != .none else { return }
        log.info("stopping the page's microphone")
        webView.setMicrophoneCaptureState(.none)
    }

    /// Opens a link in the default browser — only what the system may open.
    private func openExternally(_ url: URL?) {
        guard let url, WebClientNavigation.decision(for: url, target: .newWindow, profile: profile) == .openInBrowser else { return }
        NSWorkspace.shared.open(url)
    }

    fileprivate func receive(_ body: Any) {
        if let notification = WebClientBridge.decode(body) {
            onNotification?(notification)
        } else if let count = WebClientBridge.decodeBadge(body) {
            onBadge?(count)
        }
    }

    /// A load that was cancelled by us (a link sent to the browser, a
    /// reload) is not a failure.
    private func report(_ error: Error) {
        let nsError = error as NSError
        let interrupted = nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled
        let frameLoadInterrupted = nsError.domain == "WebKitErrorDomain" && nsError.code == 102
        guard !interrupted, !frameLoadInterrupted else { return }
        log.error("page load failed: \(nsError.localizedDescription, privacy: .public)")
        onLoadState?(.failed(nsError.localizedDescription))
    }
}

/// WKUserContentController keeps its handlers alive; this one holds the page
/// weakly so a page that was never torn down can still go away.
@MainActor
private final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WebClientPage?

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.receive(message.body)
    }
}

/// The page's view. Key and mouse events are reported as user activity, and
/// the first click into an inactive panel reaches the page instead of
/// being spent on focusing the window.
final class WebClientWebView: WKWebView {
    var onUserActivity: (() -> Void)?
    /// The view was taken off screen.
    var onLeftWindow: (() -> Void)?

    /// A host hands the view to the next one by removing it first, so it
    /// is off screen only if it is still without a window a turn later.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window == nil else { return }
        Task { @MainActor [weak self] in
            guard let self, self.window == nil else { return }
            self.onLeftWindow?()
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        onUserActivity?()
        super.mouseDown(with: event)
    }

    override func keyDown(with event: NSEvent) {
        onUserActivity?()
        super.keyDown(with: event)
    }
}

// MARK: - Navigation

extension WebClientPage: WKNavigationDelegate {
    // The async forms on purpose: under Swift 6 the closure-based ones no
    // longer match the protocol's @Sendable handlers and silently stop
    // being witnesses.
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction
    ) async -> WKNavigationActionPolicy {
        if navigationAction.shouldPerformDownload { return .download }
        let target: WebClientNavigation.Target = switch navigationAction.targetFrame {
        case nil: .newWindow
        case let frame? where frame.isMainFrame: .mainFrame
        default: .subframe
        }
        switch WebClientNavigation.decision(for: navigationAction.request.url, target: target, profile: profile) {
        case .allow:
            return .allow
        case .openInBrowser:
            openExternally(navigationAction.request.url)
            return .cancel
        case .cancel:
            return .cancel
        }
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationResponse: WKNavigationResponse
    ) async -> WKNavigationResponsePolicy {
        guard navigationResponse.isForMainFrame else { return .allow }
        let disposition = (navigationResponse.response as? HTTPURLResponse)?
            .value(forHTTPHeaderField: "Content-Disposition")?
            .lowercased()
        let isAttachment = disposition?.hasPrefix("attachment") ?? false
        return isAttachment || !navigationResponse.canShowMIMEType ? .download : .allow
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        // The page is leaving for another document (or reloading).
        stopMicrophone()
        onLoadState?(.loading)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        onLoadState?(.loaded)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        report(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        report(error)
    }

    /// The page's process died (web clients are heavy, and the system
    /// reclaims memory): load it again, the session is in the data store. A page
    /// that dies again at once is reported as failed instead — the
    /// connection retries it later, so a crash cannot become a reload loop.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        log.error("web content process terminated")
        let now = Date()
        defer { lastTermination = now }
        if let last = lastTermination, now.timeIntervalSince(last) < Self.crashLoopWindow {
            onLoadState?(.failed(""))
        } else {
            load()
        }
    }
}

// MARK: - UI

extension WebClientPage: WKUIDelegate {
    /// `target=_blank` and `window.open`: the browser, never a second page.
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        openExternally(navigationAction.request.url)
        return nil
    }

    /// The attach button. The picker is Pocket's own window, so the panel
    /// yields to it like for the shelf's picker.
    func webView(
        _ webView: WKWebView,
        runOpenPanelWith parameters: WKOpenPanelParameters,
        initiatedByFrame frame: WKFrameInfo
    ) async -> [URL]? {
        await PanelHold.shared.yielding {
            let panel = NSOpenPanel()
            panel.canChooseFiles = true
            panel.canChooseDirectories = parameters.allowsDirectories
            panel.allowsMultipleSelection = parameters.allowsMultipleSelection
            // Pocket is an accessory app: without this the picker opens
            // behind whatever app is in front.
            NSApp.activate(ignoringOtherApps: true)
            return await panel.begin() == .OK ? panel.urls : nil
        }
    }

    /// Voice messages: the microphone for the messenger's own page on
    /// screen (`WebClientMicrophone`). Calls are out of scope: no camera.
    func webView(
        _ webView: WKWebView,
        decideMediaCapturePermissionsFor origin: WKSecurityOrigin,
        initiatedBy frame: WKFrameInfo,
        type: WKMediaCaptureType
    ) async -> WKPermissionDecision {
        let kind: WebClientMicrophone.Kind = switch type {
        case .microphone: .microphone
        case .camera: .camera
        default: .cameraAndMicrophone
        }
        let systemAccess: WebClientMicrophone.SystemAccess = switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: .authorized
        case .notDetermined: .notDetermined
        default: .denied
        }
        // Both the top-level page and the frame that asks (an embed
        // inside the messenger is not the messenger).
        let origins = [origin, frame.securityOrigin].map {
            WebClientMicrophone.Origin(scheme: $0.protocol, host: $0.host)
        }
        func decide(_ access: WebClientMicrophone.SystemAccess) -> WebClientMicrophone.Decision {
            let isOnScreen = webView.window?.isVisible == true
            let decisions = origins.map {
                WebClientMicrophone.decision(
                    kind: kind, origin: $0, profile: profile, isOnScreen: isOnScreen, systemAccess: access
                )
            }
            return decisions.allSatisfy { $0 == decisions[0] } ? decisions[0] : .deny
        }
        switch decide(systemAccess) {
        case .grant:
            return .grant
        case .deny:
            return .deny
        case .askSystem:
            // The page may have left the screen while the dialog was up.
            let granted = await Self.requestMicrophoneAccess()
            return decide(granted ? .authorized : .denied) == .grant ? .grant : .deny
        }
    }

    /// nonisolated: the TCC callback arrives on a background queue (see
    /// `SpeechCaptureService.requestPermissions`).
    nonisolated private static func requestMicrophoneAccess() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }
}

// MARK: - Downloads

extension WebClientPage: WKDownloadDelegate {
    func download(
        _ download: WKDownload,
        decideDestinationUsing response: URLResponse,
        suggestedFilename: String
    ) async -> URL? {
        let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads", isDirectory: true)
        return WebClientDownload.destination(suggestedFilename: suggestedFilename, in: folder) {
            FileManager.default.fileExists(atPath: $0.path)
        }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        log.error("download failed: \(error.localizedDescription, privacy: .public)")
    }
}
