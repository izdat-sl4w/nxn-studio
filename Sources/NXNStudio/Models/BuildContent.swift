import Foundation

// MARK: - Build content

/// One package file that can go into a build: the base game, an update, a DLC
/// pack, or any other .nsp dropped beside it.
struct BuildPackage: Identifiable, Hashable {
    enum Kind: String {
        case base, update, dlc, other

        var label: String {
            switch self {
            case .base: return "Base"
            case .update: return "Mise à jour"
            case .dlc: return "DLC"
            case .other: return "Autre"
            }
        }

        var icon: String {
            switch self {
            case .base: return "shippingbox.fill"
            case .update: return "arrow.up.circle.fill"
            case .dlc: return "puzzlepiece.extension.fill"
            case .other: return "square.stack.3d.up.fill"
            }
        }
    }

    var id: String { path }
    var path: String
    var name: String
    var kind: Kind
    var versionToken: String?
    var size: Int64
    var titleID: String?
    var integrity: PackageIntegrity = .unchecked

    var versionLabel: String { versionToken ?? "v?" }

    var sizeLabel: String {
        ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }

    /// Nil when the file is whole (or its format is not checked).
    var problemLabel: String? { integrity.shortLabel }
}

enum BuildContent {
    static let packageExtensions: Set<String> = ["nsp", "nsz", "xci", "xcz"]

    /// Packages sitting beside the selected file, plus those of a chosen DLC
    /// folder, classified from their name. The DLC folder may store its packs in
    /// subfolders (one per wave, say): it is walked two levels deep, and a base
    /// game found there is never taken as this build's base.
    static func packages(beside source: URL, baseID: String?, dlcFolder: URL? = nil) -> [BuildPackage] {
        let folder = source.deletingLastPathComponent()
        let selectedName = source.lastPathComponent
        let base = baseID?.uppercased()
        let selectedID = titleID(in: selectedName) ?? base

        var urls = packageFiles(in: folder, maxDepth: 1)
        var seen = Set(urls.map { $0.standardizedFileURL.path })
        if let dlcFolder {
            for url in packageFiles(in: dlcFolder, maxDepth: 2) {
                if seen.insert(url.standardizedFileURL.path).inserted {
                    urls.append(url)
                }
            }
        }

        let sourceFolder = folder.standardizedFileURL.path
        var result: [BuildPackage] = urls.map { url in
            let name = url.lastPathComponent
            let id = titleID(in: name)
            var kind = classify(id: id, version: versionToken(in: name), base: selectedID)
            if kind == .base, url.deletingLastPathComponent().standardizedFileURL.path != sourceFolder {
                kind = .other   // a DLC folder holds packs, never the base game
            }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
            return BuildPackage(path: url.path, name: name, kind: kind,
                                versionToken: versionToken(in: name), size: size,
                                titleID: id,
                                integrity: PackageInspector.inspect(url))
        }

        // The same pack can sit beside the base and in the DLC folder (or twice
        // in the folder). nxnative refuses two updates of a version and a DLC
        // more than once, so one entry is kept per pack: the highest version
        // for a DLC, one per version for an update.
        var merged: [BuildPackage] = []
        var dlcIndex: [String: Int] = [:]
        var updateKeys = Set<String>()
        for package in result {
            switch package.kind {
            case .dlc:
                guard let id = package.titleID else { merged.append(package); continue }
                if let index = dlcIndex[id] {
                    if versionNumber(package) > versionNumber(merged[index]) { merged[index] = package }
                } else {
                    dlcIndex[id] = merged.count
                    merged.append(package)
                }
            case .update:
                guard let id = package.titleID else { merged.append(package); continue }
                if updateKeys.insert("\(id)-\(package.versionToken ?? "")").inserted {
                    merged.append(package)
                }
            default:
                merged.append(package)
            }
        }
        result = merged

        // The file the user picked is always the base of the list.
        if let index = result.firstIndex(where: { $0.name == selectedName }) {
            result[index].kind = .base
        } else {
            let size = (try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
            result.append(BuildPackage(path: source.path, name: selectedName, kind: .base,
                                       versionToken: versionToken(in: selectedName), size: size,
                                       titleID: titleID(in: selectedName),
                                       integrity: PackageInspector.inspect(source)))
        }

        let order: [BuildPackage.Kind: Int] = [.base: 0, .update: 1, .dlc: 2, .other: 3]
        return result.sorted {
            order[$0.kind, default: 9] == order[$1.kind, default: 9]
                ? $0.name.localizedStandardCompare($1.name) == .orderedAscending
                : order[$0.kind, default: 9] < order[$1.kind, default: 9]
        }
    }

    /// Every package file under a folder, at most `maxDepth` levels below it.
    static func packageFiles(in folder: URL, maxDepth: Int) -> [URL] {
        let keys: [URLResourceKey] = [.isRegularFileKey]
        guard let enumerator = FileManager.default.enumerator(
            at: folder,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }

        var files: [URL] = []
        for case let url as URL in enumerator {
            if enumerator.level > maxDepth {
                enumerator.skipDescendants()
                continue
            }
            guard packageExtensions.contains(url.pathExtension.lowercased()) else { continue }
            files.append(url)
        }
        return files
    }

    /// `[01006A800016E000]` or `(01006A800016E000)`: dumps name the title ID in
    /// either, and the base is often the parenthesised one.
    static func titleID(in name: String) -> String? {
        guard let range = name.range(of: "[\\[(][0-9A-Fa-f]{16}[\\])]", options: .regularExpression) else { return nil }
        return String(name[range].dropFirst().dropLast()).uppercased()
    }

    static func versionToken(in name: String) -> String? {
        guard let range = name.range(of: "\\[v[0-9]+\\]", options: .regularExpression) else { return nil }
        return String(name[range].dropFirst().dropLast())
    }

    /// `base …000`, `update …800`, `DLC = base + 0x1000 + index` (nxnative's
    /// own rule, build_ipa_from_nsp.py): the update shares the base's 12-hex
    /// prefix, so the low 12 bits decide between an update and a DLC.
    private static func versionNumber(_ package: BuildPackage) -> Int {
        guard let token = package.versionToken else { return 0 }
        return Int(token.dropFirst()) ?? 0
    }

    private static func classify(id: String?, version: String?, base: String?) -> BuildPackage.Kind {
        guard let version else { return .other }
        let number = Int(version.dropFirst()) ?? 0
        guard let id, let base else { return number == 0 ? .base : .update }

        if id == base {
            return number == 0 ? .base : .update
        }
        let sameApplication = id.count == 16 && base.count == 16 && id.hasPrefix(base.prefix(12))
        if sameApplication, let low = Int(id.suffix(3), radix: 16), low == 0x800 {
            return .update
        }
        if sameApplication { return .dlc }
        return .other
    }
}
