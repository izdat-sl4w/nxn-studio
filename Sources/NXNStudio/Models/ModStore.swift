import Foundation
import AppKit

// MARK: - Installed mods

/// Mods are runtime RomFS overlays: nxnative's Mac host layers enabled mods
/// over the game's RomFS when `DM_ROMFS_OVERLAY` names their `romfs` folders.
/// Each mod lives in
///   ~/Library/Application Support/NXN Studio/Mods/<title ID>/<slug>/
/// with `romfs/`, an optional `exefs/` and its `mod.json`.
@MainActor
final class ModStore: ObservableObject {
    struct Mod: Codable, Identifiable, Hashable, Sendable {
        var id: String              // folder name
        var titleID: String
        var name: String
        var author: String?
        var version: String?
        var gameBananaID: Int?
        var enabled: Bool
        var installedAt: Date
        var bytes: Int64
        var hasCode: Bool
        var sourceFile: String?
        var note: String?
    }

    @Published private(set) var mods: [Mod] = []
    @Published private(set) var busy: [String: String] = [:]
    @Published private(set) var errors: [String: String] = [:]

    let root: URL
    private let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]

    init(root: URL? = nil) {
        self.root = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("NXN Studio/Mods", isDirectory: true)
        try? FileManager.default.createDirectory(at: self.root, withIntermediateDirectories: true)
        load()
    }

    // MARK: Reading

    func mods(for titleID: String) -> [Mod] {
        mods.filter { $0.titleID.caseInsensitiveCompare(titleID) == .orderedSame }
    }

    func isInstalled(gameBananaID: Int, titleID: String) -> Bool {
        mods(for: titleID).contains { $0.gameBananaID == gameBananaID }
    }

    func load() {
        let fm = FileManager.default
        var found: [Mod] = []
        let games = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey],
                                                 options: [.skipsHiddenFiles])) ?? []
        for game in games where (try? game.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
            let folders = (try? fm.contentsOfDirectory(at: game, includingPropertiesForKeys: [.isDirectoryKey],
                                                       options: [.skipsHiddenFiles])) ?? []
            for folder in folders where (try? folder.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                let meta = folder.appendingPathComponent("mod.json")
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .iso8601
                guard let data = try? Data(contentsOf: meta),
                      let mod = try? decoder.decode(Mod.self, from: data) else { continue }
                found.append(mod)
            }
        }
        mods = found.sorted { $0.installedAt > $1.installedAt }
    }

    // MARK: Install

    /// Downloads a GameBanana file, unpacks it into a mod folder and switches it
    /// on. The progress key is `gb-<mod ID>` so a card can show its own state.
    func install(file: GBFile, modID: Int, name: String, author: String?, version: String?,
                 for game: Game, repo: URL?) async -> Bool {
        let key = "gb-\(modID)"
        guard game.id.count == 16 else {
            errors[key] = L.t("Ce jeu n'a pas d'identifiant de titre (source directe) : les mods demandent un profil.",
                              "This game has no title ID (direct source): mods need a profile.")
            return false
        }
        guard busy[key] == nil else { return false }

        busy[key] = L.t("Téléchargement…", "Downloading…")
        errors[key] = nil
        defer { busy[key] = nil }

        do {
            let archive = try await download(file)
            defer { try? FileManager.default.removeItem(at: archive.deletingLastPathComponent()) }
            busy[key] = L.t("Installation…", "Installing…")

            let modsRoot = root
            let installed = try await Task.detached(priority: .userInitiated) {
                try ModInstaller.install(archive: archive,
                                         titleID: game.id,
                                         name: name,
                                         author: author,
                                         version: version,
                                         gameBananaID: modID,
                                         sourceFile: file._sFile,
                                         root: modsRoot,
                                         repo: repo)
            }.value

            load()
            applyOverlay(titleID: game.id)
            if let note = installed.note {
                errors[key] = note
            }
            return true
        } catch {
            errors[key] = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    private func download(_ file: GBFile) async throws -> URL {
        guard let url = file.downloadURL else {
            throw ModInstallError.message(L.t("Lien de téléchargement invalide.", "Invalid download link."))
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 60
        request.setValue("NXNStudio/1.0 (macOS mod browser)", forHTTPHeaderField: "User-Agent")

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("NXNMod-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let (temp, response) = try await URLSession.shared.download(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw ModInstallError.message(L.t("Téléchargement refusé par GameBanana.",
                                              "GameBanana refused the download."))
        }
        let size = (try? FileManager.default.attributesOfItem(atPath: temp.path)[.size] as? Int64) ?? 0
        guard size > 0, size < 4 << 30 else {
            throw ModInstallError.message(L.t("Fichier vide ou trop volumineux.", "Empty or oversized file."))
        }
        let destination = directory.appendingPathComponent(safeFileName(file._sFile))
        try FileManager.default.moveItem(at: temp, to: destination)
        return destination
    }

    // MARK: Manage

    func setEnabled(_ mod: Mod, enabled: Bool) {
        guard let index = mods.firstIndex(where: { $0.id == mod.id && $0.titleID == mod.titleID }) else { return }
        mods[index].enabled = enabled
        write(mods[index])
        applyOverlay(titleID: mod.titleID)
    }

    func remove(_ mod: Mod) {
        try? FileManager.default.removeItem(at: folder(for: mod))
        mods.removeAll { $0.id == mod.id && $0.titleID == mod.titleID }
        applyOverlay(titleID: mod.titleID)
    }

    func reveal(_ mod: Mod) {
        NSWorkspace.shared.activateFileViewerSelecting([folder(for: mod)])
    }

    func folder(for mod: Mod) -> URL {
        root.appendingPathComponent(mod.titleID, isDirectory: true)
            .appendingPathComponent(mod.id, isDirectory: true)
    }

    func clearError(_ key: String) { errors[key] = nil }

    func setError(_ text: String, for key: String) { errors[key] = text }

    /// Rewrites the player's env.txt so the host layers the enabled mods.
    /// Other variables in the file are kept as they are.
    func applyOverlay(titleID: String) {
        let enabled = mods(for: titleID).filter(\.enabled)
        do {
            try ModInstaller.writeOverlay(titleID: titleID, folders: enabled.map(folder(for:)))
        } catch {
            errors["overlay-\(titleID)"] = error.localizedDescription
        }
    }

    private func write(_ mod: Mod) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(mod) {
            try? data.write(to: folder(for: mod).appendingPathComponent("mod.json"))
        }
    }

    private func safeFileName(_ raw: String) -> String {
        let name = (raw as NSString).lastPathComponent
        let cleaned = name.replacingOccurrences(of: "[^A-Za-z0-9._ -]", with: "_", options: .regularExpression)
        return cleaned.isEmpty ? "mod.zip" : cleaned
    }
}

