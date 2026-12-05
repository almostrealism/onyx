import AppKit
import Combine
import Foundation
import Sparkle
import SwiftUI

/// Whether this copy of Onyx can update itself, and if not, why.
///
/// Only a packaged release can: Sparkle replaces an app BUNDLE, checks a
/// download against the public key the bundle carries, and reads the feed
/// the bundle names. `swift run` has no bundle; an install.sh build has no
/// feed on purpose (a developer's build must not be swapped for the last
/// release behind their back); a bundle built before the signing key
/// existed has no key, and Sparkle refuses to update without one. Each of
/// those gets a plain reason in Settings rather than an error dialog.
/// See docs/auto-update.md.
public enum UpdaterAvailability: Equatable {
    case available(feed: URL)
    case unavailable(String)

    public static func evaluate(bundleURL: URL, info: [String: Any]) -> UpdaterAvailability {
        guard bundleURL.pathExtension == "app" else {
            return .unavailable("This copy isn't an app bundle (it was started from the build directory), so it can't update itself.")
        }
        guard let feed = (info["SUFeedURL"] as? String).flatMap(URL.init(string:)),
              feed.scheme == "https" else {
            return .unavailable("This is a local build (install.sh), which doesn't update itself. Releases from the website do.")
        }
        guard let key = info["SUPublicEDKey"] as? String,
              !key.trimmingCharacters(in: .whitespaces).isEmpty else {
            return .unavailable("This build carries no update-signing key, so it can't verify an update. Download the next release from the website.")
        }
        return .available(feed: feed)
    }

    public var isAvailable: Bool {
        if case .available = self { return true }
        return false
    }

    public var reason: String? {
        if case .unavailable(let why) = self { return why }
        return nil
    }
}

/// The app's one Sparkle updater (App layer: it's process-wide, like the
/// menu bar item). Started once at launch when `availability` allows;
/// otherwise it does nothing and says why.
///
/// Sparkle keeps its own settings (automatic checks, the check interval,
/// automatic downloads) in the app's user defaults — they're per Mac,
/// which is right for "should this machine update itself", so they are
/// deliberately not shared settings.
@MainActor
public final class SoftwareUpdater: ObservableObject {
    public static let shared = SoftwareUpdater()

    public let availability: UpdaterAvailability
    @Published public private(set) var canCheckForUpdates = false
    @Published public private(set) var startError: String?

    private var controller: SPUStandardUpdaterController?
    private var observation: NSKeyValueObservation?
    private let feedOverride = FeedOverride()

    private init() {
        availability = UpdaterAvailability.evaluate(
            bundleURL: Bundle.main.bundleURL,
            info: Bundle.main.infoDictionary ?? [:]
        )
    }

    /// Start checking. Called once, from applicationDidFinishLaunching.
    public func start() {
        guard availability.isAvailable, controller == nil else { return }
        let controller = SPUStandardUpdaterController(
            startingUpdater: false, updaterDelegate: feedOverride, userDriverDelegate: nil
        )
        do {
            try controller.updater.start()
        } catch {
            startError = error.localizedDescription
            return
        }
        self.controller = controller
        observation = controller.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] updater, _ in
            let can = updater.canCheckForUpdates
            Task { @MainActor in self?.canCheckForUpdates = can }
        }
    }

    /// "Check for Updates…": Sparkle's own window, with progress and the
    /// release notes.
    public func checkForUpdates() {
        controller?.checkForUpdates(nil)
    }

    public var automaticallyChecks: Bool {
        get { controller?.updater.automaticallyChecksForUpdates ?? false }
        set {
            objectWillChange.send()
            controller?.updater.automaticallyChecksForUpdates = newValue
        }
    }

    public var automaticallyDownloads: Bool {
        get { controller?.updater.automaticallyDownloadsUpdates ?? false }
        set {
            objectWillChange.send()
            controller?.updater.automaticallyDownloadsUpdates = newValue
        }
    }

    public var lastCheck: Date? { controller?.updater.lastUpdateCheckDate }

    /// What Settings says when there is no updater.
    public var unavailableReason: String? {
        startError.map { "The updater didn't start: \($0)" } ?? availability.reason
    }
}

/// `ONYX_UPDATE_FEED=<url>` points one run at another appcast, to rehearse
/// an update before a release (docs/auto-update.md). It can't install
/// anything the release key didn't sign — Sparkle checks the download
/// against the key in this bundle whatever feed named it.
private final class FeedOverride: NSObject, SPUUpdaterDelegate {
    func feedURLString(for updater: SPUUpdater) -> String? {
        let value = ProcessInfo.processInfo.environment["ONYX_UPDATE_FEED"] ?? ""
        return value.isEmpty ? nil : value
    }
}

/// The app menu's "Check for Updates…", disabled while a check is already
/// running or when this copy can't update itself.
public struct CheckForUpdatesMenuItem: View {
    @ObservedObject private var updater = SoftwareUpdater.shared

    public init() {}

    public var body: some View {
        Button("Check for Updates…") { updater.checkForUpdates() }
            .disabled(!updater.canCheckForUpdates)
    }
}
