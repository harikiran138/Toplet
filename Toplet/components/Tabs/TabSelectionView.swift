/*
 * Atoll (DynamicIsland)
 * Copyright (C) 2024-2026 Atoll Contributors
 *
 * Originally from boring.notch project
 * Modified and adapted for Atoll (DynamicIsland)
 * See NOTICE for details.
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program. If not, see <https://www.gnu.org/licenses/>.
 */

import AtollExtensionKit
import SwiftUI
import Defaults
import AppKit

struct TabModel: Identifiable {
    let id: String
    let label: String
    let icon: String
    let view: NotchViews
    let experienceID: String?
    let accentColor: Color?

    init(label: String, icon: String, view: NotchViews, experienceID: String? = nil, accentColor: Color? = nil) {
        self.id = experienceID.map { "extension-\($0)" } ?? "system-\(view)-\(label)"
        self.label = label
        self.icon = icon
        self.view = view
        self.experienceID = experienceID
        self.accentColor = accentColor
    }
}

/// Which ends of the tab row have tabs scrolled out of sight.
private struct TabRowEdges: Equatable {
    var canScrollBack = false
    var canScrollForward = false
    var overflows: Bool { canScrollBack || canScrollForward }
}

/// Sits inside the tab row's scroll view. Reports which edges have more tabs, and turns an up/down scroll (a mouse wheel
/// has no other direction) into sideways movement. Uses a local monitor because `NSView.scrollWheel` is not delivered
/// when SwiftUI layers sit above the representable (see `RulerTimerPicker`).
private struct TabRowScrollBridge: NSViewRepresentable {
    /// False while the notch is closed: a scroll there is the gesture that opens it.
    let isEnabled: Bool
    let onEdgesChange: (TabRowEdges) -> Void

    final class AttachView: NSView {
        var onAttach: (NSScrollView) -> Void = { _ in }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let scrollView = enclosingScrollView { onAttach(scrollView) }
        }
    }

    func makeNSView(context: Context) -> AttachView {
        let view = AttachView()
        view.onAttach = { [weak coordinator = context.coordinator] in coordinator?.attach(to: $0) }
        return view
    }

    func updateNSView(_ nsView: AttachView, context: Context) {
        context.coordinator.onEdgesChange = onEdgesChange
        context.coordinator.isEnabled = isEnabled
        // The tab list or the notch width may have changed; the layout settles after this pass.
        DispatchQueue.main.async { [weak coordinator = context.coordinator] in coordinator?.reportEdges() }
    }

    static func dismantleNSView(_ nsView: AttachView, coordinator: Coordinator) {
        coordinator.detach()
    }

    func makeCoordinator() -> Coordinator { Coordinator(onEdgesChange: onEdgesChange) }

    @MainActor
    final class Coordinator: NSObject {
        var onEdgesChange: (TabRowEdges) -> Void
        var isEnabled = false
        private weak var scrollView: NSScrollView?
        private var monitor: Any?
        private var observer: NSObjectProtocol?
        private var lastEdges = TabRowEdges()

        init(onEdgesChange: @escaping (TabRowEdges) -> Void) {
            self.onEdgesChange = onEdgesChange
        }

        func attach(to scrollView: NSScrollView) {
            detach()
            self.scrollView = scrollView
            let clip = scrollView.contentView
            clip.postsBoundsChangedNotifications = true
            observer = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reportEdges() }
            }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self else { return event }
                return self.scrollSideways(event) ? nil : event
            }
            reportEdges()
        }

        func detach() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            if let observer { NotificationCenter.default.removeObserver(observer) }
            monitor = nil
            observer = nil
            scrollView = nil
        }

        func reportEdges() {
            guard let scrollView, let content = scrollView.documentView else { return }
            let visible = scrollView.contentView.bounds
            let edges = TabRowEdges(canScrollBack: visible.minX > 1, canScrollForward: visible.maxX < content.frame.width - 1)
            guard edges != lastEdges else { return }
            lastEdges = edges
            onEdgesChange(edges)
        }

        private func scrollSideways(_ event: NSEvent) -> Bool {
            guard isEnabled, let scrollView, let content = scrollView.documentView, event.window === scrollView.window,
                  scrollView.bounds.contains(scrollView.convert(event.locationInWindow, from: nil)),
                  abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX), lastEdges.overflows
            else { return false }
            let clip = scrollView.contentView
            let delta = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 10)
            let furthest = max(0, content.frame.width - clip.bounds.width)
            clip.scroll(to: NSPoint(x: min(max(clip.bounds.minX - delta, 0), furthest), y: clip.bounds.minY))
            scrollView.reflectScrolledClipView(clip)
            return true
        }
    }
}

