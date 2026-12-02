import SwiftUI
import Combine
import SceneKit
import OnyxCore
import OnyxUI

// MARK: - Window Finder

/// Invisible NSView that captures a reference to the hosting NSWindow.
private class WindowFinder: NSView {
    var onWindow: ((NSWindow) -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window = window {
            onWindow?(window)
        }
    }
}

private struct WindowFinderView: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void

    func makeNSView(context: Context) -> WindowFinder {
        let view = WindowFinder()
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ nsView: WindowFinder, context: Context) {}
}

public struct ContentView: View {
    @StateObject private var appState = AppState()
    @State private var showStartupAnimation = true
    @State private var hostWindow: NSWindow?

    public init() {}

    /// True overlays that dim/block the terminal (not right panels)
    private var hasOverlay: Bool {
        appState.showSetup || appState.showSettings
            || appState.showCommandPalette || appState.showSessionManager
            || appState.showHelp || appState.showWalkthrough || appState.showWhatsNew
    }

    /// Show the tour once, after the first session is actually up.
    ///
    /// Deliberately not at launch: a tour over a blank window, before a
    /// terminal exists, is describing something the user can't see yet.
    /// It also only runs in the key window — four windows opening four
    /// tours would be its own bad first impression.
    ///
    /// Someone who has had the tour gets What's New instead, once, when an
    /// update brought something they haven't been told about. A new user
    /// gets only the tour: a list of what changed in a release they never
    /// had is noise, so everything that exists counts as announced.
    private func offerWalkthroughOnFirstLaunch() {
        guard hostWindow?.isKeyWindow == true, !appState.showSetup,
              !appState.showWalkthrough, !appState.showWhatsNew else { return }
        if appState.appearance.hasSeenWalkthrough {
            _ = withAnimation(.easeOut(duration: 0.3)) {
                appState.openWhatsNew(evenIfNothingNew: false)
            }
            return
        }
        FeatureTipStore.shared.markAllAnnounced()
        withAnimation(.easeOut(duration: 0.3)) {
            appState.showWalkthrough = true
        }
    }

    @ViewBuilder
    private func rightPanelView(for panel: RightPanel) -> some View {
        switch panel {
        case .notes:
            NotesView(appState: appState)
        case .fileBrowser:
            FileBrowserView(appState: appState)
        case .artifacts:
            ArtifactView(appState: appState)
        }
    }

    /// The right panel's share of the window. Each window remembers its
    /// own across launches (`PanelSplit`); loaded once the window has its
    /// index.
    @State private var rightPanelFraction = CGFloat(PanelSplit.defaultFraction)

    private func saveRightPanelFraction() {
        PanelSplit.save(Double(rightPanelFraction), window: appState.windowIndex)
        FeatureTipStore.shared.used("panel.divider")
    }

