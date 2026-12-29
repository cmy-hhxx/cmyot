//
//  ContentViewController.swift
//
//  CotEditor
//  https://coteditor.com
//
//  Created by 1024jp on 2024-05-04.
//
//  ---------------------------------------------------------------------------
//
//  © 2024-2026 1024jp
//
//  Licensed under the Apache License, Version 2.0 (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//  https://www.apache.org/licenses/LICENSE-2.0
//
//  Unless required by applicable law or agreed to in writing, software
//  distributed under the License is distributed on an "AS IS" BASIS,
//  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//  See the License for the specific language governing permissions and
//  limitations under the License.
//

import AppKit
import ControlUI
import SwiftUI

enum WorkspaceCenterKind: String, CaseIterable, Identifiable {
    case weeklyReports = "周报中心"
    case documents = "文档中心"
    case dashboard = "数据看板"
    
    var id: String { self.rawValue }
}


enum WorkspaceCenterIcons {
    
    private static let defaultSize = NSSize(width: 18, height: 18)
    @MainActor private static var iconCache: [String: NSImage] = [:]
    
    
    /// Renders an SF Symbol inside a `size` toolbar canvas at its natural optical size.
    ///
    /// Rest states stay pure monochrome templates (`isTemplate = true`) so macOS vibrancy, Light/Dark
    /// ink, hover highlights, and inactive-window dimming match native system toolbar icons; active
    /// states preserve `isTemplate = false` and apply `StudioPaletteManager.shared.activeNSAccentColor`.
    @MainActor
    private static func systemGlyphIcon(
        _ name: String,
        isActive: Bool = false,
        size: NSSize = defaultSize
    ) -> NSImage {
        let accentKey = isActive ? StudioPaletteManager.shared.selectedID.rawValue : "template"
        let cacheKey = "\(name)|\(accentKey)|\(Int(size.width.rounded()))x\(Int(size.height.rounded()))"
        if let cached = self.iconCache[cacheKey] {
            return cached
        }
        let pointSize = 14.0 * size.height / 18.0
        var config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .regular)
        if isActive {
            config = config.applying(
                NSImage.SymbolConfiguration(paletteColors: [StudioPaletteManager.shared.activeNSAccentColor])
            )
        }
        guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
        else {
            let fallback = NSImage(size: size)
            fallback.isTemplate = !isActive
            return fallback
        }
        let image = NSImage(size: size, flipped: false) { rect in
            let symbolSize = symbol.size
            let scale = min(
                1.0,
                rect.width / max(symbolSize.width, 1),
                rect.height / max(symbolSize.height, 1)
            )
            let drawSize = NSSize(width: symbolSize.width * scale, height: symbolSize.height * scale)
            let drawRect = NSRect(
                x: rect.midX - drawSize.width * 0.5,
                y: rect.midY - drawSize.height * 0.5,
                width: drawSize.width,
                height: drawSize.height
            )
            symbol.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
            return true
        }
        image.isTemplate = !isActive
        self.iconCache[cacheKey] = image
        return image
    }
    
    
    /// SF Symbol icon for 编辑 / 只读 (`pencil` vs `lock.fill`).
    @MainActor
    static func editableIcon(isEditable: Bool, size: NSSize = defaultSize) -> NSImage {
        if isEditable {
            self.systemGlyphIcon("pencil", isActive: false, size: size)
        } else {
            self.systemGlyphIcon("lock.fill", isActive: true, size: size)
        }
    }
    
    
    /// SF Symbol icon for 看板 (`chart.bar` / `chart.bar.fill`).
    @MainActor
    static func analyticsDashboardIcon(isActive: Bool, size: NSSize = defaultSize) -> NSImage {
        self.systemGlyphIcon(isActive ? "chart.bar.fill" : "chart.bar", isActive: isActive, size: size)
    }
    
    
    /// SF Symbol icon for 外观 (`sun.max` / `moon`).
    @MainActor
    static func appearanceModeIcon(isDark: Bool, size: NSSize = defaultSize) -> NSImage {
        self.systemGlyphIcon(isDark ? "moon" : "sun.max", isActive: false, size: size)
    }
    
    
    /// SF Symbol icon for 周报 (`calendar` / `calendar.badge.checkmark`).
    @MainActor
    static func weeklyReportIcon(isActive: Bool, size: NSSize = defaultSize) -> NSImage {
        self.systemGlyphIcon(
            isActive ? "calendar.badge.checkmark" : "calendar",
            isActive: isActive,
            size: size
        )
    }
    
    
    /// SF Symbol icon for 文档 (`doc.on.doc` / `doc.on.doc.fill`).
    @MainActor
    static func documentCenterIcon(isActive: Bool, size: NSSize = defaultSize) -> NSImage {
        self.systemGlyphIcon(isActive ? "doc.on.doc.fill" : "doc.on.doc", isActive: isActive, size: size)
    }
    
    
    /// SF Symbol icon for 终端 (`apple.terminal`).
    @MainActor
    static func terminalIcon(size: NSSize = defaultSize) -> NSImage {
        self.systemGlyphIcon("apple.terminal", size: size)
    }
    
    
    /// SF Symbol gear icon for 设置 (`gearshape`).
    @MainActor
    static func settingsIcon(size: NSSize = defaultSize) -> NSImage {
        self.systemGlyphIcon("gearshape", size: size)
    }
    
    
    /// SF Symbol icon for 显示选项 / 字号 (`textformat.size`).
    @MainActor
    static func displayOptionsIcon(size: NSSize = defaultSize) -> NSImage {
        self.systemGlyphIcon("textformat.size", size: size)
    }
}


