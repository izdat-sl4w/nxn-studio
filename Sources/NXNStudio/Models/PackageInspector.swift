import Foundation

// MARK: - Package integrity

/// What a package container's own table says about the bytes the file should
/// hold. nxnative refuses a package whose entries run past its end ("PFS0 entry
/// 2 lies outside the package payload"), which is what a cut-off download looks
/// like; this reads the same table first so the client can say which file is
/// short, and by how much, before a build starts.
enum PackageIntegrity: Hashable {
    /// XCI/XCZ, or a format this does not read: nothing claimed.
    case unchecked
    case ok
    /// The table declares more bytes than the file holds.
    case incomplete(declared: Int64, actual: Int64)
    case unreadable(String)

    var missingBytes: Int64? {
        if case .incomplete(let declared, let actual) = self {
            return max(0, declared - actual)
        }
        return nil
    }

    /// A build cannot start on this file.
    var isBlocking: Bool {
        switch self {
        case .incomplete, .unreadable: return true
        case .ok, .unchecked: return false
        }
    }

    var shortLabel: String? {
        switch self {
        case .ok, .unchecked:
            return nil
        case .incomplete(_, let actual):
            let missing = ByteCountFormatter.string(fromByteCount: missingBytes ?? 0, countStyle: .file)
            let held = ByteCountFormatter.string(fromByteCount: actual, countStyle: .file)
            return L.t("Incomplet · \(missing) manquants (\(held) présents)",
                       "Incomplete · \(missing) missing (\(held) present)")
        case .unreadable(let reason):
            return L.t("Illisible · \(reason)", "Unreadable · \(reason)")
        }
    }
}

enum PackageInspector {
    /// PFS0 (NSP, NSZ): every entry must fit in the payload after the header and
    /// name table. XCI/XCZ are left unchecked; their partition table lives in
    /// the card header and needs the updater to read it.
    nonisolated static func inspect(_ url: URL) -> PackageIntegrity {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return .unreadable(L.t("fichier introuvable", "file not found"))
        }
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return .unreadable(L.t("fichier illisible", "file cannot be read"))
        }
        defer { try? handle.close() }

        guard let size = (try? handle.seekToEnd()).map({ Int64($0) }) else {
            return .unreadable(L.t("taille inconnue", "unknown size"))
        }
        try? handle.seek(toOffset: 0)
        let head = (try? handle.read(upToCount: 0x104)) ?? Data()

        if head.count >= 4, head.prefix(4) == Data("PFS0".utf8) {
            return pfs0(handle, size: size, head: head)
        }
        if head.count >= 0x104, head[0x100..<0x104] == Data("HEAD".utf8) {
            return .unchecked
        }
        return .unreadable(L.t("ce n'est pas un NSP", "not an NSP"))
    }

    private nonisolated static func pfs0(_ handle: FileHandle, size: Int64, head: Data) -> PackageIntegrity {
        guard head.count >= 16 else {
            return .unreadable(L.t("en-tête PFS0 tronqué", "truncated PFS0 header"))
        }
        let count = Int(head.u32(4))
        let strings = Int(head.u32(8))
        guard count > 0, count < 1_000_000, strings >= 0 else {
            return .unreadable(L.t("table PFS0 invalide", "invalid PFS0 table"))
        }
        let headerSize = 16 + 24 * count + strings
        guard headerSize <= 64 << 20 else {
            return .unreadable(L.t("table PFS0 démesurée", "oversized PFS0 table"))
        }
        guard Int64(headerSize) <= size else {
            return .incomplete(declared: Int64(headerSize), actual: size)
        }

        try? handle.seek(toOffset: 16)
        let table = (try? handle.read(upToCount: headerSize - 16)) ?? Data()
        guard table.count == headerSize - 16 else {
            return .unreadable(L.t("table PFS0 illisible", "PFS0 table cannot be read"))
        }

        let available = UInt64(size - Int64(headerSize))
        for index in 0..<count {
            let base = index * 24
            let offset = table.u64(base)
            let length = table.u64(base + 8)
            // Subtraction keeps a damaged 64-bit size from wrapping into range.
            if offset > available || length > available - offset {
                let end = offset.addingReportingOverflow(length)
                let needed = end.overflow ? UInt64.max : end.partialValue
                let missing = needed > available ? needed - available : 0
                return .incomplete(declared: size + Int64(clamping: missing), actual: size)
            }
        }
        return .ok
    }
}

private extension Data {
    nonisolated func u32(_ offset: Int) -> UInt32 {
        guard offset >= 0, offset + 4 <= count else { return 0 }
        return withUnsafeBytes { raw in
            UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: offset, as: UInt32.self))
        }
    }

    nonisolated func u64(_ offset: Int) -> UInt64 {
        guard offset >= 0, offset + 8 <= count else { return 0 }
        return withUnsafeBytes { raw in
            UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: offset, as: UInt64.self))
        }
    }
}
