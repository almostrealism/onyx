import SwiftUI
import UniformTypeIdentifiers
import AppKit
import OnyxCore
import OnyxUI

// MARK: - Views

struct FileBrowserView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var browser: FileBrowserManager
    @State private var isDragOver = false

    init(appState: AppState) {
        self.appState = appState
        self.browser = appState.fileBrowserManager
    }

    var body: some View {
        VStack(spacing: 0) {
            // Favorites as a compact grid across the top (replaces the old
            // left sidebar) so the full width is free for the browser/viewer.
            FavoritesGridSection(appState: appState, browser: browser)

            Divider().background(Color.white.opacity(0.1))

            // Main content — full width
            ZStack {
                VStack(spacing: 0) {
                    // Breadcrumb / navigation bar
                    NavigationBar(appState: appState, browser: browser)

                    Divider().background(Color.white.opacity(0.1))

                    // Content area
                    if browser.isLoading && !browser.isUploading {
                        Spacer()
                        HStack(spacing: 8) {
                            ProgressView().scaleEffect(0.7).colorScheme(.dark)
                            Text("Loading...")
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundColor(.gray.opacity(0.5))
                        }
                        Spacer()
                    } else if let error = browser.error {
                        Spacer()
                        Text(error)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(Color.onyxRed.opacity(0.8))
                        Spacer()
                    } else if let data = browser.imageData {
                        ImageContentView(
                            fileName: browser.viewingFileName ?? "image",
                            imageData: data,
                            accentColor: appState.accentColor,
                            onClose: { browser.closeFile() },
                            onDownload: {
                                if let path = browser.currentPath, let name = browser.viewingFileName {
                                    let fullPath = path.hasSuffix("/") ? "\(path)\(name)" : "\(path)/\(name)"
                                    browser.downloadPath(fullPath, isDirectory: false)
                                }
                            }
                        )
                    } else if browser.isUnsupportedFile {
                        UnsupportedFileView(
                            fileName: browser.viewingFileName ?? "file",
                            accentColor: appState.accentColor,
                            onClose: { browser.closeFile() },
                            onDownload: {
                                if let path = browser.currentPath, let name = browser.viewingFileName {
                                    let fullPath = path.hasSuffix("/") ? "\(path)\(name)" : "\(path)/\(name)"
                                    browser.downloadPath(fullPath, isDirectory: false)
                                }
                            }
                        )
                    } else if let content = browser.fileContent {
                        FileContentView(
                            fileName: browser.viewingFileName ?? "file",
                            content: content,
                            accentColor: appState.accentColor,
                            onClose: { browser.closeFile() },
                            onDownload: {
                                // Where the file actually is — not the folder
                                // shown, for a file opened from search or the tree.
                                if let path = browser.viewingFilePath {
                                    browser.downloadPath(path, isDirectory: false)
                                }
                            },
                            onEdit: browser.viewingFilePath.map { path in
                                { appState.openFileEditor(path: path) }
                            },
                            onViewDiff: browser.gitChangedFileForViewing().map { file in
                                { browser.gitManager.fetchFileDiff(file) }
                            },
                            onSelectionChange: { browser.currentSelection = $0 },
                            scrollToLine: browser.targetLine,
                            onNavigate: { kind, line, char in
                                guard let path = browser.currentPath,
                                      let name = browser.viewingFileName,
                                      let host = appState.activeHost else { return }
                                let full = path.hasSuffix("/") ? "\(path)\(name)" : "\(path)/\(name)"
                                Task {
                                    await appState.lsp.navigate(kind, filePath: full,
                                                                line: line, character: char, host: host)
                                }
                            }
                        )
                    } else if browser.gitManager.showLog {
                        GitLogView(gitManager: browser.gitManager, accentColor: appState.accentColor)
                    } else if browser.isSearchActive {
                        SearchResultsView(appState: appState, browser: browser, tree: browser.searchResults)
                    } else if browser.currentPath != nil {
                        VStack(spacing: 0) {
                            if let reason = browser.gitManager.unavailableReason {
                                GitUnavailableNotice(reason: reason) {
                                    if let p = browser.currentPath {
                                        browser.gitManager.checkAndLoad(path: p)
                                    }
                                }
                                Divider().background(Color.white.opacity(0.1))
                            }
                            if browser.gitManager.isGitRepo, let status = browser.gitManager.repoStatus {
                                GitLandingView(
                                    status: status,
                                    accentColor: appState.accentColor,
                                    gitManager: browser.gitManager,
                                    onTrackFile: { path, name in
                                        browser.trackRecentFile(path: path, name: name)
                                    },
                                    onViewFile: { path, name in
                                        browser.readFileFromSearch(path, name: name)
                                    },
                                    onShowDepGraph: {
                                        guard let repoPath = browser.gitManager.currentRepoPath else { return }
                                        browser.analyzeDependencies(repoPath: repoPath, appState: appState)
                                    },
                                    depsStatus: browser.depsStatus
                                )
                                Divider().background(Color.white.opacity(0.1))
                            }
                            DirectoryListView(appState: appState, browser: browser)
                        }
                    } else {
                        Spacer()
                        VStack(spacing: 8) {
                            Image(systemName: "folder")
                                .font(.system(size: 28))
                                .foregroundColor(.gray.opacity(0.3))
                            Text("Select a folder to browse")
                                .font(.system(.body, design: .monospaced))
                                .foregroundColor(.gray.opacity(0.5))
                            Text("⌘O to toggle  ·  Add folders with +")
                                .font(.system(.caption, design: .monospaced))
                                .foregroundColor(.gray.opacity(0.3))
                        }
                        Spacer()
                    }

                    // Upload status bar
                    // Transfer status bars (upload / download)
                    ForEach(transferStatuses, id: \.text) { status in
                        HStack(spacing: 8) {
                            if status.inProgress {
                                ProgressView().scaleEffect(0.6).colorScheme(.dark)
                            } else if status.text.contains("failed") || status.text.hasPrefix("Failed") {
                                Image(systemName: "exclamationmark.triangle")
                                    .font(.system(size: 10))
                                    .foregroundColor(Color.onyxRed)
                            } else {
                                Image(systemName: "checkmark.circle")
                                    .font(.system(size: 10))
                                    .foregroundColor(Color.onyxGreen)
                            }
                            Text(status.text)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(.white.opacity(0.7))
                            Spacer()
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.05))
                    }
                }

                // Drop zone overlay
                if isDragOver && browser.currentPath != nil {
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(appState.accentColor, style: StrokeStyle(lineWidth: 2, dash: [8, 4]))
                        .background(appState.accentColor.opacity(0.08))
                        .cornerRadius(8)
                        .padding(8)
                        .overlay(
                            VStack(spacing: 8) {
                                Image(systemName: "arrow.down.doc")
                                    .font(.system(size: 32))
                                    .foregroundColor(appState.accentColor)
                                Text("Drop to upload")
                                    .font(.system(size: 14, weight: .medium, design: .monospaced))
                                    .foregroundColor(appState.accentColor)
                            }
                        )
                        .allowsHitTesting(false)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onDrop(of: [.fileURL], isTargeted: $isDragOver) { providers in
                guard browser.currentPath != nil else { return false }
                handleDrop(providers)
                return true
            }

            // Recent files along the bottom (replaces the sidebar's list).
            RecentFilesBar(appState: appState, browser: browser)
        }
        .background(Color(nsColor: NSColor(white: 0.06, alpha: 0.95)))
        .overlay(alignment: .bottom) {
            if appState.lsp.panelVisible {
                CodeNavResultsView(appState: appState, browser: browser)
                    .transition(.move(edge: .bottom))
            }
        }
        .followsActiveHost(appState: appState, browser: browser)
        .onChange(of: appState.allSessions.count) {
            // Auto-retry if we had a connectivity error and sessions just appeared
            if let error = browser.error,
               error.contains("No active session"),
               let path = browser.currentPath {
                browser.navigateTo(path)
            }
        }
    }

    private struct TransferStatus: Hashable {
        let text: String
        let inProgress: Bool
    }

    private var transferStatuses: [TransferStatus] {
        var statuses: [TransferStatus] = []
        if let s = browser.uploadStatus {
            statuses.append(TransferStatus(text: s, inProgress: browser.isUploading))
        }
        if let s = browser.downloadStatus {
            statuses.append(TransferStatus(text: s, inProgress: browser.isDownloading))
        }
        return statuses
    }

    private func handleDrop(_ providers: [NSItemProvider]) {
        var urls: [URL] = []
        let group = DispatchGroup()

        for provider in providers {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    urls.append(url)
                }
            }
        }

        group.notify(queue: .main) {
            if !urls.isEmpty {
                browser.uploadFiles(urls)
            }
        }
    }
}