final class ContentViewController: NSSplitViewController {
    
    static let didChangeActiveCenterNotification = Notification.Name("CotEditorContentViewControllerDidChangeActiveCenter")
    
    // MARK: Public Properties
    
    var document: DataDocument?  { didSet { self.updateDocument(from: oldValue) } }
    
    /// Whether the terminal panel is currently part of the window.
    var isTerminalVisible: Bool  { self.terminalItem != nil }
    
    /// Which in-window workspace center (if any) is currently open.
    private(set) var activeCenter: WorkspaceCenterKind?
    
    var documentViewController: DocumentViewController? {
        
        self.splitViewItems.first?.viewController as? DocumentViewController
    }
    
    
    // MARK: Private Properties
    
    private var terminalItem: NSSplitViewItem?
    private var terminalViewController: TerminalViewController?
    private var windowCloseObserver: (any NSObjectProtocol)?
    private var centerEscMonitor: Any?
    private var centerHostView: NSHostingView<WorkspaceCenterHostView>?
    private var wallpaperBackdropView: EditorWallpaperBackdropView?
    private let centerHostModel = WorkspaceCenterHostModel()
    private lazy var weeklyReportState = WeeklyReportCenterState()
    private lazy var documentCenterState = DocumentCenterState()
    
    
    // MARK: Lifecycle
    
