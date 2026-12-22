import KultrDLCore
import SwiftUI

/** "Follow" in orange, or "Following" with a tick; tap to change it. */
struct FollowButton: View {
    @Environment(\.kultr) private var theme
    let artist: ArtistRef

    var body: some View {
        let graph = AppGraph.shared
        let on = graph.follows.isFollowing(artist)
        let c = theme.colors
        Button {
            graph.actions.toggleFollow(artist)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: on ? "checkmark" : "plus")
                    .font(.system(size: 11, weight: .bold))
                Text(on ? "Following" : "Follow")
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize()
            }
            .foregroundStyle(on ? c.accent : c.onAccent)
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(Capsule().fill(on ? c.sand : c.accent))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel(on ? "Unfollow \(artist.name)" : "Follow \(artist.name)")
    }
}

/** An artist in a list: picture, name, a line under it and the Follow button. Tap for their page. */
struct ArtistRow: View {
    @Environment(\.kultr) private var theme
    let artist: ArtistRef
    var line: String?
    var inset: CGFloat = 16
    var onOpen: (() -> Void)?

    var body: some View {
        let c = theme.colors
        HStack(spacing: 12) {
            HStack(spacing: 12) {
                Artwork(url: artist.pictureUrl, size: 52, circle: true, label: artist.name)
                VStack(alignment: .leading, spacing: 2) {
                    Text(artist.name).font(KFont.bodyLarge.weight(.medium)).foregroundStyle(c.ink).lineLimit(1)
                    if let line = line ?? Self.fans(artist) {
                        Text(line).font(KFont.bodySmall).foregroundStyle(c.ink3).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                onOpen?()
                AppGraph.shared.actions.openArtist(artist)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            FollowButton(artist: artist)
        }
        .padding(.horizontal, inset)
        .padding(.vertical, 6)
    }

    static func fans(_ artist: ArtistRef) -> String? {
        artist.fans > 0 ? "\(Format.short(artist.fans)) \(artist.fans == 1 ? "fan" : "fans") on Deezer" : nil
    }
}

/** An artist as a card on a shelf (search results): a round picture, the name and the Follow button. */
struct ArtistCard: View {
    @Environment(\.kultr) private var theme
    let artist: ArtistRef

    var body: some View {
        VStack(spacing: 0) {
            ArtworkFill(url: artist.pictureUrl, circle: true, label: artist.name)
                .padding(.horizontal, 10)
            Text(artist.name)
                .font(KFont.bodyMedium.weight(.semibold))
                .foregroundStyle(theme.colors.ink)
                .lineLimit(1)
                .padding(.top, 8)
            FollowButton(artist: artist)
        }
        .padding(6)
        .contentShape(Rectangle())
        .onTapGesture { AppGraph.shared.actions.openArtist(artist) }
        .accessibilityElement(children: .contain)
    }
}

/**
 * Downloads a whole release with one tap, the way Settings → Downloads
 * says: an arrow, then how far along it is, then a tick.
 */
struct ReleaseDownloadButton: View {
    @Environment(\.kultr) private var theme
    let release: TrackCollection
    /** On a cover: a disc of its own, to stand out from the picture. */
    var onCover = false

    var body: some View {
        let graph = AppGraph.shared
        let c = theme.colors
        let state = graph.follows.state(release)
        Button {
            Haptics.tap()
            graph.follows.download([release])
        } label: {
            ZStack {
                if onCover { Circle().fill(state == .done ? c.accent : c.elevated).shadow(color: .black.opacity(0.25), radius: 4, y: 1) }
                switch state {
                case .none:
                    Image(systemName: onCover ? "arrow.down" : "arrow.down.circle")
                        .font(.system(size: onCover ? 15 : 22, weight: onCover ? .bold : .regular))
                        .foregroundStyle(c.accent)
                case .looking:
                    ProgressView().controlSize(.small).tint(c.accent)
                case .going(let fraction):
                    ZStack {
                        Circle().stroke(c.ink4, lineWidth: 2.5)
                        Circle()
                            .trim(from: 0, to: max(0.03, fraction))
                            .stroke(c.accent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    .frame(width: 18, height: 18)
                case .done:
                    Image(systemName: onCover ? "checkmark" : "checkmark.circle.fill")
                        .font(.system(size: onCover ? 14 : 22, weight: onCover ? .bold : .regular))
                        .foregroundStyle(onCover ? c.onAccent : c.accent)
                }
            }
            .frame(width: onCover ? 34 : 44, height: onCover ? 34 : 44)
            .padding(onCover ? 5 : 0)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .disabled(state != .none)
        .accessibilityLabel(label(state))
    }

    private func label(_ state: ReleaseDownload) -> String {
        switch state {
        case .none: return "Download \(release.title)"
        case .looking: return "Looking up the songs of \(release.title)"
        case .going(let fraction): return "Downloading \(release.title), \(Int(fraction * 100)) percent"
        case .done: return "\(release.title) is downloaded"
        }
    }
}

/** A release in a list: cover, title, what it is and when it came out, and the download button. */
struct ReleaseRow: View {
    @Environment(\.kultr) private var theme
    let pick: Pick
    var showArtist = true

    var body: some View {
        let c = theme.colors
        let release = pick.page
        HStack(spacing: 4) {
            HStack(spacing: 12) {
                Artwork(url: release.artworkUrl, size: 56, label: release.title)
                VStack(alignment: .leading, spacing: 2) {
                    Text(release.title).font(KFont.bodyLarge.weight(.medium)).foregroundStyle(c.ink).lineLimit(1)
                    if showArtist {
                        Text(pick.artist).font(KFont.bodySmall).foregroundStyle(c.ink2).lineLimit(1)
                    }
                    Text([pick.reason, Format.released(release.releaseDate)].compactMap { $0 }.joined(separator: " · "))
                        .font(KFont.bodySmall)
                        .foregroundStyle(c.ink3)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
            .onTapGesture { AppGraph.shared.actions.openCollection(release) }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            ReleaseDownloadButton(release: release)
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 6)
        .contextMenu { ReleaseMenuItems(release: release) }
    }
}

/** What else can be done with a release: download it another way or to Navidrome. */
private struct ReleaseMenuItems: View {
    let release: TrackCollection

    var body: some View {
        let graph = AppGraph.shared
        Button { graph.actions.openCollection(release) } label: { Label("Open", systemImage: "square.stack") }
        Button { with { graph.actions.play($0) } } label: { Label("Play", systemImage: "play.fill") }
        Divider()
        Button { with { graph.actions.downloadAs($0) } } label: { Label("Download as…", systemImage: "slider.horizontal.3") }
        if graph.actions.canDownloadToNavidrome {
            Button { with { graph.actions.downloadToNavidrome($0) } } label: { Label("Download to Navidrome", systemImage: "externaldrive.badge.icloud") }
        }
    }

    private func with(_ use: @escaping @MainActor ([Track]) -> Void) {
        Task { @MainActor in
            let graph = AppGraph.shared
            do {
                use(try await graph.catalog.load(release).tracks)
            } catch {
                graph.messages.error("Couldn't open “\(release.title)”: \(describe(error))")
            }
        }
    }
}

/** "Follow artist…" for a song or album by more than one: who they are, each with a Follow button. */
struct FollowArtistSheet: View {
    @Environment(\.kultr) private var theme
    let track: Track
    let onDismiss: () -> Void
    @State private var found: [ArtistRef]?
    @State private var problem: String?

    var body: some View {
        let c = theme.colors
        SheetScaffold(title: "Follow which artist?") {
            VStack(alignment: .leading, spacing: 4) {
                Text("Their new releases show on Home and in Library → Following, ready to download.")
                    .font(KFont.bodySmall)
                    .foregroundStyle(c.ink3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 8)
                if let found {
                    ForEach(found, id: \.id) { artist in
                        ArtistRow(artist: artist, inset: 0, onOpen: onDismiss)
                    }
                    if found.isEmpty {
                        Text(problem ?? "Neither Deezer nor Apple Music knows them.")
                            .font(KFont.bodyMedium)
                            .foregroundStyle(c.ink2)
                    }
                } else {
                    LoadingView()
                }
            }
        } buttons: {
            TextButton("Done", action: onDismiss)
        }
        .task {
            guard found == nil else { return }
            var artists: [ArtistRef] = []
            for name in Credits.people(track.artist, track.title) {
                do {
                    if let artist = try await AppGraph.shared.follows.find(name) { artists.append(artist) }
                } catch {
                    if error is CancellationError { return }
                    problem = describe(error)
                }
            }
            // The best known first: a shared credit is sometimes one band ("Mumford & Sons").
            found = artists.distinct { $0.id }.sorted { $0.fans > $1.fans }
        }
    }
}
