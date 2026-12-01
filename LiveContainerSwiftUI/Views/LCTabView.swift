//
//  TabView.swift
//  LiveContainerSwiftUI
//
//  Created by s s on 2024/8/21.
//

import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct LCTabView: View {
    @State var errorShow = false
    @State var crashReportShow = false
    @State var errorInfo = ""
    
    @EnvironmentObject var sharedModel : SharedModel
    @EnvironmentObject var sceneDelegate: SceneDelegate
    @State var shouldToggleMainWindowOpen = false
    @Environment(\.scenePhase) var scenePhase
    @StateObject var downloadHelper = DownloadHelper()

    let pub = NotificationCenter.default.publisher(for: UIScene.didDisconnectNotification)
    
    var body: some View {
        ZStack {
            if sharedModel.selectedTab == .apps {
                LCAppListView()
            } else if sharedModel.selectedTab == .tweaks {
                LCTweaksView()
            } else if sharedModel.selectedTab == .settings {
                LCSettingsView()
            } else {
                // .home (and legacy .sources, whose page was removed) show the desktop
                LCHomeView()
            }

            if sharedModel.selectedTab != .home && sharedModel.selectedTab != .sources {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        Button {
                            sharedModel.selectedTab = .home
                        } label: {
                            Image(systemName: "house.fill")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundColor(.primary)
                                .frame(width: 52, height: 52)
                                .background(.ultraThinMaterial, in: Circle())
                                .shadow(color: .black.opacity(0.25), radius: 6, x: 0, y: 2)
                        }
                        .padding(.trailing, 18)
                        .padding(.bottom, 18)
                    }
                }
            }
        }
        .downloadAlert(helper: downloadHelper)
        .environmentObject(downloadHelper)
        .alert("lc.common.error".loc, isPresented: $errorShow){
            Button("lc.common.ok".loc, action: {
            })
            Button("lc.common.copy".loc, action: {
                copyError()
            })
        } message: {
            Text(errorInfo)
        }
        .sheet(isPresented: $crashReportShow) {
            NavigationView {
                ScrollView {
                    Text(errorInfo)
                        .font(.system(size: 12).monospaced())
                        .fixedSize(horizontal: false, vertical: false)
                        .textSelection(.enabled)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        if #available(iOS 16.0, *) {
                            if let log = UserDefaults.lcShared().url(forKey: "LC32BitTranslationLayerLogFile") {
                                ShareLink(item: log)
                            } else {
                                ShareLink(item: errorInfo)
                            }
                        } else {
                            Button("lc.common.copy".loc) {
                                copyError()
                            }
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("lc.common.ok".loc, action: {
                            crashReportShow = false
                        })
                    }
                }
                .navigationTitle("lc.common.error".loc)
                .navigationBarTitleDisplayMode(.inline)
            }
        }
        .task {
            closeDuplicatedWindow()
            checkLastLaunchError()
            checkTeamId()
            checkAndSaveBundleId()
            checkGetTaskAllow()
            checkPrivateContainerBookmark()
        }
        .onReceive(pub) { out in
            if let scene1 = sceneDelegate.window?.windowScene, let scene2 = out.object as? UIWindowScene, scene1 == scene2 {
                if shouldToggleMainWindowOpen {
                    DataManager.shared.model.mainWindowOpened = false
                }
            }
        }
        .onOpenURL { url in
            dispatchURL(url: url)
        }
    }
    
    func dispatchURL(url: URL) {
        repeat {
            if url.isFileURL {
                sharedModel.selectedTab = .apps
                break
            }
            if url.scheme?.lowercased() == "sidestore" {
                sharedModel.selectedTab = .apps
                break
            }
            
            guard let host = url.host?.lowercased() else {
                return
            }
            
            switch host {
            case "livecontainer-launch", "install", "open-web-page", "open-url":
                sharedModel.selectedTab = .apps
            case "certificate":
                sharedModel.selectedTab = .settings
            case "source":
                sharedModel.selectedTab = .home
            default:
                return
            }
            
        } while(false)

        sharedModel.deepLink = url
    }
    
    func closeDuplicatedWindow() {
        if let session = sceneDelegate.window?.windowScene?.session, DataManager.shared.model.mainWindowOpened {
            UIApplication.shared.requestSceneSessionDestruction(session, options: nil) { e in
                print(e)
            }
        } else {
            shouldToggleMainWindowOpen = true
        }
        DataManager.shared.model.mainWindowOpened = true
    }
    
    func checkLastLaunchError() {
        var errorStr = UserDefaults.standard.string(forKey: "error")
        
        if errorStr == nil && UserDefaults.standard.bool(forKey: "SigningInProgress") {
            errorStr = "lc.signer.crashDuringSignErr".loc
            UserDefaults.standard.removeObject(forKey: "SigningInProgress")
        }
        
        guard let errorStr else {
            return
        }
        UserDefaults.standard.removeObject(forKey: "error")
        errorInfo = errorStr
        crashReportShow = true
    }
    
    func copyError() {
        UIPasteboard.general.string = errorInfo
    }
    
    func checkTeamId() {
        if let certificateTeamId = UserDefaults.standard.string(forKey: "LCCertificateTeamId") {
            if DataManager.shared.model.multiLCStatus != 2 {
                return
            }
            
            guard let primaryLCTeamId = Bundle.main.infoDictionary?["PrimaryLiveContainerTeamId"] as? String else {
                print("Unable to find PrimaryLiveContainerTeamId")
                return
            }
            if certificateTeamId != primaryLCTeamId {
                errorInfo = "lc.settings.multiLC.teamIdMismatch".loc
                errorShow = true
                return
            }
            return
        }
        
        guard let currentTeamId = LCSharedUtils.teamIdentifier() else {
            print("Failed to determine team id.")
            return
        }
        
        if DataManager.shared.model.multiLCStatus == 2 {
            guard let primaryLCTeamId = Bundle.main.infoDictionary?["PrimaryLiveContainerTeamId"] as? String else {
                print("Unable to find PrimaryLiveContainerTeamId")
                return
            }
            if currentTeamId != primaryLCTeamId {
                errorInfo = "lc.settings.multiLC.teamIdMismatch".loc
                errorShow = true
                return
            }
        }
        UserDefaults.standard.set(currentTeamId, forKey: "LCCertificateTeamId")
    }
    
    func checkAndSaveBundleId() {
        if DataManager.shared.model.multiLCStatus == 2 {
            let scheme = UserDefaults.lcAppUrlScheme() ?? ""
            LCUtils.appGroupUserDefault.set(Bundle.main.bundleIdentifier, forKey: "LCBundleID.\(scheme)")
        }
        
        if UserDefaults.standard.bool(forKey: "LCBundleIdChecked") {
            return
        }
        
        let task = SecTaskCreateFromSelf(nil)
        guard let value = SecTaskCopyValueForEntitlement(task, "application-identifier" as CFString, nil), let appIdentifier = value.takeRetainedValue() as? String else {
            errorInfo = "Unable to determine application-identifier"
            errorShow = true
            return
        }
        
        guard let bundleId = Bundle.main.bundleIdentifier else {
            return
        }
        
        var correctBundleId = ""
        if appIdentifier.count > 11 {
            let startIndex = appIdentifier.index(appIdentifier.startIndex, offsetBy: 11)
            correctBundleId = String(appIdentifier[startIndex...])
        }
        
        if(bundleId != correctBundleId) {
            errorInfo = "lc.settings.bundleIdMismatch %@ %@".localizeWithFormat(bundleId, correctBundleId)
            errorShow = true
        }
        UserDefaults.standard.set(true, forKey: "LCBundleIdChecked")
    }
    
    func checkGetTaskAllow() {
        let task = SecTaskCreateFromSelf(nil)
        guard let value = SecTaskCopyValueForEntitlement(task, "get-task-allow" as CFString, nil), (value.takeRetainedValue() as? NSNumber)?.boolValue ?? false else {
            errorInfo = "lc.settings.notDevCert".loc
            errorShow = true
            return
        }
    }
    
    func checkPrivateContainerBookmark() {
        if sharedModel.multiLCStatus == 2 {
            return
        }
        if LCUtils.appGroupUserDefault.object(forKey: "LCLaunchExtensionPrivateDocBookmark") != nil {
            return
        }
        
        guard let bookmark = LCUtils.bookmark(for: LCPath.docPath) else {
            errorInfo = "Failed to create bookmark for Documents folder?"
            errorShow = true
            return
        }
        LCUtils.appGroupUserDefault.set(bookmark, forKey: "LCLaunchExtensionPrivateDocBookmark")
    }
}