    public var body: some View {
        VStack(spacing: 0) {
            ZStack {
                // Dark tint — opacity driven by settings, desktop shows
                // through. Suppressed while the monitor overlay is up: the
                // monitor draws its own (lower) tint, and stacking both
                // would make the overlay darker than the terminal instead
                // of more transparent.
                Color(nsColor: NSColor(white: 0.04, alpha: 1.0))
                    .opacity(appState.showMonitor || appState.compactMode ? 0 : appState.appearance.windowOpacity)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)

                // Split layout: terminal left, panel right
                GeometryReader { geo in
                    HStack(spacing: 0) {
                        ZStack {
                            SessionContentView(
                                appState: appState,
                                browserManager: appState.browserManager,
                                hasOverlay: hasOverlay,
                                monitorActive: appState.showMonitor || appState.compactMode
                            )

                            // Terminal text mode — selectable text overlay
                            if appState.showTerminalText && !appState.compactMode {
                                TerminalTextOverlay(appState: appState)
                                    .transition(.opacity)
                            }

                            // Monitor overlay. The terminal beneath is fully
                            // hidden (see SessionContentView.monitorActive) so
                            // it can never show through — a privacy shield in
                            // both windowed and fullscreen. The overlay draws
                            // its own opacity-driven tint, no vibrancy needed.
                            //
                            // Not under the compact window: it would draw its
                            // charts and clock behind the side panel, which
                            // made both illegible. Leaving compact brings it
                            // back, since `showMonitor` is untouched.
                            if appState.showMonitor && !appState.compactMode {
                                MonitorView(appState: appState)
                                    .transition(.opacity)
                            }

                            // The compact window (⇧⌘D) — the side panel and
                            // nothing else of this window's, apart from
                            // Claude's permission banners below.
                            if appState.compactMode {
                                CompactWindowView(appState: appState)
                                    .transition(.opacity)
                            }

                            // Connection error overlay (only for active session's host)
                            if appState.activeSessionHasError && !appState.compactMode {
                                ConnectionErrorOverlay(appState: appState)
                            }

                            // Reconnecting indicator (only for active session's host)
                            if appState.isActiveSessionReconnecting && !appState.activeSessionHasError
                                && !appState.compactMode {
                                ReconnectingOverlay(accentColor: appState.accentColor)
                            }

                            // Hooks setup status toast
                            if let status = appState.hooksSetupStatus {
                                VStack {
                                    Spacer()
                                    Text(status)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundColor(.white.opacity(0.8))
                                        .padding(.horizontal, 16)
                                        .padding(.vertical, 8)
                                        .background(Color.black.opacity(0.8))
                                        .cornerRadius(6)
                                        .padding(.bottom, 40)
                                }
                                .transition(.opacity)
                                .allowsHitTesting(false)
                            }

                            // Pending Claude permission requests — floating
                            // banner so the user sees them regardless of
                            // which overlay (or none) is active.
                            if !appState.claudeSessions.pendingPermissions.isEmpty {
                                VStack(spacing: 6) {
                                    ForEach(appState.claudeSessions.pendingPermissions) { request in
                                        ClaudePermissionBanner(
                                            request: request,
                                            accentColor: appState.accentColor,
                                            onAllow: { appState.claudeSessions.approvePermission(request.id) },
                                            onDeny: { appState.claudeSessions.denyPermission(request.id) }
                                        )
                                    }
                                    Spacer()
                                }
                                .padding(.top, 12)
                                .padding(.horizontal, 24)
                                .transition(.move(edge: .top).combined(with: .opacity))
                                .zIndex(50)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .modifier(FocusOutline(active: appState.focusedComponent == .terminal, show: appState.showFocusOutline))

                        // RIGHT: Side panel with draggable divider
                        if !appState.compactMode, let panel = appState.activeRightPanel {
                            PanelDivider(accent: appState.accentColor,
                                         containerWidth: geo.size.width,
                                         containerMinX: geo.frame(in: .global).minX,
                                         fraction: $rightPanelFraction,
                                         onCommit: saveRightPanelFraction)
                                .zIndex(10)

                            rightPanelView(for: panel)
                                .frame(width: geo.size.width * rightPanelFraction)
                                .transition(.move(edge: .trailing).combined(with: .opacity))
                                .modifier(FocusOutline(active: appState.focusedComponent == .rightPanel, show: appState.showFocusOutline))
                        }
                    }
                }

                // Full-window overlays on top of everything

                // Session manager slides from left
                if appState.showSessionManager {
                    SessionManagerView(appState: appState)
                        .modifier(FocusOutline(active: appState.focusedComponent == .sessionManager, show: appState.showFocusOutline))
                        .transition(.asymmetric(
                            insertion: .move(edge: .leading).combined(with: .opacity),
                            removal: .move(edge: .leading).combined(with: .opacity)
                        ))
                }

                // Full-screen file preview (Space when viewing a file)
                if appState.showFilePreview, let content = appState.fileBrowserManager.fileContent {
                    FilePreviewOverlay(
                        fileName: appState.fileBrowserManager.viewingFileName ?? "file",
                        content: content,
                        accentColor: appState.accentColor,
                        onClose: { appState.showFilePreview = false }
                    )
                    .transition(.opacity)
                    .zIndex(60)
                }

                // Full-window file editor (Edit, from a file in the browser)
                if appState.showFileEditor {
                    FileEditorOverlay(appState: appState, editor: appState.fileEditor)
                        .transition(.opacity)
                        .zIndex(61)
                }

                // Full-window file browser (Cmd+Shift+O)
                if appState.showFullFileBrowser {
                    FullFileBrowserView(appState: appState)
                        .modifier(FocusOutline(active: appState.focusedComponent == .rightPanel, show: appState.showFocusOutline))
                        .transition(.opacity)
                }

                // Setup screen
                if appState.showSetup {
                    SetupView(appState: appState)
                        .transition(.opacity)
                }

                // Settings
                if appState.showSettings {
                    SettingsView(appState: appState)
                        .modifier(FocusOutline(active: appState.focusedComponent == .settings, show: appState.showFocusOutline))
                        .transition(.opacity.combined(with: .scale(scale: 0.95)))
                }

                // Window rename dialog
                if appState.showWindowRename {
                    WindowRenameView(appState: appState)
                        .transition(.opacity.combined(with: .scale(scale: 0.95)))
                }

                // Session note editor (Cmd+;)
                if appState.showSessionNoteEditor {
                    SessionNoteEditor(appState: appState)
                        .transition(.opacity.combined(with: .scale(scale: 0.95)))
                }

                // Command palette
                if appState.showCommandPalette {
                    CommandPaletteView(appState: appState)
                        .modifier(FocusOutline(active: appState.focusedComponent == .commandPalette, show: appState.showFocusOutline))
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                // Help / keyboard-shortcut reference (Cmd+/)
                if appState.showHelp {
                    HelpOverlay(appState: appState)
                        .transition(.opacity.combined(with: .scale(scale: 0.97)))
                }

                // Shown once after an MCP install succeeds.
                if let hint = MCPInstaller.shared.multiUserHint {
                    MCPMultiUserSheet(hint: hint, appState: appState) {
                        MCPInstaller.shared.multiUserHint = nil
                    }
                    .transition(.opacity)
                    .zIndex(60)
                }

                // Guided tour — above help, since it's what a first-time
                // user is looking at before they know help exists.
                if appState.showWalkthrough {
                    WalkthroughOverlay(appState: appState)
                        .transition(.opacity.combined(with: .scale(scale: 0.97)))
                }
                if appState.showWhatsNew {
                    WhatsNewOverlay(appState: appState)
                        .transition(.opacity.combined(with: .scale(scale: 0.97)))
                }
            }

            // Favorites bar — outside terminal area at the bottom
            if !appState.showSetup && !showStartupAnimation && !appState.compactMode {
                FavoritesBar(appState: appState)
            }
        }
        .overlay {
            if showStartupAnimation {
                StartupOverlay(accentHex: appState.effectiveAccentHex,
                               statusText: appState.startupStatus,
                               opacity: appState.appearance.windowOpacity)
                    .transition(.opacity)
                    .zIndex(999)
            }
        }
        .modifier(ContentViewAnimations(appState: appState))
        .background(WindowFinderView { window in
            hostWindow = window
            // Style every window as it appears, not just the ones present
            // at launch. New windows (Cmd+N) come from WindowGroup and
            // would otherwise stay opaque — no desktop bleed, no overlay
            // transparency. styleWindow is idempotent so re-running it on
            // the original windows is harmless.
            AppDelegate.styleWindow(window)
        })
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // The window's minimum size, by shape: the full layout needs room
        // for a terminal; the compact one is a column.
        .frame(minWidth: appState.compactMode ? WindowModeFrames.compactMinSize.width : 600,
               minHeight: appState.compactMode ? WindowModeFrames.compactMinSize.height : 400)
        .onAppear {
            appState.loadConfig()
            rightPanelFraction = CGFloat(PanelSplit.load(window: appState.windowIndex))
        }
        .onChange(of: appState.activeSession) { _, session in
            // Dismiss startup animation once a session is connected
            if session != nil && showStartupAnimation {
                // Give it a moment so the terminal view initializes
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    withAnimation(.easeOut(duration: 0.6)) {
                        showStartupAnimation = false
                    }
                    offerWalkthroughOnFirstLaunch()
                }
            }
        }
        .onChange(of: appState.configLoaded) { _, loaded in
            // If config loaded but no SSH needed (setup screen), dismiss animation
            if loaded && appState.showSetup {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                    withAnimation(.easeOut(duration: 0.6)) {
                        showStartupAnimation = false
                    }
                }
            }
            // Safety timeout: dismiss after 15s no matter what
            if loaded {
                DispatchQueue.main.asyncAfter(deadline: .now() + 15) {
                    if showStartupAnimation {
                        withAnimation(.easeOut(duration: 0.6)) {
                            showStartupAnimation = false
                        }
                    }
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .cyclePanelSize)) { _ in
            guard hostWindow?.isKeyWindow == true else { return }
            guard appState.activeRightPanel != nil else { return }
            let next = CGFloat(PanelSplit.nextPreset(after: Double(rightPanelFraction)))
            withAnimation(.easeInOut(duration: 0.2)) {
                rightPanelFraction = next
            }
            saveRightPanelFraction()
        }
        .modifier(ContentViewNotifications(appState: appState, updateWindowTitle: updateWindowTitle, hostWindow: hostWindow))
        .modifier(ContentViewCompactNotifications(appState: appState, hostWindow: hostWindow))
        .onChange(of: hostWindow) { _, window in
            if let window = window {
                ShortcutManager.register(window: window, appState: appState)
                if appState.compactMode { CompactWindow.restore(window, windowIndex: appState.windowIndex) }
            }
        }
        .onChange(of: appState.compactMode) { _, compact in
            if compact { FeatureTipStore.shared.used("window.compact") }
            guard let window = hostWindow else { return }
            CompactWindow.apply(compact: compact, to: window, windowIndex: appState.windowIndex,
                                compactWidth: CompactWindowView.width(
                                    fontScale: appState.appearance.uiFontSize / 12.0))
        }
        // Each shape remembers where the user last left it — moved or
        // resized by hand, not only when the shape is switched.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEndLiveResizeNotification)) { note in
            rememberFrame(of: note.object as? NSWindow)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didMoveNotification)) { note in
            rememberFrame(of: note.object as? NSWindow)
        }
        .onDisappear {
            if let window = hostWindow {
                ShortcutManager.unregister(window: window)
            }
        }
    }

    private func rememberFrame(of window: NSWindow?) {
        guard let window, window === hostWindow, !window.styleMask.contains(.fullScreen) else { return }
        WindowModeFrames.save(window.frame, as: appState.compactMode ? .compact : .full,
                              window: appState.windowIndex)
    }

    private func updateWindowTitle() {
        DispatchQueue.main.async {
            hostWindow?.title = appState.effectiveWindowTitle
        }
    }
}

