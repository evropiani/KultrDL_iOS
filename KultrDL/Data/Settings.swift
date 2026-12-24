import Foundation
import KultrDLCore
import Observation

enum ThemeMode: String, Codable, CaseIterable, Hashable {
    case system = "SYSTEM", dark = "DARK", light = "LIGHT"

    var label: String {
        switch self {
        case .system: return "System"
        case .dark: return "Dark"
        case .light: return "Light"
        }
    }

    init(from decoder: Decoder) throws {
        self = ThemeMode(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .system
    }
}

enum StreamQuality: String, Codable, CaseIterable, Hashable {
    case high = "HIGH", saver = "SAVER"

    var label: String { self == .high ? "Best" : "Data saver" }

    init(from decoder: Decoder) throws {
        self = StreamQuality(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .high
    }
}

enum ReleaseAlerts: String, Codable, CaseIterable, Hashable {
    case off = "OFF", weekly = "WEEKLY", asTheyCome = "AS_THEY_COME"

    var label: String {
        switch self {
        case .off: return "Off"
        case .weekly: return "Weekly summary"
        case .asTheyCome: return "As they come out"
        }
    }

    init(from decoder: Decoder) throws {
        self = ReleaseAlerts(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .asTheyCome
    }
}

/** A folder on a saved server that downloads are sent to. */
struct Destination: Codable, Hashable {
    var serverId: String
    var folder: String
    var keepOnPhone = false

    init(serverId: String, folder: String, keepOnPhone: Bool = false) {
        self.serverId = serverId
        self.folder = folder
        self.keepOnPhone = keepOnPhone
    }

    enum CodingKeys: String, CodingKey { case serverId, folder, keepOnPhone }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        serverId = try c.decode(String.self, forKey: .serverId)
        folder = c.value(.folder, "")
        keepOnPhone = c.value(.keepOnPhone, false)
    }
}

/**
 * Everything the user can set, as one JSON document so it backs up and
 * restores as a whole. The names match KultrDL for Android, so backups move
 * between the two.
 */
struct Settings: Codable, Equatable {
    var theme: ThemeMode = .system
    /** Kultr's look: one orange, and the artwork kept to itself. Either can be switched back on. */
    var accentFromArtwork = false
    var accent = "#ff7a3d"
    var reduceMotion = false
    var backdropArtwork = false
    /**
     * Which look the appearance settings were made for: 1 is the K apps'
     * (1.4.0). Settings from before it are moved to it once.
     */
    var look = Settings.currentLook
    var searchSource: Source = .youtubeMusic
    var country = ""
    var spotifyClientId = ""
    var spotifyClientSecret = ""
    var download = DownloadPreset()
    var askEachTime = false
    /** Where downloads go; nil is this phone. */
    var destination: Destination?
    /** Downloads on the phone show in the Files app (Android's "Music folder"). */
    var saveToMusic = true
    var wifiOnly = false
    var embedArtwork = true
    var streamQuality: StreamQuality = .high
    /** Karousel: when the queue runs out, similar music keeps playing (the shuffle button's third state). */
    var karousel = false
    /** Coming back to KultrDL while music plays shows the full player, as a tap on the song in iOS's own player should. */
    var playerOnReturn = true
    /** The YouTube client tried first; empty picks automatically. */
    var youtubeClient = ""
    var autoUpdateEngine = true
    var lastEngineCheck: Int64 = 0
    // Recommendations
    var suggestions = true
    /** 0 = mostly what you know, 1 = mostly new to you. */
    var discoverLevel = 0.5
    var excludedGenres: [String] = []
    var releaseAlerts: ReleaseAlerts = .asTheyCome
    /** How recent a release must be to count as new. */
    var releaseWindowDays = 30
    var usePhoneMusic = false
    var useDeezer = true
    var useYouTubeRadio = true
    var lastFmUser = ""
    var lastFmApiKey = ""
    var listenBrainzUser = ""
    var suggestionsOnWifiOnly = false
    var suggestionsWhileCharging = false

    static let currentLook = 1

    init() {}