    init(document: DataDocument?) {
        
        self.document = document
        
        super.init(nibName: nil, bundle: nil)
    }
    
    
    required init?(coder: NSCoder) {
        
        fatalError("init(coder:) has not been implemented")
    }
    
    
    override func loadView() {
        
        let container = NSView()
        container.frame.size = NSSize(width: 640, height: 600)
        self.view = container
        
        let splitView = self.splitView
        splitView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(splitView)
        NSLayoutConstraint.activate([
            splitView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            splitView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            splitView.topAnchor.constraint(equalTo: container.topAnchor),
            splitView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
    }
    
    
    override func viewDidLoad() {
        
        super.viewDidLoad()
        
        self.splitView.isVertical = false
        self.splitViewItems = [
            NSSplitViewItem(viewController: .viewController(document: self.document)),
        ]
        
        let wallpaperView = EditorWallpaperBackdropView(frame: .zero)
        wallpaperView.translatesAutoresizingMaskIntoConstraints = false
        self.view.addSubview(wallpaperView, positioned: .below, relativeTo: self.splitView)
        NSLayoutConstraint.activate([
            wallpaperView.leadingAnchor.constraint(equalTo: self.view.leadingAnchor),
            wallpaperView.trailingAnchor.constraint(equalTo: self.view.trailingAnchor),
            wallpaperView.topAnchor.constraint(equalTo: self.view.topAnchor),
            wallpaperView.bottomAnchor.constraint(equalTo: self.view.bottomAnchor),
        ])
        self.wallpaperBackdropView = wallpaperView
    }
    
    
    override func viewDidAppear() {
        
        super.viewDidAppear()
        
        if self.windowCloseObserver == nil, let window = self.view.window {
            self.windowCloseObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification,
                                                                             object: window,
                                                                             queue: .main)
            { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.hideTerminal()
                }
            }
        }
        if self.activeCenter != nil {
            self.installCenterEscMonitor()
        }
    }
    
    
    override func viewDidDisappear() {
        
        super.viewDidDisappear()
        
        if let observer = self.windowCloseObserver {
            NotificationCenter.default.removeObserver(observer)
            self.windowCloseObserver = nil
        }
        
        // never leave a shell alive behind a closed or replaced window
        self.hideTerminal()
        self.removeCenterEscMonitor()
    }
    
    
    isolated deinit {
        
        if let observer = self.windowCloseObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let monitor = self.centerEscMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }
    
    
    // MARK: Toolbar & UI Validation
    
    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        
        if let toolbarItem = item as? NSToolbarItem,
           toolbarItem.action == #selector(toggleWeeklyReportCenter(_:))
            || toolbarItem.action == #selector(toggleDocumentCenter(_:))
            || toolbarItem.action == #selector(toggleAnalyticsDashboard(_:))
        {
            return self.validateCenterToolbarItem(toolbarItem)
        }
        return super.validateUserInterfaceItem(item)
    }
    
    
    /// Updates the toggle state of the in-window Weekly Report Center, Document Center, and Analytics Dashboard toolbar items.
    func validateCenterToolbarItem(_ item: NSToolbarItem) -> Bool {
        
        switch item.action {
            case #selector(toggleWeeklyReportCenter(_:)):
                (item as? StatableToolbarItem)?.state = (self.activeCenter == .weeklyReports) ? .on : .off
                return true
            case #selector(toggleDocumentCenter(_:)):
                (item as? StatableToolbarItem)?.state = (self.activeCenter == .documents) ? .on : .off
                return true
            case #selector(toggleAnalyticsDashboard(_:)):
                (item as? StatableToolbarItem)?.state = (self.activeCenter == .dashboard) ? .on : .off
                return true
            default:
                return true
        }
    }
    
    
    // MARK: In-Window Workspace Centers (Weekly Reports, Documents & Analytics Dashboard)
    
    @IBAction func toggleWeeklyReportCenter(_ sender: Any?) {
        
        if self.activeCenter == .weeklyReports {
            self.hideInWindowCenter()
        } else {
            self.showInWindowCenter(.weeklyReports)
        }
    }
    
    
    @IBAction func toggleDocumentCenter(_ sender: Any?) {
        
        if self.activeCenter == .documents {
            self.hideInWindowCenter()
        } else {
            self.showInWindowCenter(.documents)
        }
    }
    
    
    @IBAction func toggleAnalyticsDashboard(_ sender: Any?) {
        
        if self.activeCenter == .dashboard {
            self.hideInWindowCenter()
        } else {
            self.showInWindowCenter(.dashboard)
        }
    }
    
    
    /// Opens Weekly Report Center, Document Center, or Analytics Dashboard directly inside this window (no separate window).
    func showInWindowCenter(
        _ kind: WorkspaceCenterKind,
        weeklyMode: WeeklyReportWindowController.InitialMode = .history,
        selectingReportID: String? = nil
    ) {
        self.activeCenter = kind
        
        switch kind {
            case .weeklyReports:
                if CotLocalDatabase.shared.weeklyReports.isEmpty {
                    CotLocalDatabase.shared.reloadWeeklyReports()
                }
                self.weeklyReportState.isGeneratorActive = (weeklyMode == .generator)
                self.weeklyReportState.rebuildGroups()
                if let selectingReportID {
                    self.weeklyReportState.selectedReportID = selectingReportID
                } else if self.weeklyReportState.selectedReportID == nil {
                    self.weeklyReportState.selectedReportID = CotLocalDatabase.shared.weeklyReports.first?.id
                }
                self.weeklyReportState.refreshOpenSources()
            case .documents:
                self.documentCenterState.refresh()
            case .dashboard:
                DashboardHeroCoverStore.shared.reloadFromDatabaseIfNeeded()
                AnalyticsManager.shared.flushPendingStats()
                AnalyticsManager.shared.reloadFromDatabase()
        }
        
        self.centerHostModel.selectedKind = kind
        if let existing = self.centerHostView {
            existing.alphaValue = 1
            existing.isHidden = false
        } else {
            let rootView = self.makeCenterHostView()
            let hostingView = NSHostingView(rootView: rootView)
            hostingView.translatesAutoresizingMaskIntoConstraints = false
            hostingView.wantsLayer = true
            self.view.addSubview(hostingView, positioned: .above, relativeTo: self.splitView)
            NSLayoutConstraint.activate([
                hostingView.leadingAnchor.constraint(equalTo: self.view.leadingAnchor),
                hostingView.trailingAnchor.constraint(equalTo: self.view.trailingAnchor),
                hostingView.topAnchor.constraint(equalTo: self.view.safeAreaLayoutGuide.topAnchor),
                hostingView.bottomAnchor.constraint(equalTo: self.view.safeAreaLayoutGuide.bottomAnchor),
            ])
            self.centerHostView = hostingView
        }
        
        if let host = self.centerHostView, let layer = host.layer {
            host.layoutSubtreeIfNeeded()
            let anim = CAKeyframeAnimation(keyPath: "transform.scale")
            anim.values = [0.988, 1.0]
            anim.keyTimes = [0.0, 1.0]
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0.0
            fade.toValue = 1.0
            let group = CAAnimationGroup()
            group.animations = [anim, fade]
            group.duration = 0.20
            group.timingFunction = CAMediaTimingFunction(controlPoints: 0.25, 0.8, 0.25, 1.0)
            layer.removeAllAnimations()
            layer.add(group, forKey: "centerArrive")
        }
        
        self.splitView.isHidden = true
        self.view.window?.invalidateCursorRects(for: self.view)
        NSCursor.arrow.set()
        
        self.installCenterEscMonitor()
        self.view.window?.toolbar?.validateVisibleItems()
        NotificationCenter.default.post(name: Self.didChangeActiveCenterNotification, object: self)
    }
    
    
    /// Opens Document Center directly into the unified Plan-Before-Apply Compaction Preview.
    func openDocumentCenterForCompaction() {
        
        self.showInWindowCenter(.documents)
        self.documentCenterState.autoTriggerCompactionToken &+= 1
    }
    
    
    /// Closes any open in-window center and returns focus to the active editor pane.
    func hideInWindowCenter() {
        
        let previousCenter = self.activeCenter
        self.activeCenter = nil
        self.centerHostModel.selectedKind = nil
        self.centerHostModel.popSubLayer = nil
        self.removeCenterEscMonitor()
        self.splitView.isHidden = false
        
        // Tear down the hosted SwiftUI hierarchy completely so heavy center views
        // (Dashboard / Weekly Report / Document Center) release their AttributeGraph and IOSurfaces.
        if let host = self.centerHostView {
            host.layer?.removeAllAnimations()
            host.removeFromSuperview()
            self.centerHostView = nil
        }
        if previousCenter == .dashboard {
            DashboardHeroCoverStore.shared.releaseDecodedImage()
        }
        
        self.view.window?.invalidateCursorRects(for: self.view)
        
        self.view.window?.toolbar?.validateVisibleItems()
        NotificationCenter.default.post(name: Self.didChangeActiveCenterNotification, object: self)
        if let textView = self.documentViewController?.focusedTextView {
            self.view.window?.makeFirstResponderDiscardingMarkedText(textView)
        }
    }
    
    
    private func makeCenterHostView() -> WorkspaceCenterHostView {
        
        WorkspaceCenterHostView(
            hostModel: self.centerHostModel,
            weeklyReportState: self.weeklyReportState,
            documentCenterState: self.documentCenterState,
            onDismiss: { [weak self] in
                self?.hideInWindowCenter()
            },
            onOpenWeeklyReport: { [weak self] report in
                guard let self else { return }
                self.documentViewController?.openStoredWeeklyReport(report)
                self.hideInWindowCenter()
            },
            onOpenManagedDocument: { [weak self] liveDoc, record in
                guard let self, let docVC = self.documentViewController else { return }
                if let liveDoc {
                    docVC.openOrFocusDocument(liveDoc)
                } else if let record {
                    docVC.openStoredDocumentRecord(record)
                }
                self.hideInWindowCenter()
            },
            onOpenAllManagedDocuments: { [weak self] items in
                guard let self, let docVC = self.documentViewController else { return }
                let entries = items.map { item in
                    (liveDoc: self.documentCenterState.liveDocument(for: item.id), record: item.storedRecord)
                }
                let preferredRecordID = items.first(where: { $0.id == self.documentCenterState.selectedID })?.dbRecordID
                docVC.openAllManagedDocuments(entries, focusing: preferredRecordID)
                self.hideInWindowCenter()
            },
            onDeleteManagedDocument: { [weak self] item in
                self?.deleteManagedDocument(item)
            },
            onCreateNewDocument: { [weak self] in
                guard let self, let docVC = self.documentViewController else { return }
                if let created = try? (NSDocumentController.shared as? DocumentController)?.openUntitledDocumentAndDisplay(false) as? Document {
                    docVC.openOrFocusDocument(created, splitRight: false)
                    AnalyticsManager.shared.recordFileCreated()
                }
                self.hideInWindowCenter()
            }
        )
    }
    
    
    private func deleteManagedDocument(_ item: DocumentCenterState.ManagedDocumentItem) {
        
        let liveDoc = self.documentCenterState.liveDocument(for: item.id)
        
        let finishDeletion: () -> Void = { [weak self] in
            if let liveDoc {
                var closedInPane = false
                for window in NSApp.orderedWindows {
                    guard let docVC = (window.windowController as? DocumentWindowController)?.documentViewController else { continue }
                    if docVC.paneDocuments.contains(where: { $0 === liveDoc }) {
                        docVC.closeDocumentFromCenter(liveDoc)
                        closedInPane = true
                    }
                }
                if !closedInPane {
                    liveDoc.updateChangeCount(.changeCleared)
                    liveDoc.hasUncommittedChanges = false
                    liveDoc.close()
                }
            }
            
            CotLocalDatabase.shared.trashDocument(id: item.dbRecordID ?? item.id, filePath: item.filePath)
            self?.documentCenterState.refresh()
        }
        
        if let liveDoc, item.filePath != nil, item.isDirty, let docVC = self.documentViewController {
            docVC.reviewDocuments([liveDoc]) { canClose in
                guard canClose else { return }
                finishDeletion()
            }
        } else {
            finishDeletion()
        }
    }
    
    
    private func installCenterEscMonitor() {
        
        self.removeCenterEscMonitor()
        self.centerEscMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard
                let self,
                self.activeCenter != nil,
                event.window === self.view.window,
                event.keyCode == 53  // Escape
            else { return event }
            
            if let responder = event.window?.firstResponder as? NSTextView {
                if responder.hasMarkedText() {
                    return event
                }
                if responder.isEditable {
                    event.window?.makeFirstResponder(nil)
                    return nil
                }
            }
            if self.centerHostModel.popSubLayer?() == true {
                return nil
            }
            self.hideInWindowCenter()
            return nil
        }
    }
    
    
    private func removeCenterEscMonitor() {
        
        if let monitor = self.centerEscMonitor {
            NSEvent.removeMonitor(monitor)
            self.centerEscMonitor = nil
        }
    }
    
    
    // MARK: Split View Controller Methods
    
    override func splitView(_ splitView: NSSplitView, effectiveRect proposedEffectiveRect: NSRect, forDrawnRect drawnRect: NSRect, ofDividerAt dividerIndex: Int) -> NSRect {
        
        // The terminal panel is resizable; the status bar boundary is not.
        if let terminalItem = self.terminalItem,
           let index = self.splitViewItems.firstIndex(where: { $0 === terminalItem }),
           dividerIndex == index - 1
        {
            return proposedEffectiveRect
        }
        
        // avoid showing draggable cursor for the status bar boundary
        return .zero
    }
    
    
    // MARK: Terminal
    
    /// Shows the terminal panel when hidden, and hides (and terminates) it when shown.
    ///
    /// - Parameter sender: The action sender.
    @IBAction func toggleTerminal(_ sender: Any?) {
        
        if self.isTerminalVisible {
            self.hideTerminal()
        } else {
            self.showTerminal()
        }
    }
    
    
    /// Inserts the terminal panel below the editor and starts a fresh shell.
    func showTerminal() {
        
        guard
            self.terminalItem == nil,
            self.view.window != nil
        else { return }
        
        let viewController = TerminalViewController()
        viewController.onProcessTerminated = { [weak self] in
            self?.hideTerminal()
        }
        viewController.themeProvider = { [weak self] in
            self?.documentViewController?.currentTheme
        }
        viewController.fontProvider = { [weak self] in
            self?.documentViewController?.focusedTextView?.font
        }
        
        let item = NSSplitViewItem(viewController: viewController)
        item.canCollapse = false
        item.minimumThickness = 80
        // the editor takes the extra height when the window resizes; the panel keeps its own
        item.holdingPriority = NSLayoutConstraint.Priority(260)
        
        self.insertSplitViewItem(item, at: min(1, self.splitViewItems.count))

        self.terminalItem = item
        self.terminalViewController = viewController
        NotificationCenter.default.post(name: Self.didChangeActiveCenterNotification, object: self)
        
        viewController.start(in: self.terminalWorkingDirectory)
        
        // The split view only knows the new item's size after a layout pass, so set the
        // divider on the next run loop turn and once more after the panel is drawn.
        DispatchQueue.main.async { [weak self] in
            self?.view.layoutSubtreeIfNeeded()
            self?.applyTerminalHeight()
            
            DispatchQueue.main.async {
                self?.view.layoutSubtreeIfNeeded()
                self?.applyTerminalHeight()
            }
        }
    }
    
    
    /// Opens the built-in terminal panel if needed, focuses it, and dispatches `command` into the shell.
    func launchCommandInTerminal(_ command: String) {
        
        let wasHidden = !self.isTerminalVisible
        if wasHidden {
            self.showTerminal()
        }
        let delay: TimeInterval = wasHidden ? 0.35 : 0.05
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            self.view.window?.makeKeyAndOrderFront(nil)
            self.terminalViewController?.focus()
            self.terminalViewController?.sendCommand(command)
        }
    }
    
    
    /// Removes the terminal panel and terminates its shell.
    func hideTerminal() {
        
        guard let item = self.terminalItem else { return }
        
        self.terminalItem = nil
        let viewController = self.terminalViewController
        self.terminalViewController = nil
        NotificationCenter.default.post(name: Self.didChangeActiveCenterNotification, object: self)
        
        // terminate the shell before the view (and its PTY) goes away
        viewController?.shutdown()
        self.removeSplitViewItem(item)
        
        if let textView = self.documentViewController?.focusedTextView {
            self.view.window?.makeFirstResponder(textView)
        }
    }
    
    
    /// The process identifier of the terminal's shell, for tests and diagnostics.
    var terminalShellProcessIdentifier: pid_t? {
        
        self.terminalViewController?.shellProcessIdentifier
    }
    
    
    /// The folder a new terminal starts in: the document's folder, or the home folder.
    private var terminalWorkingDirectory: URL? {
        
        guard let fileURL = (self.document as? Document)?.fileURL else { return nil }
        
        return fileURL.deletingLastPathComponent()
    }
    
    
    /// Gives the terminal panel a sensible share of the window height.
    private func applyTerminalHeight() {
        
        guard
            let item = self.terminalItem,
            let index = self.splitViewItems.firstIndex(where: { $0 === item }),
            index > 0
        else { return }
        
        let height = self.splitView.bounds.height
        guard height > 0 else { return }
        
        let statusBarHeight = (self.parent as? WindowContentViewController)?.statusBarHeight ?? 0
        let panelHeight = min(240, max(140, height * 0.3))
        
        self.splitView.setPosition(max(0, height - statusBarHeight - panelHeight), ofDividerAt: index - 1)
    }
    
    
    // MARK: Private Methods
    
    /// Updates the document in children.
    ///
    /// - Parameter oldDocument: The previous document.
    private func updateDocument(from oldDocument: DataDocument?) {
        
        guard oldDocument != self.document else { return }
        
        if let existing = self.documentViewController,
           let newDocument = self.document as? Document,
           existing.document === newDocument || existing.paneDocuments.contains(where: { $0 === newDocument })
        {
            return
        }
        
        guard self.isViewLoaded, !self.splitViewItems.isEmpty else { return }
        self.splitViewItems[0] = NSSplitViewItem(viewController: .viewController(document: self.document))
    }
}


