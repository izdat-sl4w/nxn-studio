import SwiftUI

// MARK: - Mods tab

struct ModsView: View {
    @EnvironmentObject private var state: AppState
    @State private var showGamePicker = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PageHeader(title: "Mods",
                           subtitle: L.t("Mods installés et catalogue GameBanana",
                                         "Installed mods and the GameBanana catalogue")) {
                    if let game = state.selection, game.id.count == 16 {
                        GhostButton(title: L.t("Changer de jeu", "Change game"), icon: "arrow.left.arrow.right",
                                     compact: true) {
                            showGamePicker = true
                        }
                    }
                }

                if let game = state.selection, game.id.count == 16 {
                    GameModsContent(game: game)
                        .id(game.id)
                } else {
                    noGame
                }
            }
            .padding(.horizontal, 30)
            .padding(.bottom, 34)
            .frame(maxWidth: state.navigationStyle == .dock ? .infinity : 1160, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.hidden)
        .sheet(isPresented: $showGamePicker) {
            GamePickerSheet()
                .environmentObject(state)
        }
    }

    private var noGame: some View {
        Panel {
            VStack(spacing: 14) {
                Image(systemName: "puzzlepiece.extension")
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(Theme.ember)
                Text(L.t("Choisissez un jeu pour voir ses mods",
                         "Pick a game to see its mods"))
                    .font(.display(18, weight: .semibold))
                    .foregroundStyle(Theme.text)
                Text(L.t("Les mods sont rangés par jeu et installés en superposition du RomFS : le jeu les charge au prochain lancement.",
                         "Mods are kept per game and installed as a RomFS overlay: the game loads them at its next launch."))
                    .font(.label(11))
                    .foregroundStyle(Theme.textTertiary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
                HStack(spacing: 10) {
                    PrimaryButton(title: L.t("Choisir un jeu", "Choose a game"), icon: "gamecontroller") {
                        showGamePicker = true
                    }
                    GhostButton(title: L.t("Bibliothèque", "Library"), icon: "square.grid.2x2") {
                        state.route = .library
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 26)
        }
    }
}

// MARK: - One game

private struct GameModsContent: View {
    let game: Game
    @EnvironmentObject private var state: AppState

    @State private var linkQuery = ""
    @State private var linkResults: [GBGame] = []
    @State private var linking = false
    @State private var linkError: String?

    @State private var query = ""
    @State private var appliedQuery = ""
    @State private var sort: GameBanana.Sort = .newest
    @State private var feed: [GBMod] = []
    @State private var page = 1
    @State private var complete = true
    @State private var loading = false
    @State private var feedError: String?

    @State private var detailMod: GBMod?
    @State private var modToDelete: ModStore.Mod?

    private var link: GBLink? { state.gbLink(for: game.id) }
    private var installed: [ModStore.Mod] { state.mods.mods(for: game.id) }

    private var browseKey: String {
        "\(game.id)|\(link?.gameID ?? 0)|\(appliedQuery)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            gameBar
            if let link {
                linkedHeader(link)
            } else {
                linkPanel
            }
            installedPanel
            if let link {
                browsePanel(link)
            }
        }
        .task(id: game.id) {
            linkQuery = game.name
            if link == nil, linkResults.isEmpty { await searchLink(auto: true) }
        }
        .sheet(item: $detailMod) { mod in
            ModDetailSheet(mod: mod, game: game)
                .environmentObject(state)
        }
        .alert(L.t("Supprimer ce mod ?", "Delete this mod?"), isPresented: Binding(
            get: { modToDelete != nil },
            set: { if !$0 { modToDelete = nil } }
        )) {
            Button(L.t("Supprimer", "Delete"), role: .destructive) {
                if let mod = modToDelete { state.mods.remove(mod) }
                modToDelete = nil
            }
            Button(L.t("Annuler", "Cancel"), role: .cancel) { modToDelete = nil }
        } message: {
            if let mod = modToDelete {
                Text(L.t("« \(mod.name) » sera retiré du disque.",
                         "“\(mod.name)” will be removed from disk."))
            }
        }
    }

    // MARK: Game bar

    private var gameBar: some View {
        Panel(padding: 14) {
            HStack(spacing: 12) {
                GameCover(game: game, height: 46)
                    .frame(width: 46, height: 46)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(game.name)
                        .font(.display(17, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    Text(verbatim: "\(game.platformLabel) · \(game.id)")
                        .font(.mono(8.5))
                        .foregroundStyle(Theme.textTertiary)
                }
                Spacer(minLength: 8)
                Chip(text: installed.isEmpty
                     ? L.t("aucun mod", "no mod")
                     : L.t("\(installed.count) mod\(installed.count > 1 ? "s" : "")",
                           "\(installed.count) mod\(installed.count > 1 ? "s" : "")"),
                     icon: "puzzlepiece.extension", color: installed.isEmpty ? Theme.textTertiary : Theme.mint)
            }
        }
    }

    // MARK: GameBanana link

    private func linkedHeader(_ link: GBLink) -> some View {
        Panel(padding: 14) {
            HStack(spacing: 12) {
                AsyncImage(url: link.iconURL.flatMap(URL.init(string:))) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    RoundedRectangle(cornerRadius: 8).fill(Theme.fill(0.06))
                }
                .frame(width: 34, height: 34)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(L.t("Page GameBanana", "GameBanana page"))
                        .font(.label(8.5))
                        .foregroundStyle(Theme.textTertiary)
                    Text(link.name)
                        .font(.label(11.5, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if let url = URL(string: "https://gamebanana.com/games/\(link.gameID)") {
                    Link(destination: url) {
                        HStack(spacing: 4) {
                            Text("GameBanana")
                            Image(systemName: "arrow.up.right")
                        }
                        .font(.label(9.5, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                    }
                }
                Button(L.t("Changer", "Change")) {
                    state.unlinkGameBanana(game.id)
                    linkResults = []
                    linkQuery = game.name
                    Task { await searchLink(auto: false) }
                }
                .buttonStyle(.plain)
                .font(.label(9.5, weight: .medium))
                .foregroundStyle(Theme.textTertiary)
            }
        }
    }

    private var linkPanel: some View {
        Panel(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                SectionLabel(text: "GameBanana")
                Text(L.t("Associez ce jeu à sa page GameBanana pour parcourir ses mods.",
                         "Link this game to its GameBanana page to browse its mods."))
                    .font(.label(10.5))
                    .foregroundStyle(Theme.textSecondary)

                HStack(spacing: 8) {
                    SearchField(text: $linkQuery,
                                placeholder: L.t("Nom du jeu sur GameBanana", "Game name on GameBanana"))
                    GhostButton(title: L.t("Chercher", "Search"), icon: "magnifyingglass", compact: true) {
                        Task { await searchLink(auto: false) }
                    }
                    .disabled(linking)
                }

                if linking {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(L.t("Recherche…", "Searching…")).font(.label(9.5)).foregroundStyle(Theme.textTertiary)
                    }
                } else if let linkError {
                    Text(linkError).font(.label(9.5)).foregroundStyle(Theme.warning)
                } else if !linkResults.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(linkResults.prefix(8)) { result in
                            Hairline()
                            HStack(spacing: 10) {
                                AsyncImage(url: result.iconURL) { image in
                                    image.resizable().scaledToFill()
                                } placeholder: {
                                    RoundedRectangle(cornerRadius: 6).fill(Theme.fill(0.05))
                                }
                                .frame(width: 26, height: 26)
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                                VStack(alignment: .leading, spacing: 1) {
                                    Text(result._sName)
                                        .font(.label(10.5, weight: .medium))
                                        .foregroundStyle(Theme.text)
                                        .lineLimit(1)
                                    if let abbreviation = result._sAbbreviation, !abbreviation.isEmpty {
                                        Text(abbreviation)
                                            .font(.label(8.5))
                                            .foregroundStyle(Theme.textTertiary)
                                    }
                                }
                                Spacer(minLength: 8)
                                Button(L.t("Associer", "Link")) {
                                    state.linkGameBanana(result, to: game.id)
                                    linkResults = []
                                }
                                .buttonStyle(.plain)
                                .font(.label(9.5, weight: .semibold))
                                .foregroundStyle(Theme.ember)
                            }
                            .padding(.vertical, 7)
                        }
                    }
                }
            }
        }
    }

    private func searchLink(auto: Bool) async {
        let term = linkQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return }
        linking = true
        linkError = nil
        defer { linking = false }
        do {
            let results = try await state.gameBanana.searchGames(term)
            linkResults = results
            if auto, let best = GameBanana.bestGame(for: game.name, in: results),
               TitleMatcher.normalize(best._sName) == TitleMatcher.normalize(game.name) {
                state.linkGameBanana(best, to: game.id)
                linkResults = []
            } else if results.isEmpty {
                linkError = L.t("Aucun jeu trouvé. Essayez « \(game.name) ».",
                                "No game found. Try “\(game.name)”.")
            }
        } catch {
            linkError = error.localizedDescription
        }
    }

    // MARK: Installed

    private var installedPanel: some View {
        Panel(padding: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    SectionLabel(text: L.t("Installés", "Installed"))
                    Text(verbatim: "\(installed.count)")
                        .font(.numeral(9, weight: .bold))
                        .foregroundStyle(Theme.textTertiary)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Capsule().fill(Theme.fill(0.05)))
                    Spacer()
                    Button {
                        state.mods.applyOverlay(titleID: game.id)
                    } label: {
                        Label(L.t("Réappliquer", "Re-apply"), systemImage: "arrow.clockwise")
                            .font(.label(9, weight: .medium))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 10)

                if installed.isEmpty {
                    Hairline()
                    VStack(spacing: 7) {
                        Text(L.t("Aucun mod installé pour ce jeu.",
                                 "No mod installed for this game."))
                            .font(.label(10.5))
                            .foregroundStyle(Theme.textSecondary)
                        Text(L.t("Installez-en depuis le catalogue GameBanana ci-dessous.",
                                 "Install one from the GameBanana catalogue below."))
                            .font(.label(9))
                            .foregroundStyle(Theme.textTertiary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                } else {
                    ForEach(installed) { mod in
                        Hairline().padding(.leading, 16)
                        InstalledModRow(mod: mod, compact: false,
                                        onToggle: { state.mods.setEnabled(mod, enabled: $0) },
                                        onReveal: { state.mods.reveal(mod) },
                                        onDelete: { modToDelete = mod })
                    }
                }

                Hairline()
                Text(L.t("Les mods sont appliqués au prochain lancement du jeu. Un mod avec du code est préparé automatiquement.",
                         "Mods apply at the game's next launch. A mod with code is prepared automatically."))
                    .font(.label(8.5))
                    .foregroundStyle(Theme.textTertiary)
                    .padding(.horizontal, 16).padding(.vertical, 9)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: Catalogue

    private func browsePanel(_ link: GBLink) -> some View {
        Panel(padding: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    SectionLabel(text: L.t("Catalogue", "Catalogue"))
                    Spacer(minLength: 8)
                    sortPicker
                }
                .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 8)

                HStack(spacing: 8) {
                    SearchField(text: $query, placeholder: L.t("Chercher dans ce jeu", "Search this game"))
                    GhostButton(title: L.t("Chercher", "Search"), icon: "magnifyingglass", compact: true) {
                        appliedQuery = query
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 10)

                if let feedError {
                    Text(feedError)
                        .font(.label(9.5))
                        .foregroundStyle(Theme.warning)
                        .padding(.horizontal, 16).padding(.bottom, 10)
                }

                if feed.isEmpty {
                    if loading {
                        ProgressView().controlSize(.small).padding(.vertical, 26)
                    } else {
                        Text(appliedQuery.isEmpty
                             ? L.t("Aucun mod à afficher.", "No mod to show.")
                             : L.t("Aucun résultat pour « \(appliedQuery) ».", "No result for “\(appliedQuery)”."))
                            .font(.label(10))
                            .foregroundStyle(Theme.textTertiary)
                            .padding(.vertical, 24)
                    }
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 12)], spacing: 12) {
                        ForEach(feed) { mod in
                            ModCard(mod: mod, game: game,
                                    installed: state.mods.isInstalled(gameBananaID: mod.id, titleID: game.id),
                                    busy: state.mods.busy["gb-\(mod.id)"],
                                    error: state.mods.errors["gb-\(mod.id)"],
                                    onOpen: { detailMod = mod },
                                    onInstall: { install(mod) })
                        }
                    }
                    .padding(.horizontal, 16)

                    HStack {
                        Spacer()
                        if loading {
                            ProgressView().controlSize(.small)
                        } else if !complete {
                            GhostButton(title: L.t("Charger plus", "Load more"), icon: "arrow.down.circle") {
                                page += 1
                                Task { await loadFeed(reset: false) }
                            }
                        }
                        Spacer()
                    }
                    .padding(.vertical, 14)
                }
            }
        }
        .task(id: browseKey) { await loadFeed(reset: true) }
    }

    private var sortPicker: some View {
        HStack(spacing: 2) {
            ForEach(GameBanana.Sort.allCases) { option in
                Button(option.label) {
                    guard sort != option else { return }
                    sort = option
                    feed = []
                    page = 1
                    complete = true
                    Task { await loadFeed(reset: true) }
                }
                .buttonStyle(.plain)
                .font(.label(9, weight: .medium))
                .foregroundStyle(sort == option ? Theme.text : Theme.textTertiary)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(sort == option ? Theme.fill(0.09) : .clear)
                )
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.inset))
    }

    private func loadFeed(reset: Bool) async {
        guard let link else { return }
        if reset { page = 1 }
        loading = true
        feedError = nil
        defer { loading = false }
        do {
            // GameBanana has no all-time popularity sort for a game: its
            // "default" feed mixes featured old mods with new ones. Popular
            // ranks a pool of those pages by likes, then views, so the tab
            // really surfaces liked mods instead of the newest list again.
            if appliedQuery.isEmpty && sort == .popular {
                feed = try await popularPool(gameID: link.gameID)
                complete = true
                return
            }

            let result = appliedQuery.isEmpty
                ? try await state.gameBanana.mods(game: link.gameID, page: page, sort: sort)
                : try await state.gameBanana.searchMods(game: link.gameID, query: appliedQuery, page: page)
            let records = result._aRecords ?? []
            if reset {
                feed = records
                page = 1
            } else {
                let known = Set(feed.map(\.id))
                feed += records.filter { !known.contains($0.id) }
            }
            complete = result._aMetadata?._bIsComplete ?? records.isEmpty
        } catch {
            feedError = error.localizedDescription
        }
    }

    private func popularPool(gameID: Int) async throws -> [GBMod] {
        var byID: [Int: GBMod] = [:]
        for page in 1...4 {
            let feed = try await state.gameBanana.mods(game: gameID, page: page, sort: .popular)
            for mod in feed._aRecords ?? [] { byID[mod.id] = mod }
        }
        return GameBanana.rankedByLikes(Array(byID.values))
    }

    private func install(_ mod: GBMod) {
        Task {
            do {
                let detail = try await state.gameBanana.detail(mod: mod.id)
                guard let file = detail._aFiles?.first(where: { $0.downloadURL != nil }) else {
                    state.mods.setError(L.t("Ce mod n'a pas de fichier téléchargeable.",
                                            "This mod has no downloadable file."),
                                        for: "gb-\(mod.id)")
                    return
                }
                _ = await state.mods.install(file: file, modID: mod.id, name: mod._sName,
                                             author: mod.author, version: mod._sVersion,
                                             for: game, repo: state.repo.isValid ? state.repo.url : nil)
            } catch {
                state.mods.setError(error.localizedDescription, for: "gb-\(mod.id)")
            }
        }
    }
}