// MARK: - Session Content View

/// Unified session rendering — the ONE place that checks session type for display.
/// ContentView uses this without knowing about session source types.
private struct SessionContentView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var browserManager: BrowserManager
    let hasOverlay: Bool
    /// When the monitor overlay is up, the terminal/browser is hidden
    /// outright (opacity 0) rather than merely dimmed — guarantees the
    /// content behind never shows through the overlay, in any window mode.
    var monitorActive: Bool = false

    private var isLocalSession: Bool {
        appState.activeSession?.source.isLocal == true
    }

    var body: some View {
        ZStack {
            // Terminal view — always in tree so updateNSView fires for session switching
            TerminalHostView(appState: appState)
                .opacity(isLocalSession || monitorActive ? 0 : (hasOverlay ? 0.3 : 1.0))
                .allowsHitTesting(!isLocalSession && !hasOverlay && !monitorActive)

            // Browser view — shown when active session is a browser
            if isLocalSession {
                VStack(spacing: 0) {
                    URLBar(appState: appState, browserManager: browserManager)
                    Divider().background(Color.white.opacity(0.1))
                    BrowserHostView(appState: appState, browserManager: browserManager)
                }
                .opacity(monitorActive ? 0 : (hasOverlay ? 0.3 : 1.0))
                .allowsHitTesting(!hasOverlay && !monitorActive)
            }
        }
    }
}

// MARK: - Startup Animation

private struct StartupOverlay: View {
    let accentHex: String
    let statusText: String
    /// Matches the loaded window's base tint so the desktop bleeds
    /// through during startup exactly as it does afterward — no opaque
    /// flash before the window settles in.
    var opacity: Double = 1.0

    var body: some View {
        ZStack {
            Color(nsColor: NSColor(white: 0.03, alpha: 1.0))
                .opacity(opacity)
                .ignoresSafeArea()

            VStack(spacing: 24) {
                SpinningCubeView(accentHex: accentHex)
                    .frame(width: 120, height: 120)

                Text("ONYX")
                    .font(.system(size: 18, weight: .ultraLight, design: .monospaced))
                    .foregroundColor(.white.opacity(0.6))
                    .tracking(12)

                Text(statusText)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(Color(hex: accentHex).opacity(0.5))
                    .transition(.opacity)
                    .animation(.easeInOut(duration: 0.3), value: statusText)
            }
        }
    }
}

private struct SpinningCubeView: NSViewRepresentable {
    let accentHex: String

    func makeNSView(context: Context) -> SCNView {
        let scnView = SCNView()
        scnView.backgroundColor = .clear
        scnView.antialiasingMode = .multisampling4X

        let scene = SCNScene()
        scene.background.contents = NSColor.clear
        scnView.scene = scene

        // Wireframe cube
        let box = SCNBox(width: 1.2, height: 1.2, length: 1.2, chamferRadius: 0.05)
        let material = SCNMaterial()
        material.fillMode = .lines
        material.diffuse.contents = NSColor(hex: accentHex)?.withAlphaComponent(0.7) ?? NSColor.cyan
        material.isDoubleSided = true
        box.materials = [material]

        let cubeNode = SCNNode(geometry: box)
        scene.rootNode.addChildNode(cubeNode)

        // Spin animation — continuous rotation on two axes
        let rotateX = SCNAction.rotateBy(x: .pi * 2, y: 0, z: 0, duration: 6)
        let rotateY = SCNAction.rotateBy(x: 0, y: .pi * 2, z: 0, duration: 4)
        cubeNode.runAction(.repeatForever(rotateX))
        cubeNode.runAction(.repeatForever(rotateY))

        // Subtle ambient + directional light
        let ambientLight = SCNNode()
        ambientLight.light = SCNLight()
        ambientLight.light?.type = .ambient
        ambientLight.light?.color = NSColor(white: 0.3, alpha: 1.0)
        scene.rootNode.addChildNode(ambientLight)

        let dirLight = SCNNode()
        dirLight.light = SCNLight()
        dirLight.light?.type = .directional
        dirLight.light?.color = NSColor(white: 0.8, alpha: 1.0)
        dirLight.eulerAngles = SCNVector3(x: -.pi / 4, y: .pi / 4, z: 0)
        scene.rootNode.addChildNode(dirLight)

        // Camera
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.position = SCNVector3(x: 0, y: 0, z: 3)
        scene.rootNode.addChildNode(camera)
        scnView.pointOfView = camera

        return scnView
    }

    func updateNSView(_ scnView: SCNView, context: Context) {}
}

// NSColor(hex:) now lives in Palette.swift.

// MARK: - Focus Debug Outline

private struct FocusOutline: ViewModifier {
    let active: Bool
    let show: Bool

    func body(content: Content) -> some View {
        content.overlay(
            RoundedRectangle(cornerRadius: 4)
                .stroke(Color.orange, lineWidth: 2)
                .opacity(active && show ? 1 : 0)
                .allowsHitTesting(false)
        )
    }
}

// MARK: - Extracted Modifiers (keeps body type-checkable)

private struct ContentViewAnimations: ViewModifier {
    @ObservedObject var appState: AppState

    func body(content: Content) -> some View {
        content
            .animation(.easeInOut(duration: 0.2), value: appState.activeRightPanel)
            .animation(.easeInOut(duration: 0.2), value: appState.showSettings)
            .animation(.easeInOut(duration: 0.2), value: appState.showMonitor)
            .animation(.easeInOut(duration: 0.15), value: appState.showCommandPalette)
            .animation(.easeInOut(duration: 0.2), value: appState.showSetup)
            .animation(.easeInOut(duration: 0.2), value: appState.showSessionManager)
            .animation(.easeInOut(duration: 0.2), value: appState.showFullFileBrowser)
    }
}

/// Monitor-overlay display toggles that persist in AppearanceConfig.
/// Kept in its own modifier because ContentViewNotifications' chain is
/// already at the limit of what the type checker will do in reasonable
/// time — adding one more `onReceive` there tips it over.
private struct ContentViewMonitorNotifications: ViewModifier {
    @ObservedObject var appState: AppState
    var hostWindow: NSWindow?

    private var isKeyWindow: Bool { hostWindow?.isKeyWindow == true }

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .toggleRemindersDueSoon)) { _ in
                guard isKeyWindow, appState.showMonitor else { return }
                appState.handleRemindersDueSoonKey()
            }
            .onReceive(NotificationCenter.default.publisher(for: .toggleAgendaPane)) { _ in
                guard isKeyWindow, appState.showMonitor || appState.compactMode else { return }
                appState.handleAgendaKey()
            }
            .onReceive(NotificationCenter.default.publisher(for: .toggleSimpleSidePanel)) { _ in
                guard isKeyWindow, appState.showMonitor else { return }
                appState.handleSidePanelKey()
            }
    }
}

