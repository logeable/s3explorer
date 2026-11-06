//
//  ObjectTableView.swift
//  s3explorer
//
//  Created by Codex on 2026/5/18.
//

import AppKit
import SwiftUI

struct ObjectTableView: NSViewRepresentable {
    var entries: [S3Entry]
    @Binding var selection: [S3Entry.ID]
    var sortKey: S3EntrySort
    var sortDirection: SortDirection
    var onActivate: (S3Entry) -> Void
    var onPreview: (S3Entry) -> Void
    var onDownload: (S3Entry) -> Void
    var onShare: (S3Entry) -> Void
    var onCreateDownloadLink: (S3Entry) -> Void
    var onCopyKey: (S3Entry) -> Void
    var onDelete: (S3Entry) -> Void
    var onDownloadSelected: () -> Void
    var onDeleteSelected: () -> Void
    var onSort: (S3EntrySort) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true

        let tableView = ObjectNSTableView()
        tableView.interactionDelegate = context.coordinator
        tableView.delegate = context.coordinator
        tableView.dataSource = context.coordinator
        tableView.target = context.coordinator
        tableView.doubleAction = #selector(Coordinator.handleDoubleClick(_:))
        tableView.allowsMultipleSelection = true
        tableView.allowsEmptySelection = true
        tableView.rowHeight = 32
        tableView.usesAlternatingRowBackgroundColors = false
        tableView.selectionHighlightStyle = .none
        tableView.style = .fullWidth
        tableView.columnAutoresizingStyle = .noColumnAutoresizing
        tableView.headerView = NSTableHeaderView()
        tableView.intercellSpacing = NSSize(width: 0, height: 1)

        addColumn(to: tableView, id: .name, title: "Name", width: 320, minWidth: 180)
        addColumn(to: tableView, id: .size, title: "Size", width: 86, minWidth: 72, maxWidth: 100)
        addColumn(to: tableView, id: .modified, title: "Modified", width: 132, minWidth: 112, maxWidth: 150)
        addColumn(to: tableView, id: .type, title: "Type", width: 84, minWidth: 68, maxWidth: 100)
        context.coordinator.configureColumns(in: tableView, availableWidth: scrollView.contentView.bounds.width)

        scrollView.documentView = tableView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let tableView = scrollView.documentView as? ObjectNSTableView else {
            return
        }

        context.coordinator.parent = self
        context.coordinator.configureColumns(in: tableView, availableWidth: scrollView.contentView.bounds.width)
        let rowSignatures = entries.map { entry in
            [
                entry.id,
                entry.displayName,
                String(entry.size),
                entry.lastModified?.timeIntervalSince1970.description ?? "",
                entry.eTag ?? ""
            ].joined(separator: "|")
        }
        if context.coordinator.renderedRowSignatures != rowSignatures {
            tableView.reloadData()
            context.coordinator.renderedRowSignatures = rowSignatures
        }

        context.coordinator.isUpdatingSelection = true
        context.coordinator.updateSortIndicator(in: tableView)

        let selectedIndexes = IndexSet(entries.enumerated().compactMap { selection.contains($0.element.id) ? $0.offset : nil })
        tableView.selectRowIndexes(selectedIndexes, byExtendingSelection: false)
        if let selectedIndex = selectedIndexes.first { tableView.scrollRowToVisible(selectedIndex) }