struct TabSelectionView: View {
    @EnvironmentObject private var vm: DynamicIslandViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var coordinator = DynamicIslandViewCoordinator.shared
    @State private var edges = TabRowEdges()
    @State private var isHoveringRow = false
    @State private var scrollGestureToken = UUID()
    @ObservedObject private var extensionNotchExperienceManager = ExtensionNotchExperienceManager.shared
    @StateObject private var quickShareService = QuickShareService.shared
    @Default(.quickShareProvider) private var quickShareProvider
    @State private var showQuickSharePopover = false
    @Default(.enableTimerFeature) var enableTimerFeature
    @Default(.enableStatsFeature) var enableStatsFeature
    @Default(.enableAgentsFeature) private var enableAgentsFeature
    @Default(.enableColorPickerFeature) var enableColorPickerFeature
    @Default(.timerDisplayMode) var timerDisplayMode
    @Default(.enableThirdPartyExtensions) private var enableThirdPartyExtensions
    @Default(.enableExtensionNotchExperiences) private var enableExtensionNotchExperiences
    @Default(.enableExtensionNotchTabs) private var enableExtensionNotchTabs
    @Default(.showCalendar) private var showCalendar
    @Default(.showMirror) private var showMirror
    @Default(.showStandardMediaControls) private var showStandardMediaControls
    @Default(.enableMinimalisticUI) private var enableMinimalisticUI
    @Default(.enableGamesFeature) private var enableGamesFeature
    @Default(.enableClockFeature) private var enableClockFeature
    @Namespace var animation
    
