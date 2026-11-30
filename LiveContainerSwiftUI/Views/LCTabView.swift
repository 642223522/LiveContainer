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

// MARK: - Duo launcher home (desktop-style, paged slot grid, no tab bar)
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

private struct LCDesktopSlotDropDelegate: DropDelegate {
    let slot: Int
    @Binding var items: [LCDesktopItem]
    @Binding var draggingId: String?
    let onDropFinished: () -> Void

    func dropEntered(info: DropInfo) {
        guard let draggingId = draggingId,
              let fromIdx = items.firstIndex(where: { $0.id == draggingId }) else {
            return
        }
        if items[fromIdx].pos == slot {
            return
        }
        withAnimation(.easeInOut(duration: 0.2)) {
            if let targetIdx = items.firstIndex(where: { $0.pos == slot }) {
                items[targetIdx].pos = items[fromIdx].pos
            }
            items[fromIdx].pos = slot
            items.sort { $0.pos < $1.pos }
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        return DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        draggingId = nil
        onDropFinished()
        return true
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
    @State private var appSettingsShow = false

    // desktop slot arrangement (fixed slots, gaps allowed, paged horizontally)
    @State private var arrangedItems: [LCDesktopItem] = []
    @State private var currentPage = 0
    @State private var editing = false
    @State private var jiggleOn = false
    @State private var draggingId: String?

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
                let capacity = cols * rows
                let pageCount = max(1, ((arrangedItems.map { $0.pos }.max() ?? 0) / capacity) + 1)
                TabView(selection: $currentPage) {
                    ForEach(0..<pageCount, id: \.self) { page in
                        pageView(page: page, cols: cols, capacity: capacity)
                            .tag(page)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .automatic))
                .indexViewStyle(.page(backgroundDisplayMode: .never))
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
        .sheet(isPresented: $appSettingsShow) {
            if let selectedApp {
                NavigationView {
                    LCAppSettingsView(model: selectedApp)
                }
                .navigationViewStyle(StackNavigationViewStyle())
            }
        }
    }

    // MARK: pages and slots
    private func pageView(page: Int, cols: Int, capacity: Int) -> some View {
        let byPos = Dictionary(uniqueKeysWithValues: arrangedItems.map { ($0.pos, $0) })
        let start = page * capacity
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16), count: cols), spacing: 24) {
            ForEach(start..<(start + capacity), id: \.self) { slot in
                if let item = byPos[slot] {
                    desktopCell(item, capacity: capacity)
                } else {
                    emptySlot(slot)
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, 30)
        .padding(.bottom, 36)
    }

    private func emptySlot(_ slot: Int) -> some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(Color.white.opacity(editing ? 0.07 : 0))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.white.opacity(editing ? 0.25 : 0), lineWidth: 1)
            )
            .frame(height: 97)
            .onDrop(of: [.text], delegate: LCDesktopSlotDropDelegate(slot: slot, items: $arrangedItems, draggingId: $draggingId, onDropFinished: {
                savePositions()
            }))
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

    // MARK: cells
    private func desktopCell(_ item: LCDesktopItem, capacity: Int) -> some View {
        cellContent(item, capacity: capacity)
            .rotationEffect(.degrees(editing ? (jiggleOn ? -1.4 : 1.4) : 0))
            .animation(editing ? .easeInOut(duration: 0.14).repeatForever(autoreverses: true) : .default, value: jiggleOn)
            .onDrag {
                draggingId = item.id
                return NSItemProvider(object: item.id as NSString)
            }
            .onDrop(of: [.text], delegate: LCDesktopSlotDropDelegate(slot: item.pos, items: $arrangedItems, draggingId: $draggingId, onDropFinished: {
                savePositions()
            }))
    }

    @ViewBuilder
    private func cellContent(_ item: LCDesktopItem, capacity: Int) -> some View {
        switch item.kind {
        case .app:
            if let app = item.app {
                appCellContent(app)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if !editing {
                            Task { await launch(app) }
                        }
                    }
                    .apply { view in
                        if editing {
                            view
                        } else {
                            view.contextMenu {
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
                                    Task { await launch(app, multitask: !app.shouldLaunchInMultitaskMode) }
                                } label: {
                                    Label(app.shouldLaunchInMultitaskMode ? "lc.appBanner.run".loc : "lc.appBanner.multitask".loc, systemImage: app.shouldLaunchInMultitaskMode ? "play.fill" : "macwindow.badge.plus")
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
                                    appSettingsShow = true
                                } label: {
                                    Label("lc.tabView.settings".loc, systemImage: "gear")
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
            .onTapGesture {
                if !editing {
                    sharedModel.selectedTab = .apps
                }
            }
            .apply { view in
                if editing {
                    view
                } else {
                    view.contextMenu {
                        Button {
                            editing = true
                        } label: {
                            Label("lc.common.move".loc, systemImage: "hand.draw")
                        }
                        pageMoveMenuItems(item, capacity: capacity)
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
            .onTapGesture {
                if !editing {
                    sharedModel.selectedTab = .tweaks
                }
            }
            .apply { view in
                if editing {
                    view
                } else {
                    view.contextMenu {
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
            .onTapGesture {
                if !editing {
                    sharedModel.selectedTab = .settings
                }
            }
            .apply { view in
                if editing {
                    view
                } else {
                    view.contextMenu {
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
        appSettingsShow = false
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
