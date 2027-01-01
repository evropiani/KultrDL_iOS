import SwiftUI

struct WhatsNewItem: Identifiable {
    let icon: String
    let title: String
    let text: String
    var id: String { title }
}

/**
 * What each version brings, shown once on the first start after updating to
 * it. Add an entry with every update; a version without one shows its
 * release notes instead.
 */
@MainActor
enum WhatsNew {
    static let notes: [String: [WhatsNewItem]] = [
        "1.7.4": [
            WhatsNewItem(
                icon: "person.2.fill",
                title: "Songs by several artists, once",
                text: "A new song by three artists was listed three times, once for each of them. It is there once now, with all of those artists under the title, on Home and in Library → Following."
            ),
            WhatsNewItem(
                icon: "bell.badge.fill",
                title: "One alert per release",
                text: "However many of your artists are on it. And “Not interested” hides it for all of them."
            ),
        ],
        "1.7.3": [
            WhatsNewItem(
                icon: "bell.badge.fill",
                title: "Tap the alert, KultrDL opens",
                text: "Tapping an alert for new releases opens KultrDL on Home, where they are. Before, KultrDL closed again right away."
            ),
        ],
        "1.7.2": [
            WhatsNewItem(
                icon: "lock.iphone",
                title: "Tap the song, KultrDL opens",
                text: "Tapping the song on the Lock Screen, in the Dynamic Island or in Control Center opens KultrDL now, on the full player."
            ),
            WhatsNewItem(
                icon: "play.square.stack.fill",
                title: "Back on the player",
                text: "Whenever you come back to KultrDL while music plays, the full player is there. Pull it down to browse, or turn this off in Settings → Playback → Open on the player."
            ),
        ],
        "1.7.0": [
            WhatsNewItem(
                icon: "person.crop.circle.badge.plus",
                title: "Follow artists",
                text: "Find them in search, on an album or in any song's menu. Their new releases show on Home and in Library → Following, and the button on the cover downloads the whole release."
            ),
            WhatsNewItem(
                icon: "sparkles",
                title: "Many more new releases",
                text: "KultrDL now asks about up to 400 of the artists you play instead of 25, and shows new music by similar artists, too."
            ),
            WhatsNewItem(
                icon: "doc.on.clipboard",
                title: "A better Paste button",
                text: "It finds a link however the other app copied it. If iOS asks whether KultrDL may paste, choose Allow Paste."
            ),
        ],
        "1.6.0": [
            WhatsNewItem(
                icon: "sparkles",
                title: "What's new",
                text: "This page, once after every update. Settings → About → What's new opens it again."
            ),
            WhatsNewItem(
                icon: "house.fill",
                title: "A new home",
                text: "The K apps now live at evropiani.com. KultrDL's announcements come from there, and the SideStore, AltStore and FlareStore source is evropiani.com/apps.json. The old link keeps working."
            ),
        ],
    ]

    static let version: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"

    private static let seenKey = "kultrdl.whatsNewSeen"
    /** The last version before this page came in: an update from it or older counts from here. */
    private static let firstWithPage = "1.5.0"

    /** Read once at launch, before anything this launch writes: whether KultrDL ran on this phone before. */
    private static var ranBefore = false

    /** Call first thing at launch. */
    static func noteLaunch() {
        // Made on the very first launch, for the library and settings.
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("KultrDL", isDirectory: true)
        ranBefore = FileManager.default.fileExists(atPath: folder.path)
    }

    /** The version whose news this person has seen: as recorded; for an update from 1.5.0 or older, 1.5.0; nil when new. */
    static var seen: String? {
        if let seen = UserDefaults.standard.string(forKey: seenKey) { return seen }
        return ranBefore ? firstWithPage : nil
    }

    /** Whether to open the page: on the first start after an update. On a new install, notes this version as seen. */
    static func isDue() -> Bool {
        guard let seen else {
            markSeen()
            return false
        }
        guard Announcement.compare(seen, version) < 0 else { return false }
        if pages(since: seen).isEmpty {
            markSeen()
            return false
        }
        return true
    }

    static func markSeen() {
        UserDefaults.standard.set(version, forKey: seenKey)
    }

    static func items(for version: String) -> [WhatsNewItem] { notes[version] ?? [] }

