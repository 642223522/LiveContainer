//
//  LCGameSettingsView.swift
//  LiveContainerSwiftUI
//
//  duo v22: per-app "game settings" page, opened from the desktop long-press
//  card (below Settings). The features mirror GC's LCGameSettingsView - data
//  pack, save data, mods and cheats file management - in LC's own UI style.
//  Everything here is file delivery into the app's selected data container:
//
//  Each game has a data root. For a standalone app the root is the
//  container's Documents folder; for a shared shell (S2Arm container, NX2
//  shell) each game lives under Documents/games/<game ID>/ and that folder
//  is the root. Inside a root the layout is the same on both engines:
//    romfs.img          the data pack (NX2)
//    save/              saves (NX2, DM_SAVE in EngineLaunchPlan.swift)
//    SaveData/          saves (S2Arm, ios/save_transfer.m; extra players in
//                       SaveData-<uid> folders next to it)
//    mods/<name>/       mods, RomFS overlay; a ".off-" name prefix disables
//                       (S2Arm ios/vpad_mods.m; NX2 skips dot-prefixed names)
//    cheats/<build ID>.txt + <build ID>.enabled
//                       Atmosphere cheat files and their on/off switches
//                       (NX2 CheatFiles.swift, S2Arm ios/game_options.m)
//  Changes take effect on the game's next launch.
//

import SwiftUI
import UniformTypeIdentifiers

// MARK: - shared small types

private struct LCGameRoot: Identifiable {
    // "" for the standalone Documents root, otherwise the game folder name
    let id: String
    let title: String
    let url: URL
    var cheatsURL: URL { url.appendingPathComponent("cheats") }
    var modsURL: URL { url.appendingPathComponent("mods") }
    var datapackURL: URL { url.appendingPathComponent("romfs.img") }
}

private enum LCSaveKind {
    case nx2, s2arm, none
}

private func lcIsHex16(_ s: String) -> Bool {
    s.count == 16 && s.allSatisfy { $0.isHexDigit }
}

// Folder-name cleanup in the spirit of S2Arm's safe_name (vpad_mods.m)
private func lcSafeModName(_ raw: String) -> String {
    var s = raw
    for bad in ["/", "\\", ":", "*", "?", "\"", "<", ">", "|"] {
        s = s.replacingOccurrences(of: bad, with: "_")
    }
    s = s.trimmingCharacters(in: CharacterSet(charactersIn: " ."))
    if s.count > 80 {
        s = String(s.prefix(80))
    }
    return s.isEmpty ? "mod" : s
}

private func lcFolderStats(_ url: URL) -> (files: Int, bytes: Int64) {
    var files = 0
    var bytes: Int64 = 0
    let fm = FileManager.default
    guard let e = fm.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey], options: []) else {
        return (0, 0)
    }
    for case let f as URL in e {
        let values = try? f.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        if values?.isRegularFile == true {
            files += 1
            bytes += Int64(values?.fileSize ?? 0)
        }
    }
    return (files, bytes)
}

// MARK: - cheat file parsing (Atmosphere format, the NX2 host contract)

struct LCCheatEntry: Identifiable {
    enum Kind {
        case cheat, master, label
    }
    var id: String { key }
    let name: String
    // the key written to the .enabled file: the name, " #n" for repeats
    let key: String
    let kind: Kind
    let broken: Bool
    let words: Int
    var switchable: Bool { kind == .cheat && !broken && words > 0 }
}

struct LCCheatFile: Identifiable {
    var id: String { buildID }
    let buildID: String
    let url: URL
    let entries: [LCCheatEntry]
    var playableCount: Int { entries.filter { $0.kind != .label }.count }
}

// Line-based parse of an Atmosphere cheat file: [Name] starts a cheat,
// {Name} a master entry, 8-hex-digit words are its code. An entry with no
// code words is a label; a code line mixing in other text marks its entry
// broken (the engines keep such entries off).
func lcParseCheatFile(url: URL) -> LCCheatFile? {
    guard let data = try? Data(contentsOf: url),
          let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .ascii) else {
        return nil
    }
    let fileName = url.lastPathComponent
    guard fileName.count >= 20, lcIsHex16(String(fileName.prefix(16))) else {
        return nil
    }
    let buildID = String(fileName.prefix(16)).uppercased()

    struct Raw {
        var name: String
        var master: Bool
        var words: Int = 0
        var prose: Bool = false
    }
    var raws: [Raw] = []
    for rawLine in text.components(separatedBy: .newlines) {
        let line = rawLine.trimmingCharacters(in: .whitespaces)
        if line.isEmpty {
            continue
        }
        if (line.hasPrefix("[") && line.contains("]")) || (line.hasPrefix("{") && line.contains("}")) {
            let master = line.hasPrefix("{")
            let closer: Character = master ? "}" : "]"
            guard let end = line.firstIndex(of: closer), end > line.index(after: line.startIndex) else {
                continue
            }
            let name = String(line[line.index(after: line.startIndex)..<end])
            raws.append(Raw(name: name, master: master))
            continue
        }
        guard !raws.isEmpty else {
            continue
        }
        let tokens = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
        var lineWords = 0
        var pure = !tokens.isEmpty
        for token in tokens {
            if token.allSatisfy({ $0.isHexDigit }) && token.count % 8 == 0 {
                lineWords += token.count / 8
            } else {
                pure = false
            }
        }
        if pure {
            raws[raws.count - 1].words += lineWords
        } else {
            raws[raws.count - 1].prose = true
        }
    }

    var nameCount: [String: Int] = [:]
    var entries: [LCCheatEntry] = []
    for raw in raws {
        let seen = nameCount[raw.name, default: 0]
        nameCount[raw.name] = seen + 1
        let key = seen == 0 ? raw.name : "\(raw.name) #\(seen + 1)"
        let kind: LCCheatEntry.Kind
        if raw.master {
            kind = .master
        } else if raw.words == 0 && !raw.prose {
            kind = .label
        } else {
            kind = .cheat
        }
        entries.append(LCCheatEntry(name: raw.name, key: key, kind: kind, broken: raw.prose, words: raw.words))
    }
    return LCCheatFile(buildID: buildID, url: url, entries: entries)
}