/// Favorites as an adaptive grid across the top of the file-browser panel.
/// Auto-fits 3–4 cells per row at typical panel widths, so a dozen favorites
/// take a few rows instead of a tall column — leaving the full width for the
/// browser below. Replaces FolderSidebar's role in the right panel.
struct FavoritesGridSection: View {
    @ObservedObject var appState: AppState
    @ObservedObject var browser: FileBrowserManager
    @State private var newFolderPath = ""

    private var selectedFolderPath: String? {
        FileBrowserManager.narrowestContainingFolder(
            current: browser.currentPath,
            folders: browser.activeFolders.map(\.path))
    }

    /// Vertical space the favorites section may occupy before it scrolls.
    /// The layout fills it even when it needs less, spending the slack on
    /// wider cells rather than leaving a dead band.
    static let heightBudget: CGFloat = 190

    /// Seeded with a typical panel width: the treemap's height is derived
    /// from its width, and starting at 0 would size the first frame for a
    /// 1pt-wide column and then visibly snap.
    @State private var gridWidth: CGFloat = 320

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("FAVORITES")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(appState.accentColor)
                    .tracking(2)
                Spacer()
                Button(action: { browser.showAddFolder.toggle() }) {
                    Image(systemName: browser.showAddFolder ? "minus" : "plus")
                        .font(.system(size: 11))
                        .foregroundColor(appState.accentColor)
                }
                .buttonStyle(.plain)
                .help("Add a remote folder")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            if browser.showAddFolder {
                addFolderForm
            }

            if !browser.activeFolders.isEmpty {
                // Treemap, not a flat grid: a favorite inside another
                // favorite is drawn inside it, and two same-named folders
                // are told apart by the containers around them rather than
                // by a path the cell has no room to show.
                let tree = FavoriteTree.build(paths: browser.activeFolders.map(\.path))
                let width = max(gridWidth, 1)
                // Take the whole budget when the layout would fit in less:
                // the spare height is what buys wider, calmer cells (see
                // `bestComfort`). Beyond the budget it scrolls.
                let height = max(Self.heightBudget,
                                 FavoriteTreemapLayout.preferredHeight(for: tree, width: width))
                ScrollView {
                    FavoritesTreemap(
                        nodes: tree,
                        selectedPath: selectedFolderPath.map(FavoriteTree.normalize),
                        accent: appState.accentColor,
                        onOpen: { open(path: $0) },
                        onRemove: { remove(path: $0) }
                    )
                    .frame(height: height)
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                    .background(GeometryReader { geo in
                        Color.clear.preference(key: GridWidthKey.self, value: geo.size.width)
                    })
                }
                .frame(maxHeight: Self.heightBudget)
                .onPreferenceChange(GridWidthKey.self) { gridWidth = $0 }
            } else {
                NoFavoritesView(appState: appState, browser: browser)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
            }
        }
        .background(Color.black.opacity(0.25))
    }

    /// Remove the saved folder behind a treemap box. Implicit containers
    /// never offer this — they were never saved.
    private func remove(path: String) {
        guard let folder = browser.activeFolders.first(
            where: { FavoriteTree.normalize($0.path) == path }) else { return }
        browser.removeFolder(folder)
    }

    private func open(path: String) {
        browser.pathHistory = []
        browser.fileContent = nil
        browser.imageData = nil
        browser.viewingFileName = nil
        browser.isUnsupportedFile = false
        browser.lastSelectedFavoritePath = path
        browser.currentPath = path
        browser.navigateTo(path)
    }

    private var addFolderForm: some View {
        VStack(spacing: 8) {
            TextField("/home/user/projects", text: $newFolderPath)
                .textFieldStyle(.plain)
                .font(.system(size: 12, design: .monospaced))
                .foregroundColor(.white.opacity(0.9))
                .padding(6)
                .background(Color.white.opacity(0.06))
                .cornerRadius(4)
                .onSubmit(commit)

            HStack(spacing: 8) {
                Button("Add", action: commit)
                    .buttonStyle(.plain)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(appState.accentColor)
                Button("Cancel") {
                    newFolderPath = ""
                    browser.showAddFolder = false
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(.gray.opacity(0.5))
                Spacer()
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
        .background(Color.white.opacity(0.03))
    }

    private func commit() {
        browser.addFolder(newFolderPath)
        newFolderPath = ""
        browser.showAddFolder = false
    }
}

/// Recent files as a horizontal strip along the bottom of the panel.
struct RecentFilesBar: View {
    @ObservedObject var appState: AppState
    @ObservedObject var browser: FileBrowserManager

    var body: some View {
        if !browser.activeRecentFiles.isEmpty {
            VStack(spacing: 0) {
                Divider().background(Color.white.opacity(0.1))
                HStack(spacing: 8) {
                    Text("RECENT")
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundColor(.gray.opacity(0.4))
                        .tracking(1)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(browser.activeRecentFiles) { file in
                                Button(action: { browser.openRecentFile(file) }) {
                                    HStack(spacing: 4) {
                                        Image(systemName: iconForFile(file.name))
                                            .font(.system(size: 9))
                                            .foregroundColor(.gray.opacity(0.4))
                                        Text(file.name)
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundColor(.white.opacity(0.75))
                                            .lineLimit(1)
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Color.white.opacity(0.05))
                                    .cornerRadius(4)
                                }
                                .buttonStyle(.plain)
                                .help(file.path)
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.black.opacity(0.25))
            }
        }
    }
}

struct FolderSidebar: View {
    @ObservedObject var appState: AppState
    @ObservedObject var browser: FileBrowserManager
    @State private var newFolderPath = ""

    /// The single saved folder to highlight: the *narrowest* (longest
    /// path) one that contains the current path. With both `/A` and `/A/B`
    /// saved, navigating into `/A/B` highlights only `/A/B`. Matching is
    /// component-aware so `/A` doesn't claim `/Apple`.
    private var selectedFolderPath: String? {
        FileBrowserManager.narrowestContainingFolder(
            current: browser.currentPath,
            folders: browser.activeFolders.map(\.path))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header
            HStack {
                Text("FILES")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundColor(appState.accentColor)
                    .tracking(3)
                Spacer()
                Button(action: { browser.showAddFolder = true }) {
                    Image(systemName: "plus")
                        .foregroundColor(appState.accentColor)
                }
                .buttonStyle(.plain)
            }
            .padding(12)

            Divider().background(Color.white.opacity(0.1))

            // Add folder input
            if browser.showAddFolder {
                VStack(spacing: 8) {
                    Text("Remote folder path:")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(.gray.opacity(0.5))
                        .frame(maxWidth: .infinity, alignment: .leading)

                    TextField("/home/user/projects", text: $newFolderPath)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundColor(.white.opacity(0.9))
                        .padding(6)
                        .background(Color.white.opacity(0.06))
                        .cornerRadius(4)
                        .onSubmit {
                            browser.addFolder(newFolderPath)
                            newFolderPath = ""
                            browser.showAddFolder = false
                        }

                    HStack(spacing: 8) {
                        Button("Add") {
                            browser.addFolder(newFolderPath)
                            newFolderPath = ""
                            browser.showAddFolder = false
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(appState.accentColor)

                        Button("Cancel") {
                            newFolderPath = ""
                            browser.showAddFolder = false
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.gray.opacity(0.5))
                    }
                }
                .padding(12)
                .background(Color.white.opacity(0.03))

                Divider().background(Color.white.opacity(0.1))
            }

            if browser.activeFolders.isEmpty {
                NoFavoritesView(appState: appState, browser: browser)
                    .padding(12)
            }

            // Folder list
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(browser.activeFolders) { folder in
                        FolderRow(
                            path: folder.path,
                            hostLabel: appState.hosts.count > 1 ? appState.host(for: folder.hostID)?.label : nil,
                            isSelected: folder.path == selectedFolderPath,
                            accentColor: appState.accentColor
                        )
                        .contentShape(Rectangle())   // whole-row tap target, not just the text
                        .onTapGesture {
                            browser.pathHistory = []
                            browser.fileContent = nil
                            browser.imageData = nil
                            browser.viewingFileName = nil
                            browser.isUnsupportedFile = false
                            browser.lastSelectedFavoritePath = folder.path
                            browser.currentPath = folder.path
                            browser.navigateTo(folder.path)
                        }
                        .contextMenu {
                            Button("Remove", role: .destructive) {
                                browser.removeFolder(folder)
                            }
                        }
                    }
                }
            }

            // Recent files section
            if !browser.activeRecentFiles.isEmpty {
                Divider().background(Color.white.opacity(0.1))

                HStack {
                    Text("RECENT")
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundColor(.gray.opacity(0.4))
                        .tracking(1)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.top, 6)
                .padding(.bottom, 2)

                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(browser.activeRecentFiles) { file in
                            HStack(spacing: 6) {
                                Image(systemName: iconForFile(file.name))
                                    .font(.system(size: 10))
                                    .foregroundColor(.gray.opacity(0.4))
                                    .frame(width: 14)

                                Text(file.name)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(.white.opacity(0.7))
                                    .lineLimit(1)

                                Spacer()

                                Text((file.path as NSString).deletingLastPathComponent.split(separator: "/").suffix(2).joined(separator: "/"))
                                    .font(.system(size: 9, design: .monospaced))
                                    .foregroundColor(.gray.opacity(0.25))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                browser.openRecentFile(file)
                            }
                        }
                    }
                }
                .frame(maxHeight: 150)
            }

            if !browser.activeFolders.isEmpty {
                Divider().background(Color.white.opacity(0.1))
                Text("right-click to remove")
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundColor(.gray.opacity(0.3))
                    .padding(8)
            }
        }
        .background(Color.black.opacity(0.4))
    }
}