// MARK: - Errors

enum ModInstallError: Error, LocalizedError {
    case message(String)
    var errorDescription: String? {
        if case .message(let text) = self { return text }
        return nil
    }
}

// MARK: - Installer (no UI state, runs off the main thread)

enum ModInstaller {
    struct Layout {
        var root: URL            // folder that holds romfs/ and exefs/
        var romfs: URL?          // nil: root's own files are the RomFS
        var exefs: URL?
        var titleID: String
        var isDLC: Bool
    }

    static func install(archive: URL, titleID: String, name: String, author: String?,
                        version: String?, gameBananaID: Int?, sourceFile: String?,
                        root: URL, repo: URL?) throws -> ModStore.Mod {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("NXNMod-\(UUID().uuidString)", isDirectory: true)
        let extracted = work.appendingPathComponent("extracted", isDirectory: true)
        try fm.createDirectory(at: extracted, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        try extract(archive, into: extracted)
        let layout = try detect(in: extracted, titleID: titleID)
        var note: String?
        if layout.isDLC {
            note = L.t("Ce mod cible un contenu additionnel (DLC) : les overlays de DLC ne sont pas encore appliqués.",
                       "This mod targets add-on content (DLC): DLC overlays are not applied yet.")
        }

        let gameFolder = root.appendingPathComponent(titleID, isDirectory: true)
        try fm.createDirectory(at: gameFolder, withIntermediateDirectories: true)
        let base = uniqueFolder(in: gameFolder, slug: slug(name) + (gameBananaID.map { "-\($0)" } ?? ""))

        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        let destinationRomFS = base.appendingPathComponent("romfs", isDirectory: true)
        try fm.createDirectory(at: destinationRomFS, withIntermediateDirectories: true)

        if let romfs = layout.romfs {
            try copy(romfs, to: destinationRomFS)
        } else {
            // The archive's root is the RomFS tree itself (a Smash fighter
            // folder, for one). Mod-manager files stay outside romfs.
            try copyContents(of: layout.root, to: destinationRomFS, skipping: managerFiles)
        }

        var hasCode = false
        if let exefs = layout.exefs {
            let destinationExeFS = base.appendingPathComponent("exefs", isDirectory: true)
            try copy(exefs, to: destinationExeFS)
            if fm.fileExists(atPath: destinationExeFS.appendingPathComponent("main").path) {
                try? fm.removeItem(at: destinationExeFS.appendingPathComponent("main"))
                note = [note, L.t("exefs/main remplace le code du jeu : ignoré.",
                                  "exefs/main replaces the game's code: ignored.")]
                    .compactMap { $0 }.joined(separator: " ")
            }
            try? fm.removeItem(at: destinationExeFS.appendingPathComponent("nxnative"))
            let plugins = pluginNames(in: destinationExeFS)
            if !plugins.isEmpty {
                hasCode = true
                if let repo {
                    do {
                        try prepare(modFolder: base, repo: repo)
                    } catch {
                        note = [note, L.t("Le code du mod n'a pas pu être préparé : seul son RomFS s'applique.",
                                          "The mod's code could not be prepared: only its RomFS applies.")]
                            .compactMap { $0 }.joined(separator: " ")
                    }
                } else {
                    note = [note, L.t("Dépôt nxnative introuvable : le code du mod est ignoré.",
                                      "nxnative checkout not found: the mod's code is ignored.")]
                        .compactMap { $0 }.joined(separator: " ")
                }
            }
        }

        let bytes = directorySize(base)
        let mod = ModStore.Mod(id: base.lastPathComponent,
                               titleID: titleID.uppercased(),
                               name: name,
                               author: author,
                               version: version,
                               gameBananaID: gameBananaID,
                               enabled: true,
                               installedAt: Date(),
                               bytes: bytes,
                               hasCode: hasCode,
                               sourceFile: sourceFile,
                               note: note)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(mod).write(to: base.appendingPathComponent("mod.json"))
        return mod
    }

    // MARK: Archive

    static func extract(_ archive: URL, into directory: URL) throws {
        let ext = archive.pathExtension.lowercased()
        let sevenZip = ["/opt/homebrew/bin/7zz", "/usr/local/bin/7zz", "/opt/homebrew/bin/7z"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
        let result: ShellResult
        switch ext {
        case "zip":
            result = ShellRunner.runSync(["/usr/bin/ditto", "-x", "-k", archive.path, directory.path])
        case "7z", "rar":
            guard let sevenZip else {
                throw ModInstallError.message(L.t("Ce mod est un .\(ext) : installez 7-Zip (brew install sevenzip) pour l'ouvrir.",
                                                  "This mod is a .\(ext): install 7-Zip (brew install sevenzip) to open it."))
            }
            result = ShellRunner.runSync([sevenZip, "x", "-y", "-o\(directory.path)", archive.path])
        default:
            result = ShellRunner.runSync(["/usr/bin/tar", "-xf", archive.path, "-C", directory.path])
        }
        guard result.succeeded else {
            throw ModInstallError.message(L.t("Archive illisible : \(result.combined.suffix(300))",
                                              "Archive cannot be read: \(result.combined.suffix(300))"))
        }
        guard let first = try? FileManager.default.contentsOfDirectory(atPath: directory.path), !first.isEmpty else {
            throw ModInstallError.message(L.t("L'archive est vide.", "The archive is empty."))
        }
    }

    // MARK: Layout

    static func detect(in directory: URL, titleID: String) throws -> Layout {
        let fm = FileManager.default
        let root = unwrapSingleFolder(directory)

        // Atmosphère layout: contents/<title ID>/romfs
        if let contents = findDirectory(named: "contents", under: root, depth: 3) {
            let ids = (try? fm.contentsOfDirectory(at: contents, includingPropertiesForKeys: nil,
                                                   options: [.skipsHiddenFiles])) ?? []
            let wanted = titleID.uppercased()
            let matches = ids.filter { candidate in
                guard let id = BuildContent.titleID(in: "[\(candidate.lastPathComponent)]") else { return false }
                return id == wanted || id.hasPrefix(String(wanted.prefix(12)))
            }
            if let folder = matches.first(where: {
                BuildContent.titleID(in: "[\($0.lastPathComponent)]") == wanted
            }) ?? matches.first {
                let id = BuildContent.titleID(in: "[\(folder.lastPathComponent)]") ?? wanted
                return Layout(root: folder,
                              romfs: exists(folder.appendingPathComponent("romfs")),
                              exefs: exists(folder.appendingPathComponent("exefs")),
                              titleID: id,
                              isDLC: id != wanted)
            }
            throw ModInstallError.message(L.t("Ce mod ne contient pas de dossier pour ce jeu (contents/).",
                                              "This mod has no folder for this game (contents/)."))
        }

        if let romfs = findDirectory(named: "romfs", under: root, depth: 4),
           !romfs.path.hasSuffix("/romfs/romfs") {
            let parent = romfs.deletingLastPathComponent()
            return Layout(root: parent,
                          romfs: romfs,
                          exefs: exists(parent.appendingPathComponent("exefs")),
                          titleID: titleID,
                          isDLC: false)
        }

        if let exefs = findDirectory(named: "exefs", under: root, depth: 4) {
            let parent = exefs.deletingLastPathComponent()
            return Layout(root: parent, romfs: nil, exefs: exefs, titleID: titleID, isDLC: false)
        }

        // Loose RomFS files at the archive root.
        return Layout(root: root, romfs: nil, exefs: nil, titleID: titleID, isDLC: false)
    }

    private static let managerFiles: Set<String> = [
        "config.json", "info.json", "readme.txt", "readme.md", "readme", ".ds_store", "desktop.ini",
    ]

    private static func exists(_ url: URL) -> URL? {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue ? url : nil
    }

    private static func findDirectory(named name: String, under root: URL, depth: Int) -> URL? {
        var queue: [(URL, Int)] = [(root, 0)]
        while !queue.isEmpty {
            let (url, level) = queue.removeFirst()
            guard level <= depth else { continue }
            let children = (try? FileManager.default.contentsOfDirectory(
                at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
            for child in children {
                guard (try? child.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { continue }
                if child.lastPathComponent.caseInsensitiveCompare(name) == .orderedSame { return child }
                queue.append((child, level + 1))
            }
        }
        return nil
    }

    private static func unwrapSingleFolder(_ directory: URL) -> URL {
        var current = directory
        for _ in 0..<3 {
            let children = (try? FileManager.default.contentsOfDirectory(
                at: current, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
            guard children.count == 1,
                  let only = children.first,
                  (try? only.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { break }
            current = only
        }
        return current
    }

    // MARK: Files

    private static func copy(_ source: URL, to destination: URL) throws {
        let result = ShellRunner.runSync(["/usr/bin/ditto", source.path, destination.path])
        guard result.succeeded else {
            throw ModInstallError.message(L.t("Copie impossible : \(result.combined.suffix(200))",
                                              "Cannot copy: \(result.combined.suffix(200))"))
        }
    }

    private static func copyContents(of source: URL, to destination: URL, skipping names: Set<String>) throws {
        let children = (try? FileManager.default.contentsOfDirectory(
            at: source, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        for child in children {
            let name = child.lastPathComponent
            if names.contains(name.lowercased()) { continue }
            if name.caseInsensitiveCompare("romfs") == .orderedSame { continue }
            if name.caseInsensitiveCompare("exefs") == .orderedSame { continue }
            try copy(child, to: destination.appendingPathComponent(name))
        }
    }

    static func pluginNames(in exefs: URL) -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: exefs.path)) ?? []
        return files.filter { file in
            guard file.hasPrefix("subsdk"), file.count < 16 else { return false }
            let digits = file.dropFirst(6)
            return !digits.isEmpty && digits.allSatisfy(\.isNumber)
        }.sorted()
    }

    static func prepare(modFolder: URL, repo: URL) throws {
        let script = repo.appendingPathComponent("scripts/prepare_mod.py")
        guard FileManager.default.fileExists(atPath: script.path) else {
            throw ModInstallError.message(L.t("scripts/prepare_mod.py est absent du dépôt.",
                                              "scripts/prepare_mod.py is missing from the checkout."))
        }
        guard let python = BuildRunner.pythonExecutable() else {
            throw ModInstallError.message(L.t("Python 3 est introuvable.", "Python 3 cannot be found."))
        }
        let result = ShellRunner.runSync([python, script.path, modFolder.path])
        guard result.succeeded else {
            throw ModInstallError.message(L.t("Préparation du code : \(result.combined.suffix(300))",
                                              "Preparing the code: \(result.combined.suffix(300))"))
        }
    }

    static func directorySize(_ url: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(at: url,
                                                             includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            if let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
                total += Int64(size)
            }
        }
        return total
    }

    static func slug(_ raw: String) -> String {
        let folded = raw.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        var slug = folded.lowercased()
            .replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        if slug.count > 60 { slug = String(slug.prefix(60)).trimmingCharacters(in: CharacterSet(charactersIn: "-")) }
        return slug.isEmpty ? "mod" : slug
    }

    private static func uniqueFolder(in parent: URL, slug: String) -> URL {
        var candidate = parent.appendingPathComponent(slug, isDirectory: true)
        var index = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = parent.appendingPathComponent("\(slug)-\(index)", isDirectory: true)
            index += 1
        }
        return candidate
    }

    // MARK: Environment

    /// The launcher reads `~/Library/Application Support/nxnative/<title ID>/env.txt`
    /// before the host starts; `DM_ROMFS_OVERLAY` is a colon-separated list of
    /// mod RomFS folders, the first one winning.
    static func writeOverlay(titleID: String, folders: [URL]) throws {
        let fm = FileManager.default
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let directory = support.appendingPathComponent("nxnative/\(titleID.uppercased())", isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("env.txt")

        let existing = try? String(contentsOf: file, encoding: .utf8)
        guard let text = overlayText(existing: existing, folders: folders) else {
            try? fm.removeItem(at: file)
            return
        }
        try text.write(to: file, atomically: true, encoding: .utf8)
    }

    /// The env.txt after the mod list is set: every variable but
    /// DM_ROMFS_OVERLAY is kept, and nil means the file can go.
    static func overlayText(existing: String?, folders: [URL]) -> String? {
        var lines = existing?.components(separatedBy: "\n") ?? []
        lines.removeAll { $0.trimmingCharacters(in: .whitespaces).hasPrefix("DM_ROMFS_OVERLAY=") }
        while lines.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { lines.removeLast() }

        if !folders.isEmpty {
            let paths = folders.map { $0.appendingPathComponent("romfs").path }
            lines.append("DM_ROMFS_OVERLAY=" + paths.joined(separator: ":"))
        }
        guard !lines.isEmpty else { return nil }
        return lines.joined(separator: "\n") + "\n"
    }

    static func overlayFolders(titleID: String, folders: [URL]) -> [String] {
        folders.map { $0.appendingPathComponent("romfs").path }
    }
}
