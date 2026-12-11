import XCTest
@testable import NXNStudio

final class LogicTests: XCTestCase {
    // MARK: Update versions

    func testVersionComparison() {
        XCTAssertEqual(UpdateService.compare("1.2.0", "1.1.0"), 1)
        XCTAssertEqual(UpdateService.compare("1.10.0", "1.9.9"), 1)
        XCTAssertEqual(UpdateService.compare("1.0", "1.0.0"), 0)
        XCTAssertEqual(UpdateService.compare("2.0", "2.0.1"), -1)
    }

    // MARK: Package selection

    func testPackageClassification() {
        let base = BuildContent.titleID(in: "[Game] Mario Kart 8 Deluxe [0100152000022000][v0].nsp")
        XCTAssertEqual(base, "0100152000022000")
        XCTAssertEqual(BuildContent.versionToken(in: "[Game] X [0100152000022000][v1441792].nsp"), "v1441792")
        XCTAssertNil(BuildContent.versionToken(in: "mod.nsp"))
    }

    func testPackagesBesideSortsKinds() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("nxn-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let names = [
            "[Game] Mario Kart [0100152000022000][v0].nsp",
            "[Update] Mario Kart [0100152000022000][v1441792].nsp",
            "[DLC] Mario Kart [0100152000023001][v0].nsp",
            "random-mod.nsp",
        ]
        for name in names {
            FileManager.default.createFile(atPath: folder.appendingPathComponent(name).path, contents: Data("x".utf8))
        }

        let source = folder.appendingPathComponent(names[0])
        let packages = BuildContent.packages(beside: source, baseID: "0100152000022000")

