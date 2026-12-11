import XCTest
@testable import NXNStudio

final class ModsTests: XCTestCase {
    private let smash = "01006A800016E000"

    // MARK: Names

    func testModSlug() {
        XCTAssertEqual(ModInstaller.slug("Boomerang Luigi"), "boomerang-luigi")
        XCTAssertEqual(ModInstaller.slug("  Pokémon™  Compass! "), "pokemon-compass")
        XCTAssertEqual(ModInstaller.slug("///"), "mod")
        XCTAssertLessThanOrEqual(ModInstaller.slug(String(repeating: "a", count: 200)).count, 60)
    }

    func testTitleIDInParentheses() {
        XCTAssertEqual(BuildContent.titleID(in: "[Game] Super Smash Bros. Ultimate (01006A800016E000)(v0).nsp"),
                       "01006A800016E000")
    }

    // MARK: Install

    func testLooseRomFSTreeInstalls() throws {
        let root = try temporary("mods")
        let tree = root.appendingPathComponent("Boomerang Luigi")
        let fighter = tree.appendingPathComponent("fighter/luigi/model")
        try FileManager.default.createDirectory(at: fighter, withIntermediateDirectories: true)
        try Data([0x01, 0x02]).write(to: fighter.appendingPathComponent("body.nutexb"))
        try Data("{\"name\":\"Boomerang Luigi\"}".utf8).write(to: tree.appendingPathComponent("config.json"))

        let archive = try zip(tree, named: "luigi")
        let mods = root.appendingPathComponent("store")

        let mod = try ModInstaller.install(archive: archive, titleID: smash, name: "Boomerang Luigi",
                                           author: "bibi", version: "1.0", gameBananaID: 754734,
                                           sourceFile: "luigi.zip", root: mods, repo: nil)

        XCTAssertEqual(mod.id, "boomerang-luigi-754734")
        let folder = mods.appendingPathComponent(smash).appendingPathComponent(mod.id)
        let romfs = folder.appendingPathComponent("romfs")
        XCTAssertTrue(FileManager.default.fileExists(atPath: romfs.appendingPathComponent("fighter/luigi/model/body.nutexb").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: romfs.appendingPathComponent("config.json").path),
                       "mod-manager metadata stays outside the RomFS")
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("mod.json").path))
        XCTAssertTrue(mod.enabled)
        XCTAssertFalse(mod.hasCode)
    }

    func testRomFSAndExeFSInstall() throws {
        let root = try temporary("code")
        let tree = root.appendingPathComponent("Plugin Mod")
        let romfs = tree.appendingPathComponent("romfs/ui")
        let exefs = tree.appendingPathComponent("exefs")
        try FileManager.default.createDirectory(at: romfs, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: exefs, withIntermediateDirectories: true)
        try Data([0xAA]).write(to: romfs.appendingPathComponent("Layout.bin"))
        try Data("NSO0-plugin".utf8).write(to: exefs.appendingPathComponent("subsdk1"))

        let archive = try zip(tree, named: "plugin")
        let mods = root.appendingPathComponent("store")
        let mod = try ModInstaller.install(archive: archive, titleID: smash, name: "Plugin Mod",
                                           author: nil, version: nil, gameBananaID: 42,
                                           sourceFile: "plugin.zip", root: mods, repo: nil)

        let folder = mods.appendingPathComponent(smash).appendingPathComponent(mod.id)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("romfs/ui/Layout.bin").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("exefs/subsdk1").path))
        XCTAssertTrue(mod.hasCode)
        XCTAssertNotNil(mod.note, "the code cannot be prepared without the checkout")
    }

    func testAtmosphereContentsLayout() throws {
        let root = try temporary("contents")
        let tree = root.appendingPathComponent("Mod")
        let romfs = tree.appendingPathComponent("contents/\(smash.uppercased())/romfs")
        try FileManager.default.createDirectory(at: romfs, withIntermediateDirectories: true)
        try Data([0x01]).write(to: romfs.appendingPathComponent("a.bin"))

        let archive = try zip(tree, named: "contents")
        let mods = root.appendingPathComponent("store")
        let mod = try ModInstaller.install(archive: archive, titleID: smash, name: "Atmosphere",
                                           author: nil, version: nil, gameBananaID: nil,
                                           sourceFile: nil, root: mods, repo: nil)
        XCTAssertFalse(mod.note?.contains("DLC") == true)
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: mods.appendingPathComponent(smash).appendingPathComponent(mod.id)
                .appendingPathComponent("romfs/a.bin").path))
    }

    @MainActor
    func testInstalledModsReload() throws {
        let root = try temporary("reload")
        let tree = root.appendingPathComponent("Reload Mod")
        let romfs = tree.appendingPathComponent("romfs")
        try FileManager.default.createDirectory(at: romfs, withIntermediateDirectories: true)
        try Data([0x42]).write(to: romfs.appendingPathComponent("file.bin"))

        let archive = try zip(tree, named: "reload")
        let storeRoot = root.appendingPathComponent("store")
        let mod = try ModInstaller.install(archive: archive, titleID: smash, name: "Reload Mod",
                                           author: "a", version: nil, gameBananaID: 7,
                                           sourceFile: nil, root: storeRoot, repo: nil)

        let store = ModStore(root: storeRoot)
        XCTAssertEqual(store.mods(for: smash).first?.id, mod.id)
        XCTAssertEqual(store.mods(for: smash).first?.name, "Reload Mod")
    }

    // MARK: env.txt

    func testOverlayTextKeepsOtherVariables() {
        let existing = "# écrit à la main\nDM_SAVE=1\nDM_ROMFS_OVERLAY=/old\n\n"
        let text = ModInstaller.overlayText(existing: existing,
                                            folders: [URL(fileURLWithPath: "/Mods/a"),
                                                      URL(fileURLWithPath: "/Mods/b")])
        XCTAssertEqual(text, "# écrit à la main\nDM_SAVE=1\nDM_ROMFS_OVERLAY=/Mods/a/romfs:/Mods/b/romfs\n")

        XCTAssertEqual(ModInstaller.overlayText(existing: "DM_SAVE=1\n", folders: []), "DM_SAVE=1\n")
        XCTAssertNil(ModInstaller.overlayText(existing: "DM_ROMFS_OVERLAY=/old\n", folders: []))
        XCTAssertNil(ModInstaller.overlayText(existing: nil, folders: []))
    }

    // MARK: GameBanana

    func testGameBananaFeedDecoding() throws {
        let json = """
        {"_aMetadata":{"_nRecordCount":17034,"_nPerpage":15,"_bIsComplete":false},
         "_aRecords":[{"_idRow":754734,"_sName":"Boomerang Luigi",
          "_sProfileUrl":"https://gamebanana.com/mods/754734",
          "_aPreviewMedia":{"_aImages":[{"_sType":"screenshot",
            "_sBaseUrl":"https://images.gamebanana.com/img/ss/mods",
            "_sFile":"6b.jpg","_sFile530":"530-90_6b.jpg"}]},
          "_aSubmitter":{"_sName":"bibi114514"},
          "_aRootCategory":{"_sName":"Skins"},
          "_nLikeCount":8,"_sVersion":""}]}
        """
        let feed = try JSONDecoder().decode(GBFeed.self, from: Data(json.utf8))
        let mod = try XCTUnwrap(feed._aRecords?.first)
        XCTAssertEqual(mod._sName, "Boomerang Luigi")
        XCTAssertEqual(mod.author, "bibi114514")
        XCTAssertEqual(mod.category, "Skins")
        XCTAssertEqual(mod.imageURL?.absoluteString,
                       "https://images.gamebanana.com/img/ss/mods/530-90_6b.jpg")
        XCTAssertEqual(feed._aMetadata?._bIsComplete, false)
    }

    func testPopularRankingByLikes() throws {
        let json = """
        {"_aRecords":[
          {"_idRow":1,"_sName":"A","_nLikeCount":5,"_nViewCount":100,"_tsDateAdded":3},
          {"_idRow":2,"_sName":"B","_nLikeCount":50,"_nViewCount":10,"_tsDateAdded":1},
          {"_idRow":3,"_sName":"C","_nLikeCount":10,"_nViewCount":900,"_tsDateAdded":2},
          {"_idRow":1,"_sName":"A again","_nLikeCount":7,"_nViewCount":100,"_tsDateAdded":3}]}
        """
        let feed = try JSONDecoder().decode(GBFeed.self, from: Data(json.utf8))
        let ranked = GameBanana.rankedByLikes(try XCTUnwrap(feed._aRecords))
        XCTAssertEqual(ranked.map(\.id), [2, 3, 1], "likes first, views break a tie, one entry per mod")
        XCTAssertEqual(ranked.last?._sName, "A again")
    }

    func testBestGameMatch() throws {
        let json = """
        {"_aRecords":[
          {"_idRow":5678,"_sName":"Super Smash Bros. Brawl"},
          {"_idRow":6498,"_sName":"Super Smash Bros. Ultimate"},
          {"_idRow":5683,"_sName":"Super Smash Bros. (3DS)"}]}
        """
        let feed = try JSONDecoder().decode(GBGameFeed.self, from: Data(json.utf8))
        let games = try XCTUnwrap(feed._aRecords)
        XCTAssertEqual(GameBanana.bestGame(for: "Super Smash Bros. Ultimate", in: games)?._idRow, 6498)
        XCTAssertNil(GameBanana.bestGame(for: "Mario Kart World", in: games))
    }

    // MARK: Helpers

    private func temporary(_ name: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("nxn-\(name)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func zip(_ folder: URL, named name: String) throws -> URL {
        let archive = folder.deletingLastPathComponent().appendingPathComponent("\(name).zip")
        let result = ShellRunner.runSync(["/usr/bin/ditto", "-c", "-k", "--sequesterRsrc",
                                          "--keepParent", folder.path, archive.path])
        XCTAssertTrue(result.succeeded, result.combined)
        return archive
    }
}