    enum CodingKeys: String, CodingKey {
        case theme, accentFromArtwork, accent, reduceMotion, backdropArtwork, look, searchSource, country
        case spotifyClientId, spotifyClientSecret, download, askEachTime, destination, saveToMusic
        case wifiOnly, embedArtwork, streamQuality, karousel, playerOnReturn, youtubeClient, autoUpdateEngine, lastEngineCheck
        case suggestions, discoverLevel, excludedGenres, releaseAlerts, releaseWindowDays, usePhoneMusic, useDeezer
        case useYouTubeRadio, lastFmUser, lastFmApiKey, listenBrainzUser, suggestionsOnWifiOnly, suggestionsWhileCharging
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Settings()
        theme = c.value(.theme, d.theme)
        accentFromArtwork = c.value(.accentFromArtwork, d.accentFromArtwork)
        accent = c.value(.accent, d.accent)
        reduceMotion = c.value(.reduceMotion, d.reduceMotion)
        backdropArtwork = c.value(.backdropArtwork, d.backdropArtwork)
        look = c.value(.look, 0)
        if look < 1 {
            // Before 1.4.0 the app was tinted by the artwork, in blue when nothing
            // played, with the artwork behind every page: start on the K apps' look.
            accentFromArtwork = false
            backdropArtwork = false
            if accent.lowercased() == "#7c8cff" { accent = d.accent }
            look = Settings.currentLook
        }
        searchSource = c.value(.searchSource, d.searchSource)
        if !searchSource.searchable { searchSource = d.searchSource }
        country = c.value(.country, d.country)
        spotifyClientId = c.value(.spotifyClientId, d.spotifyClientId)
        spotifyClientSecret = c.value(.spotifyClientSecret, d.spotifyClientSecret)
        download = c.value(.download, d.download)
        askEachTime = c.value(.askEachTime, d.askEachTime)
        destination = c.optional(.destination)
        saveToMusic = c.value(.saveToMusic, d.saveToMusic)
        wifiOnly = c.value(.wifiOnly, d.wifiOnly)
        embedArtwork = c.value(.embedArtwork, d.embedArtwork)
        streamQuality = c.value(.streamQuality, d.streamQuality)
        karousel = c.value(.karousel, d.karousel)
        playerOnReturn = c.value(.playerOnReturn, d.playerOnReturn)
        youtubeClient = c.value(.youtubeClient, d.youtubeClient)
        autoUpdateEngine = c.value(.autoUpdateEngine, d.autoUpdateEngine)
        lastEngineCheck = c.value(.lastEngineCheck, d.lastEngineCheck)
        suggestions = c.value(.suggestions, d.suggestions)
        discoverLevel = min(1, max(0, c.value(.discoverLevel, d.discoverLevel)))
        excludedGenres = c.value(.excludedGenres, d.excludedGenres)
        releaseAlerts = c.value(.releaseAlerts, d.releaseAlerts)
        releaseWindowDays = c.value(.releaseWindowDays, d.releaseWindowDays)
        usePhoneMusic = c.value(.usePhoneMusic, d.usePhoneMusic)
        useDeezer = c.value(.useDeezer, d.useDeezer)
        useYouTubeRadio = c.value(.useYouTubeRadio, d.useYouTubeRadio)
        lastFmUser = c.value(.lastFmUser, d.lastFmUser)
        lastFmApiKey = c.value(.lastFmApiKey, d.lastFmApiKey)
        listenBrainzUser = c.value(.listenBrainzUser, d.listenBrainzUser)
        suggestionsOnWifiOnly = c.value(.suggestionsOnWifiOnly, d.suggestionsOnWifiOnly)
        suggestionsWhileCharging = c.value(.suggestionsWhileCharging, d.suggestionsWhileCharging)
    }
}

@MainActor
@Observable
final class SettingsStore {
    private(set) var settings: Settings
    /** The same settings for code off the main thread (the catalogue's country and Spotify keys). */
    @ObservationIgnored nonisolated let shared: Shared<Settings>

    private static let file = "settings.json"
    private static let spotifyAccount = "spotify.client-secret"
    private static let lastFmAccount = "lastfm.api-key"

    init() {
        var loaded = Storage.load(Settings.self, Self.file) ?? Settings()
        // Up to 1.7.0 the user's own Spotify and Last.fm keys were in the file: they move to the Keychain once.
        let inFile = !loaded.spotifyClientSecret.isEmpty || !loaded.lastFmApiKey.isEmpty
        if loaded.spotifyClientSecret.isEmpty { loaded.spotifyClientSecret = Keychain.get(Self.spotifyAccount) ?? "" }
        if loaded.lastFmApiKey.isEmpty { loaded.lastFmApiKey = Keychain.get(Self.lastFmAccount) ?? "" }
        settings = loaded
        shared = Shared(loaded)
        if inFile { Self.write(loaded, before: nil) }
    }

    /** The settings go to a file, the two keys in them to the Keychain (they stay in the file only when it won't take them). */
    private static func write(_ settings: Settings, before: Settings?) {
        var file = settings
        if seal(settings.spotifyClientSecret, before: before?.spotifyClientSecret, spotifyAccount) { file.spotifyClientSecret = "" }
        if seal(settings.lastFmApiKey, before: before?.lastFmApiKey, lastFmAccount) { file.lastFmApiKey = "" }
        Storage.save(file, Self.file)
    }

    /** Whether the Keychain has [value] now. */
    private static func seal(_ value: String, before: String?, _ account: String) -> Bool {
        value == before ? value.isEmpty || Keychain.get(account) == value : Keychain.set(value, for: account)
    }

    func update(_ change: (inout Settings) -> Void) {
        var next = settings
        change(&next)
        guard next != settings else { return }
        let before = settings
        settings = next
        shared.value = next
        Self.write(next, before: before)
    }

    func replace(_ settings: Settings) {
        update { $0 = settings }
    }
}