/// ⇧⌘D, the compact window.
private struct ContentViewCompactNotifications: ViewModifier {
    @ObservedObject var appState: AppState
    var hostWindow: NSWindow?

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .toggleCompactWindow)) { _ in
                // Not from full screen: there is no window shape to change.
                guard hostWindow?.isKeyWindow == true,
                      hostWindow?.styleMask.contains(.fullScreen) != true else { return }
                appState.compactMode.toggle()
            }
    }
}

private struct ContentViewToggleNotifications: ViewModifier {
    @ObservedObject var appState: AppState
    let updateWindowTitle: () -> Void
    var hostWindow: NSWindow?

    private var isKeyWindow: Bool { hostWindow?.isKeyWindow == true }

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .toggleNotes)) { _ in
                guard isKeyWindow else { return }
                appState.showCommandPalette = false
                appState.showSettings = false
                appState.activeRightPanel = appState.activeRightPanel == .notes ? nil : .notes
            }
            .onReceive(NotificationCenter.default.publisher(for: .createNote)) { _ in
                guard isKeyWindow else { return }
                appState.showCommandPalette = false
                appState.showSettings = false
                appState.activeRightPanel = .notes
                appState.createNoteRequested = true
            }
            .onReceive(NotificationCenter.default.publisher(for: .toggleMonitor)) { _ in
                guard isKeyWindow else { return }
                appState.showMonitor.toggle()
                updateWindowTitle()
            }
            .onReceive(NotificationCenter.default.publisher(for: .toggleSimpleMonitor)) { _ in
                guard isKeyWindow, appState.showMonitor else { return }
                appState.monitorLayout = appState.monitorLayout.toggled
            }
            .onReceive(NotificationCenter.default.publisher(for: .focusTerminal)) { _ in
                guard isKeyWindow else { return }
                appState.focusedComponent = .terminal
                NotificationCenter.default.post(name: .restoreTerminalFocus, object: nil)
            }
            .onReceive(NotificationCenter.default.publisher(for: .focusRightPanel)) { _ in
                // Nothing to focus if no panel is open — leave the
                // keyboard where it is rather than pointing it at nothing.
                guard isKeyWindow,
                      appState.activeRightPanel != nil || appState.showFullFileBrowser else { return }
                appState.focusedComponent = .rightPanel
                NotificationCenter.default.post(name: .resignTerminalFocus, object: nil)
            }
            .onReceive(NotificationCenter.default.publisher(for: .cycleFleetMode)) { _ in
                guard isKeyWindow, appState.showMonitor else { return }
                appState.fleetMode = appState.fleetMode.next
            }
            .onReceive(NotificationCenter.default.publisher(for: .toggleMonitorPeek)) { _ in
                guard isKeyWindow, appState.showMonitor else { return }
                appState.monitorPeek.toggle()
            }
            .onReceive(NotificationCenter.default.publisher(for: .editSessionNote)) { _ in
                guard isKeyWindow, appState.activeSession != nil else { return }
                appState.showSessionNoteEditor = true
            }
    }
}

private struct ContentViewNotifications: ViewModifier {
    @ObservedObject var appState: AppState
    let updateWindowTitle: () -> Void
    var hostWindow: NSWindow?

    private var isKeyWindow: Bool { hostWindow?.isKeyWindow == true }

    func body(content: Content) -> some View {
        content
            // In a modifier of their own: Swift 6.4 gives up type-checking
            // this many chained modifiers in one expression.
            .modifier(ContentViewToggleNotifications(appState: appState,
                                                     updateWindowTitle: updateWindowTitle,
                                                     hostWindow: hostWindow))
            .modifier(ContentViewMonitorNotifications(appState: appState, hostWindow: hostWindow))
            .modifier(ContentViewPanelNotifications(appState: appState, hostWindow: hostWindow))
            .modifier(ContentViewOverlayNotifications(appState: appState, hostWindow: hostWindow))
            .modifier(ContentViewSessionNotifications(appState: appState, hostWindow: hostWindow))
            .onChange(of: appState.activeRightPanel) { _, _ in
                appState.recalculateFocus()
            }
            .onChange(of: appState.showSettings) { _, _ in
                appState.recalculateFocus()
            }
            .onChange(of: appState.showCommandPalette) { _, _ in
                appState.recalculateFocus()
            }
            .onChange(of: appState.showSessionManager) { _, _ in
                appState.recalculateFocus()
            }
            // Monitor toggles via keyboard shortcut, Escape, or command
            // palette all funnel through showMonitor, so observing it
            // here is the single source of truth for routing focus back
            // to the terminal after the overlay closes.
            .onChange(of: appState.showMonitor) { _, isShown in
                // A peek only makes sense while the overlay is up — don't
                // let it persist into the next time the monitor opens.
                if !isShown { appState.monitorPeek = false }
                appState.recalculateFocus()
            }
            .onChange(of: appState.appearance.windowTitle) { _, _ in updateWindowTitle() }
            .onChange(of: appState.activeSession?.id) { _, _ in updateWindowTitle() }
    }
}

private struct ContentViewPanelNotifications: ViewModifier {
    @ObservedObject var appState: AppState
    var hostWindow: NSWindow?
    private var isKeyWindow: Bool { hostWindow?.isKeyWindow == true }

    private func handleToggleFileBrowser(full: Bool) {
        appState.showCommandPalette = false
        appState.showSettings = false
        if full {
            appState.showFullFileBrowser.toggle()
            if appState.showFullFileBrowser { appState.activeRightPanel = nil }
        } else {
            if appState.showFullFileBrowser {
                appState.showFullFileBrowser = false
            } else {
                appState.activeRightPanel = appState.activeRightPanel == .fileBrowser ? nil : .fileBrowser
            }
        }
        // Opening the browser is a request to use it, so it takes the
        // keyboard here rather than relying on recalculateFocus — which
        // now deliberately leaves a terminal focus alone.
        if appState.activeRightPanel == .fileBrowser || appState.showFullFileBrowser {
            appState.focusedComponent = .rightPanel
            NotificationCenter.default.post(name: .resignTerminalFocus, object: nil)
        } else {
            appState.recalculateFocus()
        }
    }

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .toggleCommandPalette)) { _ in
                guard isKeyWindow else { return }
                appState.showCommandPalette.toggle()
                appState.recalculateFocus()
            }
            .onReceive(NotificationCenter.default.publisher(for: .showWalkthrough)) { _ in
                guard isKeyWindow else { return }
                appState.showWalkthrough = true
            }
            .onReceive(NotificationCenter.default.publisher(for: .showWhatsNew)) { _ in
                guard isKeyWindow else { return }
                appState.openWhatsNew(evenIfNothingNew: true)
            }
            .onReceive(NotificationCenter.default.publisher(for: .toggleHelp)) { _ in
                guard isKeyWindow else { return }
                appState.showHelp.toggle()
            }
            .onReceive(NotificationCenter.default.publisher(for: .searchFiles)) { _ in
                guard isKeyWindow else { return }
                appState.beginFileSearch()
                appState.recalculateFocus()
            }
            .onReceive(NotificationCenter.default.publisher(for: .toggleTerminalTextMode)) { _ in
                guard isKeyWindow else { return }
                if appState.showTerminalText {
                    appState.showTerminalText = false
                    appState.terminalTextContent = ""
                    appState.focusedComponent = .terminal
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        NotificationCenter.default.post(name: .restoreTerminalFocus, object: nil)
                    }
                } else {
                    appState.terminalTextContent = ""
                    appState.showTerminalText = true
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .toggleFileBrowser)) { _ in
                guard isKeyWindow else { return }
                handleToggleFileBrowser(full: false)
            }
            .onReceive(NotificationCenter.default.publisher(for: .toggleFullFileBrowser)) { _ in
                guard isKeyWindow else { return }
                handleToggleFileBrowser(full: true)
            }
            .onReceive(NotificationCenter.default.publisher(for: .toggleFilePreview)) { _ in
                guard isKeyWindow else { return }
                appState.showFilePreview.toggle()
            }
    }
}