// MARK: - Mod card

private struct ModCard: View {
    let mod: GBMod
    let game: Game
    let installed: Bool
    let busy: String?
    let error: String?
    let onOpen: () -> Void
    let onInstall: () -> Void

    @State private var hover = false

    var body: some View {
        Panel(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Button(action: onOpen) {
                    AsyncImage(url: mod.imageURL) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        ZStack {
                            Theme.fill(0.04)
                            Image(systemName: "photo")
                                .font(.system(size: 16))
                                .foregroundStyle(Theme.textTertiary)
                        }
                    }
                    .frame(height: 112)
                    .frame(maxWidth: .infinity)
                    .clipped()
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                VStack(alignment: .leading, spacing: 6) {
                    Text(mod._sName)
                        .font(.label(10.5, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .frame(height: 30, alignment: .topLeading)

                    HStack(spacing: 4) {
                        Text(mod.author ?? L.t("Auteur inconnu", "Unknown author"))
                            .lineLimit(1)
                        if let category = mod.category {
                            Text("·")
                            Text(category).lineLimit(1)
                        }
                    }
                    .font(.label(8.5))
                    .foregroundStyle(Theme.textTertiary)

                    HStack(spacing: 8) {
                        HStack(spacing: 3) {
                            Image(systemName: "heart.fill").font(.system(size: 7))
                            Text(verbatim: "\(mod._nLikeCount ?? 0)")
                        }
                        .font(.label(8.5))
                        .foregroundStyle(Theme.textTertiary)

                        Spacer(minLength: 4)

                        if installed {
                            Chip(text: L.t("Installé", "Installed"), icon: "checkmark",
                                 color: Theme.mint)
                        } else if let busy {
                            HStack(spacing: 5) {
                                ProgressView().controlSize(.mini)
                                Text(busy).font(.label(8.5)).foregroundStyle(Theme.textTertiary)
                            }
                        } else {
                            Button(action: onInstall) {
                                HStack(spacing: 4) {
                                    Image(systemName: "arrow.down.circle.fill").font(.system(size: 9))
                                    Text(L.t("Installer", "Install")).font(.label(9, weight: .semibold))
                                }
                                .foregroundStyle(Theme.ember)
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(Capsule().fill(Theme.ember.opacity(hover ? 0.18 : 0.10)))
                            }
                            .buttonStyle(.plain)
                            .onHover { hover = $0 }
                        }
                    }
                    .frame(height: 18)

                    if let error {
                        Text(error)
                            .font(.label(8))
                            .foregroundStyle(Theme.warning)
                            .lineLimit(2)
                    }
                }
                .padding(10)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
    }
}

// MARK: - Installed row (Mods tab and Build page)

struct InstalledModRow: View {
    let mod: ModStore.Mod
    var compact: Bool = false
    let onToggle: (Bool) -> Void
    let onReveal: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button { onToggle(!mod.enabled) } label: {
                MiniSwitch(isOn: mod.enabled)
            }
            .buttonStyle(.plain)
            .help(mod.enabled ? L.t("Désactiver", "Disable") : L.t("Activer", "Enable"))

            VStack(alignment: .leading, spacing: 1) {
                Text(mod.name)
                    .font(.label(10.5, weight: .medium))
                    .foregroundStyle(mod.enabled ? Theme.text : Theme.textSecondary)
                    .lineLimit(1)
                Text(verbatim: "\(mod.author ?? L.t("Auteur inconnu", "Unknown author")) · "
                     + ByteCountFormatter.string(fromByteCount: mod.bytes, countStyle: .file))
                    .font(.label(8.5))
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
            }

            if mod.hasCode {
                Chip(text: L.t("code", "code"), icon: "chevron.left.forwardslash.chevron.right",
                     color: Theme.violet)
            }
            if let note = mod.note {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(Theme.warning)
                    .help(note)
            }

            Spacer(minLength: 6)

            Button(action: onReveal) {
                Image(systemName: "folder")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(Theme.textTertiary)
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .help(L.t("Afficher dans le Finder", "Show in Finder"))

            Button(action: onDelete) {
                Image(systemName: "trash")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(Theme.textTertiary)
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .help(L.t("Supprimer", "Delete"))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, compact ? 7 : 8)
        .opacity(mod.enabled ? 1 : 0.62)
    }
}

// MARK: - Build page summary

struct ModsSummaryPanel: View {
    let game: Game
    @EnvironmentObject private var state: AppState
    @State private var modToDelete: ModStore.Mod?

    private var mods: [ModStore.Mod] { state.mods.mods(for: game.id) }

    var body: some View {
        Panel(padding: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    SectionLabel(text: "Mods")
                    Text(verbatim: "\(mods.filter(\.enabled).count)/\(mods.count)")
                        .font(.numeral(9, weight: .bold))
                        .foregroundStyle(Theme.textTertiary)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Capsule().fill(Theme.fill(0.05)))
                    Spacer()
                    GhostButton(title: "GameBanana", icon: "arrow.up.right", compact: true) {
                        state.openMods(for: game)
                    }
                }
                .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 10)

                if mods.isEmpty {
                    Hairline()
                    HStack(spacing: 8) {
                        Text(L.t("Aucun mod pour ce jeu.", "No mod for this game."))
                            .font(.label(9.5))
                            .foregroundStyle(Theme.textTertiary)
                        Spacer()
                        Button(L.t("Parcourir", "Browse")) { state.openMods(for: game) }
                            .buttonStyle(.plain)
                            .font(.label(9.5, weight: .semibold))
                            .foregroundStyle(Theme.ember)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 11)
                } else {
                    ForEach(mods) { mod in
                        Hairline().padding(.leading, 16)
                        InstalledModRow(mod: mod, compact: true,
                                        onToggle: { state.mods.setEnabled(mod, enabled: $0) },
                                        onReveal: { state.mods.reveal(mod) },
                                        onDelete: { modToDelete = mod })
                    }
                }

                Hairline()
                Text(L.t("Chargez les mods au prochain lancement du jeu. Le RomFS du jeu n'est pas modifié.",
                         "Mods load at the game's next launch. The game's RomFS is not modified."))
                    .font(.label(8.5))
                    .foregroundStyle(Theme.textTertiary)
                    .padding(.horizontal, 16).padding(.vertical, 9)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .alert(L.t("Supprimer ce mod ?", "Delete this mod?"), isPresented: Binding(
            get: { modToDelete != nil },
            set: { if !$0 { modToDelete = nil } }
        )) {
            Button(L.t("Supprimer", "Delete"), role: .destructive) {
                if let mod = modToDelete { state.mods.remove(mod) }
                modToDelete = nil
            }
            Button(L.t("Annuler", "Cancel"), role: .cancel) { modToDelete = nil }
        } message: {
            if let mod = modToDelete {
                Text(L.t("« \(mod.name) » sera retiré du disque.",
                         "“\(mod.name)” will be removed from disk."))
            }
        }
    }
}

// MARK: - Detail sheet

private struct ModDetailSheet: View {
    let mod: GBMod
    let game: Game

    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var detail: GBModDetail?
    @State private var loading = true
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                AsyncImage(url: mod.imageURL) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    RoundedRectangle(cornerRadius: 8).fill(Theme.fill(0.05))
                }
                .frame(width: 132, height: 78)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text(detail?._sName ?? mod._sName)
                        .font(.display(18, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .lineLimit(2)
                    Text(mod.author ?? L.t("Auteur inconnu", "Unknown author"))
                        .font(.label(9.5))
                        .foregroundStyle(Theme.textTertiary)
                    if let category = detail?.category ?? mod.category {
                        Text(category)
                            .font(.label(8.5))
                            .foregroundStyle(Theme.textTertiary)
                    }
                }
                Spacer(minLength: 0)
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Theme.textTertiary)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
            }
            .padding(18)

            Hairline()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if loading {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(L.t("Chargement…", "Loading…"))
                                .font(.label(10)).foregroundStyle(Theme.textTertiary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                    } else if let detail {
                        if !detail.plainText.isEmpty {
                            Text(detail.plainText)
                                .font(.label(10.5))
                                .foregroundStyle(Theme.textSecondary)
                                .lineSpacing(2.5)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        if let files = detail._aFiles, !files.isEmpty {
                            SectionLabel(text: L.t("Fichiers", "Files"))
                            VStack(spacing: 0) {
                                ForEach(files) { file in
                                    Hairline()
                                    HStack(spacing: 10) {
                                        Image(systemName: "shippingbox.fill")
                                            .font(.system(size: 10))
                                            .foregroundStyle(Theme.textTertiary)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(file._sFile)
                                                .font(.label(10, weight: .medium))
                                                .foregroundStyle(Theme.text)
                                                .lineLimit(1)
                                            Text(file.sizeLabel)
                                                .font(.label(8.5))
                                                .foregroundStyle(Theme.textTertiary)
                                        }
                                        Spacer(minLength: 8)
                                        if state.mods.isInstalled(gameBananaID: mod.id, titleID: game.id) {
                                            Chip(text: L.t("Installé", "Installed"), icon: "checkmark", color: Theme.mint)
                                        } else if let busy = state.mods.busy["gb-\(mod.id)"] {
                                            Text(busy).font(.label(9)).foregroundStyle(Theme.textTertiary)
                                        } else {
                                            Button(L.t("Installer", "Install")) {
                                                Task {
                                                    _ = await state.mods.install(
                                                        file: file, modID: mod.id, name: mod._sName,
                                                        author: mod.author, version: mod._sVersion,
                                                        for: game,
                                                        repo: state.repo.isValid ? state.repo.url : nil)
                                                    if state.mods.isInstalled(gameBananaID: mod.id, titleID: game.id) {
                                                        dismiss()
                                                    }
                                                }
                                            }
                                            .buttonStyle(.plain)
                                            .font(.label(9.5, weight: .semibold))
                                            .foregroundStyle(Theme.ember)
                                        }
                                    }
                                    .padding(.vertical, 8)
                                }
                            }
                        } else {
                            Text(L.t("Aucun fichier publié pour ce mod.",
                                     "No file published for this mod."))
                                .font(.label(10))
                                .foregroundStyle(Theme.textTertiary)
                        }

                        if let error = state.mods.errors["gb-\(mod.id)"] {
                            Text(error).font(.label(9)).foregroundStyle(Theme.warning)
                        }
                    } else if let error {
                        Text(error).font(.label(10)).foregroundStyle(Theme.warning)
                    }
                }
                .padding(18)
            }

            Hairline()
            HStack {
                if let error {
                    Text(error).font(.label(8.5)).foregroundStyle(Theme.warning).lineLimit(2)
                }
                Spacer()
                if let url = mod.profileURL {
                    Link(destination: url) {
                        HStack(spacing: 4) {
                            Text(L.t("Ouvrir sur GameBanana", "Open on GameBanana"))
                            Image(systemName: "arrow.up.right")
                        }
                        .font(.label(9.5, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                    }
                }
            }
            .padding(.horizontal, 18).padding(.vertical, 12)
        }
        .frame(width: 620, height: 560)
        .background(Theme.panel)
        .task {
            do {
                detail = try await state.gameBanana.detail(mod: mod.id)
            } catch {
                self.error = error.localizedDescription
            }
            loading = false
        }
    }
}