        XCTAssertEqual(packages.count, 4)
        XCTAssertEqual(packages.first?.kind, .base)
        XCTAssertTrue(packages.contains { $0.kind == .update })
        XCTAssertTrue(packages.contains { $0.kind == .dlc })
        XCTAssertTrue(packages.contains { $0.kind == .other })
    }

    func testUpdateIsNotADLC() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("nxn-kinds-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let base = "01006A800016E000"
        let names = [
            "[Game] Smash [\(base)][v0].nsp",
            "[Update] Smash [01006A800016E800][v2031616].nsp",
            "[DLC] Smash [01006A800016F002][v65536].nsp",
        ]
        for name in names {
            try writePFS0(at: folder.appendingPathComponent(name))
        }

        let packages = BuildContent.packages(beside: folder.appendingPathComponent(names[0]), baseID: base)
        XCTAssertEqual(packages.filter { $0.kind == .update }.count, 1)
        XCTAssertEqual(packages.filter { $0.kind == .dlc }.count, 1)
    }

    func testDLCFolderIsMergedOnce() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("nxn-dlc-\(UUID().uuidString)")
        let source = root.appendingPathComponent("game")
        let dlc = root.appendingPathComponent("dlc/wave 1")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dlc, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let base = "01006A800016E000"
        let baseFile = source.appendingPathComponent("[Game] Smash [\(base)][v0].nsp")
        try writePFS0(at: baseFile)
        try writePFS0(at: source.appendingPathComponent("[Update] Smash [01006A800016E800][v2031616].nsp"))
        let pack = dlc.appendingPathComponent("[DLC] Smash [01006A800016F002][v65536].nsp")
        try writePFS0(at: pack)

        let besideOnly = BuildContent.packages(beside: baseFile, baseID: base)
        XCTAssertEqual(besideOnly.count, 2)

        let merged = BuildContent.packages(beside: baseFile, baseID: base, dlcFolder: root.appendingPathComponent("dlc"))
        XCTAssertEqual(merged.count, 3)
        let dlcPaths = merged.filter { $0.kind == .dlc }
            .map { URL(fileURLWithPath: $0.path).resolvingSymlinksInPath().path }
        XCTAssertEqual(dlcPaths, [pack.resolvingSymlinksInPath().path])
        XCTAssertEqual(merged.filter { $0.kind == .base }.count, 1)
    }

    func testDLCFolderDuplicateIsIgnored() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("nxn-dup-\(UUID().uuidString)")
        let source = root.appendingPathComponent("game")
        let dlc = root.appendingPathComponent("dlc")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dlc, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let base = "01006A800016E000"
        let baseFile = source.appendingPathComponent("[Game] Smash [\(base)][v0].nsp")
        try writePFS0(at: baseFile)
        let packName = "[DLC] Smash [01006A800016F002][v65536].nsp"
        try writePFS0(at: source.appendingPathComponent(packName))
        try writePFS0(at: dlc.appendingPathComponent(packName))

        let merged = BuildContent.packages(beside: baseFile, baseID: base, dlcFolder: dlc)
        XCTAssertEqual(merged.filter { $0.kind == .dlc }.count, 1,
                       "the same DLC from two folders must be listed once")
    }

    // MARK: Package integrity

    func testPFS0Integrity() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("nxn-pfs0-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let whole = folder.appendingPathComponent("whole.nsp")
        let data = pfs0(payload: Data("abcd".utf8))
        try data.write(to: whole)
        XCTAssertEqual(PackageInspector.inspect(whole), .ok)

        let cut = folder.appendingPathComponent("cut.nsp")
        try data.prefix(data.count - 2).write(to: cut)
        XCTAssertEqual(PackageInspector.inspect(cut), .incomplete(declared: Int64(data.count), actual: Int64(data.count - 2)))
        XCTAssertEqual(PackageInspector.inspect(cut).missingBytes, 2)

        let headerOnly = folder.appendingPathComponent("header.nsp")
        try data.prefix(20).write(to: headerOnly)
        XCTAssertTrue(PackageInspector.inspect(headerOnly).isBlocking)

        let junk = folder.appendingPathComponent("junk.nsp")
        try Data("x".utf8).write(to: junk)
        XCTAssertTrue(PackageInspector.inspect(junk).isBlocking)
    }

    // MARK: Title matching (IGDB)

    func testTitleMatching() {
        let names = ["Mario Kart 8 Deluxe", "Mario Kart 8 Deluxe – Booster Course Pass"]
        XCTAssertEqual(TitleMatcher.normalize("Mario Kart 8 Deluxe™"), "mario kart 8 deluxe")
        XCTAssertGreaterThan(TitleMatcher.score(candidate: names[0], target: "mario kart 8 deluxe"), 0.9)
        XCTAssertLessThan(TitleMatcher.score(candidate: "Hades II", target: "Mario Kart 8 Deluxe"), 0.4)
    }

    // MARK: Commit classification

    func testCommitKinds() {
        XCTAssertEqual(RepoChangelog.kind(for: "fix: keep the HUD"), .fix)
        XCTAssertEqual(RepoChangelog.kind(for: "A pool texture no longer draws black"), .fix)
        XCTAssertEqual(RepoChangelog.kind(for: "Hades II renders 12% faster"), .perf)
        XCTAssertEqual(RepoChangelog.kind(for: "Hades II registers its update 1.0.1"), .feature)
        XCTAssertEqual(RepoChangelog.kind(for: "The uniform copy thread hands off"), .other)
    }

    // MARK: Environment

    func testHomebrewComesFirstInPath() {
        let path = ShellRunner.environment()["PATH"] ?? ""
        let entries = path.split(separator: ":").map(String.init)
        guard let brew = entries.firstIndex(of: "/opt/homebrew/bin"),
              let system = entries.firstIndex(of: "/usr/bin") else {
            return XCTFail("PATH incomplet : \(path)")
        }
        XCTAssertLessThan(brew, system, "Homebrew doit précéder /usr/bin")
    }

    // MARK: Checkout detection

    func testRepoInspection() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("nxn-repo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("scripts"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("dm/games"), withIntermediateDirectories: true)
        FileManager.default.createFile(
            atPath: folder.appendingPathComponent("scripts/build_ipa_from_nsp.py").path,
            contents: Data("print('x')".utf8))

        let status = RepoInspector.inspect(folder)
        XCTAssertTrue(status.isValid, status.message)

        let missing = RepoInspector.inspect(folder.appendingPathComponent("absent"))
        XCTAssertFalse(missing.isValid)
    }

    // MARK: Build arguments

    func testBuildArgumentsCarryFlags() {
        var options = BuildOptions()
        options.platform = .macApp
        options.keepExtracted = true
        options.romfsSeparate = true
        options.packageVersion = "v1441792"

        let args = options.arguments()
        XCTAssertTrue(args.contains("--platform"))
        XCTAssertTrue(args.contains("mac-app"))
        XCTAssertTrue(args.contains("--romfs"))
        XCTAssertTrue(args.contains("--keep-extracted"))
        XCTAssertTrue(args.contains("v1441792"))
    }
}