private struct ContentViewOverlayNotifications: ViewModifier {
    @ObservedObject var appState: AppState
    var hostWindow: NSWindow?
    private var isKeyWindow: Bool { hostWindow?.isKeyWindow == true }

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .toggleSessionManager)) { _ in
                guard isKeyWindow else { return }
                appState.showCommandPalette = false
                appState.showSettings = false
                appState.showSessionManager.toggle()
                appState.recalculateFocus()
            }
            .onReceive(NotificationCenter.default.publisher(for: .toggleArtifacts)) { _ in
                guard isKeyWindow else { return }
                appState.showCommandPalette = false
                appState.showSettings = false
                appState.activeRightPanel = appState.activeRightPanel == .artifacts ? nil : .artifacts
            }
            .onReceive(NotificationCenter.default.publisher(for: .openSettings)) { _ in
                guard isKeyWindow else { return }
                appState.showCommandPalette = false
                appState.showSettings = true
                appState.recalculateFocus()
            }
            .onReceive(NotificationCenter.default.publisher(for: .escapePressed)) { _ in
                guard isKeyWindow else { return }
                let wasMonitoring = appState.showMonitor
                appState.dismissTopOverlay()
                if wasMonitoring && !appState.showMonitor {
                    hostWindow?.title = appState.effectiveWindowTitle
                }
                appState.recalculateFocus()
            }
    }
}

private struct ContentViewSessionNotifications: ViewModifier {
    @ObservedObject var appState: AppState
    var hostWindow: NSWindow?

    /// Only respond to keyboard-triggered notifications in the key window
    private var isKeyWindow: Bool {
        hostWindow?.isKeyWindow == true
    }

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .cycleTmuxSession)) { _ in
                guard isKeyWindow else { return }
                let favorites = appState.favoriteSessions
                guard favorites.count > 1, let current = appState.activeSession else { return }
                if let idx = favorites.firstIndex(where: { $0.id == current.id }) {
                    let next = favorites[(idx + 1) % favorites.count]
                    appState.jumpToSession(next)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .createTmuxSession)) { _ in
                guard isKeyWindow else { return }
                appState.showSessionManager = true
                appState.showNewSessionPrompt = true
            }
            .onReceive(NotificationCenter.default.publisher(for: .refreshSession)) { _ in
                guard isKeyWindow else { return }
                appState.reconnectRequested = true
            }
            .onReceive(NotificationCenter.default.publisher(for: .switchToFavorite)) { notification in
                guard isKeyWindow else { return }
                guard let index = notification.object as? Int else { return }
                let favorites = appState.favoriteSessions
                guard index <= favorites.count else { return }
                let session = favorites[index - 1]
                // Pressing ⌘N names a destination — take the user there and
                // drop the overlays, even if that session is already active
                // (they're asking to *see* it, not just select it).
                appState.jumpToSession(session)
            }
    }
}

struct TerminalTextOverlay: View {
    @ObservedObject var appState: AppState

    /// Build attributed string with clickable URLs highlighted.
    /// Handles URLs that wrap across terminal lines by using a regex-based
    /// approach that's immune to NSDataDetector's URL normalization issues.
    private var linkedContent: AttributedString {
        let text = appState.terminalTextContent
        var result = AttributedString(text)
        result.foregroundColor = .white.opacity(0.9)

        // Find URLs using a regex that matches across line boundaries.
        // Terminal wraps break URLs at arbitrary points, so we first build
        // a "unwrapped" version where soft line breaks (non-whitespace on
        // both sides) are removed, detect URLs there, then map back.
        let lines = text.components(separatedBy: "\n")

        // Detect terminal width: the max line length is likely the terminal column count.
        // Only lines at this width were soft-wrapped by the terminal; shorter lines
        // were intentionally broken by the program and should NOT be joined.
        let terminalWidth = lines.map(\.count).max() ?? 80

        // Build unwrapped text and a mapping from unwrapped offset → original offset
        var unwrapped = ""
        var offsetMap: [Int] = [] // unwrapped char index → original char index
        var origOffset = 0

        for (i, line) in lines.enumerated() {
            for (j, ch) in line.enumerated() {
                unwrapped.append(ch)
                offsetMap.append(origOffset + j)
            }
            origOffset += line.count

            if i < lines.count - 1 {
                // A soft wrap (mid-URL break) only occurs when:
                // 1. This line is at the terminal width (it was wrapped by the terminal)
                // 2. Both sides have non-whitespace (the break is inside a word/URL)
                let nextLine = lines[i + 1]
                let isSoftWrap = line.count >= terminalWidth
                    && !line.isEmpty && !nextLine.isEmpty
                    && !line.last!.isWhitespace && !nextLine.first!.isWhitespace

                if isSoftWrap {
                    // Don't add \n to unwrapped — join the lines
                } else {
                    unwrapped.append("\n")
                    offsetMap.append(origOffset) // the \n character
                }
                origOffset += 1 // skip past \n in original
            }
        }

        // Apply a link + color to the original attributed string for an
        // unwrapped-text range, grouping consecutive original offsets into
        // runs (a soft-unwrapped match can map to disjoint original spans).
        func applyLink(_ swiftRange: Range<String.Index>, url: URL, color: Color) {
            let matchStart = unwrapped.distance(from: unwrapped.startIndex, to: swiftRange.lowerBound)
            let matchEnd = unwrapped.distance(from: unwrapped.startIndex, to: swiftRange.upperBound)
            var i = matchStart
            while i < matchEnd && i < offsetMap.count {
                let runStart = offsetMap[i]
                var runEnd = runStart + 1
                var j = i + 1
                while j < matchEnd && j < offsetMap.count && offsetMap[j] == runEnd {
                    runEnd += 1
                    j += 1
                }
                if runStart < text.count && runEnd <= text.count {
                    let attrStart = result.index(result.startIndex, offsetByCharacters: runStart)
                    let attrEnd = result.index(result.startIndex, offsetByCharacters: runEnd)
                    result[attrStart..<attrEnd].link = url
                    result[attrStart..<attrEnd].foregroundColor = color
                    result[attrStart..<attrEnd].underlineStyle = .single
                }
                i = j
            }
        }

        let nsUnwrapped = unwrapped as NSString
        let range = NSRange(location: 0, length: nsUnwrapped.length)

        // Pass 1 — URLs. Record their ranges so file-path detection doesn't
        // re-link the path component inside an already-linked URL.
        var urlRanges: [NSRange] = []
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            for match in detector.matches(in: unwrapped, range: range) {
                guard let url = match.url,
                      let swiftRange = Range(match.range, in: unwrapped) else { continue }
                urlRanges.append(match.range)
                applyLink(swiftRange, url: url, color: Color.onyxBlue)
            }
        }