private extension NSViewController {
    
    /// Creates a new view controller with the passed-in document.
    ///
    /// - Parameter document: The represented document.
    /// - Returns: A view controller.
    static func viewController(document: DataDocument?) -> sending NSViewController {
        
        switch document {
            case let document as Document:
                DocumentViewController(document: document)
            case let document as PreviewDocument:
                NSHostingController(rootView: FilePreviewView(item: document))
            case .none:
                NSHostingController(rootView: NoDocumentView())
            default:
                preconditionFailure()
        }
    }
}


@MainActor @Observable
private final class WorkspaceCenterHostModel {
    var selectedKind: WorkspaceCenterKind?
    var popSubLayer: (() -> Bool)?
}


private struct WorkspaceCenterHostView: View {
    
    let hostModel: WorkspaceCenterHostModel
    let weeklyReportState: WeeklyReportCenterState
    let documentCenterState: DocumentCenterState
    
    var onDismiss: () -> Void
    var onOpenWeeklyReport: (StoredWeeklyReport) -> Void
    var onOpenManagedDocument: (Document?, StoredDocumentRecord?) -> Void
    var onOpenAllManagedDocuments: ([DocumentCenterState.ManagedDocumentItem]) -> Void
    var onDeleteManagedDocument: (DocumentCenterState.ManagedDocumentItem) -> Void
    var onCreateNewDocument: () -> Void
    