    private var tabs: [TabModel] {
        var tabsArray: [TabModel] = []

        if homeTabVisible {
            tabsArray.append(TabModel(label: "Home", icon: "house.fill", view: .home))
        }

        if Defaults[.dynamicShelf] {
            tabsArray.append(TabModel(label: "Shelf", icon: "tray.fill", view: .shelf))
        }
        
        if enableTimerFeature && timerDisplayMode == .tab {
            tabsArray.append(TabModel(label: "Timer", icon: "timer", view: .timer))
        }

        // Stats tab only shown when stats feature is enabled
        if Defaults[.enableStatsFeature] {
            tabsArray.append(TabModel(label: "Stats", icon: "chart.xyaxis.line", view: .stats))
        }

        // Usage tab only shown when LLM usage feature is enabled
        if Defaults[.enableLLMUsageFeature] {
            tabsArray.append(TabModel(label: "Usage", icon: "chart.bar.doc.horizontal", view: .llmUsage))
        }

        // Agents tab only shown when the AI Agents feature is enabled
        if enableAgentsFeature {
            tabsArray.append(TabModel(label: "Agents", icon: "sparkles", view: .agents))
        }

        if Defaults[.enableNovaTab] {
            tabsArray.append(TabModel(label: "Nova", icon: "waveform.circle.fill", view: .nova))
        }

        if Defaults[.enableVideoTab] {
            tabsArray.append(TabModel(label: "Video", icon: "play.rectangle.fill", view: .video))
        }

        if Defaults[.enableNotes] || (Defaults[.enableClipboardManager] && Defaults[.clipboardDisplayMode] == .separateTab) {
            let label = Defaults[.enableNotes] ? "Notes" : "Clipboard"
            let icon = Defaults[.enableNotes] ? "note.text" : "doc.on.clipboard"
            tabsArray.append(TabModel(label: label, icon: icon, view: .notes))
        }
        if Defaults[.enableTerminalFeature] {
            tabsArray.append(TabModel(label: "Terminal", icon: "apple.terminal", view: .terminal))
        }
        if enableClockFeature {
            tabsArray.append(TabModel(label: "Clock", icon: "clock.fill", view: .clock))
        }
        if enableGamesFeature {
            tabsArray.append(TabModel(label: "Games", icon: "gamecontroller.fill", view: .games))
        }
        if extensionTabsEnabled {
            for payload in extensionTabPayloads {
                guard let tab = payload.descriptor.tab else { continue }
                let accent = payload.descriptor.accentColor.swiftUIColor
                let iconName = tab.iconSymbolName ?? "puzzlepiece.extension"
                tabsArray.append(
                    TabModel(
                        label: tab.title,
                        icon: iconName,
                        view: .extensionExperience,
                        experienceID: payload.descriptor.id,
                        accentColor: accent
                    )
                )
            }
        }
        return tabsArray
    }
    var body: some View {
        let tabs = tabs
        let selectedID = tabs.first(where: isSelected)?.id
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                tabRow(tabs)
                    .background(TabRowScrollBridge(isEnabled: vm.notchState == .open) { edges = $0 })
            }
            .mask(edgeFade)
            .onHover { isHoveringRow = $0 }
            .onChange(of: selectedID) { _, id in
                guard let id else { return }
                withAnimation(reduceMotion ? nil : .smooth) { proxy.scrollTo(id, anchor: .center) }
            }
            .onAppear {
                ensureValidSelection(with: tabs)
                if let selectedID { proxy.scrollTo(selectedID, anchor: .center) }
            }
        }
        .frame(height: 26)
        // While the row has more tabs than fit, scrolling over it moves the tabs, not the notch.
        .onChange(of: isHoveringRow && edges.overflows) { _, claimsScroll in
            vm.setScrollGestureSuppression(claimsScroll, token: scrollGestureToken)
        }
        .onDisappear { vm.setScrollGestureSuppression(false, token: scrollGestureToken) }
    }

    /// Fades only the edges that have more tabs beyond them.
    private var edgeFade: some View {
        HStack(spacing: 0) {
            LinearGradient(colors: [edges.canScrollBack ? .clear : .black, .black], startPoint: .leading, endPoint: .trailing)
                .frame(width: 20)
            Color.black
            LinearGradient(colors: [.black, edges.canScrollForward ? .clear : .black], startPoint: .leading, endPoint: .trailing)
                .frame(width: 20)
        }
    }

    private func tabRow(_ tabs: [TabModel]) -> some View {
        HStack(spacing: 4) {
            ForEach(tabs) { tab in
                let isSelected = isSelected(tab)
                let activeAccent = tab.accentColor ?? .white

                // Render the tab button
                TabButton(label: tab.label, icon: tab.icon, selected: isSelected) {
                    if tab.view == .extensionExperience {
                        coordinator.selectedExtensionExperienceID = tab.experienceID
                    }
                    coordinator.currentView = tab.view
                }
                .id(tab.id)
                .foregroundStyle(isSelected ? activeAccent : .gray)
                .background {
                    if isSelected {
                        Capsule()
                            .fill((tab.accentColor ?? Color(nsColor: .secondarySystemFill)).opacity(0.25))
                            .shadow(color: (tab.accentColor ?? .clear).opacity(0.4), radius: 8)
                            .matchedGeometryEffect(id: "capsule", in: animation)
                    } else {
                        Capsule()
                            .fill(Color.clear)
                            .matchedGeometryEffect(id: "capsule", in: animation)
                            .hidden()
                    }
                }

            }
        }
    }

    private var extensionTabsEnabled: Bool {
        enableThirdPartyExtensions && enableExtensionNotchExperiences && enableExtensionNotchTabs
    }

    private var extensionTabPayloads: [ExtensionNotchExperiencePayload] {
        extensionNotchExperienceManager.activeExperiences.filter { $0.descriptor.tab != nil }
    }

    private var homeTabVisible: Bool {
        if enableMinimalisticUI {
            return true
        }
        return showStandardMediaControls || showCalendar || showMirror
    }

    private func isSelected(_ tab: TabModel) -> Bool {
        if tab.view == .extensionExperience {
            return coordinator.currentView == .extensionExperience
                && coordinator.selectedExtensionExperienceID == tab.experienceID
        }
        return coordinator.currentView == tab.view
    }

    private func ensureValidSelection(with tabs: [TabModel]) {
        guard !tabs.isEmpty else { return }
        if tabs.contains(where: { isSelected($0) }) {
            return
        }
        guard let first = tabs.first else { return }
        if first.view == .extensionExperience {
            coordinator.selectedExtensionExperienceID = first.experienceID
        } else {
            coordinator.selectedExtensionExperienceID = nil
        }
        coordinator.currentView = first.view
    }
}

#Preview {
    DynamicIslandHeader().environmentObject(DynamicIslandViewModel())
}