func lcReadEnabled(folder: URL, buildID: String) -> Set<String> {
    let url = folder.appendingPathComponent(buildID + ".enabled")
    guard let text = try? String(contentsOf: url, encoding: .utf8) else {
        return []
    }
    return Set(text.components(separatedBy: .newlines).filter { !$0.isEmpty })
}

func lcWriteEnabled(folder: URL, file: LCCheatFile, on: Set<String>) throws {
    let fm = FileManager.default
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    let text = file.entries.filter { $0.switchable && on.contains($0.key) }.map { $0.key + "\n" }.joined()
    try Data(text.utf8).write(to: folder.appendingPathComponent(file.buildID + ".enabled"), options: .atomic)
}

// MARK: - mods

private struct LCModItem: Identifiable {
    // the folder name on disk, including a ".off-" prefix when disabled
    var id: String { folderName }
    let folderName: String
    let displayName: String
    let isEnabled: Bool
    let isUsable: Bool
    let statsText: String
}

// MARK: - the page

struct LCGameSettingsView: View {
    private var appInfo: LCAppInfo
    @ObservedObject private var model: LCAppModel

    @State private var selectedGameID: String = ""
    @State private var datapackSize: Int64? = nil
    @State private var saveKind: LCSaveKind = .none
    @State private var saveStatsText: String = ""
    @State private var mods: [LCModItem] = []
    @State private var cheatFiles: [LCCheatFile] = []

    @State private var isWorking = false
    @State private var errorShow = false
    @State private var errorInfo = ""
    @State private var successShow = false
    @State private var successInfo = ""

    @State private var showDatapackPicker = false
    @State private var showSavePicker = false
    @State private var showModPicker = false
    @State private var showCheatPicker = false
    @State private var shareURL: URL? = nil
    @State private var showShare = false

    @StateObject private var saveImportConfirm = YesNoHelper()
    @StateObject private var cheatOverwriteConfirm = YesNoHelper()
    @StateObject private var modOverwriteConfirm = YesNoHelper()
    @StateObject private var cheatDeleteConfirm = YesNoHelper()
    @StateObject private var modDeleteConfirm = YesNoHelper()
    @StateObject private var resetConfirm = YesNoHelper()

    @State private var pendingCheatImports: [(url: URL, file: LCCheatFile)] = []
    @State private var pendingModImports: [(name: String, payload: URL)] = []
    @State private var pendingModNotes: [String] = []
    @State private var pendingDeleteCheat: LCCheatFile? = nil
    @State private var pendingDeleteMod: LCModItem? = nil

    init(model: LCAppModel) {
        self.appInfo = model.appInfo
        self._model = ObservedObject(wrappedValue: model)
    }

    private var container: LCContainer? {
        model.uiSelectedContainer
            ?? model.uiContainers.first { $0.folderName == model.uiDefaultDataFolder }
            ?? model.uiContainers.first
    }

    private var gameRoots: [LCGameRoot] {
        guard let container else {
            return []
        }
        let docs = container.containerURL.appendingPathComponent("Documents")
        let gamesDir = docs.appendingPathComponent("games")
        let fm = FileManager.default
        var ids: [String] = []
        if let entries = try? fm.contentsOfDirectory(atPath: gamesDir.path) {
            ids = entries.filter { name in
                var isDir: ObjCBool = false
                return !name.hasPrefix(".")
                    && fm.fileExists(atPath: gamesDir.appendingPathComponent(name).path, isDirectory: &isDir)
                    && isDir.boolValue
            }.sorted()
        }
        if ids.isEmpty {
            return [LCGameRoot(id: "", title: model.displayName, url: docs)]
        }
        return ids.map { LCGameRoot(id: $0, title: $0, url: gamesDir.appendingPathComponent($0)) }
    }

    private var root: LCGameRoot? {
        gameRoots.first { $0.id == selectedGameID } ?? gameRoots.first
    }