    /**
     * Everything since [seen], newest first: this version's page, then each
     * release in between from its release notes. With [seen] unknown, this
     * version only.
     */
    static func pages(since seen: String?) -> [WhatsNewPage] {
        var out: [WhatsNewPage] = []
        let current = items(for: version)
        if !current.isEmpty {
            out.append(WhatsNewPage(version: version, items: current, notes: nil))
        } else if let entry = RELEASE_LOG.first(where: { $0.version == version }) {
            out.append(WhatsNewPage(version: version, items: [], notes: entry.notes))
        }
        guard let seen else { return out }
        for entry in RELEASE_LOG where entry.version != version
            && Announcement.compare(entry.version, seen) > 0
            && Announcement.compare(entry.version, version) <= 0 {
            out.append(WhatsNewPage(version: entry.version, items: [], notes: entry.notes))
        }
        return out
    }
}

/** One version on the What's new page. */
struct WhatsNewPage: Identifiable {
    let version: String
    /** The rows with icons, for a version that has them. */
    let items: [WhatsNewItem]
    /** Otherwise its release notes. */
    let notes: String?
    var id: String { version }
}

/**
 * The page itself: this version's changes, then those of every release since
 * the one you last saw, and one button.
 */
struct WhatsNewScreen: View {
    @Environment(\.kultr) private var theme
    let onDone: () -> Void

    var body: some View {
        let c = theme.colors
        let pages = WhatsNew.pages(since: WhatsNew.seen)
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("What's new in KultrDL")
                        .font(KFont.headlineLarge)
                        .foregroundStyle(c.ink)
                    Text(pages.count > 1 ? "Version \(WhatsNew.version), and everything since \(pages.last?.version ?? WhatsNew.version)" : "Version \(WhatsNew.version)")
                        .font(KFont.bodyMedium)
                        .foregroundStyle(c.ink3)
                }
                .padding(.top, 32)
                ForEach(Array(pages.enumerated()), id: \.element.id) { index, page in
                    if index > 0 {
                        VStack(alignment: .leading, spacing: 2) {
                            if index == 1 {
                                Text("Also new since you last updated")
                                    .font(KFont.labelMedium)
                                    .foregroundStyle(c.accent)
                            }
                            Text("KultrDL \(page.version)")
                                .font(KFont.headlineSmall)
                                .foregroundStyle(c.ink)
                        }
                        .padding(.top, 8)
                    }
                    ForEach(page.items) { item in
                        HStack(alignment: .top, spacing: 16) {
                            Image(systemName: item.icon)
                                .font(.title2)
                                .foregroundStyle(c.accent)
                                .frame(width: 36)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.title)
                                    .font(KFont.titleMedium)
                                    .foregroundStyle(c.ink)
                                Text(item.text)
                                    .font(KFont.bodyMedium)
                                    .foregroundStyle(c.ink2)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                    if let notes = page.notes {
                        ReleaseNotesText(markdown: notes)
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button(action: onDone) {
                Text("Continue")
                    .font(KFont.titleMedium)
                    .foregroundStyle(c.onAccent)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(c.accent, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
            .background(c.background)
        }
        .background(c.background)
    }
}

/**
 * A release's notes from GitHub, drawn as text: headings, bullets (indented
 * ones too) and paragraphs, with bold and links. The install steps at the
 * end are left out: they're for GitHub, not for someone who already has it.
 */
private struct ReleaseNotesText: View {
    @Environment(\.kultr) private var theme
    let markdown: String

    enum Block {
        case heading(String)
        case bullet(Int, String)
        case paragraph(String)
    }

    static func blocks(_ markdown: String) -> [Block] {
        var out: [Block] = []
        for raw in markdown.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("#") {
                let title = line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
                if title.caseInsensitiveCompare("Install") == .orderedSame { break }
                out.append(.heading(title))
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                let indent = raw.prefix { $0 == " " }.count
                out.append(.bullet(indent >= 2 ? 1 : 0, String(line.dropFirst(2))))
            } else {
                out.append(.paragraph(line))
            }
        }
        return out
    }

    var body: some View {
        let c = theme.colors
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(Self.blocks(markdown).enumerated()), id: \.offset) { _, block in
                switch block {
                case .heading(let text):
                    Text(inline(text))
                        .font(KFont.titleMedium)
                        .foregroundStyle(c.ink)
                        .padding(.top, 6)
                case .bullet(let level, let text):
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(level == 0 ? "•" : "◦").foregroundStyle(c.accent)
                        Text(inline(text)).foregroundStyle(c.ink2)
                    }
                    .font(KFont.bodyMedium)
                    .padding(.leading, CGFloat(level) * 18)
                case .paragraph(let text):
                    Text(inline(text))
                        .font(KFont.bodyMedium)
                        .foregroundStyle(c.ink2)
                }
            }
        }
        .tint(c.accent)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func inline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }
}