        // Pass 2 — unix file paths. Skip any that overlap a URL match.
        let favorites = appState.fileBrowserManager.activeFolders.map(\.path)
        for pathRange in FilePathDetector.matchRanges(in: unwrapped, favorites: favorites) {
            if urlRanges.contains(where: { NSIntersectionRange($0, pathRange).length > 0 }) { continue }
            guard let swiftRange = Range(pathRange, in: unwrapped),
                  let url = FilePathDetector.linkURL(for: nsUnwrapped.substring(with: pathRange))
            else { continue }
            applyLink(swiftRange, url: url, color: Color.onyxAmber)
        }

        return result
    }

    var body: some View {
        ZStack {
            Color(nsColor: NSColor(white: 0.04, alpha: 0.98))
                .ignoresSafeArea()

            VStack(spacing: 0) {
                // Header bar
                HStack {
                    Text("TERMINAL TEXT")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundColor(appState.accentColor)
                        .tracking(2)

                    Spacer()

                    Text("click URLs / paths (⇧ for folder) · ⌘⇧C or Esc to close")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(.gray.opacity(0.4))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Color.white.opacity(0.03))

                Divider().background(Color.white.opacity(0.1))

                // Selectable text content with clickable URLs
                if appState.terminalTextContent.isEmpty {
                    Spacer()
                    HStack(spacing: 8) {
                        ProgressView().scaleEffect(0.7).colorScheme(.dark)
                        Text("Capturing terminal text...")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(.gray.opacity(0.5))
                    }
                    Spacer()
                } else {
                    // An NSTextView, NOT Text().textSelection(.enabled).
                    //
                    // SwiftUI backs a selectable Text with an NSTextField,
                    // and clicking one starts field-editor mouse tracking
                    // that re-lays the WHOLE string out through TextKit on
                    // every iteration of the tracking loop. With a screen
                    // of terminal output in it, one click hung the app for
                    // a minute and a half. NSTextView is the control this
                    // is actually asking for.
                    SelectableTerminalText(
                        content: linkedContent,
                        fontSize: CGFloat(appState.appearance.effectiveTerminalFontSize),
                        onOpen: { url in
                            if url.scheme == "onyxfile" {
                                // Click → open the file; Shift-click →
                                // its containing directory.
                                let shift = NSEvent.modifierFlags.contains(.shift)
                                appState.openPathInFileBrowser(url.path, selectFile: !shift)
                                return
                            }
                            NSWorkspace.shared.open(url)
                        }
                    )
                }
            }
        }
    }
}

struct ReconnectingOverlay: View {
    let accentColor: Color
    @State private var dotCount = 0
    let timer = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack {
            Spacer()
            HStack {
                Spacer()
                Text("Reconnecting" + String(repeating: ".", count: dotCount % 4))
                    .font(.system(.body, design: .monospaced))
                    .foregroundColor(accentColor)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Color.black.opacity(0.7))
                    .cornerRadius(6)
                Spacer()
            }
            Spacer()
        }
        .allowsHitTesting(false)
        .onReceive(timer) { _ in
            dotCount += 1
        }
    }
}

struct ConnectionErrorOverlay: View {
    @ObservedObject var appState: AppState

    /// A paused host isn't a failure — it's the user's own setting, so the
    /// overlay explains rather than alarms, and offers Settings instead of
    /// a retry that would be pointless.
    private var isPaused: Bool {
        appState.activeSessionConnectionState.isHostPaused
    }

    /// The host has no tmux: explain, and offer to install it.
    private var tmuxPlan: TmuxInstallPlan? {
        appState.activeSessionConnectionState.tmuxInstallPlan
    }

    private var tint: Color {
        if tmuxPlan != nil { return appState.accentColor }
        if isPaused { return Color.onyxAmber }
        return appState.needsKeySetup ? appState.accentColor : Color.onyxRed
    }

    private var symbol: String {
        if tmuxPlan != nil { return "shippingbox" }
        if isPaused { return "pause.circle.fill" }
        return appState.needsKeySetup ? "key.fill" : "wifi.exclamationmark"
    }

    private var title: String {
        if tmuxPlan != nil { return "TMUX NOT INSTALLED" }
        if isPaused { return "HOST PAUSED" }
        return appState.needsKeySetup ? "SSH KEY REQUIRED" : "CONNECTION FAILED"
    }

    var body: some View {
        VStack(spacing: 16) {
            Spacer()

            VStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 28))
                    .foregroundColor(tint)

                Text(title)
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundColor(tint)
                    .tracking(3)

                Text(appState.activeSessionErrorMessage ?? "")
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundColor(.white.opacity(0.8))
                    .multilineTextAlignment(.center)
                    .lineSpacing(4)
                    .frame(maxWidth: 460)

                if let plan = tmuxPlan {
                    TmuxInstallActions(appState: appState, plan: plan)
                } else if isPaused {
                    Button(action: { appState.showSettings = true }) {
                        HStack(spacing: 8) {
                            Image(systemName: "slider.horizontal.3")
                                .font(.system(size: 12))
                            Text("Open Settings")
                                .font(.system(.body, design: .monospaced))
                        }
                        .foregroundColor(.black)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 10)
                        .background(Color.onyxAmber)
                        .cornerRadius(6)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 8)
                } else if appState.needsKeySetup {
                    Button(action: {
                        appState.keySetupInProgress = true
                    }) {
                        HStack(spacing: 8) {
                            Image(systemName: "key.fill")
                                .font(.system(size: 12))
                            Text("Install SSH Key")
                                .font(.system(.body, design: .monospaced))
                        }
                        .foregroundColor(.black)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 10)
                        .background(appState.accentColor)
                        .cornerRadius(6)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 8)

                    Text("You'll enter your password once, then it's key-based from here.")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.gray.opacity(0.5))
                }

                Text(isPaused
                     ? "⌘, → Settings → HOSTS"
                     : tmuxPlan != nil ? "Installed it yourself? ⌘K → Reconnect SSH"
                     : "⌘K → Reconnect SSH  |  ⌘, → Edit Settings")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(appState.accentColor.opacity(0.5))
                    .padding(.top, 4)
            }
            .padding(30)
            .background(Color(nsColor: NSColor(white: 0.06, alpha: 0.95)))
            .cornerRadius(10)
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(tint.opacity(0.3), lineWidth: 1)
            )

            Spacer()
        }
    }
}

/// The tmux overlay's buttons: install it (shown with the exact command
/// it will run, so nothing happens on the host that the user didn't
/// see), or — when Onyx doesn't know how — where to find out, and check
/// again once it's done.
struct TmuxInstallActions: View {
    @ObservedObject var appState: AppState
    let plan: TmuxInstallPlan