// MARK: - Duo launcher home (desktop-style, paged slot grid, custom drag)
private enum LCDesktopItemKind {
    case app
    case install
    case tweaks
    case settings
}

private struct LCDesktopItem: Identifiable {
    let id: String
    let kind: LCDesktopItemKind
    let app: LCAppModel?
    var pos: Int = 0
}

private struct LCGridMetrics {
    let cols: Int
    let rows: Int
    let capacity: Int
    let cellW: CGFloat
    let width: CGFloat
    let height: CGFloat
}

// duo mod: identity for the item-driven app-settings sheet
extension LCAppModel: Identifiable {
    var id: String {
        return appInfo.relativeBundlePath ?? bundleIdentifier
    }
}

struct LCHomeView: View, LCAppModelDelegate {
    @EnvironmentObject var sharedModel: SharedModel
    @EnvironmentObject var sharedAppSortManager: LCAppSortManager
    @AppStorage("darkModeIcon", store: LCUtils.appGroupUserDefault) private var darkModeIcon = false

    @State private var errorShow = false
    @State private var errorInfo = ""

    @State private var jitLog = ""
    @StateObject private var jitAlert = YesNoHelper()
    @StateObject private var runWhenMultitaskAlert = YesNoHelper()

    @StateObject private var uninstallConfirm = YesNoHelper()
    @StateObject private var deleteDataConfirm = YesNoHelper()
    @State private var pendingUninstall: LCAppModel?

    @State private var selectedApp: LCAppModel?

    // desktop slot arrangement (fixed slots, gaps allowed, paged horizontally)
    @State private var arrangedItems: [LCDesktopItem] = []
    @State private var currentPage = 0
    @State private var editing = false
    @State private var jiggleOn = false