struct FolderRow: View {
    let path: String
    var hostLabel: String?
    let isSelected: Bool
    let accentColor: Color

    var displayName: String {
        (path as NSString).lastPathComponent
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "folder.fill")
                .font(.system(size: 11))
                .foregroundColor(isSelected ? accentColor : .gray.opacity(0.5))

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(displayName)
                        .font(.system(.body, design: .monospaced))
                        .foregroundColor(isSelected ? accentColor : .white.opacity(0.8))
                        .lineLimit(1)

                    if let host = hostLabel {
                        Text(host)
                            .font(.system(size: 8, weight: .medium, design: .monospaced))
                            .foregroundColor(accentColor.opacity(0.5))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(accentColor.opacity(0.1))
                            .cornerRadius(2)
                    }
                }

                Text(path)
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundColor(.gray.opacity(0.3))
                    .lineLimit(1)
            }
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isSelected ? Color.white.opacity(0.08) : Color.clear)
    }
}

struct GitUnavailableNotice: View {
    let reason: String
    let onRetry: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.triangle.branch")
                .font(.system(size: 10))
                .foregroundColor(Color.onyxAmber.opacity(0.8))
            Text(reason)
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(Color.onyxAmber.opacity(0.8))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(action: onRetry) {
                Text("retry")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(Color.onyxAmber)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.onyxAmber.opacity(0.12))
                    .cornerRadius(3)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.onyxAmber.opacity(0.06))
    }
}

