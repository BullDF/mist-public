// Copyright 2026 Phinomenon Inc.
//
// Use of this source code is governed by an Apache license that can be
// found in the LICENSE file.

import AppKit

enum TabMultiSelectionMenu {
    /// Populates `menu` with batch actions when a multi-selection is active.
    /// Returns true if it took over the menu; callers must then skip the single-tab menu.
    @MainActor
    static func populateIfNeeded(_ menu: NSMenu, browserState: BrowserState) -> Bool {
        guard browserState.multiSelection.isActive else { return false }
        menu.removeAllItems()

        let controller = TabMultiSelectionMenuController(browserState: browserState)
        let context = browserState.multiSelectionContext
        var items: [NSMenuItem] = []

        let reloadItem = NSMenuItem(
            title: NSLocalizedString("common.tabMultiSelectionContextMenu.reloadTabsAction", value: "Reload Tabs",
                comment: "Tab multi-selection context menu - reload all selected tabs"),
            action: #selector(TabMultiSelectionMenuController.reloadSelected),
            keyEquivalent: "")
        applyShortcut(.IDC_RELOAD, to: reloadItem)
        items.append(reloadItem)

        let duplicateItem = NSMenuItem(
            title: NSLocalizedString("common.tabMultiSelectionContextMenu.duplicateTabsAction", value: "Duplicate Tabs",
                comment: "Tab multi-selection context menu - duplicate all selected tabs"),
            action: #selector(TabMultiSelectionMenuController.duplicateSelected),
            keyEquivalent: "")
        items.append(duplicateItem)

        let copyLinksItem = NSMenuItem(
            title: NSLocalizedString("common.tabMultiSelectionContextMenu.copyLinksAction", value: "Copy Links",
                comment: "Tab multi-selection context menu - copy links of all selected tabs"),
            action: #selector(TabMultiSelectionMenuController.copyLinks),
            keyEquivalent: "")
        applyShortcut(.PHI_COPY_URL, to: copyLinksItem)
        items.append(copyLinksItem)

        if context.canOpenAsSplit {
            let openAsSplitItem = NSMenuItem(
                title: NSLocalizedString("common.tabMultiSelectionContextMenu.openAsSplitAction", value: "Open as Split",
                    comment: "Tab multi-selection context menu - split exactly two selected tabs into paired panes"),
                action: #selector(TabMultiSelectionMenuController.openSelectedAsSplit),
                keyEquivalent: "")
            items.append(openAsSplitItem)
        }

        items.append(.separator())

        if !context.containsBookmarkFolder {
            let createGroupItem = NSMenuItem(
                title: NSLocalizedString("common.tabMultiSelectionContextMenu.addToNewGroupAction", value: "Add Tabs to New Group",
                    comment: "Tab multi-selection context menu - create a new tab group from selected tabs"),
                action: #selector(TabMultiSelectionMenuController.createTabGroup),
                keyEquivalent: "")
            items.append(createGroupItem)

            let orderedGroups = orderedGroupsInStripOrder(state: browserState)
            if !orderedGroups.isEmpty {
                let addToGroup = NSMenuItem(
                    title: NSLocalizedString("common.tabMultiSelectionContextMenu.moveToGroupSubmenu", value: "Move Tabs to Group",
                        comment: "Tab multi-selection context menu - submenu to move selected tabs to an existing tab group"),
                    action: nil,
                    keyEquivalent: "")
                let groupSubmenu = NSMenu()
                for group in orderedGroups {
                    let entry = NSMenuItem(
                        title: group.displayTitle,
                        action: #selector(TabMultiSelectionMenuController.addToExistingGroup(_:)),
                        keyEquivalent: "")
                    entry.target = controller
                    entry.image = NSImage.tabGroupColorSwatch(for: group.color)
                    entry.representedObject = group.token
                    groupSubmenu.addItem(entry)
                }
                addToGroup.submenu = groupSubmenu
                items.append(addToGroup)
            }
        }

        // New window only: unlike the single-tab menu, there is no "Move
        // Tabs to Another Window" submenu.
        if context.showsCloseItems {
            let moveToNewWindowItem = NSMenuItem(
                title: NSLocalizedString("common.tabMultiSelectionContextMenu.moveToNewWindowAction", value: "Move Tabs to New Window",
                    comment: "Tab multi-selection context menu - Move all selected tabs into one newly created window"),
                action: #selector(TabMultiSelectionMenuController.moveSelectedToNewWindow),
                keyEquivalent: "")
            items.append(moveToNewWindowItem)
        }

        appendSpaceTransferMenuItems(into: &items,
                                     browserState: browserState,
                                     controller: controller)

        if context.showsCloseItems {
            items.append(.separator())

            let closeItem = NSMenuItem(
                title: NSLocalizedString("common.tabMultiSelectionContextMenu.closeTabsAction", value: "Close Tabs",
                    comment: "Tab multi-selection context menu - close all selected tabs"),
                action: #selector(TabMultiSelectionMenuController.closeSelected),
                keyEquivalent: "")
            applyShortcut(.IDC_CLOSE_TAB, to: closeItem)
            items.append(closeItem)

            let closeOtherItem = NSMenuItem(
                title: NSLocalizedString("common.tabMultiSelectionContextMenu.closeOtherTabsAction", value: "Close Other Tabs",
                    comment: "Tab multi-selection context menu - close all tabs except the selected ones"),
                action: #selector(TabMultiSelectionMenuController.closeOtherSelected),
                keyEquivalent: "")
            applyShortcut(.IDC_WINDOW_CLOSE_OTHER_TABS, to: closeOtherItem)
            items.append(closeOtherItem)
        }

        if let bookmarkDeletion = context.bookmarkDeletion {
            if items.last?.isSeparatorItem != true {
                items.append(.separator())
            }

            let deleteItem = NSMenuItem(
                title: deleteBookmarksTitle(for: bookmarkDeletion),
                action: #selector(TabMultiSelectionMenuController.deleteSelectedBookmarks),
                keyEquivalent: "")
            items.append(deleteItem)
        }

        items.forEach { item in
            if item.representedObject == nil {
                if item.target == nil { item.target = controller }
                item.representedObject = controller
            }
            menu.addItem(item)
        }
        return true
    }

