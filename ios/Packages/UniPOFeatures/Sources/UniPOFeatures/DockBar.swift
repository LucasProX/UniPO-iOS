import SwiftUI
import UIKit
import UniPOUI

/// Fallback for iOS before 26. Newer builds use the TabView-managed bar
/// directly. On earlier systems UIKit still owns the material,
/// selection, touch handling, large-content viewer and accessibility traits.
/// The middle item is an action and never becomes an AppTab.
struct DockBar: UIViewRepresentable {
    @Binding var tab: AppTab
    let isAuthenticated: Bool
    var unreadCount = 0
    let onNavigate: () -> Void
    let onCompose: () -> Void
    let onRequestAuth: (AppTab) -> Void

    private static let composeTag = -1

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITabBar {
        let bar = UITabBar()
        bar.tintColor = UIColor(UniColor.link)
        bar.items = [
            item("校园", icon:"house", tag:AppTab.home.rawValue),
            item("探索", icon:"safari", tag:AppTab.explore.rawValue),
            item("发布", icon:"plus.circle", tag:Self.composeTag),
            item("消息", icon:"bubble.left.and.bubble.right", tag:AppTab.messages.rawValue),
            item("我的", icon:"person", tag:AppTab.profile.rawValue)
        ]
        bar.delegate = context.coordinator
        return bar
    }

    private func item(_ title: String, icon: String, tag: Int) -> UITabBarItem {
        let item = UITabBarItem(title:title, image:UIImage(systemName:icon),
                                selectedImage:UIImage(systemName:icon + ".fill"))
        item.tag = tag
        item.accessibilityIdentifier = title
        item.accessibilityLabel = title
        return item
    }

    func updateUIView(_ bar: UITabBar, context: Context) {
        context.coordinator.owner = self
        context.coordinator.syncSelection(in:bar)
        // Keep the same UITabBarItems during a refresh or an interactive gesture.
        let count = isAuthenticated ? max(0,unreadCount) : 0
        let messages = bar.items?.first { $0.tag == AppTab.messages.rawValue }
        let badge = count == 0 ? nil : (count > 99 ? "99+" : String(count))
        if messages?.badgeValue != badge { messages?.badgeValue = badge }
        messages?.accessibilityValue = count == 0 ? nil : "\(count) 条未读"
        messages?.accessibilityHint = isAuthenticated ? nil : "登录后查看消息"
        bar.items?.first { $0.tag == AppTab.profile.rawValue }?.accessibilityHint =
            isAuthenticated ? nil : "登录后查看个人主页"
        bar.items?.first { $0.tag == Self.composeTag }?.accessibilityHint =
            isAuthenticated ? "打开发布菜单" : "登录后打开发布菜单"
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITabBar, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        let proposed = CGSize(width:width,height:UIView.layoutFittingExpandedSize.height)
        let height = uiView.sizeThatFits(proposed).height
        guard height.isFinite, height > 0 else { return nil }
        return CGSize(width:width,height:height)
    }

    @MainActor
    final class Coordinator: NSObject, UITabBarDelegate {
        var owner: DockBar
        private var syncing = false

        init(_ owner: DockBar) { self.owner = owner }

        func syncSelection(in bar: UITabBar) {
            guard let active = bar.items?.first(where:{ $0.tag == owner.tab.rawValue }),
                  bar.selectedItem !== active else { return }
            syncing = true
            defer { syncing = false }
            bar.selectedItem = active
        }

        func tabBar(_ tabBar: UITabBar, didSelect item: UITabBarItem) {
            guard !syncing else { return }
            // A standalone UITabBar reports selection after it changes. Restore
            // the real page before opening a modal, including a cancelled login.
            if item.tag == DockBar.composeTag {
                syncSelection(in:tabBar)
                owner.onCompose()
                return
            }
            guard let destination = AppTab(rawValue:item.tag) else {
                syncSelection(in:tabBar)
                return
            }
            if !owner.isAuthenticated && (destination == .messages || destination == .profile) {
                syncSelection(in:tabBar)
                owner.onRequestAuth(destination)
                return
            }
            owner.onNavigate()
            if owner.tab == destination {
                NotificationCenter.default.post(name:.campusRepeatTab,object:destination.rawValue)
            } else {
                owner.tab = destination
            }
        }
    }
}

extension Notification.Name {
    static let campusRepeatTab = Notification.Name("UniPO.campusRepeatTab")
    static let changeCampusRoom = Notification.Name("UniPO.changeCampusRoom")
}