// MARK: - Hardening

extension LogicTests {
    func testHomebrewInstallerHash() throws {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("brew-\(UUID().uuidString).sh")
        try Data("abc".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        let good = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        XCTAssertTrue(SetupService.verifyInstaller(at: file, expectedSHA256: good))
        XCTAssertFalse(SetupService.verifyInstaller(at: file, expectedSHA256: String(repeating: "0", count: 64)))
    }

    func testUpdateHostAllowList() {
        XCTAssertTrue(UpdateService.isAllowedDownloadHost(URL(string: "https://github.com/a/b")!))
        XCTAssertTrue(UpdateService.isAllowedDownloadHost(URL(string: "https://objects.githubusercontent.com/x")!))
        XCTAssertFalse(UpdateService.isAllowedDownloadHost(URL(string: "https://evil.example/x.dmg")!))
        XCTAssertFalse(UpdateService.isAllowedDownloadHost(URL(string: "http://github.com/x")!))
    }

    func testSearchTermSanitizer() {
        let raw = "Zelda;\n new\r\t\"Game\" \\  "
        let clean = IGDB.sanitizedSearchTerm(raw)
        XCTAssertFalse(clean.contains(";"))
        XCTAssertFalse(clean.contains("\n"))
        XCTAssertFalse(clean.contains("\r"))
        XCTAssertFalse(clean.contains("\""))
        XCTAssertFalse(clean.contains("\\"))
    }

    func testOutputCollectorKeepsTail() {
        let collector = OutputCollector()
        let chunk = String(repeating: "x", count: 1024) + "\n"
        for _ in 0..<2200 { collector.feed(Data(chunk.utf8)) }
        collector.feed(Data("LAST LINE\n".utf8))
        collector.finish()
        XCTAssertLessThanOrEqual(collector.output.utf8.count, 2 * 1024 * 1024 + 64)
        XCTAssertTrue(collector.output.contains("LAST LINE"))
    }

    func testSafeIdentifier() {
        XCTAssertFalse(BuildRunner.safeIdentifier(nil).contains("/"))
        XCTAssertNotEqual(BuildRunner.safeIdentifier("../x"), "../x")
        XCTAssertEqual(BuildRunner.safeIdentifier("0100152000022000"), "0100152000022000")
    }

    func testGameBundleIdentifier() {
        XCTAssertTrue(LauncherStore.isGameBundleID("org.nxnative.0100152000022000"))
        XCTAssertFalse(LauncherStore.isGameBundleID("org.nxnative.xyz"))
        XCTAssertFalse(LauncherStore.isGameBundleID("studio.nxnative.client"))
        XCTAssertFalse(LauncherStore.isGameBundleID("org.nxnative.010015200002200"))
    }

    func testGitSecurityFlags() {
        XCTAssertTrue(RepoUpdate.gitSecurityFlags.contains("core.fsmonitor=false"))
        XCTAssertTrue(RepoUpdate.gitSecurityFlags.contains("core.hooksPath=/dev/null"))
    }

    func testPythonExecutableExists() {
        let python = BuildRunner.pythonExecutable()
        XCTAssertNotNil(python)
        if let python { XCTAssertTrue(FileManager.default.isExecutableFile(atPath: python)) }
    }
}

// MARK: - PFS0 fixtures

private func le32(_ value: UInt32) -> Data {
    withUnsafeBytes(of: value.littleEndian) { Data($0) }
}

private func le64(_ value: UInt64) -> Data {
    withUnsafeBytes(of: value.littleEndian) { Data($0) }
}

/// A minimal one-file NSP: header, entry table, one NUL name, payload.
private func pfs0(payload: Data) -> Data {
    var data = Data("PFS0".utf8)
    data.append(le32(1))            // one entry
    data.append(le32(1))            // one NUL in the name table
    data.append(le32(0))            // reserved
    data.append(le64(0))            // entry offset, from the payload
    data.append(le64(UInt64(payload.count)))
    data.append(le32(0))            // name offset
    data.append(le32(0))            // reserved
    data.append(0)                  // name table
    data.append(payload)
    return data
}

private func writePFS0(at url: URL, payload: Data = Data("abcd".utf8)) throws {
    try pfs0(payload: payload).write(to: url)
}