    var body: some View {
        
        Group {
            switch self.hostModel.selectedKind {
                case .weeklyReports:
                    WeeklyReportCenterView(
                        state: self.weeklyReportState,
                        onOpenReport: self.onOpenWeeklyReport,
                        onDismiss: self.onDismiss
                    )
                case .documents:
                    DocumentCenterView(
                        state: self.documentCenterState,
                        onOpenDocument: self.onOpenManagedDocument,
                        onOpenAllDocuments: self.onOpenAllManagedDocuments,
                        onDeleteDocument: self.onDeleteManagedDocument,
                        onCreateNewDocument: self.onCreateNewDocument,
                        onDismiss: self.onDismiss
                    )
                case .dashboard:
                    AnalyticsDashboardView(
                        isEmbeddedInSettings: false,
                        onDismiss: self.onDismiss,
                        onOpenDocument: { record in
                            self.onOpenManagedDocument(nil, record)
                        },
                        onOpenWeeklyReport: self.onOpenWeeklyReport
                    )
                case nil:
                    Color.clear
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
        .environment(\.registerWorkspaceCenterEscPop) { [weak hostModel = self.hostModel] handler in
            hostModel?.popSubLayer = handler
        }
    }
}


/// Composites the active editor theme ground with `WallpaperManager`'s pre-blurred artwork
/// via GPU-backed `CALayer.contents` (avoiding a full-window CPU `draw(_:)` `IOSurface` backing store).
@MainActor
private final class EditorWallpaperBackdropView: NSView {
    
    private var wallpaperObserver: (any NSObjectProtocol)?
    private var themeBgObserver: NSKeyValueObservation?
    private let imageLayer = CALayer()
    
    override var wantsUpdateLayer: Bool { true }
    
    
    override init(frame frameRect: NSRect) {
        
        super.init(frame: frameRect)
        
        self.wantsLayer = true
        self.layerContentsRedrawPolicy = .onSetNeedsDisplay
        self.imageLayer.contentsGravity = .resize
        self.imageLayer.magnificationFilter = .linear
        self.imageLayer.minificationFilter = .trilinear
        self.layer?.masksToBounds = true
        self.layer?.addSublayer(self.imageLayer)
        
        self.wallpaperObserver = NotificationCenter.default.addObserver(
            forName: WallpaperManager.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.needsDisplay = true
            }
        }
    }
    
    
    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    
    isolated deinit {
        if let observer = self.wallpaperObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }
    
    
    override func viewDidMoveToWindow() {
        
        super.viewDidMoveToWindow()
        self.themeBgObserver = nil
        if let docWindow = self.window as? DocumentWindow {
            self.themeBgObserver = docWindow.observe(\.backgroundColor, options: [.new]) { [weak self] _, _ in
                MainActor.assumeIsolated {
                    self?.needsDisplay = true
                }
            }
        }
        self.needsDisplay = true
    }
    
    
    override func layout() {
        
        super.layout()
        self.updateBackdropLayers()
    }
    
    
    override func updateLayer() {
        
        self.updateBackdropLayers()
    }
    
    
    private func updateBackdropLayers() {
        
        guard let rootLayer = self.layer else { return }
        if self.imageLayer.superlayer !== rootLayer {
            rootLayer.masksToBounds = true
            rootLayer.addSublayer(self.imageLayer)
        }
        
        let baseColor = (self.window as? DocumentWindow)?.contentBackgroundColor ?? .textBackgroundColor
        let spec = WallpaperManager.shared.spec
        
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        
        rootLayer.backgroundColor = baseColor.cgColor
        
        guard spec.isEnabled,
              let artwork = WallpaperManager.shared.activeBackdropImage(),
              let cgImage = artwork.cgImage(forProposedRect: nil, context: nil, hints: nil)
        else {
            self.imageLayer.isHidden = true
            self.imageLayer.contents = nil
            return
        }
        
        let drawRect = WallpaperManager.framedDrawRect(
            imageSize: artwork.size,
            viewportSize: self.bounds.size,
            scale: spec.scale,
            panX: spec.panX,
            panY: spec.panY,
            isFlippedY: self.isFlipped,
            displayMode: spec.displayMode
        )
        guard !drawRect.isEmpty else {
            self.imageLayer.isHidden = true
            self.imageLayer.contents = nil
            return
        }
        
        self.imageLayer.isHidden = false
        self.imageLayer.contents = cgImage
        self.imageLayer.frame = drawRect
        self.imageLayer.opacity = Float(spec.opacity)
    }
}