    var body: some View {
        VStack(spacing: 10) {
            if let command = plan.command {
                Text(command)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.white.opacity(0.6))
                    .textSelection(.enabled)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .frame(maxWidth: 460)
                    .background(Color.white.opacity(0.05))
                    .cornerRadius(5)

                HStack(spacing: 10) {
                    Button(action: { appState.tmuxInstallRequest = plan }) {
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.down.circle")
                                .font(.system(size: 12))
                            Text("Install tmux")
                                .font(.system(.body, design: .monospaced))
                        }
                        .foregroundColor(.black)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 10)
                        .background(appState.accentColor)
                        .cornerRadius(6)
                    }
                    .buttonStyle(.plain)

                    copyButton(command)
                }
                .padding(.top, 4)
            } else {
                HStack(spacing: 10) {
                    if let help = plan.helpURL, let url = URL(string: help) {
                        Button(action: { NSWorkspace.shared.open(url) }) {
                            HStack(spacing: 8) {
                                Image(systemName: "safari")
                                    .font(.system(size: 12))
                                Text(help == "https://brew.sh" ? "Get Homebrew" : "How to install tmux")
                                    .font(.system(.body, design: .monospaced))
                            }
                            .foregroundColor(.black)
                            .padding(.horizontal, 24)
                            .padding(.vertical, 10)
                            .background(appState.accentColor)
                            .cornerRadius(6)
                        }
                        .buttonStyle(.plain)
                    }
                    Button(action: { appState.reconnectRequested = true }) {
                        Text("Check again")
                            .font(.system(.body, design: .monospaced))
                            .foregroundColor(appState.accentColor)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 10)
                            .overlay(RoundedRectangle(cornerRadius: 6)
                                .stroke(appState.accentColor.opacity(0.5), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 4)
            }
        }
    }

    private func copyButton(_ command: String) -> some View {
        Button(action: {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(command, forType: .string)
        }) {
            Image(systemName: "doc.on.doc")
                .font(.system(size: 12))
                .foregroundColor(appState.accentColor)
                .padding(10)
                .overlay(RoundedRectangle(cornerRadius: 6)
                    .stroke(appState.accentColor.opacity(0.5), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help("Copy the command, to run it yourself")
    }
}

struct FavoritesBar: View {
    @ObservedObject var appState: AppState

    private func sz(_ base: CGFloat) -> CGFloat { appState.uiSize(base) }

    private var connectionPillColor: Color {
        switch appState.activeSessionConnectionState {
        case .connected: return Color.onyxGreen
        case .reattaching: return Color.onyxAmber
        case .failed, .needsKeySetup: return Color.onyxRed
        case .tmuxMissing: return Color.onyxAmber
        // Paused is a deliberate state, not a fault — gray, not red.
        case .hostPaused: return .gray.opacity(0.6)
        }
    }

    private var connectionPillTooltip: String {
        switch appState.activeSessionConnectionState {
        case .connected:
            return "Connected"
        case .reattaching(let reason, let since):
            let secs = Int(Date().timeIntervalSince(since))
            return "Reconnecting (\(reason), \(secs)s)"
        case .failed(let error):
            return error
        case .needsKeySetup:
            return "SSH key setup required"
        case .hostPaused(let label):
            return "\(label) is paused — un-pause it in Settings to connect"
        case .tmuxMissing(let plan):
            return "\(plan.hostLabel) needs tmux installed"
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            // Session manager toggle
            Button(action: {
                appState.showSessionManager.toggle()
            }) {
                Image(systemName: "list.bullet")
                    .font(.system(size: sz(10), weight: .medium))
                    .foregroundColor(appState.accentColor.opacity(0.6))
                    .frame(width: sz(22), height: sz(18))
                    .background(Color.white.opacity(0.05))
                    .cornerRadius(4)
            }
            .buttonStyle(.plain)
            .padding(.trailing, 6)

            // Window number badge
            if appState.windowIndex <= 3 {
                Text("\(appState.windowIndex + 1)")
                    .font(.system(size: sz(8), weight: .bold, design: .monospaced))
                    .foregroundColor(appState.accentColor.opacity(0.5))
                    .frame(width: sz(14), height: sz(14))
                    .background(appState.accentColor.opacity(0.1))
                    .cornerRadius(3)
                    .padding(.trailing, 4)
            }

            // Connection indicator + host — driven by the single per-session
            // connection truth (never a lingering flag).
            HStack(spacing: 5) {
                Circle()
                    .fill(connectionPillColor)
                    .frame(width: 5, height: 5)

                Text(appState.activeHost?.label ?? "local")
                    .font(.system(size: sz(10), design: .monospaced))
                    .foregroundColor(.gray.opacity(0.5))
            }
            .help(connectionPillTooltip)
            .padding(.trailing, 6)

            // Favorite session tabs
            ForEach(Array(appState.favoriteSessions.enumerated()), id: \.element.id) { index, session in
                FavoriteBarChip(session: session, index: index, appState: appState)
            }

            // Active session indicator (if not in favorites)
            if let active = appState.activeSession, !appState.isFavorited(active) {
                Text(active.displayLabel)
                    .font(.system(size: sz(10), weight: .medium, design: .monospaced))
                    .foregroundColor(appState.accentColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(appState.accentColor.opacity(0.12))
                    .cornerRadius(4)
            }

            Spacer()

            FeatureTipLine(place: .terminal, accent: appState.accentColor, fontSize: sz(9),
                           insets: EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 8))
                .layoutPriority(1)

            // Hint
            Text("⌘R refresh")
                .font(.system(size: sz(9), design: .monospaced))
                .foregroundColor(.gray.opacity(0.25))
                .padding(.trailing, 4)

            Text("⌘J sessions")
                .font(.system(size: sz(9), design: .monospaced))
                .foregroundColor(.gray.opacity(0.25))
                .padding(.trailing, 4)

            if appState.favoriteSessions.count > 1 {
                Text(appState.appearance.shiftTabCyclesSessions ? "⇧⇥ switch" : "⌃⇥ switch")
                    .font(.system(size: sz(9), design: .monospaced))
                    .foregroundColor(.gray.opacity(0.25))
                    .padding(.trailing, 4)
            }

            // Help affordance — opens the shortcut/feature reference for
            // users who don't know the Cmd+/ shortcut yet.
            Button(action: { appState.showHelp = true }) {
                Image(systemName: "questionmark.circle")
                    .font(.system(size: sz(11)))
                    .foregroundColor(appState.accentColor.opacity(0.6))
            }
            .buttonStyle(.plain)
            .help("Help & keyboard shortcuts (⌘/)")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        // Match the backdrop tint of the current mode so the bar blends
        // into the window instead of forming a hard opaque line at the
        // bottom edge — and so it goes see-through along with the overlay
        // during an `x` peek.
        .background(
            Color(nsColor: NSColor(white: 0.04, alpha: 1.0))
                .opacity(appState.backdropTintOpacity)
        )
    }
}

/// Floating banner shown at the top of the window when Claude Code is
/// blocked waiting for the user to approve or deny a tool call.
struct ClaudePermissionBanner: View {
    let request: PermissionRequest
    let accentColor: Color
    let onAllow: () -> Void
    let onDeny: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.shield.fill")
                .font(.system(size: 16))
                .foregroundColor(Color.onyxAmber)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("Claude wants to run")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.white.opacity(0.7))
                    Text(request.toolName)
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundColor(.white)
                }
                Text(request.summary)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.white.opacity(0.6))
                    .lineLimit(2)
                    .truncationMode(.middle)
            }

            Spacer()

            Button(action: onDeny) {
                Text("Deny")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundColor(Color.onyxRed)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.onyxRed.opacity(0.15))
                    .cornerRadius(4)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.escape)

            Button(action: onAllow) {
                Text("Allow")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundColor(Color.onyxGreen)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.onyxGreen.opacity(0.15))
                    .cornerRadius(4)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.return)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.black.opacity(0.92))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.onyxAmber.opacity(0.5), lineWidth: 1)
                )
        )
    }
}