    /// Shows the shortcut currently set for `command`; each command acts on
    /// the whole selection, as the item does.
    private static func applyShortcut(_ command: CommandWrapper, to item: NSMenuItem) {
        item.tag = command.rawValue
        Shortcuts.updateShortcut(for: item)
    }

    private static func deleteBookmarksTitle(
        for context: BrowserState.MultiSelectionBookmarkDeletionContext
    ) -> String {
        if context.folderCount > 0, context.bookmarkCount == 0 {
            let format = context.folderCount == 1
                ? NSLocalizedString("common.tabMultiSelectionContextMenu.deleteSingleFolderAction", value: "Delete %d Folder", comment: "Tab multi-selection context menu - delete selected bookmark folder")
                : NSLocalizedString("common.tabMultiSelectionContextMenu.deleteMultipleFoldersAction", value: "Delete %d Folders", comment: "Tab multi-selection context menu - delete selected bookmark folders")
            return String(format: format, context.folderCount)
        }

        if context.bookmarkCount > 0, context.folderCount == 0 {
            let format = context.bookmarkCount == 1
                ? NSLocalizedString("common.tabMultiSelectionContextMenu.deleteSingleBookmarkAction", value: "Delete %d Bookmark", comment: "Tab multi-selection context menu - delete selected bookmark")
                : NSLocalizedString("common.tabMultiSelectionContextMenu.deleteMultipleBookmarksAction", value: "Delete %d Bookmarks", comment: "Tab multi-selection context menu - delete selected bookmarks")
            return String(format: format, context.bookmarkCount)
        }

        let format = context.totalCount == 1
            ? NSLocalizedString("common.tabMultiSelectionContextMenu.deleteSingleItemAction", value: "Delete %d Item", comment: "Tab multi-selection context menu - delete selected bookmark item")
            : NSLocalizedString("common.tabMultiSelectionContextMenu.deleteMultipleItemsAction", value: "Delete %d Items", comment: "Tab multi-selection context menu - delete selected bookmark items")
        return String(format: format, context.totalCount)
    }