struct NavigationBar: View {
    @ObservedObject var appState: AppState
    @ObservedObject var browser: FileBrowserManager
    @FocusState private var searchFieldFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                // Back button
                Button(action: {
                    // If viewing a file (from search or directory), navigate back
                    if browser.viewingFileName != nil {
                        browser.navigateBack()
                    } else if browser.isSearchActive {
                        browser.clearSearch()
                    } else {
                        browser.navigateBack()
                    }
                }) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(
                            (browser.currentPath != nil || browser.isSearchActive || browser.viewingFileName != nil) ? appState.accentColor : .gray.opacity(0.3)
                        )
                }
                .buttonStyle(.plain)
                .disabled(browser.currentPath == nil && !browser.isSearchActive && browser.viewingFileName == nil)

                if let fileName = browser.viewingFileName {
                    Image(systemName: iconForFile(fileName))
                        .font(.system(size: 11))
                        .foregroundColor(appState.accentColor)
                    Text(fileName)
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundColor(.white.opacity(0.9))
                        .lineLimit(1)
                } else if let path = browser.currentPath {
                    Image(systemName: "folder")
                        .font(.system(size: 11))
                        .foregroundColor(appState.accentColor.opacity(0.6))
                    Text(path)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundColor(.white.opacity(0.6))
                        .lineLimit(1)
                        .truncationMode(.head)
                }

                Spacer()

                // Favorite the folder you're standing in. Only while
                // browsing a directory — with a file open the bar names
                // the file, so a heart here would be ambiguous.
                if let path = browser.currentPath, browser.viewingFileName == nil {
                    let favorited = browser.isFavorite(path)
                    Button(action: { browser.toggleFavorite(path) }) {
                        Image(systemName: favorited ? "heart.fill" : "heart")
                            .font(.system(size: 12))
                            .foregroundColor(favorited ? appState.accentColor : .gray.opacity(0.5))
                            // A bare Image hit-tests to its glyph box; give
                            // it a real target (see the pipelines "+").
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(favorited
                          ? "Remove \(path) from favorites"
                          : "Add \(path) to favorites")
                }

                // List / tree
                if browser.currentPath != nil && browser.viewingFileName == nil {
                    Button(action: { browser.treeMode.toggle() }) {
                        Image(systemName: "list.bullet.indent")
                            .font(.system(size: 12))
                            .foregroundColor(browser.treeMode ? appState.accentColor : .gray.opacity(0.5))
                    }
                    .buttonStyle(.plain)
                    .help(browser.treeMode
                          ? "Showing a tree — click for a flat list"
                          : "Show as a tree, opening folders in place")
                }

                // Collapse paths toggle
                if browser.currentPath != nil && browser.viewingFileName == nil {
                    Button(action: {
                        browser.collapsePaths.toggle()
                        if browser.collapsePaths, let path = browser.currentPath {
                            browser.resolveCollapsedPaths(path)
                        } else {
                            browser.collapsedEntries = []
                        }
                    }) {
                        Image(systemName: "arrow.right.to.line.compact")
                            .font(.system(size: 12))
                            .foregroundColor(browser.collapsePaths ? appState.accentColor : .gray.opacity(0.5))
                    }
                    .buttonStyle(.plain)
                    .help("Collapse single-child directories")
                }

                // Refresh button
                if browser.currentPath != nil {
                    Button(action: {
                        if let path = browser.currentPath {
                            browser.listCurrentDirectory()
                            browser.gitManager.checkAndLoad(path: path)
                        }
                    }) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11))
                            .foregroundColor(.gray.opacity(0.5))
                    }
                    .buttonStyle(.plain)
                }

                // Git history button
                if browser.gitManager.isGitRepo {
                    Button(action: {
                        if browser.gitManager.showLog {
                            browser.gitManager.closeLog()
                        } else {
                            browser.gitManager.fetchLog()
                        }
                    }) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 12))
                            .foregroundColor(browser.gitManager.showLog ? appState.accentColor : .gray.opacity(0.5))
                    }
                    .buttonStyle(.plain)
                }

                // Search button
                if browser.currentPath != nil || !browser.activeFolders.isEmpty {
                    Button(action: {
                        if browser.isSearchActive {
                            browser.clearSearch()
                        } else {
                            // Dispose any open file so the results show immediately
                            // (the file view otherwise layers on top of search).
                            browser.closeFile()
                            browser.isSearchActive = true
                        }
                    }) {
                        Image(systemName: browser.isSearchActive ? "xmark.circle.fill" : "magnifyingglass")
                            .font(.system(size: 12))
                            .foregroundColor(browser.isSearchActive ? appState.accentColor : .gray.opacity(0.5))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            // Where the keyboard is, and how to move it.
            //
            // On screen rather than only in ⌘/ because this is the thing
            // people get stuck on: with the panel open it isn't obvious
            // that the terminal has stopped listening, or that there's a
            // key to send the keyboard back.
            HStack(spacing: 6) {
                Image(systemName: appState.focusedComponent == .rightPanel
                      ? "keyboard.fill" : "keyboard")
                    .font(.system(size: 9))
                    .foregroundColor(appState.focusedComponent == .rightPanel
                                     ? appState.accentColor.opacity(0.7) : .gray.opacity(0.35))
                Text(appState.focusedComponent == .rightPanel
                     ? "typing goes here · ⌘⌥← terminal"
                     : "typing goes to the terminal · ⌘⌥→ here")
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundColor(.gray.opacity(0.45))
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 6)

            // Search bar
            if browser.isSearchActive {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundColor(.gray.opacity(0.5))

                    TextField("Search files by name...", text: $browser.searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundColor(.white.opacity(0.9))
                        .focused($searchFieldFocused)
                        .onSubmit {
                            browser.startSearch(browser.searchQuery)
                        }

                    if browser.isSearching {
                        ProgressView()
                            .scaleEffect(0.5)
                            .colorScheme(.dark)
                    }

                    if !browser.searchQuery.isEmpty {
                        Button(action: {
                            browser.searchQuery = ""
                            browser.searchResults.clear()
                            browser.cancelSearch()
                        }) {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundColor(.gray.opacity(0.4))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.04))
            }
        }
        .background(Color.white.opacity(0.03))
        // The search shortcut bumps this token to pull focus into the field;
        // async so the field is in the hierarchy first when search just opened.
        .onChange(of: browser.searchFocusToken) { _, _ in
            DispatchQueue.main.async { searchFieldFocused = true }
        }
    }
}

struct DirectoryListView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var browser: FileBrowserManager

    /// Use collapsed entries if available and collapse mode is on, otherwise raw entries
    private var displayEntries: [RemoteEntry] {
        if browser.collapsePaths && !browser.collapsedEntries.isEmpty {
            return browser.collapsedEntries
        }
        return browser.entries
    }

    var body: some View {
        VStack(spacing: 0) {
            FeatureTipLine(place: .fileBrowser, accent: appState.accentColor,
                           insets: EdgeInsets(top: 6, leading: 10, bottom: 4, trailing: 10))
                .frame(maxWidth: .infinity, alignment: .leading)
            if browser.treeMode, let root = browser.currentPath {
                FileTreeView(appState: appState, browser: browser,
                             roots: displayEntries, rootPath: root)
            } else {
                flatList
            }
        }
    }

    private var flatList: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(displayEntries) { entry in
                    EntryRow(entry: entry, accentColor: appState.accentColor)
                        // Dim files that fall outside the active search type
                        // filter (still shown, just de-emphasized).
                        .opacity(browser.matchesSearchFilter(entry) ? 1 : 0.3)
                        .onTapGesture {
                            if entry.isDirectory {
                                // Navigate to the full resolved path
                                guard let current = browser.currentPath else { return }
                                let fullPath = current.hasSuffix("/") ? "\(current)\(entry.name)" : "\(current)/\(entry.name)"
                                browser.navigateTo(fullPath)
                            } else {
                                browser.openEntry(entry)
                            }
                        }
                        .contextMenu {
                            Button(action: { browser.downloadEntry(entry) }) {
                                Label("Download", systemImage: "arrow.down.circle")
                            }
                        }
                }
            }
        }
    }
}

/// The folder as an expandable tree: click a folder to open it in place,
/// a file to view it. "Open as folder" in a folder's menu makes it the
/// one shown, as clicking it does in the list.
struct FileTreeView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var browser: FileBrowserManager
    let roots: [RemoteEntry]
    let rootPath: String

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(browser.tree.rows(roots: roots, in: rootPath)) { row in
                    VStack(alignment: .leading, spacing: 0) {
                        FileTreeRow(row: row, accentColor: appState.accentColor)
                            .opacity(browser.matchesSearchFilter(row.entry) ? 1 : 0.3)
                            .onTapGesture {
                                if row.entry.isDirectory {
                                    browser.toggleTreeFolder(row.path)
                                } else {
                                    browser.openFile(atPath: row.path)
                                }
                            }
                            .contextMenu {
                                if row.entry.isDirectory {
                                    Button(action: { browser.navigateTo(row.path) }) {
                                        Label("Open as folder", systemImage: "folder")
                                    }
                                }
                                Button(action: {
                                    browser.downloadPath(row.path, isDirectory: row.entry.isDirectory)
                                }) {
                                    Label("Download", systemImage: "arrow.down.circle")
                                }
                            }
                        if let failure = browser.tree.failures[row.path] {
                            Text(failure)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundColor(Color.onyxRed.opacity(0.8))
                                .lineLimit(2)
                                .padding(.leading, FileTreeRow.indent(row.depth + 1) + 12)
                                .padding(.bottom, 4)
                        }
                    }
                }
            }
        }
    }
}