    // custom drag state (edit mode): the dragged icon floats and follows the finger
    @State private var dragItemId: String?
    @State private var dragLocation: CGPoint = .zero
    @State private var dragOffset: CGSize = .zero
    @State private var dragOriginSlot = 0
    @State private var dragHoverSlot: Int?
    @State private var dragOffsetCaptured = false
    // a recognized hold only ARMS the drag; the icon is picked up on the
    // first real movement, so plain taps keep working (v12 picked up at
    // hold time and broke tapping)
    @State private var armedDragId: String?
    // item whose options card is shown (2s stationary hold, custom timing)
    @State private var menuItem: LCDesktopItem?
    // edge page-flip runs on a timer: DragGesture stops reporting while the
    // finger is held still, so dwell-in-onChanged could never accumulate
    @State private var edgeFlipTask: Task<Void, Never>?
    @State private var edgeFlipDir = 0

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.34, green: 0.51, blue: 0.68),
                    Color(red: 0.60, green: 0.61, blue: 0.59),
                    Color(red: 0.82, green: 0.70, blue: 0.51)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            GeometryReader { geo in
                let availableW = geo.size.width - 44
                let cols = max(1, Int((availableW + 16) / 96))
                let availableH = geo.size.height - 66
                let rows = max(1, Int((availableH + 24) / 121))
                let cellW = (availableW - CGFloat(cols - 1) * 16) / CGFloat(cols)
                let metrics = LCGridMetrics(cols: cols, rows: rows, capacity: cols * rows, cellW: cellW, width: geo.size.width, height: geo.size.height)
                let pageCount = max(1, ((arrangedItems.map { $0.pos }.max() ?? 0) / metrics.capacity) + 1)
                ZStack {
                    TabView(selection: $currentPage) {
                        ForEach(0..<pageCount, id: \.self) { page in
                            pageView(page: page, metrics: metrics)
                                .tag(page)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .automatic))
                    .indexViewStyle(.page(backgroundDisplayMode: .never))

                    if let dragItemId = dragItemId,
                       let item = arrangedItems.first(where: { $0.id == dragItemId }) {
                        floatingView(item)
                            .frame(width: metrics.cellW, height: 97)
                            .scaleEffect(1.08)
                            .shadow(color: .black.opacity(0.35), radius: 12, x: 0, y: 6)
                            .position(x: dragLocation.x - dragOffset.width, y: dragLocation.y - dragOffset.height)
                            .zIndex(20)
                    }

                    if let menuItem = menuItem {
                        menuOverlay(menuItem, capacity: metrics.capacity)
                            .zIndex(30)
                    }
                }
                .coordinateSpace(name: "homeRoot")
            }

            if editing {
                VStack {
                    HStack {
                        Spacer()
                        Button {
                            editing = false
                            savePositions()
                        } label: {
                            Text("lc.common.done".loc)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(.primary)
                                .padding(.horizontal, 18)
                                .padding(.vertical, 8)
                                .background(.ultraThinMaterial, in: Capsule())
                                .shadow(color: .black.opacity(0.25), radius: 6, x: 0, y: 2)
                        }
                        .padding(.trailing, 18)
                        .padding(.top, 10)
                    }
                    Spacer()
                }
            }
        }
        .onAppear {
            for app in sharedModel.apps {
                app.delegate = self
            }
            for app in sharedModel.hiddenApps {
                app.delegate = self
            }
            refreshArrangement()
        }
        .onChange(of: sharedModel.apps) { _ in
            if !editing {
                refreshArrangement()
            }
        }
        .onChange(of: editing) { newValue in
            jiggleOn = newValue
            if !newValue {
                // safety: never leave a stuck drag behind when leaving edit mode
                dragItemId = nil
                armedDragId = nil
                dragHoverSlot = nil
                dragOffsetCaptured = false
                edgeFlipTask?.cancel()
                edgeFlipTask = nil
                edgeFlipDir = 0
                savePositions()
            }
        }
        .alert("lc.common.error".loc, isPresented: $errorShow) {
            Button("lc.common.ok".loc, action: {})
            Button("lc.common.copy".loc, action: {
                UIPasteboard.general.string = errorInfo
            })
        } message: {
            Text(errorInfo)
        }
        .alert("lc.webView.runApp".loc, isPresented: $runWhenMultitaskAlert.show) {
            Button(role: .destructive) {
                runWhenMultitaskAlert.close(result: true)
            } label: {
                Text("lc.common.continue".loc)
            }
            Button("lc.common.cancel".loc, role: .cancel) {
                runWhenMultitaskAlert.close(result: false)
            }
        } message: {
            Text("lc.appBanner.confirmRunWhenMultitasking".loc)
        }
        .alert("lc.appBanner.confirmUninstallTitle".loc, isPresented: $uninstallConfirm.show) {
            Button("lc.appBanner.uninstall".loc, role: .destructive) {
                uninstallConfirm.close(result: true)
            }
            Button("lc.common.cancel".loc, role: .cancel) {
                uninstallConfirm.close(result: false)
            }
        } message: {
            Text("lc.appBanner.confirmUninstallMsg %@".localizeWithFormat(pendingUninstall?.displayName ?? ""))
        }
        .alert("lc.appBanner.deleteDataTitle".loc, isPresented: $deleteDataConfirm.show) {
            Button("lc.common.delete".loc, role: .destructive) {
                deleteDataConfirm.close(result: true)
            }
            Button("lc.common.no".loc, role: .cancel) {
                deleteDataConfirm.close(result: false)
            }
        } message: {
            Text("lc.appBanner.deleteDataMsg %@".localizeWithFormat(pendingUninstall?.displayName ?? ""))
        }
        .sheet(isPresented: $jitAlert.show, onDismiss: {
            jitAlert.close(result: false)
        }) {
            JITEnablingModal
        }
        .onChange(of: jitAlert.show) { newValue in
            sharedModel.isJITModalOpen = newValue
        }
        // duo mod fix: item-driven sheet — the old isPresented + if-let pair
        // could present before selectedApp landed, giving a blank sheet on
        // first open after launch (only a background cycle repaired it)
        .sheet(item: $selectedApp) { app in
            NavigationView {
                LCAppSettingsView(model: app)
            }
            .navigationViewStyle(StackNavigationViewStyle())
        }
    }

    // MARK: geometry helpers
    private func slotCenter(_ slot: Int, _ metrics: LCGridMetrics) -> CGPoint {
        let local = slot % metrics.capacity
        let col = local % metrics.cols
        let row = local / metrics.cols
        return CGPoint(
            x: 22 + CGFloat(col) * (metrics.cellW + 16) + metrics.cellW / 2,
            y: 30 + CGFloat(row) * 121 + 48.5
        )
    }

    private func slotAt(center: CGPoint, page: Int, metrics: LCGridMetrics) -> Int {
        let localX = center.x - 22
        let localY = center.y - 30
        let col = min(max(Int(localX / (metrics.cellW + 16)), 0), metrics.cols - 1)
        let row = min(max(Int(localY / 121), 0), metrics.rows - 1)
        return page * metrics.capacity + row * metrics.cols + col
    }

    private func pageCount(metrics: LCGridMetrics) -> Int {
        return max(1, ((arrangedItems.map { $0.pos }.max() ?? 0) / metrics.capacity) + 1)
    }

    private func displayCenter(for item: LCDesktopItem, metrics: LCGridMetrics) -> CGPoint {
        // while dragging, the icon under the finger is visually displaced into the dragged icon's origin slot
        if let dragItemId = dragItemId, item.id != dragItemId,
           let hover = dragHoverSlot, hover != dragOriginSlot,
           item.pos == hover {
            return slotCenter(dragOriginSlot, metrics)
        }
        return slotCenter(item.pos, metrics)
    }

    // MARK: pages and cells
    private func pageView(page: Int, metrics: LCGridMetrics) -> some View {
        let pageItems = arrangedItems.filter { $0.pos / metrics.capacity == page }
        let occupiedSlots = Set(pageItems.map { $0.pos })
        return ZStack(alignment: .topLeading) {
            ForEach(0..<metrics.capacity, id: \.self) { local in
                let slot = page * metrics.capacity + local
                if !occupiedSlots.contains(slot) || pageItems.first(where: { $0.pos == slot })?.id == dragItemId {
                    placeholderView(slot: slot, metrics: metrics)
                }
            }
            ForEach(pageItems) { item in
                // the dragged cell stays mounted (invisible) so its drag gesture never dies mid-drag
                cellView(item, metrics: metrics)
            }
        }
        .frame(width: metrics.width, height: metrics.height)
    }

    private func placeholderView(slot: Int, metrics: LCGridMetrics) -> some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(Color.white.opacity(editing ? 0.07 : 0))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.white.opacity(editing ? 0.25 : 0), lineWidth: 1)
            )
            .frame(width: metrics.cellW, height: 97)
            .position(slotCenter(slot, metrics))
    }

    private func cellView(_ item: LCDesktopItem, metrics: LCGridMetrics) -> some View {
        let center = displayCenter(for: item, metrics: metrics)
        return cellContent(item, capacity: metrics.capacity)
            .frame(width: metrics.cellW, height: 97)
            .opacity(item.id == dragItemId ? 0 : 1)
            .rotationEffect(.degrees(editing ? (jiggleOn ? -1.4 : 1.4) : 0))
            .animation(editing ? .easeInOut(duration: 0.14).repeatForever(autoreverses: true) : .default, value: jiggleOn)
            .position(center)
            .animation(.spring(response: 0.28, dampingFraction: 0.85), value: center)
            // one drag gesture for both modes: a 1s hold arms it and moving
            // picks the icon up (entering edit mode on pickup); a separate
            // simultaneous 2s stationary hold opens the options card
            .highPriorityGesture(dragGesture(for: item, metrics: metrics))
            .simultaneousGesture(menuPressGesture(for: item))
    }

    // 2s stationary hold → options card. Simultaneous so it never fights
    // the tap or the 1s drag arm; movement past 10pt fails it, and an
    // active drag (dragItemId set) blocks it.
    private func menuPressGesture(for item: LCDesktopItem) -> some Gesture {
        LongPressGesture(minimumDuration: 2.0)
            .onChanged { pressing in
                if pressing && !editing && dragItemId == nil {
                    armedDragId = nil
                    menuItem = item
                }
            }
    }

    // MARK: options card (2s hold) — replaces the system context menu,
    // whose fixed ~0.5s timing would fire before the 1s drag arm and
    // make dragging unreachable. Same actions the context menu had.
    private func menuOverlay(_ item: LCDesktopItem, capacity: Int) -> some View {
        ZStack {
            Color.black.opacity(0.35)
                .ignoresSafeArea()
                .onTapGesture { menuItem = nil }
            VStack(spacing: 0) {
                if case .app = item.kind, let app = item.app {
                    menuRow(icon: "play.fill", title: "lc.appBanner.run".loc) {
                        menuItem = nil
                        Task { await launch(app) }
                    }
                    menuRow(icon: "macwindow.badge.plus", title: "lc.appBanner.multitask".loc) {
                        menuItem = nil
                        Task { await launch(app, multitask: true) }
                    }
                    if app.uiContainers.count > 1 {
                        Divider()
                        ForEach(app.uiContainers, id: \.folderName) { container in
                            menuRow(icon: container == app.uiSelectedContainer ? "checkmark" : "folder", title: container.name) {
                                app.uiSelectedContainer = container
                                menuItem = nil
                            }
                        }
                    }
                    if !app.uiIsShared, app.uiSelectedContainer != nil {
                        menuRow(icon: "folder", title: "lc.appBanner.openDataFolder".loc) {
                            menuItem = nil
                            openDataFolder(app)
                        }
                    }
                    menuRow(icon: "gear", title: "lc.tabView.settings".loc) {
                        menuItem = nil
                        selectedApp = app
                    }
                    Divider()
                }
                menuRow(icon: "hand.draw", title: "lc.common.move".loc) {
                    menuItem = nil
                    editing = true
                }
                let itemPage = capacity > 0 ? item.pos / capacity : 0
                if itemPage > 0 {
                    menuRow(icon: "arrow.backward", title: "lc.home.moveToPrevPage".loc) {
                        menuItem = nil
                        moveItem(item, toPage: itemPage - 1, capacity: capacity)
                    }
                }
                menuRow(icon: "arrow.forward", title: "lc.home.moveToNextPage".loc) {
                    menuItem = nil
                    moveItem(item, toPage: itemPage + 1, capacity: capacity)
                }
                if case .app = item.kind, let app = item.app, !app.uiIsShared {
                    Divider()
                    menuRow(icon: "trash", title: "lc.appBanner.uninstall".loc, destructive: true) {
                        menuItem = nil
                        Task { await uninstall(app) }
                    }
                }
            }
            .frame(width: 300)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .shadow(color: .black.opacity(0.4), radius: 24, x: 0, y: 10)
        }
    }

    private func menuRow(icon: String, title: String, destructive: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .frame(width: 22)
                Text(title)
                Spacer()
            }
            .font(.system(size: 16))
            .foregroundColor(destructive ? .red : .primary)
            .padding(.horizontal, 18)
            .padding(.vertical, 13)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func floatingView(_ item: LCDesktopItem) -> some View {
        switch item.kind {
        case .app:
            if let app = item.app {
                appCellContent(app)
            }
        case .install:
            systemCellContent(
                title: "lc.home.install".loc,
                colors: [Color(red: 0.10, green: 0.45, blue: 0.96), Color(red: 0.16, green: 0.72, blue: 0.96)],
                systemImage: "plus"
            )
        case .tweaks:
            systemCellContent(
                title: "lc.tabView.tweaks".loc,
                colors: [Color(red: 0.60, green: 0.34, blue: 0.96), Color(red: 0.92, green: 0.40, blue: 0.64)],
                systemImage: "puzzlepiece.extension.fill"
            )
        case .settings:
            systemCellContent(
                title: "lc.tabView.settings".loc,
                colors: [Color(red: 0.56, green: 0.57, blue: 0.61), Color(red: 0.34, green: 0.35, blue: 0.39)],
                systemImage: "gearshape.fill"
            )
        }
    }

    // MARK: custom drag — real-iPhone style, both modes
    // Three tiers, the user's spec: a tap opens the app; a 1s hold ARMS
    // the drag (nothing visible changes) and the icon is picked up only
    // when the finger actually moves, flipping into edit mode; a 2s
    // stationary hold opens the options card (menuPressGesture below).
    private func dragGesture(for item: LCDesktopItem, metrics: LCGridMetrics) -> some Gesture {
        LongPressGesture(minimumDuration: 1.0)
            .sequenced(before: DragGesture(minimumDistance: 2, coordinateSpace: .named("homeRoot")))
            .onChanged { value in
                switch value {
                case .first:
                    if dragItemId == nil {
                        armedDragId = item.id
                        dragOriginSlot = item.pos
                        dragHoverSlot = item.pos
                        dragOffsetCaptured = false
                    }
                case .second(_, let drag):
                    guard let drag = drag else {
                        return
                    }
                    if dragItemId == nil {
                        guard armedDragId == item.id else {
                            return
                        }
                        // first real movement: pick the icon up now
                        dragItemId = item.id
                        armedDragId = nil
                        dragOffset = .zero
                        dragLocation = slotCenter(item.pos, metrics)
                        if !editing {
                            editing = true
                        }
                    }
                    guard dragItemId == item.id else {
                        return
                    }
                    updateDrag(value: drag, metrics: metrics)
                }
            }
            .onEnded { _ in
                if dragItemId == item.id {
                    finishDrag(metrics: metrics)
                }
                if armedDragId == item.id {
                    armedDragId = nil
                }
            }
    }

    private func updateDrag(value: DragGesture.Value, metrics: LCGridMetrics) {
        if !dragOffsetCaptured {
            // preserve where on the icon the finger actually grabbed it
            let center = slotCenter(dragOriginSlot, metrics)
            dragOffset = CGSize(width: value.startLocation.x - center.x, height: value.startLocation.y - center.y)
            dragOffsetCaptured = true
        }
        dragLocation = value.location
        let iconCenter = CGPoint(x: value.location.x - dragOffset.width, y: value.location.y - dragOffset.height)
        dragHoverSlot = slotAt(center: iconCenter, page: currentPage, metrics: metrics)
        updateEdgeFlip(value: value, iconCenter: iconCenter, metrics: metrics)
    }

    private func updateEdgeFlip(value: DragGesture.Value, iconCenter: CGPoint, metrics: LCGridMetrics) {
        let dir: Int
        if value.location.x < 46 {
            dir = -1
        } else if value.location.x > metrics.width - 46 {
            dir = 1
        } else {
            dir = 0
        }
        let targetPage = currentPage + dir
        guard dir != 0 && targetPage >= 0 && targetPage < pageCount(metrics: metrics) else {
            edgeFlipTask?.cancel()
            edgeFlipTask = nil
            edgeFlipDir = 0
            return
        }
        if edgeFlipDir == dir && edgeFlipTask != nil {
            return // already counting down toward this edge
        }
        edgeFlipTask?.cancel()
        edgeFlipDir = dir
        edgeFlipTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard !Task.isCancelled else {
                return
            }
            withAnimation(.easeInOut(duration: 0.28)) {
                currentPage = targetPage
            }
            dragHoverSlot = slotAt(center: iconCenter, page: currentPage, metrics: metrics)
            edgeFlipTask = nil
        }
    }

    private func finishDrag(metrics: LCGridMetrics) {
        edgeFlipTask?.cancel()
        edgeFlipTask = nil
        edgeFlipDir = 0
        let target = dragHoverSlot ?? dragOriginSlot
        commitDrag(targetSlot: target)
        let center = slotCenter(target, metrics)
        withAnimation(.easeOut(duration: 0.16)) {
            dragLocation = CGPoint(x: center.x + dragOffset.width, y: center.y + dragOffset.height)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.17) {
            dragItemId = nil
            dragHoverSlot = nil
            dragOffsetCaptured = false
        }
    }

    private func commitDrag(targetSlot: Int) {
        guard let dragItemId = dragItemId,
              let dragIdx = arrangedItems.firstIndex(where: { $0.id == dragItemId }) else {
            return
        }
        if targetSlot != dragOriginSlot {
            if let targetIdx = arrangedItems.firstIndex(where: { $0.pos == targetSlot }) {
                arrangedItems[targetIdx].pos = dragOriginSlot
            }
            arrangedItems[dragIdx].pos = targetSlot
            arrangedItems.sort { $0.pos < $1.pos }
        }
        savePositions()
    }

    // MARK: arrangement storage
    private func appItemId(_ app: LCAppModel) -> String {
        return "app:" + (app.appInfo.relativeBundlePath ?? app.bundleIdentifier)
    }

    private func loadPositions() -> [String: Int] {
        if let dict = LCUtils.appGroupUserDefault.dictionary(forKey: "LCDesktopPositions") {
            var out: [String: Int] = [:]
            for (key, value) in dict {
                if let number = value as? NSNumber {
                    out[key] = number.intValue
                }
            }
            return out
        }
        // migrate the v5 ordered list: position = index
        let order = LCUtils.appGroupUserDefault.stringArray(forKey: "LCDesktopOrder") ?? []
        var out: [String: Int] = [:]
        for (index, id) in order.enumerated() {
            out[id] = index
        }
        return out
    }

    private func refreshArrangement() {
        var all: [LCDesktopItem] = []
        for app in sharedAppSortManager.sortedApps {
            all.append(LCDesktopItem(id: appItemId(app), kind: .app, app: app))
        }
        all.append(LCDesktopItem(id: "sys.install", kind: .install, app: nil))
        if sharedModel.multiLCStatus != 2 {
            all.append(LCDesktopItem(id: "sys.tweaks", kind: .tweaks, app: nil))
        }
        all.append(LCDesktopItem(id: "sys.settings", kind: .settings, app: nil))

        let positions = loadPositions()
        var seen = Set<Int>()
        var nextFree = (positions.values.max() ?? -1) + 1
        var result: [LCDesktopItem] = []
        for var item in all {
            if let stored = positions[item.id], !seen.contains(stored) {
                item.pos = stored
            } else {
                while seen.contains(nextFree) {
                    nextFree += 1
                }
                item.pos = nextFree
            }
            seen.insert(item.pos)
            result.append(item)
        }
        arrangedItems = result.sorted { $0.pos < $1.pos }
    }

    private func savePositions() {
        var dict: [String: Int] = [:]
        for item in arrangedItems {
            dict[item.id] = item.pos
        }
        LCUtils.appGroupUserDefault.set(dict, forKey: "LCDesktopPositions")
    }

    private func moveItem(_ item: LCDesktopItem, toPage page: Int, capacity: Int) {
        let start = page * capacity
        let occupied = Set(arrangedItems.map { $0.pos })
        var target = start
        while occupied.contains(target) {
            target += 1
        }
        if let idx = arrangedItems.firstIndex(where: { $0.id == item.id }) {
            arrangedItems[idx].pos = target
            arrangedItems.sort { $0.pos < $1.pos }
            savePositions()
            currentPage = target / capacity
        }
    }

    // MARK: cell content
    @ViewBuilder
    private func cellContent(_ item: LCDesktopItem, capacity: Int) -> some View {
        switch item.kind {
        case .app:
            if let app = item.app {
                appCellContent(app)
                    .contentShape(Rectangle())
                    .apply { view in
                        if editing {
                            view
                        } else {
                            view.onTapGesture {
                                Task { await launch(app) }
                            }
                            
                        }
                    }
            }
        case .install:
            systemCellContent(
                title: "lc.home.install".loc,
                colors: [Color(red: 0.10, green: 0.45, blue: 0.96), Color(red: 0.16, green: 0.72, blue: 0.96)],
                systemImage: "plus"
            )
            .contentShape(Rectangle())
            .apply { view in
                if editing {
                    view
                } else {
                    view.onTapGesture {
                        sharedModel.selectedTab = .apps
                    }
                    
                }
            }
        case .tweaks:
            systemCellContent(
                title: "lc.tabView.tweaks".loc,
                colors: [Color(red: 0.60, green: 0.34, blue: 0.96), Color(red: 0.92, green: 0.40, blue: 0.64)],
                systemImage: "puzzlepiece.extension.fill"
            )
            .contentShape(Rectangle())
            .apply { view in
                if editing {
                    view
                } else {
                    view.onTapGesture {
                        sharedModel.selectedTab = .tweaks
                    }
                    
                }
            }
        case .settings:
            systemCellContent(
                title: "lc.tabView.settings".loc,
                colors: [Color(red: 0.56, green: 0.57, blue: 0.61), Color(red: 0.34, green: 0.35, blue: 0.39)],
                systemImage: "gearshape.fill"
            )
            .contentShape(Rectangle())
            .apply { view in
                if editing {
                    view
                } else {
                    view.onTapGesture {
                        sharedModel.selectedTab = .settings
                    }
                    
                }
            }
        }
    }

    @ViewBuilder
    private func pageMoveMenuItems(_ item: LCDesktopItem, capacity: Int) -> some View {
        let itemPage = item.pos / capacity
        if itemPage > 0 {
            Button {
                moveItem(item, toPage: itemPage - 1, capacity: capacity)
            } label: {
                Label("lc.home.moveToPrevPage".loc, systemImage: "arrow.backward")
            }
        }
        Button {
            moveItem(item, toPage: itemPage + 1, capacity: capacity)
        } label: {
            Label("lc.home.moveToNextPage".loc, systemImage: "arrow.forward")
        }
    }

    private func appCellContent(_ app: LCAppModel) -> some View {
        VStack(spacing: 5) {
            IconImageView(icon: app.appInfo.iconIsDarkIcon(darkModeIcon) ?? UIImage())
                .frame(width: 62, height: 62)
            Text(app.displayName)
                .font(.system(size: 12))
                .foregroundColor(.white)
                .shadow(color: .black.opacity(0.5), radius: 2, x: 0, y: 1)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(height: 30, alignment: .top)
        }
        .frame(maxWidth: .infinity)
    }

    private func systemCellContent(title: String, colors: [Color], systemImage: String) -> some View {
        VStack(spacing: 5) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: systemImage)
                    .font(.system(size: 27, weight: .semibold))
                    .foregroundColor(.white)
            }
            .frame(width: 62, height: 62)
            Text(title)
                .font(.system(size: 12))
                .foregroundColor(.white)
                .shadow(color: .black.opacity(0.5), radius: 2, x: 0, y: 1)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(height: 30, alignment: .top)
        }
        .frame(maxWidth: .infinity)
    }

    private func launch(_ app: LCAppModel, multitask: Bool? = nil) async {
        if app.appInfo.isLocked && !sharedModel.isHiddenAppUnlocked {
            do {
                if !(try await LCUtils.authenticateUser()) {
                    return
                }
            } catch {
                errorInfo = error.localizedDescription
                errorShow = true
                return
            }
        }
        do {
            try await app.runApp(multitask: multitask)
        } catch {
            errorInfo = error.localizedDescription
            errorShow = true
        }
    }

    private func openDataFolder(_ app: LCAppModel) {
        guard let folderName = app.uiSelectedContainer?.folderName,
              let url = URL(string: "shareddocuments://\(LCPath.dataPath.path)/\(folderName)") else {
            return
        }
        UIApplication.shared.open(url)
    }

    private func uninstall(_ app: LCAppModel) async {
        pendingUninstall = app
        guard await uninstallConfirm.open() == true else {
            pendingUninstall = nil
            return
        }
        var shouldRemoveAppFolders = false
        let containers = app.appInfo.containers
        if !containers.isEmpty {
            shouldRemoveAppFolders = await deleteDataConfirm.open() == true
        }
        do {
            guard let bundlePath = app.appInfo.bundlePath() else {
                throw CocoaError(.fileNoSuchFile)
            }
            let fileManager = FileManager.default
            try fileManager.removeItem(atPath: bundlePath)
            sharedModel.apps.removeAll { $0 == app }
            sharedModel.hiddenApps.removeAll { $0 == app }
            if shouldRemoveAppFolders {
                for container in containers {
                    let dataUUID = container.folderName
                    try fileManager.removeItem(at: LCPath.dataPath.appendingPathComponent(dataUUID))
                    LCUtils.removeAppKeychain(dataUUID: dataUUID)
                    sharedModel.appDataFolderNames.removeAll { $0 == dataUUID }
                }
            }
        } catch {
            errorInfo = error.localizedDescription
            errorShow = true
        }
        pendingUninstall = nil
    }

    // MARK: LCAppModelDelegate
    func closeNavigationView() {
        selectedApp = nil
    }

    func changeAppVisibility(app: LCAppModel) {
        DispatchQueue.main.async {
            if app.appInfo.isHidden {
                sharedModel.apps.removeAll { $0 == app }
                if !sharedModel.hiddenApps.contains(app) {
                    sharedModel.hiddenApps.append(app)
                }
                UserDefaults.lcShared().mutableArrayValue(forKey: "LCGuestURLSchemes")
                    .removeObjects(in: app.appInfo.urlSchemes() as! [Any])
            } else {
                sharedModel.hiddenApps.removeAll { $0 == app }
                if !sharedModel.apps.contains(app) {
                    sharedModel.apps.append(app)
                }
                UserDefaults.lcShared().mutableArrayValue(forKey: "LCGuestURLSchemes")
                    .addObjects(from: app.appInfo.urlSchemes() as! [Any])
            }
        }
    }

    func showRunWhenMultitaskAlert() async -> Bool? {
        return await runWhenMultitaskAlert.open()
    }

    func jitLaunch(appName: String, classicMode: UInt) async {
        await jitLaunch(withScript: "", appName: appName, classicMode: classicMode)
    }

    func jitLaunch(withScript script: String, appName: String, classicMode: UInt) async {
        await MainActor.run {
            jitLog = ""
        }
        let enableJITTask = Task {
            let _ = await LCUtils.askForJIT(withScript: script, appName: appName, classicMode: classicMode) { newMsg in
                Task { await MainActor.run {
                    self.jitLog += "\(newMsg)\n"
                }}
            }
            guard let _ = JITEnablerType(rawValue: LCUtils.appGroupUserDefault.integer(forKey: "LCJITEnablerType")) else {
                return
            }
        }
        guard let result = await jitAlert.open(), result else {
            UserDefaults.standard.removeObject(forKey: "selected")
            enableJITTask.cancel()
            return
        }
        LCSharedUtils.launchToGuestApp(withClassicMode: classicMode)
    }

    func jitLaunch(withPID pid: Int, withScript script: String? = nil, appName: String) async {
        await MainActor.run {
            let encodedData = script?.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)
            if let jitEnabler = JITEnablerType(rawValue: LCUtils.appGroupUserDefault.integer(forKey: "LCJITEnablerType")) {
                if jitEnabler == .StosDebug || jitEnabler == .StosDebugLC {
                    let encoded = encodedData.map { "&script=\($0)" } ?? ""
                    if jitEnabler == .StosDebugLC {
                        if sharedModel.apps.contains(where: { app in
                            return app.appInfo.urlSchemes().contains("stosdebug") &&
                            (sharedModel.multiLCStatus != 2 || app.appInfo.isShared)
                        }) {
                            if let url = URL(string: "stosdebug://enableJIT?bundleId=\(Bundle.main.bundleIdentifier!)&appName=\(appName)&pid=\(pid)&relaunchApp=false& forcePID=true\(encoded)") {
                                // hand off to the app list page, which owns the web-view flow
                                UserDefaults.standard.set(url.absoluteString, forKey: "webPageToOpen")
                                sharedModel.selectedTab = .apps
                            }
                        } else {
                            errorInfo = "StosDebug is not found. Please install it first and switch it to shared app."
                            errorShow = true
                            return
                        }
                    } else {
                        if let url = URL(string: "stosdebug://enableJIT?bundleId=\(Bundle.main.bundleIdentifier!)&appName=\(appName)&pid=\(pid)&forcePID=true\(encoded)") {
                            UIApplication.shared.open(url)
                        }
                    }
                    return
                }

                let encoded = encodedData.map { "&script-data=\($0)" } ?? ""
                if let url = URL(string: "stikjit://enable-jit?bundle-id=\(Bundle.main.bundleIdentifier!)&pid=\(pid)\(encoded)") {
                    if jitEnabler == .StikJITLC {
                        if sharedModel.apps.contains(where: { app in
                            return app.appInfo.urlSchemes().contains("stikjit") &&
                            (sharedModel.multiLCStatus != 2 || app.appInfo.isShared)
                        }) {
                            UserDefaults.standard.set(url.absoluteString, forKey: "webPageToOpen")
                            sharedModel.selectedTab = .apps
                        } else {
                            errorInfo = "StikDebug is not found. Please install it first and switch it to shared app."
                            errorShow = true
                            return
                        }
                    } else {
                        UIApplication.shared.open(url)
                    }
                }
            }
        }
    }

    var JITEnablingModal: some View {
        NavigationView {
            ScrollViewReader { proxy in
                ScrollView {
                    Text("lc.appBanner.waitForJitMsg".loc)
                        .padding(.vertical)
                        .id(0)
                    HStack {
                        Text(jitLog)
                            .font(.system(size: 12).monospaced())
                            .fixedSize(horizontal: false, vertical: false)
                            .textSelection(.enabled)
                        Spacer()
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal)
                .onAppear {
                    proxy.scrollTo(0)
                }
            }
            .navigationTitle("lc.appBanner.waitForJitTitle".loc)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("lc.common.cancel".loc, role: .cancel) {
                        jitAlert.close(result: false)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        jitAlert.close(result: true)
                    } label: {
                        Text("lc.appBanner.jitLaunchNow".loc)
                    }
                }
            }
        }
    }
}