    @MainActor
    private static func appendSpaceTransferMenuItems(into items: inout [NSMenuItem],
                                                     browserState: BrowserState,
                                                     controller: TabMultiSelectionMenuController) {
        guard PhiPreferences.GeneralSettings.spacesFeatureEnabled.loadValue(),
              !browserState.isIncognito else {
            return
        }

        // This window's own list: an agent Space hosted by another window is
        // not a destination offered here (`SpaceWindowSlot.presents`).
        let offered = SpaceManager.shared.slot(forWindowId: browserState.windowId)?.presentedSpaces
            ?? SpaceManager.shared.spaces
        let moveTargets = offered.filter {
            browserState.canMoveMultiSelection(toSpaceId: $0.spaceId)
        }
        let cloneTargets = offered.filter {
            browserState.canCloneMultiSelection(toSpaceId: $0.spaceId)
        }
        guard !moveTargets.isEmpty || !cloneTargets.isEmpty else { return }

        if items.last?.isSeparatorItem != true {
            items.append(.separator())
        }

        if !moveTargets.isEmpty {
            let parent = NSMenuItem(
                title: NSLocalizedString("common.tabMultiSelectionContextMenu.moveToSpaceSubmenu", value: "Move to Space",
                    comment: "Tab multi-selection context menu - Submenu to move selected tabs and bookmarks to another Space"),
                action: nil,
                keyEquivalent: "")
            let submenu = NSMenu()
            for space in moveTargets {
                let entry = NSMenuItem(title: space.name,
                                       action: #selector(TabMultiSelectionMenuController.moveSelectedToSpace(_:)),
                                       keyEquivalent: "")
                entry.target = controller
                entry.image = SpaceIconView.menuImage(for: space.iconName)
                entry.representedObject = space.spaceId
                submenu.addItem(entry)
            }
            parent.submenu = submenu
            items.append(parent)
        }

        if !cloneTargets.isEmpty {
            let parent = NSMenuItem(
                title: NSLocalizedString("common.tabMultiSelectionContextMenu.cloneToSpaceSubmenu", value: "Clone to Space",
                    comment: "Tab multi-selection context menu - Submenu to clone selected tabs and bookmarks to another Space"),
                action: nil,
                keyEquivalent: "")
            let submenu = NSMenu()
            for space in cloneTargets {
                let entry = NSMenuItem(title: space.name,
                                       action: #selector(TabMultiSelectionMenuController.cloneSelectedToSpace(_:)),
                                       keyEquivalent: "")
                entry.target = controller
                entry.image = SpaceIconView.menuImage(for: space.iconName)
                entry.representedObject = space.spaceId
                submenu.addItem(entry)
            }
            parent.submenu = submenu
            items.append(parent)
        }
    }

    private static func orderedGroupsInStripOrder(state: BrowserState) -> [WebContentGroupInfo] {
        var seen = Set<String>()
        var ordered: [WebContentGroupInfo] = []
        for tab in state.normalTabs {
            guard let token = tab.groupToken,
                  !seen.contains(token),
                  let info = state.groups[token] else { continue }
            seen.insert(token)
            ordered.append(info)
        }
        return ordered
    }
}

@MainActor
final class TabMultiSelectionMenuController: NSObject {
    private weak var browserState: BrowserState?
    init(browserState: BrowserState) { self.browserState = browserState }