struct FileTreeRow: View {
    let row: FileTree.Row
    let accentColor: Color

    static func indent(_ depth: Int) -> CGFloat { CGFloat(depth) * 14 }

    var body: some View {
        HStack(spacing: 6) {
            Group {
                if row.isLoading {
                    ProgressView().scaleEffect(0.4).colorScheme(.dark)
                } else if row.entry.isDirectory {
                    Image(systemName: row.isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundColor(.gray.opacity(0.5))
                } else {
                    // Holds the column, so a file lines up with its
                    // sibling folders rather than under their chevrons.
                    Color.clear
                }
            }
            .frame(width: 12, height: 12)

            Image(systemName: row.entry.isDirectory
                  ? (row.isExpanded ? "folder" : "folder.fill")
                  : iconForFile(row.entry.name))
                .font(.system(size: 12))
                .foregroundColor(row.entry.isDirectory ? accentColor.opacity(0.7) : .gray.opacity(0.5))
                .frame(width: 16)

            Text(row.entry.name)
                .font(.system(size: 13, design: .monospaced))
                .foregroundColor(row.entry.isDirectory ? .white.opacity(0.9) : .white.opacity(0.7))
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer()

            if !row.entry.isDirectory {
                Text(row.entry.size)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(.gray.opacity(0.3))
            }
        }
        .padding(.leading, 8 + Self.indent(row.depth))
        .padding(.trailing, 12)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

struct SearchResultsView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var browser: FileBrowserManager
    @ObservedObject var tree: SearchResultTree

    /// Which directories are collapsed. Held here rather than on each
    /// node so that toggling one recomputes the flat row list ONCE, in
    /// the view that renders it, instead of invalidating a node object
    /// that the layout then has to chase through the hierarchy.
    ///
    /// Empty means everything is expanded, which is the behavior this
    /// replaces — and, unexpanded, is also the cheap case now.
    @State private var collapsedNodes: Set<UUID> = []

    private func toggleCollapsed(_ node: SearchTreeNode) {
        if collapsedNodes.contains(node.id) {
            collapsedNodes.remove(node.id)
        } else {
            collapsedNodes.insert(node.id)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if tree.roots.isEmpty && !browser.isSearching {
                Spacer()
                VStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 24))
                        .foregroundColor(.gray.opacity(0.3))
                    if browser.searchQuery.isEmpty {
                        Text("Type a filename and press Enter")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(.gray.opacity(0.4))
                    } else {
                        Text("No results found")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(.gray.opacity(0.4))
                    }
                }
                .frame(maxWidth: .infinity)
                Spacer()
            } else {
                // Result count header
                HStack {
                    Text("\(tree.resultCount) result\(tree.resultCount == 1 ? "" : "s")\(tree.resultCount >= tree.maxResults ? " (limit reached)" : "")")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(.gray.opacity(0.4))
                    Spacer()
                    if browser.isSearching {
                        Text("searching...")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundColor(appState.accentColor.opacity(0.6))
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 4)

                ScrollView {
                    // One flat ForEach of a single row type. The tree
                    // shape lives in `visibleRows`, not in the view
                    // hierarchy — see SearchTreeNode.visibleRows for why
                    // rendering it recursively hung the app.
                    LazyVStack(spacing: 0) {
                        let rows = SearchTreeNode.visibleRows(roots: tree.roots,
                                                              collapsed: collapsedNodes)
                        ForEach(rows, id: \.node.id) { row in
                            SearchTreeRow(node: row.node,
                                          depth: row.depth,
                                          isCollapsed: collapsedNodes.contains(row.node.id),
                                          accentColor: appState.accentColor,
                                          browser: browser,
                                          onToggle: { toggleCollapsed(row.node) })
                        }
                    }
                }
            }
        }
    }
}

/// One row of the search-results tree.
///
/// Deliberately NOT recursive and deliberately not observing the node:
/// the previous version rendered its own children, so every expanded
/// subtree was a nested ForEach inside the lazy stack and every node was
/// an @ObservedObject that could invalidate the layout. The tree is
/// flattened before it gets here; this draws a single line.
struct SearchTreeRow: View {
    let node: SearchTreeNode
    let depth: Int
    let isCollapsed: Bool
    let accentColor: Color
    @ObservedObject var browser: FileBrowserManager
    let onToggle: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            // Indent
            Spacer().frame(width: CGFloat(depth) * 16)

            if node.isDirectory {
                Button(action: onToggle) {
                    Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                        .font(.system(size: 9))
                        .foregroundColor(.gray.opacity(0.4))
                        .frame(width: 12)
                }
                .buttonStyle(.plain)

                Image(systemName: "folder.fill")
                    .font(.system(size: 11))
                    .foregroundColor(accentColor.opacity(0.7))
            } else {
                Spacer().frame(width: 12) // align with folder toggle

                Image(systemName: iconForFile(node.name))
                    .font(.system(size: 11))
                    .foregroundColor(.gray.opacity(0.5))
            }

            Text(node.name)
                .font(.system(size: 12, design: .monospaced))
                .foregroundColor(node.isDirectory ? .white.opacity(0.9) : .white.opacity(0.7))
                .lineLimit(1)

            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture {
            if node.isDirectory {
                // Navigate into this directory — leaving search behind.
                browser.clearSearch()
                browser.navigateTo(node.fullPath)
            } else {
                // Open the file but KEEP the search results intact so
                // "back" returns to them. Clearing search here was the
                // long-standing bug: it wiped isSearchActive + the
                // results tree before readFileFromSearch could remember
                // we came from search, so back never restored them.
                let name = (node.fullPath as NSString).lastPathComponent
                browser.readFileFromSearch(node.fullPath, name: name)
            }
        }
    }
}

struct EntryRow: View {
    let entry: RemoteEntry
    let accentColor: Color

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: entry.isDirectory ? "folder.fill" : iconForFile(entry.name))
                .font(.system(size: 12))
                .foregroundColor(entry.isDirectory ? accentColor.opacity(0.7) : .gray.opacity(0.5))
                .frame(width: 16)

            Text(entry.name)
                .font(.system(size: 13, design: .monospaced))
                .foregroundColor(entry.isDirectory ? .white.opacity(0.9) : .white.opacity(0.7))
                .lineLimit(1)

            Spacer()

            if !entry.isDirectory {
                Text(entry.size)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(.gray.opacity(0.3))
            }

            Text(entry.modified)
                .font(.system(size: 10, design: .monospaced))
                .foregroundColor(.gray.opacity(0.3))

            if entry.isDirectory {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10))
                    .foregroundColor(.gray.opacity(0.3))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }
}