// MARK: - Game picker

private struct GamePickerSheet: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var games: [Game] {
        let term = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !term.isEmpty else { return state.games }
        return state.games.filter {
            $0.name.lowercased().contains(term) || $0.id.lowercased().contains(term)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L.t("Choisir un jeu", "Choose a game"))
                    .font(.display(17, weight: .semibold))
                    .foregroundStyle(Theme.text)
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Theme.textTertiary)
                }
                .buttonStyle(.plain)
            }
            SearchField(text: $query, placeholder: L.t("Rechercher un jeu", "Search a game"))
                .frame(width: 280)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(games) { game in
                        Hairline()
                        Button {
                            state.selection = game
                            dismiss()
                        } label: {
                            HStack(spacing: 10) {
                                GameCover(game: game, height: 34)
                                    .frame(width: 34, height: 34)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(game.name)
                                        .font(.label(10.5, weight: .medium))
                                        .foregroundStyle(Theme.text)
                                        .lineLimit(1)
                                    Text(verbatim: "\(game.platformLabel) · \(game.id)")
                                        .font(.mono(8))
                                        .foregroundStyle(Theme.textTertiary)
                                }
                                Spacer()
                                if state.selection?.id == game.id {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(Theme.ember)
                                }
                            }
                            .padding(.vertical, 7)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(18)
        .frame(width: 460, height: 520)
        .background(Theme.panel)
    }
}
