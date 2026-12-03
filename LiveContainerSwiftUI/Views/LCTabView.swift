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
    // duo v18: entry to the builtin SideStore, shown only when it exists
    case sideStore
    // duo v23: entry to the builtin StikDebug, shown only when it exists
    case stikDebug
    // duo v17: placeholder cell shown while a desktop install runs
    case installing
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
    @EnvironmentObject var downloadHelper: DownloadHelper
    @AppStorage("darkModeIcon", store: LCUtils.appGroupUserDefault) private var darkModeIcon = false

    // duo v17: desktop install state (names mirror LCAppListView's installer)
    @State private var showInstallChoice = false
    @State private var choosingIPA = false
    @StateObject private var installUrlInput = InputHelper()
    @StateObject private var installReplaceAlert = AlertHelper<AppReplaceOption>()
    @State private var installOptions: [AppReplaceOption] = []
    @State private var installprogressVisible = false
    @State private var installProgressPercentage: Float = 0.0
    @State private var installObserver: NSKeyValueObservation?
    // share of the progress ring the download phase may fill (0 for local files)
    @State private var installProgressBase: Float = 0

    @State private var errorShow = false
    @State private var errorInfo = ""

    @State private var jitLog = ""
    @StateObject private var jitAlert = YesNoHelper()
    @StateObject private var runWhenMultitaskAlert = YesNoHelper()

    @StateObject private var uninstallConfirm = YesNoHelper()
    @StateObject private var deleteDataConfirm = YesNoHelper()
    @State private var pendingUninstall: LCAppModel?

    @State private var selectedApp: LCAppModel?
    // duo v22: app whose game settings (file tools) sheet is open
    @State private var gameSettingsApp: LCAppModel?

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
                let pageCount = max(1, ((displayItems.map { $0.pos }.max() ?? 0) / metrics.capacity) + 1)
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
                dragHoverSlot = nil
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
        // duo v17: desktop install flow (choice sheet -> file picker / URL input -> install)
        .confirmationDialog("lc.home.install".loc, isPresented: $showInstallChoice, titleVisibility: .visible) {
            Button("lc.appList.installFromIpa".loc) {
                choosingIPA = true
            }
            Button("lc.appList.installFromUrl".loc) {
                installProgressBase = 0.6
                Task { await startInstallFromUrl() }
            }
            Button("lc.common.cancel".loc, role: .cancel) {}
        }
        .betterFileImporter(isPresented: $choosingIPA, types: [.ipa, .tipa], multiple: false, callback: { fileUrls in
            installProgressBase = 0
            Task { await startInstallApp(fileUrls[0]) }
        }, onDismiss: {
            choosingIPA = false
        })
        .textFieldAlert(
            isPresented: $installUrlInput.show,
            title: "lc.appList.installUrlInputTip".loc,
            text: $installUrlInput.initVal,
            placeholder: "https://",
            action: { newText in
                installUrlInput.close(result: newText)
            },
            actionCancel: { _ in
                installUrlInput.close(result: nil)
            }
        )
        .alert("lc.appList.installation".loc, isPresented: $installReplaceAlert.show) {
            ForEach(installOptions, id: \.self) { installOption in
                Button(role: installOption.isReplace ? .destructive : nil, action: {
                    installReplaceAlert.close(result: installOption)
                }, label: {
                    Text(installOption.isReplace ? installOption.nameOfFolderToInstall : "lc.appList.installAsNew".loc)
                })
            }
            Button(role: .cancel, action: {
                installReplaceAlert.close(result: nil)
            }, label: {
                Text("lc.appList.abortInstallation".loc)
            })
        } message: {
            Text("lc.appList.installReplaceTip".loc)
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
        // duo mod: item-driven sheet - the isPresented+if-let form could
        // present before selectedApp landed, giving a blank sheet on
        // first open after launch (only a background cycle repaired it)
        .sheet(item: $selectedApp) { app in
            NavigationView {
                LCAppSettingsView(model: app)
            }
            .navigationViewStyle(StackNavigationViewStyle())
        }
        // duo v22: game settings sheet, same presentation as app settings
        .sheet(item: $gameSettingsApp) { app in
            NavigationView {
                LCGameSettingsView(model: app)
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
        return max(1, ((displayItems.map { $0.pos }.max() ?? 0) / metrics.capacity) + 1)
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
        let pageItems = displayItems.filter { $0.pos / metrics.capacity == page }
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
            .apply { view in
                if editing {
                    view.highPriorityGesture(dragGesture(for: item, metrics: metrics))
                } else {
                    view
                }
            }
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
        case .installing:
            installingCellContent()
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
        case .sideStore:
            sideStoreCellContent()
        case .stikDebug:
            stikDebugCellContent()
        }
    }

    // MARK: custom drag (edit mode)
    private func dragGesture(for item: LCDesktopItem, metrics: LCGridMetrics) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named("homeRoot"))
            .onChanged { value in
                if dragItemId == nil {
                    dragItemId = item.id
                    dragOriginSlot = item.pos
                    dragHoverSlot = item.pos
                    let center = slotCenter(item.pos, metrics)
                    dragOffset = CGSize(width: value.location.x - center.x, height: value.location.y - center.y)
                }
                guard dragItemId == item.id else {
                    return
                }
                dragLocation = value.location
                let iconCenter = CGPoint(x: value.location.x - dragOffset.width, y: value.location.y - dragOffset.height)
                dragHoverSlot = slotAt(center: iconCenter, page: currentPage, metrics: metrics)

                updateEdgeFlip(value: value, iconCenter: iconCenter, metrics: metrics)
            }
            .onEnded { _ in
                guard dragItemId == item.id else {
                    return
                }
                let target = dragHoverSlot ?? dragOriginSlot
                commitDrag(targetSlot: target)
                let center = slotCenter(target, metrics)
                withAnimation(.easeOut(duration: 0.16)) {
                    dragLocation = CGPoint(x: center.x + dragOffset.width, y: center.y + dragOffset.height)
                }
                edgeFlipTask?.cancel()
                edgeFlipTask = nil
                edgeFlipDir = 0
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.17) {
                    dragItemId = nil
                    dragHoverSlot = nil
                }
            }
    }

    // duo mod: edge page-flip on a timer - the old dwell logic accumulated
    // time inside DragGesture.onChanged, which stops firing while the
    // finger holds still, so holding at the edge never flipped the page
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

    // duo v17: while a desktop install runs, a placeholder item occupies the
    // slot the new app will land on (first slot after the current maximum,
    // exactly where refreshArrangement puts apps without a stored position)
    private var displayItems: [LCDesktopItem] {
        guard installprogressVisible else {
            return arrangedItems
        }
        let nextPos = (arrangedItems.map { $0.pos }.max() ?? -1) + 1
        return arrangedItems + [LCDesktopItem(id: "sys.installing", kind: .installing, app: nil, pos: nextPos)]
    }

    private var installDisplayProgress: Float {
        if downloadHelper.isDownloading {
            return downloadHelper.downloadProgress * installProgressBase
        }
        if installprogressVisible {
            return installProgressBase + installProgressPercentage * (1 - installProgressBase)
        }
        return 0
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
        if UserDefaults.sideStoreExist() {
            all.append(LCDesktopItem(id: "sys.sidestore", kind: .sideStore, app: nil))
        }
        if UserDefaults.stikDebugExist() {
            all.append(LCDesktopItem(id: "sys.stikdebug", kind: .stikDebug, app: nil))
        }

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
                            .contextMenu {
                                Button {
                                    editing = true
                                } label: {
                                    Label("lc.common.move".loc, systemImage: "hand.draw")
                                }
                                pageMoveMenuItems(item, capacity: capacity)
                                Button {
                                    Task { await launch(app) }
                                } label: {
                                    Label("lc.appBanner.run".loc, systemImage: "play.fill")
                                }
                                Button {
                                    Task { await launch(app, multitask: true) }
                                } label: {
                                    Label("lc.appBanner.multitask".loc, systemImage: "macwindow.badge.plus")
                                }
                                if app.uiContainers.count > 1 {
                                    Menu("Containers") {
                                        ForEach(app.uiContainers, id: \.folderName) { container in
                                            Button {
                                                app.uiSelectedContainer = container
                                            } label: {
                                                if container == app.uiSelectedContainer {
                                                    Label(container.name, systemImage: "checkmark")
                                                } else {
                                                    Text(container.name)
                                                }
                                            }
                                        }
                                    }
                                }
                                if !app.uiIsShared, app.uiSelectedContainer != nil {
                                    Button {
                                        openDataFolder(app)
                                    } label: {
                                        Label("lc.appBanner.openDataFolder".loc, systemImage: "folder")
                                    }
                                }
                                Button {
                                    selectedApp = app
                                } label: {
                                    Label("lc.tabView.settings".loc, systemImage: "gear")
                                }
                                // duo v22: game settings (data pack / saves / mods /
                                // cheats file tools), right below Settings
                                Button {
                                    gameSettingsApp = app
                                } label: {
                                    Label("lc.gameSettings.title".loc, systemImage: "gamecontroller")
                                }
                                if !app.uiIsShared {
                                    Button(role: .destructive) {
                                        Task { await uninstall(app) }
                                    } label: {
                                        Label("lc.appBanner.uninstall".loc, systemImage: "trash")
                                    }
                                }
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
                        // duo v17: install in place on the desktop, no jump to the list page
                        showInstallChoice = true
                    }
                    .contextMenu {
                        Button {
                            editing = true
                        } label: {
                            Label("lc.common.move".loc, systemImage: "hand.draw")
                        }
                        pageMoveMenuItems(item, capacity: capacity)
                    }
                }
            }
        case .installing:
            installingCellContent()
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
                    .contextMenu {
                        Button {
                            editing = true
                        } label: {
                            Label("lc.common.move".loc, systemImage: "hand.draw")
                        }
                        pageMoveMenuItems(item, capacity: capacity)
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
                    .contextMenu {
                        Button {
                            editing = true
                        } label: {
                            Label("lc.common.move".loc, systemImage: "hand.draw")
                        }
                        pageMoveMenuItems(item, capacity: capacity)
                    }
                }
            }
        case .sideStore:
            sideStoreCellContent()
            .contentShape(Rectangle())
            .apply { view in
                if editing {
                    view
                } else {
                    view.onTapGesture {
                        LCUtils.openSideStore(delegate: self)
                    }
                    .contextMenu {
                        Button {
                            editing = true
                        } label: {
                            Label("lc.common.move".loc, systemImage: "hand.draw")
                        }
                        pageMoveMenuItems(item, capacity: capacity)
                    }
                }
            }
        case .stikDebug:
            stikDebugCellContent()
            .contentShape(Rectangle())
            .apply { view in
                if editing {
                    view
                } else {
                    view.onTapGesture {
                        LCUtils.openStikDebug(delegate: self)
                    }
                    .contextMenu {
                        Button {
                            editing = true
                        } label: {
                            Label("lc.common.move".loc, systemImage: "hand.draw")
                        }
                        pageMoveMenuItems(item, capacity: capacity)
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

    // duo v18: desktop entry to the builtin SideStore, with its real app icon
    private func sideStoreCellContent() -> some View {
        VStack(spacing: 5) {
            IconImageView(icon: BuiltInSideStoreAppInfo.shared.iconIsDarkIcon(darkModeIcon) ?? UIImage())
                .frame(width: 62, height: 62)
            Text("lc.home.sideStore".loc)
                .font(.system(size: 12))
                .foregroundColor(.white)
                .shadow(color: .black.opacity(0.5), radius: 2, x: 0, y: 1)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(height: 30, alignment: .top)
        }
        .frame(maxWidth: .infinity)
    }

    // duo v23: desktop entry to the builtin StikDebug, with its real app icon
    private func stikDebugCellContent() -> some View {
        VStack(spacing: 5) {
            IconImageView(icon: BuiltInStikDebugAppInfo.shared.iconIsDarkIcon(darkModeIcon) ?? UIImage())
                .frame(width: 62, height: 62)
            Text("lc.home.stikDebug".loc)
                .font(.system(size: 12))
                .foregroundColor(.white)
                .shadow(color: .black.opacity(0.5), radius: 2, x: 0, y: 1)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(height: 30, alignment: .top)
        }
        .frame(maxWidth: .infinity)
    }

    // duo v17: iOS-style installing placeholder (dimmed icon + circular progress ring)
    private func installingCellContent() -> some View {
        let progress = installDisplayProgress
        return VStack(spacing: 5) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.gray.opacity(0.5))
                Circle()
                    .stroke(Color.white.opacity(0.35), lineWidth: 4)
                    .frame(width: 38, height: 38)
                Circle()
                    .trim(from: 0, to: CGFloat(max(0, min(progress, 1))))
                    .stroke(Color.white, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .frame(width: 38, height: 38)
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 62, height: 62)
            Text("lc.home.installing".loc)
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
            let jitAttached = await LCUtils.askForJIT(withScript: script, appName: appName, classicMode: classicMode) { newMsg in
                Task { await MainActor.run {
                    self.jitLog += "\(newMsg)\n"
                }}
            }
            guard let enabler = JITEnablerType(rawValue: LCUtils.appGroupUserDefault.integer(forKey: "LCJITEnablerType")) else {
                return
            }
            // duo v24: the built-in headless attach finished in the
            // background and this process is now debugged -- proceed to
            // the guest without waiting for a manual tap. If the close
            // lands before the modal's continuation is stored it is
            // lost, and the modal simply stays up for a manual tap.
            if jitAttached, enabler == .StikJIT || enabler == .StikJITLC,
               LCSharedUtils.lcStikJITHeadlessAvailable(),
               LCSharedUtils.lcIsProcessDebugged(getpid()) {
                try? await Task.sleep(nanoseconds: 600_000_000)
                if !Task.isCancelled {
                    await MainActor.run {
                        self.jitAlert.close(result: true)
                    }
                }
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

                // duo v24: built-in headless attach. The guest bootstrap
                // registered a Darwin poke observer; ask the guest to
                // attach to itself via the bundled StikJITHeadless
                // payload instead of handing a URL to StikDebug.
                if (jitEnabler == .StikJIT || jitEnabler == .StikJITLC), LCSharedUtils.lcStikJITHeadlessAvailable() {
                    LCSharedUtils.lcPokeJITAttach(forPID: Int32(pid), script: script)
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
                        } else if UserDefaults.stikDebugExist() {
                            // duo v23.2: the builtin StikDebug guest is not
                            // in the installed-guest registry scanned above;
                            // hand the request to the builtin guest, which
                            // receives the URL as its launch URL.
                            LCUtils.openStikDebug(delegate: self, urlStr: url.absoluteString)
                        } else {
                            errorInfo = "StikDebug is not found. Please install it first and switch it to shared app."
                            errorShow = true
                            return
                        }
                    } else if UserDefaults.stikDebugExist(), !UIApplication.shared.canOpenURL(URL(string: "stikjit://")!) {
                        // duo v23.2: no standalone StikDebug answers the
                        // stikjit scheme, so the system open would fail
                        // silently; hand the request to the builtin guest.
                        LCUtils.openStikDebug(delegate: self, urlStr: url.absoluteString)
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


// MARK: - duo v17: desktop install engine
// The very same install pipeline LCAppListView uses (decompress -> replace
// choice -> patch & sign -> append to SharedModel), hosted by the home view
// so installing no longer jumps to the list page. State names intentionally
// mirror LCAppListView's so the pipeline code is unchanged.
extension LCHomeView {

    func startInstallApp(_ fileUrl:URL) async {
        do {
            self.installprogressVisible = true
            try await installIpaFile(fileUrl)
            try FileManager.default.removeItem(at: fileUrl)
        } catch {
            errorInfo = error.localizedDescription
            errorShow = true
            self.installprogressVisible = false
        }
    }
    
    nonisolated func decompress(_ path: String, _ destination: String ,_ progress: Progress) async -> Int32 {
        extract(path, destination, progress)
    }
    
    func installIpaFile(_ url:URL) async throws {
        let fm = FileManager()
        
        let installProgress = Progress.discreteProgress(totalUnitCount: 100)
        self.installProgressPercentage = 0.0
        self.installObserver = installProgress.observe(\.fractionCompleted) { p, v in
            DispatchQueue.main.async {
                self.installProgressPercentage = Float(p.fractionCompleted)
            }
        }
        let decompressProgress = Progress.discreteProgress(totalUnitCount: 100)
        installProgress.addChild(decompressProgress, withPendingUnitCount: 80)
        let payloadPath = fm.temporaryDirectory.appendingPathComponent("Payload")
        if fm.fileExists(atPath: payloadPath.path) {
            try fm.removeItem(at: payloadPath)
        }
        
        // decompress
        guard await decompress(url.path, fm.temporaryDirectory.path, decompressProgress) == 0 else {
            throw "lc.appList.urlFileIsNotIpaError".loc
        }

        let payloadContents = try fm.contentsOfDirectory(atPath: payloadPath.path)
        var appBundleName : String? = nil
        for fileName in payloadContents {
            if fileName.hasSuffix(".app") {
                appBundleName = fileName
                break
            }
        }
        guard let appBundleName = appBundleName else {
            throw "lc.appList.bundleNotFondError".loc
        }

        let appFolderPath = payloadPath.appendingPathComponent(appBundleName)
        
        guard let newAppInfo = LCAppInfo(bundlePath: appFolderPath.path) else {
            throw "lc.appList.infoPlistCannotReadError".loc
        }

        var appRelativePath = "\(newAppInfo.bundleIdentifier()!.sanitizeNonACSII()).app"
        var outputFolder = LCPath.bundlePath.appendingPathComponent(appRelativePath)
        var appToReplace : LCAppModel? = nil
        // Folder exist! show alert for user to choose which bundle to replace
        var sameBundleIdApp = sharedModel.apps.filter { app in
            return app.appInfo.bundleIdentifier()! == newAppInfo.bundleIdentifier()
        }
        if sameBundleIdApp.count == 0 {
            sameBundleIdApp = sharedModel.hiddenApps.filter { app in
                return app.appInfo.bundleIdentifier()! == newAppInfo.bundleIdentifier()
            }
            
            // we found a hidden app, we need to authenticate before proceeding
            if sameBundleIdApp.count > 0 && !sharedModel.isHiddenAppUnlocked {
                do {
                    if !(try await LCUtils.authenticateUser()) {
                        self.installprogressVisible = false
                        return
                    }
                } catch {
                    errorInfo = error.localizedDescription
                    errorShow = true
                    self.installprogressVisible = false
                    return
                }
            }
            
        }
        
        if fm.fileExists(atPath: outputFolder.path) || sameBundleIdApp.count > 0 {
            appRelativePath = "\(newAppInfo.bundleIdentifier()!)_\(Int(CFAbsoluteTimeGetCurrent())).app"
            
            self.installOptions = [AppReplaceOption(isReplace: false, nameOfFolderToInstall: appRelativePath)]
            
            for app in sameBundleIdApp {
                self.installOptions.append(AppReplaceOption(isReplace: true, nameOfFolderToInstall: app.appInfo.relativeBundlePath, appToReplace: app))
            }

            guard let installOptionChosen = await installReplaceAlert.open() else {
                // user cancelled
                self.installprogressVisible = false
                try fm.removeItem(at: payloadPath)
                return
            }
            
            if let appToReplace = installOptionChosen.appToReplace, appToReplace.uiIsShared {
                outputFolder = LCPath.lcGroupBundlePath.appendingPathComponent(installOptionChosen.nameOfFolderToInstall)
            } else {
                outputFolder = LCPath.bundlePath.appendingPathComponent(installOptionChosen.nameOfFolderToInstall)
            }
            appRelativePath = installOptionChosen.nameOfFolderToInstall
            appToReplace = installOptionChosen.appToReplace
            if installOptionChosen.isReplace {
                try fm.removeItem(at: outputFolder)
            }
        }
        // Move it!
        try fm.moveItem(at: appFolderPath, to: outputFolder)
        let finalNewApp = LCAppInfo(bundlePath: outputFolder.path)
        finalNewApp?.relativeBundlePath = appRelativePath
        
        guard let finalNewApp else {
            errorInfo = "lc.appList.appInfoInitError".loc
            errorShow = true
            return
        }
        
        // patch and sign it
        var signError : String? = nil
        var signSuccess = false
        await withUnsafeContinuation({ c in
            if appToReplace?.uiDontSign ?? false || LCUtils.appGroupUserDefault.bool(forKey: "LCDontSignApp") {
                finalNewApp.dontSign = true
            }
            finalNewApp.patchExecAndSignIfNeed(completionHandler: { success, error in
                signError = error
                signSuccess = success
                c.resume()
            }, progressHandler: { signProgress in
                installProgress.addChild(signProgress!, withPendingUnitCount: 20)
            }, forceSign: false)
        })
        
        // we leave it unsigned even if signing failed
        if let signError {
            if signSuccess {
                errorInfo = "\("lc.appList.signSuccessWithError".loc)\n\n\(signError)"
            } else {
                errorInfo = signError.loc
            }
            errorShow = true
        }
        
        if let appToReplace {
            LCAppModel.copy(fromApp: appToReplace, toAppInfo: finalNewApp)
        } else {
            // enable SDK version spoof by defalut
            finalNewApp.spoofSDKVersion = true
        }
        finalNewApp.installationDate = Date.now
        
        DispatchQueue.main.async {
            if let appToReplace {
                let newAppModel = LCAppModel(appInfo: finalNewApp, delegate: self)
                
                if appToReplace.uiIsHidden {
                    sharedModel.hiddenApps.removeAll { $0 == appToReplace }
                    sharedModel.hiddenApps.append(newAppModel)
                } else {
                    sharedModel.apps.removeAll { $0 == appToReplace }
                    sharedModel.apps.append(newAppModel)
                }

            } else {
                let newAppModel = LCAppModel(appInfo: finalNewApp, delegate: self)
                sharedModel.apps.append(newAppModel)
                
                // add url schemes
                if let urlSchemes = finalNewApp.urlSchemes(), urlSchemes.count > 0 {
                    UserDefaults.lcShared().mutableArrayValue(forKey: "LCGuestURLSchemes")
                        .addObjects(from: urlSchemes as! [Any])
                }
            }

            self.installprogressVisible = false
        }
    }
    
    func startInstallFromUrl() async {
        guard let installUrlStr = await installUrlInput.open(), installUrlStr.count > 0 else {
            return
        }
        if let url = URL(string:installUrlStr), url.scheme?.lowercased() == "itms-services" {
            await installFromPlist(urlStr: installUrlStr)
            return
        }
        await installFromUrl(urlStr: installUrlStr)
    }
    
    func installFromPlist(urlStr: String) async {
        if self.installprogressVisible {
            return
        }
        
        if sharedModel.multiLCStatus == 2 {
            errorInfo = "lc.appList.manageInPrimaryTip".loc
            errorShow = true
            return
        }
        
        var plistUrlStr = urlStr.trimmingCharacters(in: .whitespacesAndNewlines)
        
        if plistUrlStr.lowercased().hasPrefix("itms-services://") {
            if let urlComponents = URLComponents(string: plistUrlStr),
               let queryItems = urlComponents.queryItems,
               let urlParam = queryItems.first(where: { $0.name == "url" })?.value {
                plistUrlStr = urlParam
            } else {
                errorInfo = "lc.appList.plistInvalidError".loc
                errorShow = true
                return
            }
        }
        
        guard let plistUrl = URL(string: plistUrlStr) else {
            errorInfo = "lc.appList.urlInvalidError".loc
            errorShow = true
            return
        }
        
        do {
            let (data, _) = try await URLSession.shared.data(from: plistUrl)
            
            guard let plist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
                  let items = plist["items"] as? [[String: Any]],
                  let firstItem = items.first,
                  let assets = firstItem["assets"] as? [[String: Any]] else {
                errorInfo = "lc.appList.plistParseError".loc
                errorShow = true
                return
            }
            
            var ipaUrlStr: String?
            for asset in assets {
                if let kind = asset["kind"] as? String, kind == "software-package",
                   let url = asset["url"] as? String {
                    ipaUrlStr = url
                    break
                }
            }
            
            guard let ipaUrlStr else {
                errorInfo = "lc.appList.plistNoIpaError".loc
                errorShow = true
                return
            }
            
            await installFromUrl(urlStr: ipaUrlStr)
            
        } catch {
            errorInfo = error.localizedDescription
            errorShow = true
        }
    }
    
    func installFromUrl(urlStr: String) async {
        // ignore any install request if we are installing another app
        if self.installprogressVisible {
            return
        }
        
        if sharedModel.multiLCStatus == 2 {
            errorInfo = "lc.appList.manageInPrimaryTip".loc
            errorShow = true
            return
        }
        
        guard var installUrl = URL(string: urlStr) else {
            errorInfo = "lc.appList.urlInvalidError".loc
            errorShow = true
            return
        }
        
        self.installprogressVisible = true
        defer {
            self.installprogressVisible = false
        }
        
        if installUrl.isFileURL {
            // install from local, we directly call local install method
            let fileExtension = installUrl.pathExtension.lowercased()
            if fileExtension != "ipa" && fileExtension != "tipa" {
                errorInfo = "lc.appList.urlFileIsNotIpaError".loc
                errorShow = true
                return
            }
            
            let fm = FileManager.default
            var didStartAccessing = false
            if !fm.isReadableFile(atPath: installUrl.path),
               let bookmarkData = LCUtils.appGroupUserDefault.data(forKey: "LCLaunchExtensionFileBookmark") {
                do {
                    var isStale = false
                    let resolvedURL = try URL(
                        resolvingBookmarkData: bookmarkData,
                        options: URL.BookmarkResolutionOptions(rawValue: 1 << 10),
                        relativeTo: nil,
                        bookmarkDataIsStale: &isStale
                    )
                    installUrl = resolvedURL
                    didStartAccessing = resolvedURL.startAccessingSecurityScopedResource()
                } catch {
                    errorInfo =  "Failed to resolve shared IPA bookmark: \(error.localizedDescription)"
                    errorShow = true
                    return
                }
            }

            if !fm.isReadableFile(atPath: installUrl.path) && !didStartAccessing {
                didStartAccessing = installUrl.startAccessingSecurityScopedResource()
            }

            if !fm.isReadableFile(atPath: installUrl.path) && !didStartAccessing {
                errorInfo = "lc.appList.ipaAccessError".loc
                errorShow = true
                return
            }
            
            defer {
                if didStartAccessing {
                    installUrl.stopAccessingSecurityScopedResource()
                }
            }
            
            do {
                try await installIpaFile(installUrl)
            } catch {
                errorInfo = error.localizedDescription
                errorShow = true
            }
            
            do {
                // delete ipa if it's in inbox
                var shouldDelete = false
                if let documentsDirectory = fm.urls(for: .documentDirectory, in: .userDomainMask).first {
                    let inboxURL = documentsDirectory.appendingPathComponent("Inbox")
                    shouldDelete = installUrl.deletingLastPathComponent().standardizedFileURL == inboxURL.standardizedFileURL
                }
                if shouldDelete {
                    try fm.removeItem(at: installUrl)
                }
            } catch {
                errorInfo = error.localizedDescription
                errorShow = true
            }
            return
        }
        
        do {
            let fileManager = FileManager.default
            let destinationURL = fileManager.temporaryDirectory.appendingPathComponent(installUrl.lastPathComponent)
            if fileManager.fileExists(atPath: destinationURL.path) {
                try fileManager.removeItem(at: destinationURL)
            }
            
            try await downloadHelper.download(url: installUrl, to: destinationURL)
            if downloadHelper.cancelled {
                return
            }
            try await installIpaFile(destinationURL)
            try fileManager.removeItem(at: destinationURL)
        } catch {
            errorInfo = error.localizedDescription
            errorShow = true
        }
        
    }
    
}