/// Read-only, selectable AppKit code view. Unlike SwiftUI `Text`, it can
/// report the user's live text selection (so the search shortcut can search
/// whatever's selected). Renders the syntax-highlighted attributed string
/// with no soft wrapping (horizontal scroll), like a code editor.
struct SelectableCodeView: NSViewRepresentable {
    let attributed: AttributedString
    let fontSize: CGFloat
    let onSelectionChange: (String) -> Void
    /// Reports the caret's (1-based line, 0-based UTF-16 char) as it moves —
    /// the position a code-navigation query runs at.
    var onPosition: ((Int, Int) -> Void)?
    /// When set, scroll to and highlight this 1-based line (a nav result).
    var scrollToLine: Int?

    private var plainString: String { String(attributed.characters) }

    func makeNSView(context: Context) -> NSScrollView {
        let tv = NSTextView()
        tv.isEditable = false
        tv.isSelectable = true
        tv.drawsBackground = false
        tv.textColor = NSColor(white: 0.9, alpha: 1)
        tv.textContainerInset = NSSize(width: 12, height: 12)
        tv.delegate = context.coordinator
        // No wrap → the text container is unbounded and scrolls horizontally.
        tv.isHorizontallyResizable = true
        tv.isVerticallyResizable = true
        let huge = CGFloat.greatestFiniteMagnitude
        tv.maxSize = NSSize(width: huge, height: huge)
        tv.textContainer?.widthTracksTextView = false
        tv.textContainer?.containerSize = NSSize(width: huge, height: huge)
        context.coordinator.apply(attributed, to: tv, fontSize: fontSize)

        let scroll = NSScrollView()
        scroll.documentView = tv
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let tv = scroll.documentView as? NSTextView else { return }
        if tv.string != plainString {
            context.coordinator.apply(attributed, to: tv, fontSize: fontSize)
            context.coordinator.lastScrolledLine = nil   // new content → allow re-scroll
        }
        // Jump to a nav-result line once per distinct request.
        if let line = scrollToLine, line != context.coordinator.lastScrolledLine {
            context.coordinator.lastScrolledLine = line
            // Defer so layout is complete before we compute/scroll the range.
            DispatchQueue.main.async { context.coordinator.scroll(to: line, in: tv) }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onSelectionChange: onSelectionChange, onPosition: onPosition)
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        let onSelectionChange: (String) -> Void
        let onPosition: ((Int, Int) -> Void)?
        var lastScrolledLine: Int?
        init(onSelectionChange: @escaping (String) -> Void, onPosition: ((Int, Int) -> Void)?) {
            self.onSelectionChange = onSelectionChange
            self.onPosition = onPosition
        }

        /// Scroll to and select a 1-based line.
        func scroll(to line: Int, in tv: NSTextView) {
            let range = Self.rangeForLine(line, in: tv.string as NSString)
            tv.setSelectedRange(range)
            tv.scrollRangeToVisible(range)
            tv.showFindIndicator(for: range)   // brief highlight so it's findable
        }

        /// Character range of a 1-based line (excluding its trailing newline).
        static func rangeForLine(_ line: Int, in s: NSString) -> NSRange {
            let len = s.length
            var idx = 0, current = 1
            while current < line && idx < len {
                let nl = s.range(of: "\n", options: [], range: NSRange(location: idx, length: len - idx))
                if nl.location == NSNotFound { idx = len; break }
                idx = nl.location + 1; current += 1
            }
            let start = min(idx, len)
            let nl = s.range(of: "\n", options: [], range: NSRange(location: start, length: len - start))
            let end = nl.location == NSNotFound ? len : nl.location
            return NSRange(location: start, length: max(0, end - start))
        }

        /// Build the NSAttributedString ourselves: the SwiftUI →
        /// NSAttributedString bridge drops SwiftUI's `foregroundColor` (it's a
        /// SwiftUI-scope attribute, not AppKit's), which left the text black
        /// on the black background. So we lay a base monospaced font + light
        /// color over the whole string, then map each highlighter run's
        /// SwiftUI Color to a real NSColor.
        func apply(_ attributed: AttributedString, to tv: NSTextView, fontSize: CGFloat) {
            let m = NSMutableAttributedString(string: String(attributed.characters))
            let full = NSRange(location: 0, length: m.length)
            m.addAttribute(.font,
                           value: NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular),
                           range: full)
            m.addAttribute(.foregroundColor, value: NSColor(white: 0.9, alpha: 1), range: full)
            for run in attributed.runs {
                guard let color = run.foregroundColor else { continue }
                m.addAttribute(.foregroundColor, value: NSColor(color),
                               range: NSRange(run.range, in: attributed))
            }
            tv.textStorage?.setAttributedString(m)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let tv = notification.object as? NSTextView else { return }
            let range = tv.selectedRange()
            let sel = range.length > 0 ? (tv.string as NSString).substring(with: range) : ""
            onSelectionChange(sel)

            // Report the caret's line/char so a nav query knows where to look.
            let s = tv.string as NSString
            let loc = min(range.location, s.length)
            var line = 1, lineStart = 0, i = 0
            while i < loc {
                if s.character(at: i) == 0x0A { line += 1; lineStart = i + 1 }
                i += 1
            }
            // UTF-16 offset within the line (LSP's `character` unit).
            let character = loc - lineStart
            onPosition?(line, character)
        }
    }
}

struct FileContentView: View {
    let fileName: String
    let content: String
    let accentColor: Color
    let onClose: () -> Void
    var onDownload: (() -> Void)?
    /// Open the file in the full-window editor.
    var onEdit: (() -> Void)?
    var onViewDiff: (() -> Void)?
    /// Reports the user's live text selection up to the manager.
    var onSelectionChange: ((String) -> Void)?
    /// Scroll to this 1-based line when it changes (a nav-result jump).
    var scrollToLine: Int?
    /// Run a code-navigation query at the caret (kind, 1-based line, 0-based char).
    var onNavigate: ((NavKind, Int, Int) -> Void)?

    @State private var caretLine = 1
    @State private var caretChar = 0

    /// Code intelligence is Java-only for now.
    private var codeNavAvailable: Bool { fileName.hasSuffix(".java") && onNavigate != nil }

