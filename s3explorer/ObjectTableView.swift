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
    @Binding var selection: S3Entry.ID?
    var sortKey: S3EntrySort
    var sortDirection: SortDirection
    var onActivate: (S3Entry) -> Void
    var onPreview: (S3Entry) -> Void
    var onDownload: (S3Entry) -> Void
    var onShare: (S3Entry) -> Void
    var onCopyKey: (S3Entry) -> Void
    var onDelete: (S3Entry) -> Void
    var onSort: (S3EntrySort) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true

        let tableView = ObjectNSTableView()
        tableView.interactionDelegate = context.coordinator
        tableView.delegate = context.coordinator
        tableView.dataSource = context.coordinator
        tableView.target = context.coordinator
        tableView.doubleAction = #selector(Coordinator.handleDoubleClick(_:))
        tableView.allowsMultipleSelection = false
        tableView.allowsEmptySelection = true
        tableView.rowHeight = 38
        tableView.usesAlternatingRowBackgroundColors = false
        tableView.selectionHighlightStyle = .regular
        tableView.style = .fullWidth
        tableView.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        tableView.headerView = NSTableHeaderView()
        tableView.intercellSpacing = NSSize(width: 0, height: 2)

        addColumn(to: tableView, id: .name, title: "Name", width: 360, minWidth: 240)
        addColumn(to: tableView, id: .size, title: "Size", width: 110, minWidth: 90, maxWidth: 140)
        addColumn(to: tableView, id: .modified, title: "Modified", width: 160, minWidth: 140, maxWidth: 190)
        addColumn(to: tableView, id: .type, title: "Type", width: 100, minWidth: 80, maxWidth: 130)
        addColumn(to: tableView, id: .storageClass, title: "Storage Class", width: 130, minWidth: 110, maxWidth: 160)

        scrollView.documentView = tableView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let tableView = scrollView.documentView as? ObjectNSTableView else {
            return
        }

        context.coordinator.parent = self
        let rowSignatures = entries.map { entry in
            [
                entry.id,
                entry.displayName,
                String(entry.size),
                entry.lastModified?.timeIntervalSince1970.description ?? "",
                entry.eTag ?? "",
                entry.storageClassText
            ].joined(separator: "|")
        }
        if context.coordinator.renderedRowSignatures != rowSignatures {
            tableView.reloadData()
            context.coordinator.renderedRowSignatures = rowSignatures
        }

        context.coordinator.isUpdatingSelection = true
        context.coordinator.updateSortIndicator(in: tableView)

        if let selection,
           let selectedIndex = entries.firstIndex(where: { $0.id == selection }) {
            tableView.selectRowIndexes(IndexSet(integer: selectedIndex), byExtendingSelection: false)
            tableView.scrollRowToVisible(selectedIndex)
        } else {
            tableView.deselectAll(nil)
        }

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
            case .storageClass:
                return textCell(entry.storageClassText)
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

            let selectedRow = tableView.selectedRow
            guard selectedRow >= 0, selectedRow < parent.entries.count else {
                parent.selection = nil
                return
            }

            parent.selection = parent.entries[selectedRow].id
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
            parent.selection = entry.id

            let menu = NSMenu()
            if entry.isFolder {
                menu.addItem(menuItem("Open", action: #selector(openContextItem(_:)), entry: entry))
                menu.addItem(menuItem("Download as ZIP", action: #selector(downloadContextItem(_:)), entry: entry))
            } else {
                menu.addItem(menuItem("Quick Look", action: #selector(previewContextItem(_:)), entry: entry))
                menu.addItem(menuItem("Download", action: #selector(downloadContextItem(_:)), entry: entry))
                menu.addItem(menuItem("Share", action: #selector(shareContextItem(_:)), entry: entry))
            }
            menu.addItem(.separator())
            menu.addItem(menuItem("Copy Key", action: #selector(copyKeyContextItem(_:)), entry: entry))
            menu.addItem(.separator())
            menu.addItem(menuItem("Delete", action: #selector(deleteContextItem(_:)), entry: entry))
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
                delete(row: tableView.selectedRow)
                return true
            default:
                return false
            }
        }

        private func nameCell(for entry: S3Entry) -> NSTableCellView {
            let cell = NSTableCellView()
            let imageView = NSImageView()
            imageView.image = NSImage(systemSymbolName: entry.systemImage, accessibilityDescription: nil)
            imageView.contentTintColor = symbolColor(for: entry)
            imageView.translatesAutoresizingMaskIntoConstraints = false

            let textField = NSTextField(labelWithString: entry.displayName)
            textField.font = .systemFont(ofSize: NSFont.systemFontSize + 0.5, weight: entry.isFolder ? .medium : .regular)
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
                imageView.widthAnchor.constraint(equalToConstant: 19),
                imageView.heightAnchor.constraint(equalToConstant: 19),
                textField.leadingAnchor.constraint(equalTo: imageView.trailingAnchor, constant: 9),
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

        private func entry(from item: NSMenuItem) -> S3Entry? {
            item.representedObject as? S3Entry
        }

        private func activate(row: Int) {
            guard row >= 0, row < parent.entries.count else {
                return
            }

            let entry = parent.entries[row]
            parent.selection = entry.id
            parent.onActivate(entry)
        }

        private func preview(row: Int) {
            guard row >= 0, row < parent.entries.count else {
                return
            }

            let entry = parent.entries[row]
            parent.selection = entry.id
            parent.onPreview(entry)
        }

        private func delete(row: Int) {
            guard row >= 0, row < parent.entries.count else {
                return
            }

            let entry = parent.entries[row]
            parent.selection = entry.id
            parent.onDelete(entry)
        }

        @objc private func openContextItem(_ sender: NSMenuItem) {
            guard let entry = entry(from: sender) else {
                return
            }
            parent.selection = entry.id
            parent.onActivate(entry)
        }

        @objc private func previewContextItem(_ sender: NSMenuItem) {
            guard let entry = entry(from: sender) else {
                return
            }
            parent.selection = entry.id
            parent.onPreview(entry)
        }

        @objc private func downloadContextItem(_ sender: NSMenuItem) {
            guard let entry = entry(from: sender) else {
                return
            }
            parent.selection = entry.id
            parent.onDownload(entry)
        }

        @objc private func shareContextItem(_ sender: NSMenuItem) {
            guard let entry = entry(from: sender) else {
                return
            }
            parent.selection = entry.id
            parent.onShare(entry)
        }

        @objc private func copyKeyContextItem(_ sender: NSMenuItem) {
            guard let entry = entry(from: sender) else {
                return
            }
            parent.selection = entry.id
            parent.onCopyKey(entry)
        }

        @objc private func deleteContextItem(_ sender: NSMenuItem) {
            guard let entry = entry(from: sender) else {
                return
            }
            parent.selection = entry.id
            parent.onDelete(entry)
        }
    }
}

private enum ColumnID: String {
    case name
    case size
    case modified
    case type
    case storageClass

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
        case .storageClass:
            return .storageClass
        }
    }
}

protocol ObjectNSTableViewInteractionDelegate: AnyObject {
    func tableView(_ tableView: ObjectNSTableView, menuForRow row: Int) -> NSMenu?
    func tableView(_ tableView: ObjectNSTableView, handleKey event: NSEvent) -> Bool
}

final class ObjectNSTableView: NSTableView {
    weak var interactionDelegate: ObjectNSTableViewInteractionDelegate?

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        let row = row(at: point)

        guard row >= 0 else {
            return nil
        }

        selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        return interactionDelegate?.tableView(self, menuForRow: row)
    }

    override func keyDown(with event: NSEvent) {
        if interactionDelegate?.tableView(self, handleKey: event) == true {
            return
        }
        super.keyDown(with: event)
    }
}

final class ObjectTableRowView: NSTableRowView {
    private var trackingAreaToken: NSTrackingArea?
    private var isHovered = false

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

        guard !isSelected, isHovered else {
            return
        }

        let rect = bounds.insetBy(dx: 6, dy: 2)
        NSColor.quaternaryLabelColor.withAlphaComponent(0.08).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).fill()
    }

    override func drawSelection(in dirtyRect: NSRect) {
        guard selectionHighlightStyle != .none else {
            return
        }

        let rect = bounds.insetBy(dx: 6, dy: 2)
        NSColor.controlAccentColor.withAlphaComponent(0.18).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).fill()
    }
}