/// Read-only, selectable terminal text with clickable links.
///
/// Exists because `Text(...).textSelection(.enabled)` is backed by an
/// NSTextField on macOS: clicking it enters `_selectOrEdit`, whose mouse
/// tracking re-runs TextKit 2 layout across the entire string for every
/// tracked mouse position. Fine for a label; catastrophic for a captured
/// terminal screen, where a single click hung the app for 30–90 seconds.
///
/// NSTextView lays out once and tracks selection against that layout, so
/// the cost doesn't scale with how long you hold the mouse down.
struct SelectableTerminalText: NSViewRepresentable {
    let content: AttributedString
    let fontSize: CGFloat
    let onOpen: (URL) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onOpen: onOpen) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        // Terminal output is pre-wrapped by the terminal; wrapping it
        // again would re-flow lines that were laid out for a fixed width.
        scroll.autohidesScrollers = true

        let text = NSTextView()
        text.isEditable = false
        text.isSelectable = true
        text.drawsBackground = false
        text.isAutomaticLinkDetectionEnabled = false   // links are ours, already applied
        text.textContainerInset = NSSize(width: 16, height: 16)
        text.delegate = context.coordinator
        text.isHorizontallyResizable = true
        text.isVerticallyResizable = true
        let unbounded = CGFloat.greatestFiniteMagnitude
        text.maxSize = NSSize(width: unbounded, height: unbounded)
        text.textContainer?.widthTracksTextView = false
        text.textContainer?.size = NSSize(width: unbounded, height: unbounded)
        text.linkTextAttributes = [
            .cursor: NSCursor.pointingHand,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
        ]

        scroll.documentView = text
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let text = scroll.documentView as? NSTextView else { return }
        context.coordinator.onOpen = onOpen

        let rendered = Self.attributed(content, fontSize: fontSize)
        // Only restyle when something actually changed: this view is
        // rebuilt on every SwiftUI pass while the overlay is up, and
        // re-setting the string would drop the user's selection mid-drag.
        if text.attributedString() != rendered {
            text.textStorage?.setAttributedString(rendered)
        }
    }

    /// Convert to an NSAttributedString AppKit will honor.
    ///
    /// The colors in the AttributedString live in SwiftUI's attribute
    /// scope, which AppKit ignores — so the base color and the link
    /// color are applied here instead, keyed off the `.link` attribute
    /// that does survive the conversion.
    static func attributed(_ content: AttributedString, fontSize: CGFloat) -> NSAttributedString {
        let result = NSMutableAttributedString(content)
        let whole = NSRange(location: 0, length: result.length)
        result.addAttributes([
            .font: NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular),
            .foregroundColor: NSColor.white.withAlphaComponent(0.9),
        ], range: whole)

        result.enumerateAttribute(.link, in: whole) { value, range, _ in
            guard let value else { return }
            let url = (value as? URL) ?? URL(string: "\(value)")
            // A path opens in the file browser, a URL leaves the app —
            // different destinations, so they're colored differently.
            let color: NSColor = url?.scheme == "onyxfile"
                ? NSColor.systemOrange : NSColor.systemBlue
            result.addAttribute(.foregroundColor, value: color, range: range)
        }
        return result
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var onOpen: (URL) -> Void
        init(onOpen: @escaping (URL) -> Void) { self.onOpen = onOpen }

        func textView(_ view: NSTextView, clickedOnLink link: Any,
                      at charIndex: Int) -> Bool {
            if let url = link as? URL { onOpen(url); return true }
            if let s = link as? String, let url = URL(string: s) { onOpen(url); return true }
            return false
        }
    }
}

/// One favorite in the bar along the bottom.
///
/// The ⋯ sits BESIDE the button rather than inside it: a menu nested in
/// a button gives the two a single click target, and neither ends up
/// doing what it looks like it does.
private struct FavoriteBarChip: View {
    let session: TmuxSession
    let index: Int
    @ObservedObject var appState: AppState
    @ObservedObject private var notes = SessionNotesStore.shared
    @State private var hovering = false

    private func sz(_ base: CGFloat) -> CGFloat { appState.uiSize(base) }
    private var isActive: Bool { appState.activeSession?.id == session.id }
    private var hasNote: Bool { appState.note(for: session) != nil }

    /// A Claude matched to this session: a purple mark, amber and pulsing
    /// while one waits for permission — the state you'd come back for.
    @ViewBuilder
    private var claudeMark: some View {
        let claudes = appState.claudeMatches.claudes(in: session.id)
        if !claudes.isEmpty {
            let waiting = claudes.contains { $0.status == .waitingPermission }
            let running = claudes.contains { if case .running = $0.status { return true }; return false }
            Image(systemName: running || waiting ? "brain.fill" : "brain")
                .font(.system(size: sz(9)))
                .foregroundColor(waiting ? Color.onyxAmber : Color.onyxPurple.opacity(running ? 0.95 : 0.6))
                .modifier(PulseIf(active: waiting))
                .help(waiting ? "Claude is waiting for permission"
                              : running ? "Claude is working here" : "Claude is open here")
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            Button(action: { appState.jumpToSession(session) }) {
                HStack(spacing: 4) {
                    if index < 9 {
                        Text("⌘\(index + 1)")
                            .font(.system(size: sz(8), design: .monospaced))
                            .foregroundColor(.gray.opacity(0.3))
                    }
                    Text(session.displayLabel)
                        .font(.system(size: sz(10), weight: isActive ? .medium : .regular,
                                      design: .monospaced))
                        .foregroundColor(isActive ? appState.accentColor : .gray.opacity(0.5))
                    claudeMark
                }
                .padding(.leading, 8)
                .padding(.vertical, 3)
            }
            .buttonStyle(.plain)

            // A session with a note shows its alerts next to that note in
            // the monitor. One without has no row there, so the chip is
            // the only place the light can live.
            if !hasNote {
                // Unread only: the bar is too tight for "you've read
                // everything here". The history is still a click away in
                // the menu bar item.
                SessionAlertIndicator(sessionKey: appState.storageKey(for: session),
                                      accentColor: appState.accentColor,
                                      size: sz(9),
                                      showsWhenAllRead: false)
                    .padding(.trailing, 2)
            }

            SessionMenuAffordance(session: session, appState: appState,
                                  visible: hovering, size: sz(9))
                .padding(.trailing, 4)
        }
        .background(isActive ? appState.accentColor.opacity(0.12) : Color.clear)
        .cornerRadius(4)
        .sessionContextMenu(session, appState: appState)
        .onHover { hovering = $0 }
    }
}

/// `PulseModifier`, only while `active`.
private struct PulseIf: ViewModifier {
    let active: Bool
    func body(content: Content) -> some View {
        if active { content.modifier(PulseModifier()) } else { content }
    }
}