        context.coordinator.isUpdatingSelection = false
    }

    private func addColumn(
        to tableView: NSTableView,
        id: ColumnID,
        title: String,
        width: CGFloat,
        minWidth: CGFloat,
        maxWidth: CGFloat? = nil
    ) {
        let column = NSTableColumn(identifier: id.userInterfaceItemIdentifier)
        column.title = title
        column.width = width
        column.minWidth = minWidth
        if let maxWidth {
            column.maxWidth = maxWidth
        }
        tableView.addTableColumn(column)
    }

    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, ObjectNSTableViewInteractionDelegate {
        var parent: ObjectTableView
        var isUpdatingSelection = false
        var renderedRowSignatures: [String] = []
        private var configuredTableWidth: CGFloat = 0

        init(_ parent: ObjectTableView) {
            self.parent = parent
        }

        func numberOfRows(in tableView: NSTableView) -> Int {
            parent.entries.count
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard row >= 0,
                  row < parent.entries.count,
                  let columnID = tableColumn?.identifier,
                  let column = ColumnID(columnID) else {
                return nil
            }

            let entry = parent.entries[row]
            switch column {
            case .name:
                return nameCell(for: entry)
            case .size:
                return textCell(entry.isFolder ? "-" : entry.size.byteCountText, alignment: .right)
            case .modified:
                return textCell(entry.lastModified?.listText ?? "-")
            case .type:
                return textCell(entry.isFolder ? "Folder" : (entry.fileExtension.isEmpty ? "Object" : entry.fileExtension.uppercased()))
            }
        }

        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            ObjectTableRowView()
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !isUpdatingSelection,
                  let tableView = notification.object as? NSTableView else {
                return
            }

            let selectedRows = tableView.selectedRowIndexes
            parent.selection = selectedRows.compactMap { row in
                guard row >= 0, row < parent.entries.count else { return nil }
                return parent.entries[row].id
            }
        }

        func tableView(_ tableView: NSTableView, didClick tableColumn: NSTableColumn) {
            guard let column = ColumnID(tableColumn.identifier),
                  let sortKey = column.sortKey else {
                return
            }
            parent.onSort(sortKey)
        }

        @objc func handleDoubleClick(_ sender: NSTableView) {
            let row = sender.clickedRow >= 0 ? sender.clickedRow : sender.selectedRow
            activate(row: row)
        }

        func tableView(_ tableView: ObjectNSTableView, menuForRow row: Int) -> NSMenu? {
            guard row >= 0, row < parent.entries.count else {
                return nil
            }

            let entry = parent.entries[row]
            if !tableView.selectedRowIndexes.contains(row) {
                tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                parent.selection = [entry.id]
            }

            let menu = NSMenu()
            if tableView.selectedRowIndexes.count > 1 {
                menu.addItem(menuItem("Download Selected Items…", action: #selector(downloadSelectedContextItems(_:)), entry: entry))
                let deleteSelected = menuItem("Delete Selected Items…", action: #selector(deleteSelectedContextItems(_:)), entry: entry)
                deleteSelected.image = NSImage(systemSymbolName: "trash", accessibilityDescription: nil)
                menu.addItem(deleteSelected)
                return menu
            }
            if entry.isFolder {
                menu.addItem(menuItem("Open", action: #selector(openContextItem(_:)), entry: entry))
                menu.addItem(menuItem("Download as ZIP", action: #selector(downloadContextItem(_:)), entry: entry))
            } else {
                menu.addItem(menuItem("Quick Look", action: #selector(previewContextItem(_:)), entry: entry))
                menu.addItem(menuItem("Download", action: #selector(downloadContextItem(_:)), entry: entry))
                menu.addItem(menuItem("Share", action: #selector(shareContextItem(_:)), entry: entry))
                menu.addItem(menuItem("Create Download Link", action: #selector(createDownloadLinkContextItem(_:)), entry: entry))
            }
            menu.addItem(.separator())
            menu.addItem(menuItem("Copy Key", action: #selector(copyKeyContextItem(_:)), entry: entry))
            menu.addItem(.separator())
            let deleteItem = menuItem("Delete", action: #selector(deleteContextItem(_:)), entry: entry)
            deleteItem.image = NSImage(systemSymbolName: "trash", accessibilityDescription: nil)
            deleteItem.attributedTitle = NSAttributedString(
                string: "Delete",
                attributes: [.foregroundColor: NSColor.systemRed]
            )
            menu.addItem(deleteItem)
            return menu
        }

        func tableView(_ tableView: ObjectNSTableView, handleKey event: NSEvent) -> Bool {
            switch event.keyCode {
            case 36, 76:
                activate(row: tableView.selectedRow)
                return true
            case 49:
                preview(row: tableView.selectedRow)
                return true
            case 51, 117:
                if tableView.selectedRowIndexes.count > 1 {
                    parent.onDeleteSelected()
                } else {
                    delete(row: tableView.selectedRow)
                }
                return true
            default:
                return false
            }
        }

        func tableViewDidResize(_ tableView: ObjectNSTableView) {
            let availableWidth = tableView.enclosingScrollView?.contentView.bounds.width ?? tableView.bounds.width
            configureColumns(in: tableView, availableWidth: availableWidth)
        }

        private func nameCell(for entry: S3Entry) -> NSTableCellView {
            let cell = NSTableCellView()
            let imageView = NSImageView()
            imageView.image = NSImage(systemSymbolName: entry.systemImage, accessibilityDescription: nil)
            imageView.contentTintColor = symbolColor(for: entry)
            imageView.translatesAutoresizingMaskIntoConstraints = false

            let textField = NSTextField(labelWithString: entry.displayName)
            textField.font = .systemFont(ofSize: NSFont.systemFontSize, weight: entry.isFolder ? .medium : .regular)
            textField.textColor = .labelColor
            textField.lineBreakMode = .byTruncatingTail
            textField.translatesAutoresizingMaskIntoConstraints = false
            textField.toolTip = entry.key

            cell.addSubview(imageView)
            cell.addSubview(textField)
            cell.imageView = imageView
            cell.textField = textField

            NSLayoutConstraint.activate([
                imageView.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 10),
                imageView.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                imageView.widthAnchor.constraint(equalToConstant: 17),
                imageView.heightAnchor.constraint(equalToConstant: 17),
                textField.leadingAnchor.constraint(equalTo: imageView.trailingAnchor, constant: 8),
                textField.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -10),
                textField.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ])

            return cell
        }

        private func textCell(_ value: String, alignment: NSTextAlignment = .left) -> NSTableCellView {
            let cell = NSTableCellView()
            let textField = NSTextField(labelWithString: value)
            textField.textColor = .secondaryLabelColor
            textField.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            textField.alignment = alignment
            textField.lineBreakMode = .byTruncatingTail
            textField.translatesAutoresizingMaskIntoConstraints = false
            textField.toolTip = value
            cell.addSubview(textField)
            cell.textField = textField

            NSLayoutConstraint.activate([
                textField.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 10),
                textField.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -10),
                textField.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ])

            return cell
        }

        private func symbolColor(for entry: S3Entry) -> NSColor {
            guard !entry.isFolder else {
                return .systemBlue
            }

            switch entry.fileExtension {
            case "jpg", "jpeg", "png", "gif", "heic", "webp", "tiff", "bmp":
                return .systemPurple
            case "mp4", "mov", "m4v":
                return .systemIndigo
            case "mp3", "wav", "m4a", "flac":
                return .systemTeal
            case "pdf":
                return .systemRed
            case "zip", "gz", "tar", "rar", "7z":
                return .systemOrange
            case "txt", "md", "json", "xml", "csv", "log", "yaml", "yml",
                 "swift", "js", "ts", "html", "css", "py", "rb", "go", "rs", "java", "kt", "c", "cpp", "h", "hpp":
                return .systemGreen
            default:
                return .secondaryLabelColor
            }
        }

        private func menuItem(_ title: String, action: Selector, entry: S3Entry) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = entry
            return item
        }

        fileprivate func updateSortIndicator(in tableView: NSTableView) {
            for column in tableView.tableColumns {
                guard let columnID = ColumnID(column.identifier),
                      columnID.sortKey == parent.sortKey else {
                    tableView.setIndicatorImage(nil, in: column)
                    continue
                }

                let imageName = NSImage.Name(parent.sortDirection == .ascending
                    ? "NSAscendingSortIndicator"
                    : "NSDescendingSortIndicator")
                tableView.setIndicatorImage(NSImage(named: imageName), in: column)
            }
        }

        fileprivate func configureColumns(in tableView: NSTableView, availableWidth: CGFloat) {
            let width = max(availableWidth - 2, 520)
            guard abs(configuredTableWidth - width) > 1 else {
                return
            }
            configuredTableWidth = width

            let fixedWidth: CGFloat = 86 + 132 + 84
            let nameWidth = max(190, width - fixedWidth)

            tableView.tableColumn(withIdentifier: ColumnID.name.userInterfaceItemIdentifier)?.width = nameWidth
            tableView.tableColumn(withIdentifier: ColumnID.size.userInterfaceItemIdentifier)?.width = 86
            tableView.tableColumn(withIdentifier: ColumnID.modified.userInterfaceItemIdentifier)?.width = 132
            tableView.tableColumn(withIdentifier: ColumnID.type.userInterfaceItemIdentifier)?.width = 84

        }

        private func entry(from item: NSMenuItem) -> S3Entry? {
            item.representedObject as? S3Entry
        }

        private func activate(row: Int) {
            guard row >= 0, row < parent.entries.count else {
                return
            }

            let entry = parent.entries[row]
            parent.selection = [entry.id]
            parent.onActivate(entry)
        }

        private func preview(row: Int) {
            guard row >= 0, row < parent.entries.count else {
                return
            }

            let entry = parent.entries[row]
            parent.selection = [entry.id]
            parent.onPreview(entry)
        }

        private func delete(row: Int) {
            guard row >= 0, row < parent.entries.count else {
                return
            }

            let entry = parent.entries[row]
            parent.selection = [entry.id]
            parent.onDelete(entry)
        }

        @objc private func openContextItem(_ sender: NSMenuItem) {
            guard let entry = entry(from: sender) else {
                return
            }
            parent.selection = [entry.id]
            parent.onActivate(entry)
        }

        @objc private func previewContextItem(_ sender: NSMenuItem) {
            guard let entry = entry(from: sender) else {
                return
            }
            parent.selection = [entry.id]
            parent.onPreview(entry)
        }

        @objc private func downloadContextItem(_ sender: NSMenuItem) {
            guard let entry = entry(from: sender) else {
                return
            }
            parent.selection = [entry.id]
            parent.onDownload(entry)
        }

        @objc private func shareContextItem(_ sender: NSMenuItem) {
            guard let entry = entry(from: sender) else {
                return
            }
            parent.selection = [entry.id]
            parent.onShare(entry)
        }

        @objc private func createDownloadLinkContextItem(_ sender: NSMenuItem) {
            guard let entry = entry(from: sender) else {
                return
            }
            parent.selection = [entry.id]
            parent.onCreateDownloadLink(entry)
        }

        @objc private func copyKeyContextItem(_ sender: NSMenuItem) {
            guard let entry = entry(from: sender) else {
                return
            }
            parent.selection = [entry.id]
            parent.onCopyKey(entry)
        }

        @objc private func deleteContextItem(_ sender: NSMenuItem) {
            guard let entry = entry(from: sender) else {
                return
            }
            parent.selection = [entry.id]
            parent.onDelete(entry)
        }

        @objc private func downloadSelectedContextItems(_ sender: NSMenuItem) {
            parent.onDownloadSelected()
        }

        @objc private func deleteSelectedContextItems(_ sender: NSMenuItem) {
            parent.onDeleteSelected()
        }
    }
}

private enum ColumnID: String {
    case name
    case size
    case modified
    case type

    init?(_ identifier: NSUserInterfaceItemIdentifier) {
        self.init(rawValue: identifier.rawValue)
    }

    var userInterfaceItemIdentifier: NSUserInterfaceItemIdentifier {
        NSUserInterfaceItemIdentifier(rawValue)
    }

    var sortKey: S3EntrySort? {
        switch self {
        case .name:
            return .name
        case .size:
            return .size
        case .modified:
            return .modified
        case .type:
            return .type
        }
    }
}

protocol ObjectNSTableViewInteractionDelegate: AnyObject {
    func tableView(_ tableView: ObjectNSTableView, menuForRow row: Int) -> NSMenu?
    func tableView(_ tableView: ObjectNSTableView, handleKey event: NSEvent) -> Bool
    func tableViewDidResize(_ tableView: ObjectNSTableView)
}

final class ObjectNSTableView: NSTableView {
    weak var interactionDelegate: ObjectNSTableViewInteractionDelegate?

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        let row = row(at: point)

        guard row >= 0 else {
            return nil
        }

        if !selectedRowIndexes.contains(row) {
            selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        return interactionDelegate?.tableView(self, menuForRow: row)
    }

    override func keyDown(with event: NSEvent) {
        if interactionDelegate?.tableView(self, handleKey: event) == true {
            return
        }
        super.keyDown(with: event)
    }

    override func layout() {
        super.layout()
        interactionDelegate?.tableViewDidResize(self)
    }
}

final class ObjectTableRowView: NSTableRowView {
    private var trackingAreaToken: NSTrackingArea?
    private var isHovered = false

    override var isSelected: Bool {
        didSet {
            needsDisplay = true
        }
    }

    override func updateTrackingAreas() {
        if let trackingAreaToken {
            removeTrackingArea(trackingAreaToken)
        }

        let trackingArea = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self
        )
        addTrackingArea(trackingArea)
        trackingAreaToken = trackingArea
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    override func drawBackground(in dirtyRect: NSRect) {
        super.drawBackground(in: dirtyRect)

        let rect = bounds.insetBy(dx: 5, dy: 1)
        if isSelected {
            NSColor.controlAccentColor.withAlphaComponent(0.14).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()
            return
        }

        guard isHovered else {
            return
        }

        NSColor.quaternaryLabelColor.withAlphaComponent(0.07).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()
    }

    override func drawSelection(in dirtyRect: NSRect) {
        drawBackground(in: dirtyRect)
    }
}
