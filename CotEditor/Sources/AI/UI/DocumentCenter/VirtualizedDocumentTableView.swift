//
//  VirtualizedDocumentTableView.swift
//
//  CotEditor
//  https://coteditor.com
//
//  ---------------------------------------------------------------------------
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
import SwiftUI

/// High-scent row descriptor fed into `VirtualizedDocumentTableView` (100% precomputed, zero `content` scan).
struct VirtualizedDocumentRowModel: Identifiable, Equatable {
    let id: String
    let primaryTitle: String
    var disambiguationTag: String? = nil
    let originBadge: String
    let secondaryLine: String
    let topicTag: String
    let timeText: String
    let sizeOrHitText: String
    let isSearchHitCount: Bool
    let isDiskFile: Bool
    let isPinned: Bool
    let isArchived: Bool
    let isTrashed: Bool
    let isOpenNow: Bool
    let isDirty: Bool
    let isMissingOnDisk: Bool
}


/// Native AppKit `NSTableView` wrapper delivering:
/// - **Finder Multi-Column Table** (`layoutStyle == .finderColumns`, `36pt` rows with crisp column headers: 名称 · 位置与摘要 · 文件夹 · 修改时间 · 字数)
/// - **Compact Split-Reader Master List** (`layoutStyle == .compactMaster`, `50pt` rows with zero title duplication)
/// - True cell recycling (**List Virtualization**), **`0ms` single-click selection**, `doubleAction` open, and context menu.
struct VirtualizedDocumentTableView: NSViewRepresentable {
    
    enum LayoutStyle: Equatable {
        case finderColumns
        case compactMaster
    }
    
    let rows: [VirtualizedDocumentRowModel]
    let selectedID: String?
    let availableTopics: [String]
    var layoutStyle: LayoutStyle = .compactMaster
    let isDark: Bool
    let onSelect: (String) -> Void
    let onOpen: (String) -> Void
    var onQuickLook: ((String) -> Void)? = nil
    let onTogglePin: (String) -> Void
    let onAssignTopic: (String, String) -> Void
    let onArchiveOrRestore: (String) -> Void
    let onRename: (String) -> Void
    let onTrash: (String) -> Void
    let onRestoreTrash: (String) -> Void
    let onPermanentlyDelete: (String) -> Void
    