    @objc func reloadSelected() { browserState?.reloadMultiSelectedTabs() }
    @objc func duplicateSelected() { browserState?.duplicateMultiSelectedTabs() }
    @objc func copyLinks() { browserState?.copyLinksOfMultiSelectedTabs() }
    @objc func openSelectedAsSplit() { browserState?.openMultiSelectedTabsAsSplit() }
    @objc func closeSelected() { browserState?.closeMultiSelectedTabs() }
    @objc func closeOtherSelected() { browserState?.closeTabsOutsideMultiSelection() }
    @objc func createTabGroup() { browserState?.groupMultiSelectedTabs() }
    @objc func addToExistingGroup(_ sender: NSMenuItem) {
        guard let token = sender.representedObject as? String else { return }
        browserState?.addMultiSelectedTabs(toGroup: token)
    }
    @objc func moveSelectedToNewWindow() { browserState?.moveMultiSelectedTabsToNewWindow() }
    @objc func moveSelectedToSpace(_ sender: NSMenuItem) {
        guard let targetSpaceId = sender.representedObject as? String else { return }
        browserState?.moveMultiSelection(toSpaceId: targetSpaceId)
    }
    @objc func cloneSelectedToSpace(_ sender: NSMenuItem) {
        guard let targetSpaceId = sender.representedObject as? String else { return }
        browserState?.cloneMultiSelection(toSpaceId: targetSpaceId)
    }
    @objc func deleteSelectedBookmarks() {
        guard let browserState,
              let context = browserState.multiSelectionBookmarkDeletionContext,
              confirmBookmarkDeletion(context) else {
            return
        }
        browserState.deleteMultiSelectedBookmarks()
    }

    // Disable a group entry when every selected tab is already in that group.
    @objc func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard let browserState else { return true }