    var body: some View {
        Form {
            if container == nil {
                Section {
                    Text("lc.gameSettings.noContainerHint".loc)
                        .foregroundStyle(.gray)
                }
            } else if let root {
                Section {
                    HStack {
                        Text("lc.gameSettings.container".loc)
                        Spacer()
                        Text(container?.name ?? "")
                            .foregroundStyle(.gray)
                    }
                    if gameRoots.count > 1 {
                        Picker("lc.gameSettings.game".loc, selection: $selectedGameID) {
                            ForEach(gameRoots) { gameRoot in
                                Text(gameRoot.title).tag(gameRoot.id)
                            }
                        }
                        .onChange(of: selectedGameID) { _ in
                            refresh()
                        }
                    }
                } footer: {
                    Text("lc.gameSettings.appliesNextLaunch".loc)
                }

                datapackSection(root)
                saveSection(root)
                modsSection(root)
                cheatsSection(root)

                Section {
                    Button(role: .destructive) {
                        Task { await resetDefaults(root: root) }
                    } label: {
                        Text("lc.gameSettings.resetDefaults".loc)
                    }
                    .disabled(isWorking)
                } footer: {
                    Text("lc.gameSettings.resetDescription".loc)
                }
            }
        }
        .navigationTitle("lc.gameSettings.title".loc)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            refresh()
        }
        .alert("lc.common.error".loc, isPresented: $errorShow) {
        } message: {
            Text(errorInfo)
        }
        .alert("lc.common.success".loc, isPresented: $successShow) {
        } message: {
            Text(successInfo)
        }
        .alert("lc.save.import".loc, isPresented: $saveImportConfirm.show) {
            Button {
                saveImportConfirm.close(result: true)
            } label: {
                Text("lc.save.import".loc)
            }
            Button("lc.common.cancel".loc, role: .cancel) {
                saveImportConfirm.close(result: false)
            }
        } message: {
            Text("lc.save.importConfirmMessage".loc)
        }
        .alert("lc.cheats.importOverwriteTitle".loc, isPresented: $cheatOverwriteConfirm.show) {
            Button {
                cheatOverwriteConfirm.close(result: true)
            } label: {
                Text("lc.cheats.replace".loc)
            }
            Button("lc.common.cancel".loc, role: .cancel) {
                cheatOverwriteConfirm.close(result: false)
            }
        } message: {
            Text(cheatOverwriteMessage)
        }
        .alert("lc.mods.importOverwriteTitle".loc, isPresented: $modOverwriteConfirm.show) {
            Button {
                modOverwriteConfirm.close(result: true)
            } label: {
                Text("lc.mods.replace".loc)
            }
            Button("lc.common.cancel".loc, role: .cancel) {
                modOverwriteConfirm.close(result: false)
            }
        } message: {
            Text(modOverwriteMessage)
        }
        .alert("lc.cheats.deleteConfirmTitle".loc, isPresented: $cheatDeleteConfirm.show) {
            Button(role: .destructive) {
                cheatDeleteConfirm.close(result: true)
            } label: {
                Text("lc.common.delete".loc)
            }
            Button("lc.common.cancel".loc, role: .cancel) {
                cheatDeleteConfirm.close(result: false)
            }
        } message: {
            Text("lc.cheats.deleteConfirmMessage %@".localizeWithFormat(pendingDeleteCheat?.url.lastPathComponent ?? ""))
        }
        .alert("lc.mods.deleteConfirmTitle".loc, isPresented: $modDeleteConfirm.show) {
            Button(role: .destructive) {
                modDeleteConfirm.close(result: true)
            } label: {
                Text("lc.common.delete".loc)
            }
            Button("lc.common.cancel".loc, role: .cancel) {
                modDeleteConfirm.close(result: false)
            }
        } message: {
            Text("lc.mods.deleteConfirmMessage %@".localizeWithFormat(pendingDeleteMod?.displayName ?? ""))
        }
        .alert("lc.gameSettings.resetConfirmTitle".loc, isPresented: $resetConfirm.show) {
            Button(role: .destructive) {
                resetConfirm.close(result: true)
            } label: {
                Text("lc.gameSettings.restoreDefault".loc)
            }
            Button("lc.common.cancel".loc, role: .cancel) {
                resetConfirm.close(result: false)
            }
        } message: {
            Text("lc.gameSettings.resetDescription".loc)
        }
        .fileImporter(isPresented: $showDatapackPicker, allowedContentTypes: [.item, .folder], allowsMultipleSelection: false) { result in
            Task { await importDatapack(result: result) }
        }
        .fileImporter(isPresented: $showSavePicker, allowedContentTypes: [.folder], allowsMultipleSelection: false) { result in
            Task { await importSave(result: result) }
        }
        .fileImporter(isPresented: $showModPicker, allowedContentTypes: [.folder], allowsMultipleSelection: true) { result in
            Task { await importMods(result: result) }
        }
        .fileImporter(isPresented: $showCheatPicker, allowedContentTypes: [.text, .data], allowsMultipleSelection: true) { result in
            Task { await importCheats(result: result) }
        }
        .sheet(isPresented: $showShare) {
            if let shareURL {
                ActivityViewController(activityItems: [shareURL])
            }
        }
    }

    private var cheatOverwriteMessage: String {
        let names = pendingCheatImports
            .filter { pending in cheatFiles.contains { $0.buildID == pending.file.buildID } }
            .map { $0.url.lastPathComponent }
        return "lc.cheats.importOverwriteMessage %@".localizeWithFormat(names.joined(separator: ", "))
    }

    private var modOverwriteMessage: String {
        let names = pendingModImports
            .filter { pending in mods.contains { $0.displayName == pending.name } }
            .map { $0.name }
        return "lc.mods.importOverwriteMessage %@".localizeWithFormat(names.first ?? "")
    }

    // MARK: loading

    private func refresh() {
        guard let root else {
            datapackSize = nil
            saveKind = .none
            saveStatsText = ""
            mods = []
            cheatFiles = []
            return
        }
        let fm = FileManager.default
        if let attrs = try? fm.attributesOfItem(atPath: root.datapackURL.path),
           let size = attrs[.size] as? NSNumber {
            datapackSize = size.int64Value
        } else {
            datapackSize = nil
        }
        saveKind = detectSaveKind(root: root)
        let folders = saveFolders(root: root, kind: saveKind)
        if folders.isEmpty {
            saveStatsText = ""
        } else {
            var total: Int64 = 0
            for folder in folders {
                total += lcFolderStats(folder).bytes
            }
            saveStatsText = ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
        }
        mods = loadMods(root: root)
        cheatFiles = loadCheats(root: root)
    }

    // MARK: saves

    private func detectSaveKind(root: LCGameRoot) -> LCSaveKind {
        let fm = FileManager.default
        // save-identity.json is the S2Arm pack's marker for this game
        // (ios/save_transfer.m), so it decides even before a save exists
        if fm.fileExists(atPath: root.url.appendingPathComponent("save-identity.json").path) {
            return .s2arm
        }
        if fm.fileExists(atPath: root.url.appendingPathComponent("SaveData").path) {
            return .s2arm
        }
        if fm.fileExists(atPath: root.url.appendingPathComponent("save").path) {
            return .nx2
        }
        return .none
    }

    private func saveFolders(root: LCGameRoot, kind: LCSaveKind) -> [URL] {
        let fm = FileManager.default
        switch kind {
        case .nx2:
            let save = root.url.appendingPathComponent("save")
            return fm.fileExists(atPath: save.path) ? [save] : []
        case .s2arm:
            guard let entries = try? fm.contentsOfDirectory(atPath: root.url.path) else {
                return []
            }
            return entries
                .filter { $0 == "SaveData" || $0.hasPrefix("SaveData-") }
                .sorted()
                .map { root.url.appendingPathComponent($0) }
        case .none:
            return []
        }
    }

    @ViewBuilder
    private func saveSection(_ root: LCGameRoot) -> some View {
        Section {
            HStack {
                Text("lc.save.location".loc)
                Spacer()
                if saveKind == .none {
                    Text("lc.save.none".loc)
                        .foregroundStyle(.gray)
                } else {
                    Text(saveStatsText)
                        .foregroundStyle(.gray)
                }
            }
            Button {
                exportSave(root: root)
            } label: {
                Text("lc.save.export".loc)
            }
            .disabled(isWorking || saveKind == .none)
            Button {
                showSavePicker = true
            } label: {
                Text("lc.save.import".loc)
            }
            .disabled(isWorking)
            if isWorking {
                HStack {
                    ProgressView()
                    Text("lc.save.working".loc)
                        .foregroundStyle(.gray)
                }
            }
        } header: {
            Text("lc.save.section".loc)
        } footer: {
            Text("lc.save.note".loc)
        }
    }

    private func exportSave(root: LCGameRoot) {
        let folders = saveFolders(root: root, kind: saveKind)
        guard !folders.isEmpty else {
            return
        }
        isWorking = true
        Task {
            let stage = FileManager.default.temporaryDirectory
                .appendingPathComponent("\(model.displayName) \("lc.save.section".loc) \(timestamp())", isDirectory: true)
            let result: Result<URL, Error> = await Task.detached(priority: .userInitiated) {
                let fm = FileManager.default
                do {
                    try fm.createDirectory(at: stage, withIntermediateDirectories: true)
                    for folder in folders {
                        try fm.copyItem(at: folder, to: stage.appendingPathComponent(folder.lastPathComponent))
                    }
                    return .success(stage)
                } catch {
                    return .failure(error)
                }
            }.value
            isWorking = false
            switch result {
            case .success(let url):
                shareURL = url
                showShare = true
            case .failure(let error):
                errorInfo = "lc.save.failed %@".localizeWithFormat(error.localizedDescription)
                errorShow = true
            }
        }
    }

    private func importSave(result: Result<[URL], any Error>) async {
        guard let root else {
            return
        }
        let picked: URL
        do {
            guard let url = try result.get().first else {
                return
            }
            picked = url
        } catch {
            errorInfo = error.localizedDescription
            errorShow = true
            return
        }
        let scoped = picked.startAccessingSecurityScopedResource()
        defer {
            if scoped {
                picked.stopAccessingSecurityScopedResource()
            }
        }

        // work out the plan before asking: what would land where
        let fm = FileManager.default
        var kind = saveKind
        if kind == .none {
            if fm.fileExists(atPath: picked.appendingPathComponent("SaveData").path) || picked.lastPathComponent.hasPrefix("SaveData") {
                kind = .s2arm
            } else if fm.fileExists(atPath: picked.appendingPathComponent("save").path) || picked.lastPathComponent == "save" {
                kind = .nx2
            } else if !((try? fm.contentsOfDirectory(atPath: picked.path)) ?? []).isEmpty {
                kind = .nx2
            }
        }
        // sources: the folders that will be copied into the root
        var sources: [(src: URL, destName: String)] = []
        switch kind {
        case .s2arm:
            let children = ((try? fm.contentsOfDirectory(atPath: picked.path)) ?? [])
                .filter { $0 == "SaveData" || $0.hasPrefix("SaveData-") }
            if !children.isEmpty {
                sources = children.map { (picked.appendingPathComponent($0), $0) }
            } else if picked.lastPathComponent.hasPrefix("SaveData") {
                sources = [(picked, picked.lastPathComponent)]
            }
        case .nx2:
            let inner = picked.appendingPathComponent("save")
            if fm.fileExists(atPath: inner.path) && picked.lastPathComponent != "save" {
                sources = [(inner, "save")]
            } else {
                sources = [(picked, "save")]
            }
        case .none:
            break
        }
        let hasContent = sources.contains { ((try? fm.contentsOfDirectory(atPath: $0.src.path)) ?? []).isEmpty == false }
        guard hasContent else {
            errorInfo = "lc.save.invalidContent".loc
            errorShow = true
            return
        }

        guard let confirmed = await saveImportConfirm.open(), confirmed else {
            return
        }

        isWorking = true
        let backupsRoot = root.url.appendingPathComponent("save-backups").appendingPathComponent(timestamp())
        let currentFolders = saveFolders(root: root, kind: saveKind)
        let outcome: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            do {
                if !currentFolders.isEmpty {
                    try fm.createDirectory(at: backupsRoot, withIntermediateDirectories: true)
                    for folder in currentFolders {
                        try fm.moveItem(at: folder, to: backupsRoot.appendingPathComponent(folder.lastPathComponent))
                    }
                }
                for source in sources {
                    let dest = root.url.appendingPathComponent(source.destName)
                    if fm.fileExists(atPath: dest.path) {
                        try fm.removeItem(at: dest)
                    }
                    try fm.copyItem(at: source.src, to: dest)
                }
                return .success(())
            } catch {
                return .failure(error)
            }
        }.value
        isWorking = false
        switch outcome {
        case .success:
            refresh()
            successInfo = "lc.save.imported".loc
            successShow = true
        case .failure(let error):
            errorInfo = "lc.save.failed %@".localizeWithFormat(error.localizedDescription)
            errorShow = true
        }
    }

    // MARK: data pack

    @ViewBuilder
    private func datapackSection(_ root: LCGameRoot) -> some View {
        Section {
            HStack {
                Text("lc.datapack.row".loc)
                Spacer()
                if let datapackSize {
                    Text("\("lc.datapack.ready".loc) · \(ByteCountFormatter.string(fromByteCount: datapackSize, countStyle: .file))")
                        .foregroundStyle(.gray)
                } else {
                    Text("lc.datapack.missing".loc)
                        .foregroundStyle(.gray)
                }
            }
            Button {
                showDatapackPicker = true
            } label: {
                Text(datapackSize == nil ? "lc.datapack.import".loc : "lc.datapack.reimport".loc)
            }
            .disabled(isWorking)
        } header: {
            Text("lc.datapack.section".loc)
        } footer: {
            Text("lc.datapack.note".loc)
        }
    }

    private func importDatapack(result: Result<[URL], any Error>) async {
        guard let root else {
            return
        }
        let picked: URL
        do {
            guard let url = try result.get().first else {
                return
            }
            picked = url
        } catch {
            errorInfo = error.localizedDescription
            errorShow = true
            return
        }
        let scoped = picked.startAccessingSecurityScopedResource()
        defer {
            if scoped {
                picked.stopAccessingSecurityScopedResource()
            }
        }
        let fm = FileManager.default
        var isDir: ObjCBool = false
        let source: URL
        if fm.fileExists(atPath: picked.path, isDirectory: &isDir), isDir.boolValue {
            let inner = picked.appendingPathComponent("romfs.img")
            guard fm.fileExists(atPath: inner.path) else {
                errorInfo = "lc.datapack.noRomfsInside".loc
                errorShow = true
                return
            }
            source = inner
        } else {
            source = picked
        }
        isWorking = true
        let dest = root.datapackURL
        let outcome: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            do {
                let tmp = dest.deletingLastPathComponent().appendingPathComponent(".romfs-importing")
                if fm.fileExists(atPath: tmp.path) {
                    try fm.removeItem(at: tmp)
                }
                try fm.copyItem(at: source, to: tmp)
                if fm.fileExists(atPath: dest.path) {
                    try fm.removeItem(at: dest)
                }
                try fm.moveItem(at: tmp, to: dest)
                return .success(())
            } catch {
                return .failure(error)
            }
        }.value
        isWorking = false
        switch outcome {
        case .success:
            refresh()
            successInfo = "lc.datapack.importDone".loc
            successShow = true
        case .failure(let error):
            errorInfo = "lc.save.failed %@".localizeWithFormat(error.localizedDescription)
            errorShow = true
        }
    }

    // MARK: mods

    private func resolveRomfs(modURL: URL, gameID: String) -> URL? {
        let fm = FileManager.default
        let direct = modURL.appendingPathComponent("romfs")
        if fm.fileExists(atPath: direct.path) {
            return direct
        }
        for parent in ["atmosphere/contents", "contents"] {
            let base = modURL.appendingPathComponent(parent)
            if let entries = try? fm.contentsOfDirectory(atPath: base.path) {
                for entry in entries.sorted() {
                    let candidate = base.appendingPathComponent(entry).appendingPathComponent("romfs")
                    if fm.fileExists(atPath: candidate.path) {
                        return candidate
                    }
                }
            }
        }
        // files directly in the folder, unless it only carries code (exefs)
        let top = ((try? fm.contentsOfDirectory(atPath: modURL.path)) ?? []).filter { !$0.hasPrefix(".") }
        let codeOnly = !top.isEmpty && top.allSatisfy { ["exefs", "atmosphere", "contents"].contains($0.lowercased()) }
        if codeOnly || top.isEmpty {
            return nil
        }
        return modURL
    }

    private func loadMods(root: LCGameRoot) -> [LCModItem] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(atPath: root.modsURL.path) else {
            return []
        }
        var items: [LCModItem] = []
        for name in entries {
            let url = root.modsURL.appendingPathComponent(name)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
                continue
            }
            let isEnabled: Bool
            let displayName: String
            if name.hasPrefix(".off-") {
                isEnabled = false
                displayName = String(name.dropFirst(".off-".count))
            } else if name.hasPrefix(".") {
                // other dot folders are import temporaries etc: not mods
                continue
            } else {
                isEnabled = true
                displayName = name
            }
            let romfs = resolveRomfs(modURL: url, gameID: root.id)
            var statsText = ""
            if let romfs {
                let stats = lcFolderStats(romfs)
                statsText = "lc.mods.stats %lld %@".localizeWithFormat(Int64(stats.files), ByteCountFormatter.string(fromByteCount: stats.bytes, countStyle: .file))
            }
            items.append(LCModItem(folderName: name, displayName: displayName, isEnabled: isEnabled, isUsable: romfs != nil, statsText: statsText))
        }
        return items.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
    }

    @ViewBuilder
    private func modsSection(_ root: LCGameRoot) -> some View {
        Section {
            if mods.isEmpty {
                Text("lc.mods.none".loc)
                    .foregroundStyle(.gray)
            }
            ForEach(mods) { mod in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(mod.displayName)
                        if !mod.isUsable {
                            Text("lc.mods.ineffectiveState".loc)
                                .font(.caption)
                                .foregroundStyle(.red)
                        } else if !mod.statsText.isEmpty {
                            Text(mod.statsText)
                                .font(.caption)
                                .foregroundStyle(.gray)
                        }
                        if !mod.isEnabled {
                            Text("lc.mods.disabledState".loc)
                                .font(.caption)
                                .foregroundStyle(.gray)
                        }
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { mod.isEnabled },
                        set: { newValue in toggleMod(root: root, mod: mod, on: newValue) }
                    ))
                    .labelsHidden()
                }
                .swipeActions(edge: .trailing) {
                    Button(role: .destructive) {
                        pendingDeleteMod = mod
                        Task {
                            if let ans = await modDeleteConfirm.open(), ans {
                                deleteMod(root: root, mod: mod)
                            }
                        }
                    } label: {
                        Text("lc.mods.delete".loc)
                    }
                }
            }
            Button {
                showModPicker = true
            } label: {
                Text("lc.mods.import".loc)
            }
            .disabled(isWorking)
        } header: {
            Text("lc.mods.section".loc)
        } footer: {
            Text("lc.mods.note".loc)
        }
    }

    private func toggleMod(root: LCGameRoot, mod: LCModItem, on: Bool) {
        let fm = FileManager.default
        let from = root.modsURL.appendingPathComponent(mod.folderName)
        let toName = on ? mod.displayName : ".off-" + mod.displayName
        let to = root.modsURL.appendingPathComponent(toName)
        if fm.fileExists(atPath: to.path) {
            errorInfo = "lc.mods.failed %@".localizeWithFormat(toName)
            errorShow = true
            refresh()
            return
        }
        do {
            try fm.moveItem(at: from, to: to)
        } catch {
            errorInfo = "lc.mods.failed %@".localizeWithFormat(error.localizedDescription)
            errorShow = true
        }
        refresh()
    }

    private func deleteMod(root: LCGameRoot, mod: LCModItem) {
        do {
            try FileManager.default.removeItem(at: root.modsURL.appendingPathComponent(mod.folderName))
        } catch {
            errorInfo = "lc.mods.failed %@".localizeWithFormat(error.localizedDescription)
            errorShow = true
        }
        refresh()
    }

    // Find the RomFS payloads inside a picked folder, following S2Arm's
    // find_romfs (vpad_mods.m): a folder named romfs is itself a payload;
    // otherwise every romfs folder below it, without descending into one;
    // a path carrying another game's 16-digit ID is not ours. A folder with
    // files directly inside is a payload too (the NX2 direct layout).
    private func findRomfsPayloads(in picked: URL, gameID: String) -> [(name: String, payload: URL)] {
        let fm = FileManager.default
        if picked.lastPathComponent.lowercased() == "romfs" {
            return [(lcSafeModName(picked.deletingLastPathComponent().lastPathComponent), picked)]
        }
        var found: [(name: String, payload: URL)] = []
        let base = picked.lastPathComponent
        if let enumerator = fm.enumerator(at: picked, includingPropertiesForKeys: [.isDirectoryKey], options: []) {
            for case let dir as URL in enumerator {
                guard dir.lastPathComponent.lowercased() == "romfs" else {
                    continue
                }
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else {
                    continue
                }
                enumerator.skipDescendants()
                // path components between the picked folder and the romfs
                // folder, used to spot another game's ID and to name the mod
                let parentPath = dir.deletingLastPathComponent().path
                let rel = parentPath.count > picked.path.count ? String(parentPath.dropFirst(picked.path.count + 1)) : ""
                let components = rel.isEmpty ? [] : rel.split(separator: "/").map(String.init)
                var otherGame = false
                var labels: [String] = []
                for component in components {
                    if lcIsHex16(component) {
                        if !gameID.isEmpty && component.uppercased() != gameID.uppercased() {
                            otherGame = true
                        }
                        continue
                    }
                    if !["atmosphere", "contents", "mods"].contains(component.lowercased()) {
                        labels.append(component)
                    }
                }
                if otherGame {
                    continue
                }
                let tail = labels.count > 2 ? Array(labels.suffix(2)) : labels
                let name = tail.isEmpty ? lcSafeModName(base) : lcSafeModName("\(base) - \(tail.joined(separator: " - "))")
                found.append((name, dir))
            }
        }
        if !found.isEmpty {
            return found
        }
        // direct layout: files directly in the picked folder
        let top = ((try? fm.contentsOfDirectory(atPath: picked.path)) ?? []).filter { !$0.hasPrefix(".") }
        let codeOnly = !top.isEmpty && top.allSatisfy { ["exefs", "atmosphere", "contents"].contains($0.lowercased()) }
        if !top.isEmpty && !codeOnly {
            return [(lcSafeModName(base), picked)]
        }
        return []
    }

    private func importMods(result: Result<[URL], any Error>) async {
        guard let root else {
            return
        }
        let pickedList: [URL]
        do {
            pickedList = try result.get()
        } catch {
            errorInfo = error.localizedDescription
            errorShow = true
            return
        }
        var payloads: [(name: String, payload: URL)] = []
        var notes: [String] = []
        var scopedURLs: [URL] = []
        for picked in pickedList {
            if picked.startAccessingSecurityScopedResource() {
                scopedURLs.append(picked)
            }
            let found = findRomfsPayloads(in: picked, gameID: root.id)
            if found.isEmpty {
                notes.append("lc.mods.importInvalid %@".localizeWithFormat(picked.lastPathComponent))
            }
            payloads.append(contentsOf: found)
        }
        defer {
            for url in scopedURLs {
                url.stopAccessingSecurityScopedResource()
            }
        }
        guard !payloads.isEmpty else {
            if !notes.isEmpty {
                errorInfo = notes.joined(separator: "\n")
                errorShow = true
            }
            return
        }
        let conflicts = payloads.filter { pending in mods.contains { $0.displayName == pending.name } }
        if !conflicts.isEmpty {
            pendingModImports = payloads
            pendingModNotes = notes
            guard let confirmed = await modOverwriteConfirm.open(), confirmed else {
                pendingModImports = []
                pendingModNotes = []
                return
            }
        }
        isWorking = true
        let modsDir = root.modsURL
        let outcome: Result<[String], Error> = await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            var done: [String] = []
            do {
                try fm.createDirectory(at: modsDir, withIntermediateDirectories: true)
                for item in payloads {
                    let staging = modsDir.appendingPathComponent(".importing-" + item.name, isDirectory: true)
                    if fm.fileExists(atPath: staging.path) {
                        try fm.removeItem(at: staging)
                    }
                    try fm.createDirectory(at: staging.appendingPathComponent("romfs"), withIntermediateDirectories: true)
                    for child in try fm.contentsOfDirectory(at: item.payload, includingPropertiesForKeys: nil) {
                        try fm.copyItem(at: child, to: staging.appendingPathComponent("romfs").appendingPathComponent(child.lastPathComponent))
                    }
                    for existing in [item.name, ".off-" + item.name] {
                        let old = modsDir.appendingPathComponent(existing)
                        if fm.fileExists(atPath: old.path) {
                            try fm.removeItem(at: old)
                        }
                    }
                    try fm.moveItem(at: staging, to: modsDir.appendingPathComponent(item.name))
                    done.append(item.name)
                }
                return .success(done)
            } catch {
                return .failure(error)
            }
        }.value
        isWorking = false
        pendingModImports = []
        pendingModNotes = []
        switch outcome {
        case .success(let done):
            refresh()
            var message = "lc.mods.importDone".loc
            if !notes.isEmpty {
                message += "\n" + notes.joined(separator: "\n")
            }
            successInfo = message
            successShow = true
            _ = done
        case .failure(let error):
            errorInfo = "lc.mods.failed %@".localizeWithFormat(error.localizedDescription)
            errorShow = true
        }
    }

    // MARK: cheats

    private func loadCheats(root: LCGameRoot) -> [LCCheatFile] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(atPath: root.cheatsURL.path) else {
            return []
        }
        var files: [LCCheatFile] = []
        var seen = Set<String>()
        for name in entries.sorted() where name.lowercased().hasSuffix(".txt") {
            guard let file = lcParseCheatFile(url: root.cheatsURL.appendingPathComponent(name)),
                  seen.insert(file.buildID).inserted else {
                continue
            }
            files.append(file)
        }
        return files.sorted { $0.buildID < $1.buildID }
    }

    @ViewBuilder
    private func cheatsSection(_ root: LCGameRoot) -> some View {
        Section {
            if cheatFiles.isEmpty {
                Text("lc.cheats.none".loc)
                    .foregroundStyle(.gray)
            }
            ForEach(cheatFiles) { file in
                NavigationLink {
                    LCGameCheatFileView(folder: root.cheatsURL, file: file)
                } label: {
                    HStack {
                        Text(file.buildID)
                        Spacer()
                        Text("lc.cheats.entries %lld".localizeWithFormat(Int64(file.playableCount)))
                            .foregroundStyle(.gray)
                    }
                }
                .swipeActions(edge: .trailing) {
                    Button(role: .destructive) {
                        pendingDeleteCheat = file
                        Task {
                            if let ans = await cheatDeleteConfirm.open(), ans {
                                deleteCheat(root: root, file: file)
                            }
                        }
                    } label: {
                        Text("lc.cheats.delete".loc)
                    }
                }
            }
            Button {
                showCheatPicker = true
            } label: {
                Text("lc.cheats.import".loc)
            }
            .disabled(isWorking)
        } header: {
            Text("lc.cheats.section".loc)
        } footer: {
            Text("lc.cheats.note".loc)
        }
    }

    private func deleteCheat(root: LCGameRoot, file: LCCheatFile) {
        let fm = FileManager.default
        do {
            try fm.removeItem(at: file.url)
            let enabled = root.cheatsURL.appendingPathComponent(file.buildID + ".enabled")
            if fm.fileExists(atPath: enabled.path) {
                try fm.removeItem(at: enabled)
            }
            let meta = root.cheatsURL.appendingPathComponent(file.buildID + ".meta.tsv")
            if fm.fileExists(atPath: meta.path) {
                try fm.removeItem(at: meta)
            }
        } catch {
            errorInfo = "lc.cheats.failed %@".localizeWithFormat(error.localizedDescription)
            errorShow = true
        }
        refresh()
    }

    private func importCheats(result: Result<[URL], any Error>) async {
        guard let root else {
            return
        }
        let pickedList: [URL]
        do {
            pickedList = try result.get()
        } catch {
            errorInfo = error.localizedDescription
            errorShow = true
            return
        }
        var valid: [(url: URL, file: LCCheatFile)] = []
        var notes: [String] = []
        var scopedURLs: [URL] = []
        for picked in pickedList {
            if picked.startAccessingSecurityScopedResource() {
                scopedURLs.append(picked)
            }
            let name = picked.lastPathComponent
            guard name.count >= 20, name.lowercased().hasSuffix(".txt"), lcIsHex16(String(name.prefix(16))) else {
                notes.append("lc.cheats.importInvalidName %@".localizeWithFormat(name))
                continue
            }
            guard let parsed = lcParseCheatFile(url: picked), parsed.entries.contains(where: { $0.kind != .label }) else {
                notes.append("lc.cheats.importInvalidContent %@".localizeWithFormat(name))
                continue
            }
            valid.append((picked, parsed))
        }
        defer {
            for url in scopedURLs {
                url.stopAccessingSecurityScopedResource()
            }
        }
        guard !valid.isEmpty else {
            if !notes.isEmpty {
                errorInfo = notes.joined(separator: "\n")
                errorShow = true
            }
            return
        }
        let conflicts = valid.filter { pending in cheatFiles.contains { $0.buildID == pending.file.buildID } }
        if !conflicts.isEmpty {
            pendingCheatImports = valid
            guard let confirmed = await cheatOverwriteConfirm.open(), confirmed else {
                pendingCheatImports = []
                return
            }
        }
        isWorking = true
        let cheatsDir = root.cheatsURL
        let outcome: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            do {
                try fm.createDirectory(at: cheatsDir, withIntermediateDirectories: true)
                for item in valid {
                    let dest = cheatsDir.appendingPathComponent(item.file.buildID + ".txt")
                    if fm.fileExists(atPath: dest.path) {
                        try fm.removeItem(at: dest)
                    }
                    try fm.copyItem(at: item.url, to: dest)
                }
                return .success(())
            } catch {
                return .failure(error)
            }
        }.value
        isWorking = false
        pendingCheatImports = []
        switch outcome {
        case .success:
            refresh()
            var message = "lc.cheats.importDone".loc
            if !notes.isEmpty {
                message += "\n" + notes.joined(separator: "\n")
            }
            successInfo = message
            successShow = true
        case .failure(let error):
            errorInfo = "lc.cheats.failed %@".localizeWithFormat(error.localizedDescription)
            errorShow = true
        }
    }

    // MARK: reset

    private func resetDefaults(root: LCGameRoot) async {
        guard let confirmed = await resetConfirm.open(), confirmed else {
            return
        }
        let fm = FileManager.default
        // the choices this page saves: cheat switches (.enabled files) and
        // mod on/off states (.off- prefixes). Data, saves and the data pack
        // are not choices and stay untouched.
        if let entries = try? fm.contentsOfDirectory(atPath: root.cheatsURL.path) {
            for name in entries where name.hasSuffix(".enabled") {
                try? fm.removeItem(at: root.cheatsURL.appendingPathComponent(name))
            }
        }
        if let entries = try? fm.contentsOfDirectory(atPath: root.modsURL.path) {
            for name in entries where name.hasPrefix(".off-") {
                let from = root.modsURL.appendingPathComponent(name)
                let to = root.modsURL.appendingPathComponent(String(name.dropFirst(".off-".count)))
                if !fm.fileExists(atPath: to.path) {
                    try? fm.moveItem(at: from, to: to)
                }
            }
        }
        refresh()
        successInfo = "lc.gameSettings.resetDone".loc
        successShow = true
    }

    private func timestamp() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: Date())
    }
}