    fileprivate static let colName = NSUserInterfaceItemIdentifier("FinderColName")
    fileprivate static let colPreview = NSUserInterfaceItemIdentifier("FinderColPreview")
    fileprivate static let colTopic = NSUserInterfaceItemIdentifier("FinderColTopic")
    fileprivate static let colTime = NSUserInterfaceItemIdentifier("FinderColTime")
    fileprivate static let colSize = NSUserInterfaceItemIdentifier("FinderColSize")
    fileprivate static let colCompact = NSUserInterfaceItemIdentifier("CompactMasterCol")
    
    
    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }
    
    
    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.scrollerStyle = .overlay
        
        let tableView = TriageNSTableView()
        tableView.backgroundColor = .clear
        tableView.selectionHighlightStyle = .none
        tableView.style = .plain
        tableView.usesAutomaticRowHeights = false
        tableView.allowsEmptySelection = false
        tableView.allowsMultipleSelection = false
        
        self.configureColumns(on: tableView, style: self.layoutStyle)
        
        tableView.delegate = context.coordinator
        tableView.dataSource = context.coordinator
        tableView.target = context.coordinator
        tableView.doubleAction = #selector(Coordinator.handleDoubleAction(_:))
        tableView.menuProvider = { [weak coordinator = context.coordinator] row in
            coordinator?.buildContextMenu(forRow: row)
        }
        tableView.onReturnKey = { [weak coordinator = context.coordinator] in
            coordinator?.openSelectedRow()
        }
        tableView.onSpaceKey = { [weak coordinator = context.coordinator] in
            coordinator?.quickLookSelectedRow()
        }
        
        context.coordinator.tableView = tableView
        context.coordinator.installedStyle = self.layoutStyle
        scrollView.documentView = tableView
        return scrollView
    }
    
    
    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        let oldRows = coordinator.rows
        let oldIsDark = coordinator.isDark
        let oldSelectedID = coordinator.selectedID
        let oldStyle = coordinator.installedStyle
        
        coordinator.parent = self
        coordinator.rows = self.rows
        coordinator.isDark = self.isDark
        coordinator.selectedID = self.selectedID
        
        guard let tableView = coordinator.tableView else { return }
        
        if oldStyle != self.layoutStyle {
            coordinator.installedStyle = self.layoutStyle
            coordinator.isProgrammaticUpdate = true
            self.configureColumns(on: tableView, style: self.layoutStyle)
            tableView.reloadData()
            coordinator.syncSelection(in: tableView, scrollIfNeeded: true)
            coordinator.isProgrammaticUpdate = false
            return
        }
        
        let structureChanged = (oldRows.count != self.rows.count)
            || zip(oldRows, self.rows).contains(where: { $0.id != $1.id })
        
        if structureChanged {
            coordinator.isProgrammaticUpdate = true
            tableView.reloadData()
            coordinator.syncSelection(in: tableView, scrollIfNeeded: true)
            coordinator.isProgrammaticUpdate = false
        } else if oldRows != self.rows || oldIsDark != self.isDark || oldSelectedID != self.selectedID {
            coordinator.isProgrammaticUpdate = true
            let visibleRange = tableView.rows(in: tableView.visibleRect)
            if visibleRange.length > 0 {
                let upper = min(self.rows.count, visibleRange.location + visibleRange.length)
                if visibleRange.location < upper {
                    tableView.reloadData(
                        forRowIndexes: IndexSet(integersIn: visibleRange.location..<upper),
                        columnIndexes: IndexSet(integersIn: 0..<tableView.numberOfColumns)
                    )
                }
            }
            coordinator.syncSelection(in: tableView, scrollIfNeeded: oldSelectedID != self.selectedID)
            coordinator.isProgrammaticUpdate = false
        }
    }
    
    
    private func configureColumns(on tableView: NSTableView, style: LayoutStyle) {
        for col in tableView.tableColumns {
            tableView.removeTableColumn(col)
        }
        
        switch style {
            case .compactMaster:
                tableView.headerView = nil
                tableView.rowHeight = 50
                tableView.intercellSpacing = NSSize(width: 0, height: 2)
                tableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
                let col = NSTableColumn(identifier: Self.colCompact)
                col.resizingMask = .autoresizingMask
                tableView.addTableColumn(col)
                
            case .finderColumns:
                let header = NSTableHeaderView()
                tableView.headerView = header
                tableView.rowHeight = 36
                tableView.intercellSpacing = NSSize(width: 10, height: 1)
                tableView.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
                
                let nameCol = NSTableColumn(identifier: Self.colName)
                nameCol.title = "名称"
                nameCol.minWidth = 210
                nameCol.width = 290
                nameCol.resizingMask = [.autoresizingMask, .userResizingMask]
                tableView.addTableColumn(nameCol)
                
                let previewCol = NSTableColumn(identifier: Self.colPreview)
                previewCol.title = "位置与摘要"
                previewCol.minWidth = 170
                previewCol.width = 280
                previewCol.resizingMask = [.autoresizingMask, .userResizingMask]
                tableView.addTableColumn(previewCol)
                
                let topicCol = NSTableColumn(identifier: Self.colTopic)
                topicCol.title = "文件夹"
                topicCol.minWidth = 88
                topicCol.width = 108
                topicCol.resizingMask = .userResizingMask
                tableView.addTableColumn(topicCol)
                
                let timeCol = NSTableColumn(identifier: Self.colTime)
                timeCol.title = "修改时间"
                timeCol.minWidth = 82
                timeCol.width = 94
                timeCol.resizingMask = .userResizingMask
                tableView.addTableColumn(timeCol)
                
                let sizeCol = NSTableColumn(identifier: Self.colSize)
                sizeCol.title = "大小"
                sizeCol.minWidth = 70
                sizeCol.width = 82
                sizeCol.resizingMask = .userResizingMask
                tableView.addTableColumn(sizeCol)
        }
    }
    
    
    // MARK: Coordinator
    
    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var parent: VirtualizedDocumentTableView
        var rows: [VirtualizedDocumentRowModel]
        var selectedID: String?
        var isDark: Bool
        var installedStyle: LayoutStyle
        var isProgrammaticUpdate = false
        weak var tableView: TriageNSTableView?
        
        init(parent: VirtualizedDocumentTableView) {
            self.parent = parent
            self.rows = parent.rows
            self.selectedID = parent.selectedID
            self.isDark = parent.isDark
            self.installedStyle = parent.layoutStyle
        }
        
        func numberOfRows(in tableView: NSTableView) -> Int {
            self.rows.count
        }
        
        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            let id = NSUserInterfaceItemIdentifier("CotFinderRowView")
            let rowView: FinderStyleTableRowView
            if let reused = tableView.makeView(withIdentifier: id, owner: nil) as? FinderStyleTableRowView {
                rowView = reused
            } else {
                rowView = FinderStyleTableRowView()
                rowView.identifier = id
            }
            let modelID = (row >= 0 && row < self.rows.count) ? self.rows[row].id : nil
            rowView.configureRow(
                rowIndex: row,
                isFinderMultiColumn: self.installedStyle == .finderColumns,
                isRowSelected: modelID != nil && modelID == self.selectedID,
                isDark: self.isDark
            )
            return rowView
        }
        
        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard row >= 0, row < self.rows.count else { return nil }
            let model = self.rows[row]
            let isSelected = (model.id == self.selectedID)
            let colID = tableColumn?.identifier ?? VirtualizedDocumentTableView.colCompact
            
            if colID == VirtualizedDocumentTableView.colCompact {
                let id = NSUserInterfaceItemIdentifier("CotCompactMasterCell")
                let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? DocumentTriageRowCellView)
                    ?? {
                        let c = DocumentTriageRowCellView()
                        c.identifier = id
                        return c
                    }()
                cell.configure(with: model, isSelected: isSelected, isDark: self.isDark)
                return cell
            }
            
            if colID == VirtualizedDocumentTableView.colName {
                let id = NSUserInterfaceItemIdentifier("CotFinderNameCell")
                let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? FinderNameColumnCellView)
                    ?? {
                        let c = FinderNameColumnCellView()
                        c.identifier = id
                        return c
                    }()
                cell.configure(with: model, isSelected: isSelected)
                return cell
            }
            
            let id = NSUserInterfaceItemIdentifier("CotFinderTextCell_\(colID.rawValue)")
            let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? FinderPlainColumnCellView)
                ?? {
                    let c = FinderPlainColumnCellView()
                    c.identifier = id
                    return c
                }()
            
            switch colID {
                case VirtualizedDocumentTableView.colPreview:
                    let text: String = if model.isDiskFile {
                        model.originBadge.isEmpty ? model.secondaryLine : model.originBadge
                    } else {
                        model.secondaryLine
                    }
                    cell.configure(
                        text: text.isEmpty ? "—" : text,
                        alignment: .left,
                        monospacedDigits: false,
                        color: model.isMissingOnDisk ? .systemOrange : .secondaryLabelColor
                    )
                case VirtualizedDocumentTableView.colTopic:
                    cell.configure(
                        text: model.topicTag.isEmpty ? "—" : model.topicTag,
                        alignment: .left,
                        monospacedDigits: false,
                        color: .secondaryLabelColor
                    )
                case VirtualizedDocumentTableView.colTime:
                    cell.configure(
                        text: model.timeText,
                        alignment: .left,
                        monospacedDigits: true,
                        color: .tertiaryLabelColor
                    )
                case VirtualizedDocumentTableView.colSize:
                    cell.configure(
                        text: model.sizeOrHitText,
                        alignment: .right,
                        monospacedDigits: true,
                        color: model.isSearchHitCount
                            ? StudioPaletteManager.shared.activeNSAccentColor
                            : .tertiaryLabelColor,
                        isBold: model.isSearchHitCount
                    )
                default:
                    break
            }
            return cell
        }
        
        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !self.isProgrammaticUpdate, let tableView = self.tableView else { return }
            let selectedRow = tableView.selectedRow
            guard selectedRow >= 0, selectedRow < self.rows.count else { return }
            let newID = self.rows[selectedRow].id
            if newID != self.selectedID {
                let prevID = self.selectedID
                self.selectedID = newID
                self.refreshRowSelectionVisuals(previousID: prevID, currentID: newID, in: tableView)
                self.parent.onSelect(newID)
            }
        }
        
        func syncSelection(in tableView: NSTableView, scrollIfNeeded: Bool) {
            guard let selectedID = self.selectedID,
                  let idx = self.rows.firstIndex(where: { $0.id == selectedID })
            else {
                tableView.deselectAll(nil)
                return
            }
            if tableView.selectedRow != idx {
                tableView.selectRowIndexes(IndexSet(integer: idx), byExtendingSelection: false)
            }
            if let rv = tableView.rowView(atRow: idx, makeIfNecessary: false) as? FinderStyleTableRowView {
                rv.configureRow(
                    rowIndex: idx,
                    isFinderMultiColumn: self.installedStyle == .finderColumns,
                    isRowSelected: true,
                    isDark: self.isDark
                )
            }
            if scrollIfNeeded {
                let visible = tableView.rows(in: tableView.visibleRect)
                if visible.length > 0, !NSLocationInRange(idx, visible) {
                    tableView.scrollRowToVisible(idx)
                }
            }
        }
        
        private func refreshRowSelectionVisuals(previousID: String?, currentID: String, in tableView: NSTableView) {
            for targetID in [previousID, currentID].compactMap({ $0 }) {
                guard let idx = self.rows.firstIndex(where: { $0.id == targetID }) else { continue }
                let nowSelected = (targetID == currentID)
                if let rv = tableView.rowView(atRow: idx, makeIfNecessary: false) as? FinderStyleTableRowView {
                    rv.configureRow(
                        rowIndex: idx,
                        isFinderMultiColumn: self.installedStyle == .finderColumns,
                        isRowSelected: nowSelected,
                        isDark: self.isDark
                    )
                }
                if self.installedStyle == .compactMaster,
                   let cell = tableView.view(atColumn: 0, row: idx, makeIfNecessary: false) as? DocumentTriageRowCellView
                {
                    cell.configure(with: self.rows[idx], isSelected: nowSelected, isDark: self.isDark)
                } else if self.installedStyle == .finderColumns,
                          let nameCell = tableView.view(atColumn: 0, row: idx, makeIfNecessary: false) as? FinderNameColumnCellView
                {
                    nameCell.configure(with: self.rows[idx], isSelected: nowSelected)
                }
            }
        }
        
        @objc func handleDoubleAction(_ sender: Any?) {
            guard let tableView = self.tableView else { return }
            let clicked = tableView.clickedRow >= 0 ? tableView.clickedRow : tableView.selectedRow
            guard clicked >= 0, clicked < self.rows.count else { return }
            let model = self.rows[clicked]
            self.parent.onSelect(model.id)
            if model.isTrashed {
                self.parent.onRestoreTrash(model.id)
            } else {
                self.parent.onOpen(model.id)
            }
        }
        
        func openSelectedRow() {
            guard let tableView = self.tableView else { return }
            let row = tableView.selectedRow
            guard row >= 0, row < self.rows.count else { return }
            let model = self.rows[row]
            if !model.isTrashed {
                self.parent.onOpen(model.id)
            }
        }
        
        func quickLookSelectedRow() {
            guard let tableView = self.tableView else { return }
            let row = tableView.selectedRow
            guard row >= 0, row < self.rows.count else { return }
            self.parent.onQuickLook?(self.rows[row].id)
        }
        
        // MARK: Context Menu
        
        func buildContextMenu(forRow row: Int) -> NSMenu? {
            guard row >= 0, row < self.rows.count else { return nil }
            let model = self.rows[row]
            if model.id != self.selectedID, let tv = self.tableView {
                self.isProgrammaticUpdate = true
                tv.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                self.isProgrammaticUpdate = false
                let prev = self.selectedID
                self.selectedID = model.id
                self.refreshRowSelectionVisuals(previousID: prev, currentID: model.id, in: tv)
                self.parent.onSelect(model.id)
            }
            
            let menu = NSMenu()
            menu.autoenablesItems = false
            
            if model.isTrashed {
                menu.addItem(self.menuItem("恢复", payload: model.id, action: #selector(ctxRestoreTrash(_:))))
                menu.addItem(.separator())
                menu.addItem(self.menuItem("彻底删除", payload: model.id, action: #selector(ctxPermDelete(_:))))
                return menu
            }
            
            menu.addItem(self.menuItem("在编辑器打开", payload: model.id, action: #selector(ctxOpen(_:))))
            if self.parent.onQuickLook != nil {
                menu.addItem(self.menuItem("快速预览", payload: model.id, action: #selector(ctxQuickLook(_:))))
            }
            menu.addItem(.separator())
            
            if model.isArchived {
                menu.addItem(self.menuItem("移出归档", payload: model.id, action: #selector(ctxArchiveToggle(_:))))
            } else {
                let pinTitle = model.isPinned ? "取消置顶" : "置顶"
                menu.addItem(self.menuItem(pinTitle, payload: model.id, action: #selector(ctxTogglePin(_:))))
                menu.addItem(self.topicSubmenuItem(for: model))
                menu.addItem(self.menuItem("重命名", payload: model.id, action: #selector(ctxRename(_:))))
                menu.addItem(self.menuItem("归档", payload: model.id, action: #selector(ctxArchiveToggle(_:))))
            }
            
            menu.addItem(.separator())
            menu.addItem(self.menuItem("移入废纸篓", payload: model.id, action: #selector(ctxTrash(_:))))
            return menu
        }
        
        private func topicSubmenuItem(for model: VirtualizedDocumentRowModel) -> NSMenuItem {
            let parentItem = NSMenuItem(title: "移入文件夹", action: nil, keyEquivalent: "")
            let sub = NSMenu(title: "移入文件夹")
            sub.autoenablesItems = false
            
            let defaultTopics = ["项目方案", "代码开发", "技术笔记", "评测分析", "数据分析", "会议纪要", "工作清单"]
            var mergedTopics = self.parent.availableTopics
            for t in defaultTopics where !mergedTopics.contains(t) {
                mergedTopics.append(t)
            }
            for topic in mergedTopics.prefix(14) {
                let item = NSMenuItem(title: topic, action: #selector(ctxAssignTopic(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = [model.id, topic]
                item.state = (model.topicTag == topic) ? .on : .off
                sub.addItem(item)
            }
            if !model.topicTag.isEmpty {
                sub.addItem(.separator())
                let clear = NSMenuItem(title: "移出文件夹", action: #selector(ctxAssignTopic(_:)), keyEquivalent: "")
                clear.target = self
                clear.representedObject = [model.id, ""]
                sub.addItem(clear)
            }
            parentItem.submenu = sub
            return parentItem
        }
        
        private func menuItem(_ title: String, payload: String, action: Selector) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = payload
            return item
        }
        
        @objc private func ctxOpen(_ sender: NSMenuItem) {
            if let id = sender.representedObject as? String { self.parent.onOpen(id) }
        }
        @objc private func ctxQuickLook(_ sender: NSMenuItem) {
            if let id = sender.representedObject as? String { self.parent.onQuickLook?(id) }
        }
        @objc private func ctxTogglePin(_ sender: NSMenuItem) {
            if let id = sender.representedObject as? String { self.parent.onTogglePin(id) }
        }
        @objc private func ctxArchiveToggle(_ sender: NSMenuItem) {
            if let id = sender.representedObject as? String { self.parent.onArchiveOrRestore(id) }
        }
        @objc private func ctxRename(_ sender: NSMenuItem) {
            if let id = sender.representedObject as? String { self.parent.onRename(id) }
        }
        @objc private func ctxTrash(_ sender: NSMenuItem) {
            if let id = sender.representedObject as? String { self.parent.onTrash(id) }
        }
        @objc private func ctxRestoreTrash(_ sender: NSMenuItem) {
            if let id = sender.representedObject as? String { self.parent.onRestoreTrash(id) }
        }
        @objc private func ctxPermDelete(_ sender: NSMenuItem) {
            if let id = sender.representedObject as? String { self.parent.onPermanentlyDelete(id) }
        }
        @objc private func ctxAssignTopic(_ sender: NSMenuItem) {
            guard let pair = sender.representedObject as? [String], pair.count == 2 else { return }
            self.parent.onAssignTopic(pair[0], pair[1])
        }
    }
}


// MARK: - AppKit Table & Finder Row / Cell Views

final class TriageNSTableView: NSTableView {
    
    var menuProvider: ((Int) -> NSMenu?)?
    var onReturnKey: (() -> Void)?
    var onSpaceKey: (() -> Void)?
    
    override func menu(for event: NSEvent) -> NSMenu? {
        let pt = self.convert(event.locationInWindow, from: nil)
        let clicked = self.row(at: pt)
        guard clicked >= 0 else { return nil }
        return self.menuProvider?(clicked)
    }
    
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 76 {
            self.onReturnKey?()
            return
        }
        if event.keyCode == 49 {
            self.onSpaceKey?()
            return
        }
        super.keyDown(with: event)
    }
}


private final class FinderStyleTableRowView: NSTableRowView {
    
    private var rowIndex = 0
    private var isFinderMultiColumn = false
    private var isRowSelected = false
    private var isDarkTheme = false
    
    func configureRow(
        rowIndex: Int,
        isFinderMultiColumn: Bool,
        isRowSelected: Bool,
        isDark: Bool
    ) {
        self.rowIndex = rowIndex
        self.isFinderMultiColumn = isFinderMultiColumn
        self.isRowSelected = isRowSelected
        self.isDarkTheme = isDark
        self.needsDisplay = true
    }
    
    override func drawSelection(in dirtyRect: NSRect) {}
    
    override func drawBackground(in dirtyRect: NSRect) {
        guard self.isFinderMultiColumn else { return }
        let insetRect = self.bounds.insetBy(dx: 8, dy: 1)
        let path = NSBezierPath(roundedRect: insetRect, xRadius: 6, yRadius: 6)
        if self.isRowSelected {
            let accent = StudioPaletteManager.shared.activeNSAccentColor
            accent.withAlphaComponent(self.isDarkTheme ? 0.22 : 0.13).setFill()
            path.fill()
        } else if self.rowIndex % 2 == 1 {
            let stripe = self.isDarkTheme
                ? NSColor.white.withAlphaComponent(0.022)
                : NSColor.black.withAlphaComponent(0.018)
            stripe.setFill()
            path.fill()
        }
    }
}


private final class FinderNameColumnCellView: NSTableCellView {
    
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let disambigBadge = NSTextField(labelWithString: "")
    private let stateDot = NSView()
    
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        self.iconView.symbolConfiguration = .init(pointSize: 12.5, weight: .medium)
        self.iconView.translatesAutoresizingMaskIntoConstraints = false
        
        self.titleLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
        self.titleLabel.lineBreakMode = .byTruncatingTail
        self.titleLabel.maximumNumberOfLines = 1
        self.titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        
        self.disambigBadge.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        self.disambigBadge.textColor = .secondaryLabelColor
        self.disambigBadge.wantsLayer = true
        self.disambigBadge.layer?.cornerRadius = 4
        self.disambigBadge.setContentHuggingPriority(.required, for: .horizontal)
        self.disambigBadge.setContentCompressionResistancePriority(.required, for: .horizontal)
        
        self.stateDot.wantsLayer = true
        self.stateDot.layer?.cornerRadius = 3
        self.stateDot.translatesAutoresizingMaskIntoConstraints = false
        
        let stack = NSStackView(views: [self.iconView, self.titleLabel, self.disambigBadge, self.stateDot])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 7
        stack.translatesAutoresizingMaskIntoConstraints = false
        self.addSubview(stack)
        
        NSLayoutConstraint.activate([
            self.iconView.widthAnchor.constraint(equalToConstant: 15),
            self.iconView.heightAnchor.constraint(equalToConstant: 15),
            self.stateDot.widthAnchor.constraint(equalToConstant: 6),
            self.stateDot.heightAnchor.constraint(equalToConstant: 6),
            stack.leadingAnchor.constraint(equalTo: self.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: self.trailingAnchor, constant: -6),
            stack.centerYAnchor.constraint(equalTo: self.centerYAnchor),
        ])
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    func configure(with model: VirtualizedDocumentRowModel, isSelected: Bool) {
        let symbolName: String = if model.isPinned {
            "pin.fill"
        } else if model.isMissingOnDisk {
            "exclamationmark.triangle"
        } else if model.isDiskFile {
            "doc.text.fill"
        } else {
            "note.text"
        }
        self.iconView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)
        self.iconView.contentTintColor = if model.isPinned || isSelected {
            StudioPaletteManager.shared.activeNSAccentColor
        } else if model.isMissingOnDisk {
            .systemOrange
        } else {
            .secondaryLabelColor
        }
        
        self.titleLabel.stringValue = model.primaryTitle
        self.titleLabel.font = .systemFont(ofSize: 12.5, weight: isSelected || model.isPinned ? .semibold : .medium)
        self.titleLabel.textColor = .labelColor
        
        if let tag = model.disambiguationTag, !tag.isEmpty {
            self.disambigBadge.isHidden = false
            self.disambigBadge.stringValue = " \(tag) "
            self.disambigBadge.layer?.backgroundColor = NSColor.quaternaryLabelColor.withAlphaComponent(0.28).cgColor
        } else {
            self.disambigBadge.isHidden = true
        }
        
        if model.isDirty {
            self.stateDot.isHidden = false
            self.stateDot.layer?.backgroundColor = NSColor.systemOrange.cgColor
        } else if model.isOpenNow {
            self.stateDot.isHidden = false
            self.stateDot.layer?.backgroundColor = StudioPaletteManager.shared.activeNSAccentColor.cgColor
        } else {
            self.stateDot.isHidden = true
        }
    }
}


private final class FinderPlainColumnCellView: NSTableCellView {
    
    private let label = NSTextField(labelWithString: "")
    
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        self.label.lineBreakMode = .byTruncatingTail
        self.label.maximumNumberOfLines = 1
        self.label.translatesAutoresizingMaskIntoConstraints = false
        self.addSubview(self.label)
        NSLayoutConstraint.activate([
            self.label.leadingAnchor.constraint(equalTo: self.leadingAnchor, constant: 4),
            self.label.trailingAnchor.constraint(equalTo: self.trailingAnchor, constant: -10),
            self.label.centerYAnchor.constraint(equalTo: self.centerYAnchor),
        ])
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    func configure(
        text: String,
        alignment: NSTextAlignment,
        monospacedDigits: Bool,
        color: NSColor,
        isBold: Bool = false
    ) {
        self.label.stringValue = text
        self.label.alignment = alignment
        let weight: NSFont.Weight = isBold ? .semibold : .regular
        self.label.font = monospacedDigits
            ? .monospacedDigitSystemFont(ofSize: 12, weight: weight)
            : .systemFont(ofSize: 12, weight: weight)
        self.label.textColor = color
    }
}


private final class DocumentTriageRowCellView: NSTableCellView {
    
    private let cardLayerView = NSView()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let stateDot = NSView()
    private let timeLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "")
    private var hoverTrackingArea: NSTrackingArea?
    private var isHovered = false
    private var isRowSelected = false
    private var isDarkTheme = false
    
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        self.setupViews()
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    private func setupViews() {
        self.wantsLayer = true
        
        self.cardLayerView.wantsLayer = true
        self.cardLayerView.layer?.cornerRadius = 7
        self.cardLayerView.layer?.cornerCurve = .continuous
        self.cardLayerView.translatesAutoresizingMaskIntoConstraints = false
        self.addSubview(self.cardLayerView)
        
        self.iconView.symbolConfiguration = .init(pointSize: 11.5, weight: .medium)
        self.iconView.translatesAutoresizingMaskIntoConstraints = false
        
        self.titleLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
        self.titleLabel.lineBreakMode = .byTruncatingTail
        self.titleLabel.maximumNumberOfLines = 1
        self.titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        
        self.stateDot.wantsLayer = true
        self.stateDot.layer?.cornerRadius = 3
        self.stateDot.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            self.stateDot.widthAnchor.constraint(equalToConstant: 6),
            self.stateDot.heightAnchor.constraint(equalToConstant: 6),
        ])
        
        self.timeLabel.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        self.timeLabel.alignment = .right
        self.timeLabel.setContentHuggingPriority(.required, for: .horizontal)
        self.timeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        
        self.subtitleLabel.font = .systemFont(ofSize: 11, weight: .regular)
        self.subtitleLabel.lineBreakMode = .byTruncatingTail
        self.subtitleLabel.maximumNumberOfLines = 1
        self.subtitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        
        self.countLabel.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        self.countLabel.alignment = .right
        self.countLabel.setContentHuggingPriority(.required, for: .horizontal)
        self.countLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        
        let topRow = NSStackView(views: [self.iconView, self.titleLabel, self.stateDot, self.timeLabel])
        topRow.orientation = .horizontal
        topRow.alignment = .centerY
        topRow.spacing = 6
        
        let bottomRow = NSStackView(views: [self.subtitleLabel, self.countLabel])
        bottomRow.orientation = .horizontal
        bottomRow.alignment = .centerY
        bottomRow.spacing = 8
        
        let vStack = NSStackView(views: [topRow, bottomRow])
        vStack.orientation = .vertical
        vStack.alignment = .leading
        vStack.spacing = 2.5
        vStack.translatesAutoresizingMaskIntoConstraints = false
        self.cardLayerView.addSubview(vStack)
        
        NSLayoutConstraint.activate([
            self.iconView.widthAnchor.constraint(equalToConstant: 14),
            self.iconView.heightAnchor.constraint(equalToConstant: 14),
            
            self.cardLayerView.leadingAnchor.constraint(equalTo: self.leadingAnchor, constant: 7),
            self.cardLayerView.trailingAnchor.constraint(equalTo: self.trailingAnchor, constant: -7),
            self.cardLayerView.topAnchor.constraint(equalTo: self.topAnchor, constant: 1),
            self.cardLayerView.bottomAnchor.constraint(equalTo: self.bottomAnchor, constant: -1),
            
            vStack.leadingAnchor.constraint(equalTo: self.cardLayerView.leadingAnchor, constant: 9),
            vStack.trailingAnchor.constraint(equalTo: self.cardLayerView.trailingAnchor, constant: -9),
            vStack.centerYAnchor.constraint(equalTo: self.cardLayerView.centerYAnchor),
            topRow.widthAnchor.constraint(equalTo: vStack.widthAnchor),
            bottomRow.widthAnchor.constraint(equalTo: vStack.widthAnchor),
        ])
    }
    
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = self.hoverTrackingArea {
            self.removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: self.bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        self.addTrackingArea(area)
        self.hoverTrackingArea = area
    }
    
    override func mouseEntered(with event: NSEvent) {
        if !self.isHovered {
            self.isHovered = true
            self.updateSurfaceAppearance()
        }
    }
    
    override func mouseExited(with event: NSEvent) {
        if self.isHovered {
            self.isHovered = false
            self.updateSurfaceAppearance()
        }
    }
    
    func configure(with model: VirtualizedDocumentRowModel, isSelected: Bool, isDark: Bool) {
        self.isRowSelected = isSelected
        self.isDarkTheme = isDark
        
        let symbolName: String = if model.isPinned {
            "pin.fill"
        } else if model.isMissingOnDisk {
            "exclamationmark.triangle"
        } else if model.isDiskFile {
            "doc.text.fill"
        } else {
            "note.text"
        }
        self.iconView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)
        self.iconView.contentTintColor = if model.isPinned || isSelected {
            StudioPaletteManager.shared.activeNSAccentColor
        } else if model.isMissingOnDisk {
            .systemOrange
        } else {
            .secondaryLabelColor
        }
        
        let titleText: String = if let tag = model.disambiguationTag, !tag.isEmpty {
            "\(model.primaryTitle) · \(tag)"
        } else {
            model.primaryTitle
        }
        self.titleLabel.stringValue = titleText
        self.titleLabel.font = .systemFont(ofSize: 12.5, weight: isSelected || model.isPinned ? .semibold : .medium)
        self.titleLabel.textColor = .labelColor
        
        if model.isDirty {
            self.stateDot.isHidden = false
            self.stateDot.layer?.backgroundColor = NSColor.systemOrange.cgColor
        } else if model.isOpenNow {
            self.stateDot.isHidden = false
            self.stateDot.layer?.backgroundColor = StudioPaletteManager.shared.activeNSAccentColor.cgColor
        } else {
            self.stateDot.isHidden = true
        }
        
        self.timeLabel.stringValue = model.timeText
        self.timeLabel.textColor = .tertiaryLabelColor
        
        let secondParts: [String] = [
            model.isDiskFile ? model.originBadge : model.topicTag,
            model.secondaryLine,
        ].filter { !$0.isEmpty }
        self.subtitleLabel.stringValue = secondParts.isEmpty ? (model.isDiskFile ? "磁盘文件" : "随手草稿") : secondParts.joined(separator: " · ")
        self.subtitleLabel.textColor = model.isMissingOnDisk ? .systemOrange : .secondaryLabelColor
        
        self.countLabel.stringValue = model.sizeOrHitText
        self.countLabel.textColor = model.isSearchHitCount
            ? StudioPaletteManager.shared.activeNSAccentColor
            : .tertiaryLabelColor
        self.countLabel.font = .monospacedDigitSystemFont(
            ofSize: 10.5,
            weight: model.isSearchHitCount ? .semibold : .regular
        )
        
        self.updateSurfaceAppearance()
    }
    
    private func updateSurfaceAppearance() {
        guard let layer = self.cardLayerView.layer else { return }
        if self.isRowSelected {
            let accent = StudioPaletteManager.shared.activeNSAccentColor
            layer.backgroundColor = accent.withAlphaComponent(self.isDarkTheme ? 0.20 : 0.12).cgColor
            layer.borderWidth = 0.8
            layer.borderColor = accent.withAlphaComponent(self.isDarkTheme ? 0.36 : 0.24).cgColor
        } else if self.isHovered {
            layer.backgroundColor = (self.isDarkTheme
                ? NSColor.white.withAlphaComponent(0.05)
                : NSColor.black.withAlphaComponent(0.032)).cgColor
            layer.borderWidth = 0.7
            layer.borderColor = (self.isDarkTheme
                ? NSColor.white.withAlphaComponent(0.10)
                : NSColor.black.withAlphaComponent(0.07)).cgColor
        } else {
            layer.backgroundColor = NSColor.clear.cgColor
            layer.borderWidth = 0
            layer.borderColor = NSColor.clear.cgColor
        }
    }
}