        if menuItem.action == #selector(addToExistingGroup(_:)) {
            guard let token = menuItem.representedObject as? String else {
                return false
            }
            return !browserState.multiSelectionTargets(forAddingToGroup: token).isEmpty
        }

        if menuItem.action == #selector(reloadSelected) {
            return browserState.hasLiveMultiSelectedTabs
        }

        if menuItem.action == #selector(openSelectedAsSplit) {
            return browserState.multiSelectionContext.canOpenAsSplit
        }

        if menuItem.action == #selector(moveSelectedToSpace(_:)) {
            guard let targetSpaceId = menuItem.representedObject as? String else {
                return false
            }
            return browserState.canMoveMultiSelection(toSpaceId: targetSpaceId)
        }

        if menuItem.action == #selector(cloneSelectedToSpace(_:)) {
            guard let targetSpaceId = menuItem.representedObject as? String else {
                return false
            }
            return browserState.canCloneMultiSelection(toSpaceId: targetSpaceId)
        }

        if menuItem.action == #selector(closeOtherSelected) {
            return browserState.hasTabsOutsideMultiSelection
        }

        if menuItem.action == #selector(deleteSelectedBookmarks) {
            return browserState.multiSelectionBookmarkDeletionContext != nil
        }

        return true
    }

    private func confirmBookmarkDeletion(_ context: BrowserState.MultiSelectionBookmarkDeletionContext) -> Bool {
        let configuration = PhiAlertAppKitConfiguration(
            title: deleteAlertTitle(for: context),
            message: deleteAlertMessage(for: context),
            style: .critical,
            secondaryAction: PhiAlertAppKitAction(
                NSLocalizedString("common.bookmarkDeletion.cancelButton", value: "Cancel", comment: "Cancel button"),
                response: .alertSecondButtonReturn
            ),
            primaryAction: PhiAlertAppKitAction(
                NSLocalizedString("common.bookmarkDeletion.deleteButton", value: "Delete", comment: "Destructive button"),
                role: .primary,
                response: .alertFirstButtonReturn
            )
        )

        return NSApp.runPhiAlert(
            configuration,
            relativeTo: browserState?.windowController?.window
        ) == .alertFirstButtonReturn
    }

    private func deleteAlertTitle(for context: BrowserState.MultiSelectionBookmarkDeletionContext) -> String {
        if context.folderCount > 0, context.bookmarkCount == 0 {
            let format = context.folderCount == 1
                ? NSLocalizedString("common.bookmarkDeletion.singleFolderTitle", value: "Delete %d Folder?", comment: "Bookmark multi-selection delete confirmation title")
                : NSLocalizedString("common.bookmarkDeletion.multipleFoldersTitle", value: "Delete %d Folders?", comment: "Bookmark multi-selection delete confirmation title")
            return String(format: format, context.folderCount)
        }

        if context.bookmarkCount > 0, context.folderCount == 0 {
            let format = context.bookmarkCount == 1
                ? NSLocalizedString("common.bookmarkDeletion.singleBookmarkTitle", value: "Delete %d Bookmark?", comment: "Bookmark multi-selection delete confirmation title")
                : NSLocalizedString("common.bookmarkDeletion.multipleBookmarksTitle", value: "Delete %d Bookmarks?", comment: "Bookmark multi-selection delete confirmation title")
            return String(format: format, context.bookmarkCount)
        }

        let format = NSLocalizedString("common.bookmarkDeletion.mixedItemsTitle", value: "Delete %d Items?", comment: "Bookmark multi-selection delete confirmation title")
        return String(format: format, context.totalCount)
    }

    private func deleteAlertMessage(for context: BrowserState.MultiSelectionBookmarkDeletionContext) -> String {
        let deletionText: String
        if context.folderCount > 0, context.bookmarkCount == 0 {
            deletionText = String(
                format: NSLocalizedString("common.bookmarkDeletion.foldersMessage", value: "%@ will be deleted.",
                                          comment: "Bookmark multi-selection delete confirmation body for folders"),
                folderDeletionPhrase(context.folderCount)
            )
        } else if context.bookmarkCount > 0, context.folderCount == 0 {
            deletionText = String(
                format: NSLocalizedString("common.bookmarkDeletion.bookmarksMessage", value: "%@ will be deleted.",
                                          comment: "Bookmark multi-selection delete confirmation body for bookmarks"),
                bookmarkDeletionPhrase(context.bookmarkCount)
            )
        } else {
            deletionText = String(
                format: NSLocalizedString("common.bookmarkDeletion.mixedItemsMessage", value: "%@ and %@ will be deleted.",
                                          comment: "Bookmark multi-selection delete confirmation body for mixed folders and bookmarks"),
                folderDeletionPhrase(context.folderCount),
                bookmarkDeletionPhrase(context.bookmarkCount)
            )
        }
        return deletionText + " " + NSLocalizedString("common.bookmarkDeletion.irreversibleWarning", value: "This action cannot be undone.",
                                                      comment: "Bookmark multi-selection delete confirmation irreversible warning")
    }

    private func folderDeletionPhrase(_ count: Int) -> String {
        let format = count == 1
            ? NSLocalizedString("common.bookmarkDeletion.singleFolderDescription", value: "%d folder and its contents",
                                comment: "Bookmark multi-selection delete confirmation phrase for folder")
            : NSLocalizedString("common.bookmarkDeletion.multipleFoldersDescription", value: "%d folders and their contents",
                                comment: "Bookmark multi-selection delete confirmation phrase for folders")
        return String(format: format, count)
    }

    private func bookmarkDeletionPhrase(_ count: Int) -> String {
        let format = count == 1
            ? NSLocalizedString("common.bookmarkDeletion.singleBookmarkDescription", value: "%d bookmark",
                                comment: "Bookmark multi-selection delete confirmation phrase for bookmark")
            : NSLocalizedString("common.bookmarkDeletion.multipleBookmarksDescription", value: "%d bookmarks",
                                comment: "Bookmark multi-selection delete confirmation phrase for bookmarks")
        return String(format: format, count)
    }
}