// MARK: - cheat file detail (entry switches)

struct LCGameCheatFileView: View {
    let folder: URL
    let file: LCCheatFile
    @State private var enabled: Set<String> = []

    var body: some View {
        List {
            ForEach(file.entries) { entry in
                switch entry.kind {
                case .label:
                    Text(entry.name)
                        .font(.subheadline)
                        .foregroundStyle(.gray)
                case .master:
                    HStack {
                        Text(entry.name)
                        Spacer()
                        Text("lc.cheats.alwaysOn".loc)
                            .foregroundStyle(.gray)
                    }
                case .cheat:
                    if entry.broken {
                        HStack {
                            Text(entry.name)
                            Spacer()
                            Text("lc.cheats.broken".loc)
                                .foregroundStyle(.red)
                        }
                    } else if entry.switchable {
                        Toggle(entry.name, isOn: Binding(
                            get: { enabled.contains(entry.key) },
                            set: { newValue in
                                if newValue {
                                    enabled.insert(entry.key)
                                } else {
                                    enabled.remove(entry.key)
                                }
                                try? lcWriteEnabled(folder: folder, file: file, on: enabled)
                            }
                        ))
                    } else {
                        Text(entry.name)
                            .foregroundStyle(.gray)
                    }
                }
            }
        }
        .navigationTitle(file.buildID)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            enabled = lcReadEnabled(folder: folder, buildID: file.buildID)
        }
    }
}
