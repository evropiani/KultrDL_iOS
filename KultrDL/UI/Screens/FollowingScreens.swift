import KultrDLCore
import SwiftUI

/** "From artists you follow" on Home, above the suggestions: only there when they released something lately. */
struct FollowedReleasesSection: View {
    @Environment(\.kultr) private var theme

    var body: some View {
        let graph = AppGraph.shared
        let releases = graph.follows.releases
        VStack(alignment: .leading, spacing: 0) {
            if !releases.isEmpty {
                SectionHeader("From artists you follow") {
                    Button { graph.actions.openLibrary(.following) } label: {
                        Text("See all")
                            .font(KFont.labelLarge)
                            .foregroundStyle(theme.colors.accent)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressScaleStyle())
                }
                Shelf(items: Array(releases.prefix(30))) { PickCard(pick: $0, showDate: true, download: true) }
            }
        }
        .onAppear { graph.follows.checkIfStale() }
    }
}

/** Library → Following: new releases to download with one tap, and the artists followed. */
struct FollowingPage: View {
    @Environment(\.kultr) private var theme

    var body: some View {
        let graph = AppGraph.shared
        let follows = graph.follows
        let releases = follows.releases
        let artists = follows.artists
        let suggested = Array(graph.recommender.artistsToFollow.prefix(12))
        let c = theme.colors
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if artists.isEmpty {
                    EmptyState(
                        icon: "person.crop.circle.badge.plus",
                        title: "No one followed yet",
                        message: "Follow artists and their new releases show up here and on Home, ready to download with one tap. Search for an artist, or choose “Follow artist” in any song's menu."
                    ) {
                        Pill("Find artists", icon: "magnifyingglass", accent: true) { graph.actions.search("") }
                    }
                } else {
                    SectionHeader("New releases") {
                        if follows.checking {
                            ProgressView().tint(c.accent).controlSize(.small).frame(minHeight: 44)
                        } else if releases.contains(where: { follows.state($0.collection) == .none }) {
                            Button { follows.download(releases.map(\.page)) } label: {
                                Text("Download all")
                                    .font(KFont.labelLarge)
                                    .foregroundStyle(c.accent)
                                    .frame(minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(PressScaleStyle())
                        }
                    }
                    if follows.failed && !follows.checking {
                        note("Couldn't look for new releases. Pull down to try again.")
                    } else if releases.isEmpty && !follows.checking {
                        note("Nothing new in the last \(Self.window(graph.settings.settings.releaseWindowDays)).")
                    }
                    ForEach(releases) { ReleaseRow(pick: $0) }
                    SectionHeader("Artists") {
                        Text("\(artists.count)").font(KFont.labelLarge).foregroundStyle(c.ink3)
                    }
                    ForEach(artists) { artist in
                        ArtistRow(artist: artist.ref, line: artist.at > 0 ? "Since \(Format.date(artist.at))" : nil)
                    }
                }
                if !suggested.isEmpty {
                    SectionHeader("Artists you play")
                    ForEach(suggested, id: \.id) { ArtistRow(artist: $0) }
                }
            }
            .padding(.bottom, 24)
        }
        .refreshable { await follows.check(force: true) }
        .onAppear { follows.checkIfStale() }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(KFont.bodyMedium)
            .foregroundStyle(theme.colors.ink3)
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
    }

    static func window(_ days: Int) -> String {
        switch days {
        case ...14: return "2 weeks"
        case ...31: return "month"
        default: return "3 months"
        }
    }
}

/** An artist: follow them, and everything they released, each with its download button. */
struct ArtistScreen: View {
    @Environment(\.kultr) private var theme
    let id: String
    @State private var albums: [Pick] = []
    @State private var singles: [Pick] = []
    @State private var compilations: [Pick] = []
    @State private var loaded = false
    @State private var error: String?

    var body: some View {
        let graph = AppGraph.shared
        let artist = graph.ui.artists[id]
        let c = theme.colors
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let artist {
                    VStack(spacing: 0) {
                        ArtworkFill(url: artist.pictureUrl, circle: true, label: artist.name, pixels: 600)
                            .frame(width: 180, height: 180)
                            .shadow(color: .black.opacity(c.dark ? 0.3 : 0.15), radius: 20, y: 10)
                        Eyebrow("Artist")
                            .padding(.top, 16)
                        Text(artist.name)
                            .font(KFont.headlineSmall)
                            .foregroundStyle(c.ink)
                            .multilineTextAlignment(.center)
                            .lineLimit(3)
                            .padding(.top, 4)
                        if let fans = ArtistRow.fans(artist) {
                            Text(fans).font(KFont.bodyMedium).foregroundStyle(c.ink2).padding(.top, 2)
                        }
                        FollowButton(artist: artist)
                            .padding(.top, 8)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 24)
                }
                if let error {
                    EmptyState(icon: "icloud.slash", title: "Couldn't open this", message: error)
                } else if !loaded {
                    LoadingView()
                } else if albums.isEmpty && singles.isEmpty && compilations.isEmpty {
                    EmptyState(icon: "square.stack", title: "No releases found")
                } else {
                    section("Albums", albums)
                    section("Singles and EPs", singles)
                    section("Compilations", compilations)
                }
            }
            .padding(.bottom, 24)
        }
        .navigationTitle(artist?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .kultrScreen()
        .task(id: id) {
            guard !loaded else { return }
            guard let artist else {
                error = "This page was closed by the system. Open it again from search."
                return
            }
            do {
                let page = Following.discography(try await graph.follows.discography(artist))
                albums = page.albums.map { Following.pick($0, artist: artist.name) }
                singles = page.singles.map { Following.pick($0, artist: artist.name) }
                compilations = page.compilations.map { Following.pick($0, artist: artist.name) }
                loaded = true
            } catch {
                if error is CancellationError || Task.isCancelled { return }
                self.error = describe(error)
            }
        }
    }

    @ViewBuilder
    private func section(_ title: String, _ picks: [Pick]) -> some View {
        if !picks.isEmpty {
            SectionHeader(title)
            ForEach(picks, id: \.collection.id) { ReleaseRow(pick: $0, showArtist: false) }
        }
    }
}