    private var highlightedContent: AttributedString {
        SyntaxHighlighter.highlight(content, fileName: fileName)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Action bar
            HStack {
                if codeNavAvailable {
                    Menu {
                        ForEach([NavKind.implementation, .subtypes, .supertypes,
                                 .references, .callers, .definition], id: \.self) { kind in
                            Button {
                                onNavigate?(kind, caretLine, caretChar)
                            } label: {
                                Label(kind.label, systemImage: kind.systemImage)
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "point.3.filled.connected.trianglepath.dotted")
                                .font(.system(size: 10))
                            Text("Navigate")
                                .font(.system(size: 10, design: .monospaced))
                        }
                        .foregroundColor(accentColor.opacity(0.8))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help("Code navigation at the cursor (subclasses, implementors, references…)")

                    Divider().frame(height: 12)
                }

                if let viewDiff = onViewDiff {
                    Button(action: viewDiff) {
                        HStack(spacing: 4) {
                            Image(systemName: "doc.text.magnifyingglass")
                                .font(.system(size: 10))
                            Text("Diff")
                                .font(.system(size: 10, design: .monospaced))
                        }
                        .foregroundColor(accentColor.opacity(0.7))
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                if let edit = onEdit {
                    Button(action: edit) {
                        HStack(spacing: 4) {
                            Image(systemName: "pencil")
                                .font(.system(size: 10))
                            Text("Edit")
                                .font(.system(size: 10, design: .monospaced))
                        }
                        .foregroundColor(accentColor.opacity(0.7))
                    }
                    .buttonStyle(.plain)
                    .help("Edit this file full-window (⌘S saves)")
                }

                if let download = onDownload {
                    Button(action: download) {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.down.circle")
                                .font(.system(size: 10))
                            Text("Download")
                                .font(.system(size: 10, design: .monospaced))
                        }
                        .foregroundColor(accentColor.opacity(0.7))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .background(Color.white.opacity(0.03))

            if onEdit != nil {
                FeatureTipLine(place: .fileViewer, accent: accentColor,
                               insets: EdgeInsets(top: 5, leading: 12, bottom: 3, trailing: 12))
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }

            SelectableCodeView(
                attributed: highlightedContent,
                fontSize: 12,
                onSelectionChange: { onSelectionChange?($0) },
                onPosition: { line, char in caretLine = line; caretChar = char },
                scrollToLine: scrollToLine
            )
        }
    }
}

struct ImageContentView: View {
    let fileName: String
    let imageData: Data
    let accentColor: Color
    let onClose: () -> Void
    var onDownload: (() -> Void)?

    var body: some View {
        VStack(spacing: 0) {
            // Action bar
            HStack {
                Spacer()
                if let download = onDownload {
                    Button(action: download) {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.down.circle")
                                .font(.system(size: 10))
                            Text("Download")
                                .font(.system(size: 10, design: .monospaced))
                        }
                        .foregroundColor(accentColor.opacity(0.7))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .background(Color.white.opacity(0.03))

            // Image
            ScrollView([.horizontal, .vertical]) {
                if let nsImage = NSImage(data: imageData) {
                    Image(nsImage: nsImage)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(12)
                } else {
                    // Data exists but couldn't create image — corrupt or unsupported codec
                    VStack(spacing: 12) {
                        Image(systemName: "photo.badge.exclamationmark")
                            .font(.system(size: 32))
                            .foregroundColor(.gray.opacity(0.4))
                        Text("Cannot render image")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(.gray.opacity(0.5))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(40)
                }
            }
        }
    }
}

struct UnsupportedFileView: View {
    let fileName: String
    let accentColor: Color
    let onClose: () -> Void
    var onDownload: (() -> Void)?

    var body: some View {
        VStack(spacing: 16) {
            Spacer()

            Image(systemName: "doc.questionmark")
                .font(.system(size: 36))
                .foregroundColor(.gray.opacity(0.35))

            Text("Cannot preview this file")
                .font(.system(size: 13, weight: .medium, design: .monospaced))
                .foregroundColor(.gray.opacity(0.6))

            Text(fileName)
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(.gray.opacity(0.4))

            if let download = onDownload {
                Button(action: download) {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 14))
                        Text("Download")
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                    }
                    .foregroundColor(accentColor)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
                    .background(accentColor.opacity(0.15))
                    .cornerRadius(6)
                }
                .buttonStyle(.plain)
            }

            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - File Icon Helper

private func iconForFile(_ name: String) -> String {
    let ext = (name as NSString).pathExtension.lowercased()
    switch ext {
    case "swift", "rs", "go", "py", "rb", "js", "ts", "c", "cpp", "h", "java", "kt":
        return "chevron.left.forwardslash.chevron.right"
    case "json", "yaml", "yml", "toml", "xml", "plist":
        return "doc.text"
    case "md", "txt", "rst":
        return "doc.plaintext"
    case "png", "jpg", "jpeg", "gif", "svg", "ico":
        return "photo"
    case "sh", "bash", "zsh", "fish":
        return "terminal"
    case "lock":
        return "lock"
    case "gitignore", "dockerignore":
        return "eye.slash"
    default:
        return "doc"
    }
}

// MARK: - Full-Window File Browser (⌘⇧O)

/// Full-window file browser with three columns: folder sidebar,
/// directory listing / search results, and file content side by side.
/// Unlike the right-panel mode where viewing a file replaces the
/// directory listing, the full-window mode keeps the tree visible so
/// you can navigate and read files simultaneously.
struct FullFileBrowserView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var browser: FileBrowserManager

    init(appState: AppState) {
        self.appState = appState
        self.browser = appState.fileBrowserManager
    }

    /// Whether the right pane (file content) has something to show.
    private var hasFileContent: Bool {
        browser.fileContent != nil || browser.imageData != nil || browser.isUnsupportedFile
            || browser.gitManager.showLog
    }

    var body: some View {
        ZStack {
            Color(nsColor: NSColor(white: 0.04, alpha: 0.98))
                .ignoresSafeArea()

            VStack(spacing: 0) {
                // Header
                HStack {
                    Image(systemName: "folder.fill")
                        .font(.system(size: 12))
                        .foregroundColor(appState.accentColor)
                    Text("FILE BROWSER")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundColor(appState.accentColor)
                        .tracking(2)
                    Spacer()
                    Text("⌘⇧O close  ·  ⌘O panel mode")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundColor(.gray.opacity(0.3))
                    Button(action: { appState.showFullFileBrowser = false; appState.recalculateFocus() }) {
                        Image(systemName: "xmark")
                            .font(.system(size: 11))
                            .foregroundColor(.gray.opacity(0.6))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)

                Divider().background(Color.white.opacity(0.1))

                // Three-column layout
                HStack(spacing: 0) {
                    // Column 1: Folder sidebar
                    FolderSidebar(appState: appState, browser: browser)
                        .frame(width: 200)

                    Divider().background(Color.white.opacity(0.1))

                    // Column 2: Directory listing / search / git landing
                    VStack(spacing: 0) {
                        NavigationBar(appState: appState, browser: browser)
                        Divider().background(Color.white.opacity(0.1))

                        if browser.isLoading && !browser.isUploading {
                            Spacer()
                            HStack(spacing: 8) {
                                ProgressView().scaleEffect(0.7).colorScheme(.dark)
                                Text("Loading...")
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundColor(.gray.opacity(0.5))
                            }
                            Spacer()
                        } else if let error = browser.error {
                            Spacer()
                            Text(error)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundColor(Color.onyxRed.opacity(0.8))
                                .padding()
                            Spacer()
                        } else if browser.isSearchActive || browser.wasSearchActiveBeforeFile {
                            // Show search results even when a file is open (the
                            // file appears in the right column in full mode)
                            SearchResultsView(appState: appState, browser: browser, tree: browser.searchResults)
                        } else if browser.currentPath != nil {
                            VStack(spacing: 0) {
                                if let reason = browser.gitManager.unavailableReason {
                                    GitUnavailableNotice(reason: reason) {
                                        if let p = browser.currentPath {
                                            browser.gitManager.checkAndLoad(path: p)
                                        }
                                    }
                                    Divider().background(Color.white.opacity(0.1))
                                }
                                if browser.gitManager.isGitRepo, let status = browser.gitManager.repoStatus {
                                    GitLandingView(
                                        status: status,
                                        accentColor: appState.accentColor,
                                        gitManager: browser.gitManager,
                                        onTrackFile: { path, name in
                                            browser.trackRecentFile(path: path, name: name)
                                        },
                                        onViewFile: { path, name in
                                            browser.readFileFromSearch(path, name: name)
                                        },
                                        onShowDepGraph: {
                                            guard let repoPath = browser.gitManager.currentRepoPath else { return }
                                            browser.analyzeDependencies(repoPath: repoPath, appState: appState)
                                        },
                                        depsStatus: browser.depsStatus
                                    )
                                    Divider().background(Color.white.opacity(0.1))
                                }
                                DirectoryListView(appState: appState, browser: browser)
                            }
                        } else {
                            Spacer()
                            VStack(spacing: 8) {
                                Image(systemName: "folder")
                                    .font(.system(size: 28))
                                    .foregroundColor(.gray.opacity(0.3))
                                Text("Select a folder to browse")
                                    .font(.system(.body, design: .monospaced))
                                    .foregroundColor(.gray.opacity(0.5))
                            }
                            Spacer()
                        }
                    }
                    .frame(minWidth: 250)
                    .frame(maxWidth: hasFileContent ? .infinity : .infinity)

                    // Column 3: File content (only when a file is selected)
                    if hasFileContent {
                        Divider().background(Color.white.opacity(0.1))

                        VStack(spacing: 0) {
                            if let data = browser.imageData {
                                ImageContentView(
                                    fileName: browser.viewingFileName ?? "image",
                                    imageData: data,
                                    accentColor: appState.accentColor,
                                    onClose: { browser.closeFile() },
                                    onDownload: { downloadCurrentFile() }
                                )
                            } else if browser.isUnsupportedFile {
                                UnsupportedFileView(
                                    fileName: browser.viewingFileName ?? "file",
                                    accentColor: appState.accentColor,
                                    onClose: { browser.closeFile() },
                                    onDownload: { downloadCurrentFile() }
                                )
                            } else if let content = browser.fileContent {
                                FileContentView(
                                    fileName: browser.viewingFileName ?? "file",
                                    content: content,
                                    accentColor: appState.accentColor,
                                    onClose: { browser.closeFile() },
                                    onDownload: { downloadCurrentFile() },
                                    onEdit: browser.viewingFilePath.map { path in
                                { appState.openFileEditor(path: path) }
                            },
                            onViewDiff: browser.gitChangedFileForViewing().map { file in
                                        { browser.gitManager.fetchFileDiff(file) }
                                    },
                                    onSelectionChange: { browser.currentSelection = $0 }
                                )
                            } else if browser.gitManager.showLog {
                                GitLogView(gitManager: browser.gitManager, accentColor: appState.accentColor)
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .followsActiveHost(appState: appState, browser: browser)
    }

    private func downloadCurrentFile() {
        if let path = browser.viewingFilePath {
            browser.downloadPath(path, isDirectory: false)
        }
    }
}

// MARK: - File Preview Overlay (Space bar)

/// Full-screen overlay that shows file content over everything else.
/// Triggered by pressing Space while viewing a file in the file browser.
/// Press Space or Escape to dismiss.
struct FilePreviewOverlay: View {
    let fileName: String
    let content: String
    let accentColor: Color
    let onClose: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.92)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                // Header
                HStack {
                    Image(systemName: iconForFile(fileName))
                        .font(.system(size: 13))
                        .foregroundColor(accentColor)
                    Text(fileName)
                        .font(.system(size: 13, weight: .medium, design: .monospaced))
                        .foregroundColor(.white.opacity(0.9))
                    Spacer()
                    Text("Space or Esc to close")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(.gray.opacity(0.4))
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 12))
                            .foregroundColor(.gray.opacity(0.6))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 10)

                Divider().background(accentColor.opacity(0.3))

                // File content with syntax highlighting
                ScrollView {
                    Text(attributedContent)
                        .font(.system(size: 13, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(24)
                }
            }
        }
    }

    private var attributedContent: AttributedString {
        return SyntaxHighlighter.highlight(content, fileName: fileName)
    }
}


// MARK: - Following the active host, and a host with no favorites

private struct FollowsActiveHost: ViewModifier {
    @ObservedObject var appState: AppState
    let browser: FileBrowserManager

    /// The front tmux session on the host itself (not a container's),
    /// whose folder is the first suggestion.
    private var session: String? {
        guard let s = appState.activeSession, case .host = s.source else { return nil }
        return s.name
    }

    func body(content: Content) -> some View {
        content
            .onAppear { browser.followActiveHost(session: session) }
            .onChange(of: appState.activeHost?.id) { browser.followActiveHost(session: session) }
            .onChange(of: browser.activeFolders.isEmpty) { browser.followActiveHost(session: session) }
    }
}

extension View {
    /// Keep the file browser on the active host's files
    /// (`FileBrowserManager.followActiveHost`).
    func followsActiveHost(appState: AppState, browser: FileBrowserManager) -> some View {
        modifier(FollowsActiveHost(appState: appState, browser: browser))
    }
}

/// What the favorites area shows on a host with none: what favorites are
/// for, and folders on this host worth one, a click each. Deliberately
/// roomier than a row — it's the moment someone learns the feature.
struct NoFavoritesView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var browser: FileBrowserManager

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("No favorites on \(appState.activeHost?.label ?? "this Mac") yet")
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .foregroundColor(.white.opacity(0.8))
            Text("Favorites are the folders you come back to: one click opens them. Until you add one, this machine opens at /.")
                .font(.system(size: 10, design: .monospaced))
                .foregroundColor(.gray.opacity(0.55))
                .fixedSize(horizontal: false, vertical: true)

            if !browser.suggestedFolders.isEmpty {
                Text("SUGGESTED")
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundColor(.gray.opacity(0.45))
                    .tracking(1)
                    .padding(.top, 2)
                FlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(browser.suggestedFolders) { folder in
                        Button(action: { browser.adoptSuggestion(folder) }) {
                            HStack(spacing: 5) {
                                Image(systemName: "heart")
                                    .font(.system(size: 9))
                                Text(folder.label)
                                    .font(.system(size: 11, design: .monospaced))
                                if !folder.why.isEmpty {
                                    Text(folder.why)
                                        .font(.system(size: 9, design: .monospaced))
                                        .foregroundColor(.gray.opacity(0.5))
                                }
                            }
                            .foregroundColor(appState.accentColor)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(appState.accentColor.opacity(0.1))
                            .cornerRadius(5)
                        }
                        .buttonStyle(.plain)
                        .help("Add \(folder.path) to favorites and open it")
                    }
                }
            }

            Text(browser.suggestedFolders.isEmpty
                 ? "Add one with +, or with ♡ while you're in a folder."
                 : "Or add any folder with +, or with ♡ while you're in it.")
                .font(.system(size: 9, design: .monospaced))
                .foregroundColor(.gray.opacity(0.4))
        }
        .frame(maxWidth: .infinity, minHeight: 110, alignment: .topLeading)
    }
}
