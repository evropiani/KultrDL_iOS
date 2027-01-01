// Made by .github/scripts/release-log.py from .github/release-notes; don't edit by hand.

/** Every released version's notes (Markdown), newest first. */
let RELEASE_LOG: [(version: String, notes: String)] = [
    ("1.7.4", ####"""
Songs by several artists show up once.

## Fixed

- **A new song by three artists was listed three times.** Once for each artist you follow or play, on Home and in Library → Following. It is there once now, with all of those artists under the title.
- **New releases don't repeat from one section to the next.** What's under "From artists you follow" isn't under "New releases" or "New from similar artists" again because of another artist on it.
- **One alert per release**, however many of your artists are on it. And "Not interested" hides it for all of them.

## Install

Download **KultrDL.ipa** below. Cheap, and by far the easiest: **FlareStore**, https://flarestore.vip/r/evropiani (a few dollars for a whole year, no computer). Free: Sideloadly (Windows, Mac), AltStore (Windows, Mac), SideStore or Impactor (Linux) with your own Apple ID. It installs over earlier versions and keeps your library. Step by step: https://github.com/evropiani/KultrDL_iOS/blob/main/docs/INSTALL.md

Or add the source `https://evropiani.com/apps.json` to FlareStore, AltStore or SideStore, and new versions arrive as updates.
"""####),
    ("1.7.3", ####"""
A tap on a new-release alert opens KultrDL.

## Fixed

- **Tapping an alert for new releases did nothing.** KultrDL crashed just as iOS was opening it, so you were back where you were. It now opens on Home, where the new releases are, whether it was in the background or closed.

## Install

Download **KultrDL.ipa** below. Cheap, and by far the easiest: **FlareStore**, https://flarestore.vip/r/evropiani (a few dollars for a whole year, no computer). Free: Sideloadly (Windows, Mac), AltStore (Windows, Mac), SideStore or Impactor (Linux) with your own Apple ID. It installs over earlier versions and keeps your library. Step by step: https://github.com/evropiani/KultrDL_iOS/blob/main/docs/INSTALL.md

Or add the source `https://evropiani.com/apps.json` to FlareStore, AltStore or SideStore, and new versions arrive as updates.
"""####),
    ("1.7.2", ####"""
A tap on the song in iOS's own player opens KultrDL.

## New

- **Open on the player.** Coming back to KultrDL while music plays shows the full player, from the Lock Screen, the Dynamic Island or the Home Screen. Pull it down to browse. To have KultrDL open where you left it, turn off Settings → Playback → Open on the player.

## Fixed

- **Tapping the song on the Lock Screen, in the Dynamic Island or in Control Center did nothing.** Some stores install KultrDL under another ID than the one they sign it with, and iOS looked for an app that didn't exist. KultrDL now tells iOS where to find it.
- **Coming back to KultrDL didn't look for anything new.** After days in the background, it now looks again for new releases by the artists you follow, for fresh suggestions and for downloads that are waiting. The code for it was there, but iOS never ran it.

## Install

Download **KultrDL.ipa** below and install it with **Sideloadly** (Windows, Mac), **AltStore** (Windows, Mac) or **Impactor** (Linux) — or with no computer at all, through **SideStore**. It installs over earlier versions and keeps your library. New to this? Follow the step-by-step guide: https://github.com/evropiani/KultrDL_iOS/blob/main/docs/INSTALL.md

Or add the source `https://evropiani.com/apps.json` to AltStore or SideStore, and new versions arrive as updates.
"""####),
    ("1.7.1", ####"""
Safer servers and backups, and downloads that survive a restart.

## Safer

- **SFTP has a security fix.** The library behind it had a serious hole that a fake or hacked server could have used. If you send music over SFTP, please update.
- **Backups leave your servers out.** Switch **Include servers** on if you want their addresses and folders in the file. Usernames, passwords and keys are never in it.
- **Your Navidrome login only goes to your own server.** Songs saved from an older address now play and download from the server you use today.
- **Backup files are checked.** Only real web links are taken from them.
- **Your Spotify secret and Last.fm key** are kept in the iOS Keychain.

## Fixed

- **Waiting downloads are no longer lost** when iOS closes the app. They carry on the next time.
- **RSA keys work for SFTP** on servers that run OpenSSH, which most do.
- Replacing a file on your server can no longer lose the old one when the upload breaks off. Uploads are also checked for their full size, and nothing half-finished stays behind.
- When an SFTP server refuses something, KultrDL says why in plain words.
- **Play** works again after a song failed.
- Navidrome covers are kept on the phone, so they show offline. Downloads from Navidrome get their cover too.
- One refused YouTube link no longer changes how all songs are loaded.
- Songs with very long Japanese, Arabic or similar names can be saved.
- A damaged file can't crash the app any more, and very long mixes need far less memory.
- Recent searches keep what you searched for, not every pause while typing.

## Install

Download **KultrDL.ipa** below and install it with **Sideloadly** (Windows, Mac), **AltStore** (Windows, Mac) or **Impactor** (Linux) — or with no computer at all, through **SideStore**. It installs over earlier versions and keeps your library. New to this? Follow the step-by-step guide: https://github.com/evropiani/KultrDL_iOS/blob/main/docs/INSTALL.md

Or add the source `https://evropiani.com/apps.json` to AltStore or SideStore, and new versions arrive as updates.
"""####),
    ("1.7.0", ####"""
Follow the artists you like, see far more of what's new, and a better Paste button.

## New

- **Follow artists.** Find them in search, on an album or in any song's menu. What they release shows on Home and in Library → **Following**, and the button on the cover downloads the whole release with one tap.
- **Artist pages.** Tap an artist for everything they've released, each album and single with its own download button.
- **New from similar artists** on Home: fresh releases by artists like the ones you play.

## Changed

- **New releases finds much more.** It used to ask about only the 25 artists you play most. Now it asks about up to 400: the top ones every day, the others every three days. It also looks when you come back to KultrDL, not only when it starts.
- **Alerts** cover the artists you follow, even with suggestions turned off.
- **Backups** include the artists you follow.

## Fixed

- **Paste on Home** finds the link however the other app copied it. When iOS hands the button nothing, KultrDL asks for the clipboard itself, and iOS may ask you to allow it.

## Install

Download **KultrDL.ipa** below and install it with **Sideloadly** (Windows, Mac), **AltStore** (Windows, Mac) or **Impactor** (Linux) — or with no computer at all, through **SideStore**. It installs over earlier versions and keeps your library. New to this? Follow the step-by-step guide: https://github.com/evropiani/KultrDL_iOS/blob/main/docs/INSTALL.md

Or add the source `https://evropiani.com/apps.json` to AltStore or SideStore, and new versions arrive as updates.
"""####),
    ("1.6.0", ####"""
KultrDL tells you what's new after each update, and its new home is evropiani.com.

## New

- **What's new.** After each update, KultrDL shows once what the new version brings (and what came in any versions you skipped). Settings → About → **What's new** opens it again.

## Changed

- **Announcements come from evropiani.com.** The short notes KultrDL shows now and then are read from the new site first, and from kultr.cc when it can't be reached.
- **The SideStore, AltStore and FlareStore source** is now `https://evropiani.com/apps.json`. The old link keeps working.

## Install

Download **KultrDL.ipa** below and install it with **Sideloadly** (Windows, Mac), **AltStore** (Windows, Mac) or **Impactor** (Linux) — or with no computer at all, through **SideStore**. It installs over earlier versions and keeps your library. New to this? Follow the step-by-step guide: https://github.com/evropiani/KultrDL_iOS/blob/main/docs/INSTALL.md

Or add the source `https://evropiani.com/apps.json` to AltStore or SideStore, and new versions arrive as updates.
"""####),
    ("1.5.0", ####"""
News about the K apps, shown right in KultrDL.

## New

- **Announcements.** Now and then KultrDL shows a short note when you open it, for example about a new K app to try or an update worth getting. Tap **Close** (or the note's button) and that note is gone for good; the next new one shows up without updating KultrDL. KultrDL looks for them at kultr.cc when it opens and when you come back to it. Offline, nothing shows.

## Install

Download **KultrDL.ipa** below and install it with **Sideloadly** (Windows, Mac), **AltStore** (Windows, Mac) or **Impactor** (Linux) — or with no computer at all, through **SideStore**. It installs over earlier versions and keeps your library. New to this? Follow the step-by-step guide: https://github.com/evropiani/KultrDL_iOS/blob/main/docs/INSTALL.md

Or add the source `https://gist.githubusercontent.com/evropiani/6e3a3c18525a228d03924674430c4d48/raw/evropiani.json` to AltStore or SideStore, and new versions arrive as updates.
"""####),
    ("1.4.1", ####"""
## KultrDL 1.4.1

**Songs show their real length again.**

A song from YouTube could show twice its length in the player (a 2:30 song showed 5:00), and tapping past the middle of the bar gave only silence. YouTube's audio files give their length in a way the iPhone's player counted twice. KultrDL now corrects it before the player reads the file, so the length is right, the whole bar plays the song, and the next song starts when one ends.

Nothing else changed: KultrDL looks and works just as in 1.4.0.

## Install

Download **KultrDL.ipa** below and install it with **Sideloadly** (Windows, Mac), **AltStore** (Windows, Mac) or **Impactor** (Linux) — or with no computer at all, through **SideStore**. It installs over earlier versions and keeps your library. New to this? Follow the step-by-step guide: https://github.com/evropiani/KultrDL_iOS/blob/main/docs/INSTALL.md

Or add the source `https://gist.githubusercontent.com/evropiani/6e3a3c18525a228d03924674430c4d48/raw/evropiani.json` to AltStore or SideStore, and new versions arrive as updates.
"""####),
    ("1.4.0", ####"""
## KultrDL 1.4.0

**The look of the other K apps.**

KultrDL now looks like Kultr, Kinema and KTube: cream pages and warm black text by day, warm charcoal at night, and one orange for everything you can tap. Colour stays flat, so the artwork is the only colourful thing on screen.

- **Buttons** are sand with an orange label, and Play and Shuffle sit side by side on album and playlist pages.
- **No more coloured glow** behind pages, and the player sits on the plain page colour.
- **Headings** are bold and plain, without symbols, and the small labels above titles are no longer in capitals.
- **Text follows Larger Text** in the iPhone's settings.
- **Settings** rows have orange symbols, as in the other K apps.

Want the old feel back? **Settings › Appearance** still has *Colour from artwork*, the accent colours and *Artwork behind pages*. Updating switches the first and last off once; turn them on again and they stay on.

Nothing else changed: KultrDL finds, plays and downloads music just as in 1.3.0.

## Install

Download **KultrDL.ipa** below and install it with **Sideloadly** (Windows, Mac), **AltStore** (Windows, Mac) or **Impactor** (Linux) — or with no computer at all, through **SideStore**. It installs over earlier versions and keeps your library. New to this? Follow the step-by-step guide: https://github.com/evropiani/KultrDL_iOS/blob/main/docs/INSTALL.md

Or add the source `https://gist.githubusercontent.com/evropiani/6e3a3c18525a228d03924674430c4d48/raw/evropiani.json` to AltStore or SideStore, and new versions arrive as updates.
"""####),
    ("1.3.0", ####"""
## KultrDL 1.3.0

**Songs start sooner, and four app icons.**

### Faster to start playing
- **No more waiting out ads up front.** YouTube says how long its pre-roll ads would have run, and KultrDL used to wait that long (up to 15 seconds) before asking for the song. Now it asks right away, and only waits if YouTube actually holds the song back.
- **A refused stream is caught at once.** The start of each song is fetched before it plays, so when YouTube refuses one way of playing it, the next is tried straight away instead of after the player gives up.
- **YouTube's current clients.** The ways of asking YouTube now match yt-dlp's: the Vision Pro app first, then YouTube Create for iPhone, then the TV and embedded players. The Android VR and iPhone YouTube clients are gone, since YouTube now refuses their songs, which showed up as long waits.
- **The challenge solver works again.** It's updated to yt-dlp's 0.9.0 scripts, so the TV and embedded players can play when the first two can't.
- **A lighter start.** The YouTube session now comes from two small requests instead of a whole YouTube page (about 1.4 MB), and starts when the app opens.

### SoundCloud
SoundCloud search, links and playback work again after a change to SoundCloud's website.

### App icons
KultrDL now wears the colours of the other K apps: **Cream** (the new default), **Ember**, **Night** and **Classic**, the blue icon from before. Pick one in Settings › Appearance.

If a song still takes long to start, open Settings › Engine › Test YouTube and send the report: it now shows how long each way of asking YouTube took.

## Install

Download **KultrDL.ipa** below and install it with **Sideloadly** (Windows, Mac), **AltStore** (Windows, Mac) or **Impactor** (Linux) — or with no computer at all, through **SideStore**. It installs over earlier versions and keeps your library. New to this? Follow the step-by-step guide: https://github.com/evropiani/KultrDL_iOS/blob/main/docs/INSTALL.md

Or add the source `https://gist.githubusercontent.com/evropiani/6e3a3c18525a228d03924674430c4d48/raw/evropiani.json` to AltStore or SideStore, and new versions arrive as updates.
"""####),
    ("1.2.0", ####"""
## KultrDL 1.2.0

**Karousel: the music never stops.**

Tap the shuffle button in the player once for shuffle, and a second time for **Karousel** (the ∞ sign). A third tap turns both off.

With Karousel on, KultrDL adds more music like what's been playing when your queue gets to its last song. It works after a single song, an album or a playlist, and it keeps going for as long as you listen.

- **Where the songs come from:** a station started from the song playing, songs by similar artists and by the artists you're hearing, and your own music (in the Music app, on Navidrome, downloaded or hearted).
- **Offline:** without a connection, it carries on with your own music.
- **Its own heading.** Karousel's songs show under *Karousel* in Up next. Turn it off and they leave the queue. Songs you add to the queue go before Karousel's.
- **It respects your choices.** Blocked artists and anything you marked *Not interested* never come up. Songs already queued, or played in the last few hours, aren't repeated.
- **Shuffle stays as you set it.** Under shuffle, Karousel's songs play after everything else. Turning Karousel on switches repeat off, since a repeating queue never runs out.

### No more pauses between songs
The next two songs are now got ready while the current one plays: their streams are found and their first bytes fetched, so the next song starts the moment it's due. This happens again whenever what's coming next changes: songs added, moved or removed, shuffle, repeat, or Karousel adding more. If YouTube refuses a stream, KultrDL switches to another way of fetching it right then, not when the song is due.

### Easier to see what's on
Shuffle and repeat now sit on a tinted disc while they're on, so you can tell at a glance.

The same as KultrDL for Android 1.3.0; backups still move between the two.

## Install

Download **KultrDL.ipa** below and install it with **Sideloadly** (Windows, Mac), **AltStore** (Windows, Mac) or **Impactor** (Linux) — or with no computer at all, through **SideStore**. It installs over earlier versions and keeps your library. New to this? Follow the step-by-step guide: https://github.com/evropiani/KultrDL_iOS/blob/main/docs/INSTALL.md

Or add the source `https://gist.githubusercontent.com/evropiani/6e3a3c18525a228d03924674430c4d48/raw/evropiani.json` to AltStore or SideStore, and new versions arrive as updates.
"""####),
    ("1.1.2", ####"""
## KultrDL 1.1.2

**A new icon:** the K, in blue, with its stem ending in a download arrow. It's on the Home Screen, inside the app and in the AltStore/SideStore source.

Nothing else changed since 1.1.1.

## Install

Download **KultrDL.ipa** below and install it with **Sideloadly** (Windows, Mac), **AltStore** (Windows, Mac) or **Impactor** (Linux) — or with no computer at all, through **SideStore**. It installs over earlier versions and keeps your library. New to this? Follow the step-by-step guide: https://github.com/evropiani/KultrDL_iOS/blob/main/docs/INSTALL.md

Or add the source `https://gist.githubusercontent.com/evropiani/6e3a3c18525a228d03924674430c4d48/raw/evropiani.json` to AltStore or SideStore, and new versions arrive as updates.
"""####),
    ("1.1.1", ####"""
## KultrDL 1.1.1

**Suggestions now learn from the Navidrome account you listen with.**

Navidrome keeps plays, stars and ratings per account. If KultrDL was signed in as an admin while you listen in another app (like Kultr) with your own account, it read the admin's history, not yours.

- **Sign in with your own account.** Settings → Recommendations → Navidrome. Switch to the account you listen with and save. If the account before was an admin, KultrDL keeps that admin login, but only for starting rescans after downloads (only admins can start them). Everything else, like reading your plays and streaming, uses your own account.
- **It tells you.** When you're signed in as an admin, the Navidrome page suggests switching, and *Test connection* says whether the account is an admin.
- **Admin login for rescans.** If your own account was set up from the start, add an admin login under *Download to Navidrome*, or leave it out: Navidrome then finds new files on its own schedule. Like every password in KultrDL, it's kept in the iOS Keychain.
- After reading the server, the page shows how many songs your account has played.

The same as KultrDL for Android 1.2.1; backups still move between the two.

## Install

Download **KultrDL.ipa** below and install it with **Sideloadly** (Windows, Mac), **AltStore** (Windows, Mac) or **Impactor** (Linux) — or with no computer at all, through **SideStore**. It installs over earlier versions and keeps your library. New to this? Follow the step-by-step guide: https://github.com/evropiani/KultrDL_iOS/blob/main/docs/INSTALL.md

Or add the source `https://gist.githubusercontent.com/evropiani/6e3a3c18525a228d03924674430c4d48/raw/evropiani.json` to AltStore or SideStore, and new versions arrive as updates.
"""####),
    ("1.1.0", ####"""
## KultrDL for iOS 1.1.0

**Suggestions made for you, new-release alerts, Navidrome, and artist blocking** — what KultrDL for Android 1.2.0 brought, now on the iPhone.

### For you
A new section at the top of Home, worked out on your iPhone once a day:
- **New releases** from the artists you play: albums, EPs and singles, with how long ago they came out.
- **Made for you:** Daily Mixes (grouped by the kind of music you play), Release Radar, Discover (artists new to you) and “Because you play …”. Save any mix as a playlist with **Keep updated** and it gets new songs every day.
- **Albums for you** from artists like the ones you love, and **Missing from your collection**: albums by artists you own that you don't have yet.
- **Rediscover:** songs you used to play a lot but haven't heard in a while.
- Touch and hold any suggestion for **More like this**, **Not interested** or **Never this artist**, or to download it (to the iPhone or to Navidrome).

It learns from what you play here — now including skips — and from what you heart, save, download and put in playlists. In **Settings → Recommendations** you can also let it learn from:
- **the Music app's library** — what you have there and how often you play it (songs stored on the iPhone then play in your mixes, offline too),
- your **Navidrome** server: play counts, stars, ratings and everything you own there,
- **Last.fm** (username and a free API key) and **ListenBrainz** (username; its weekly playlists show up as mixes).

Also there: a **Familiar ↔ Discover** slider, genres to leave out, alerts for new releases (as they come out, weekly, or off), and Wi-Fi/charging limits for the daily update. With no connection, mixes are made from what's on the iPhone.

### Navidrome
Connect your server in Settings → Recommendations → Navidrome (the password is kept in the iOS Keychain). Its songs play straight from it in mixes, it's never suggested what you already own, and **Download to Navidrome** puts songs and albums into its music folder (through your saved SFTP/FTP server) and asks it to rescan. A server on your home network at a plain `http://` address works too.

### Block artists
“Block artist…” in any song's menu (pick which of the credited artists). Their songs, and every song they're featured on, are hidden in search, albums, playlists, your library and suggestions, and skipped if they come up in the queue. Manage the list in Settings → Recommendations → Blocked artists.

Backups now include blocked artists, your answers to suggestions and the Navidrome connection (without its password) — the same as KultrDL for Android 1.2.0, so they move between the two.

## Install

Download **KultrDL.ipa** below and install it with **Sideloadly** (Windows, Mac), **AltStore** (Windows, Mac) or **Impactor** (Linux) — or with no computer at all, through **SideStore**. It installs over 1.0 and keeps your library. New to this? Follow the step-by-step guide: https://github.com/evropiani/KultrDL_iOS/blob/main/docs/INSTALL.md

Or add the source `https://gist.githubusercontent.com/evropiani/6e3a3c18525a228d03924674430c4d48/raw/evropiani.json` to AltStore or SideStore, and new versions arrive as updates.
"""####),
    ("1.0.0", ####"""
## KultrDL for iOS

The first release of KultrDL on the iPhone, in the design of Kultr for iOS.

- **Search** YouTube Music, YouTube, SoundCloud, Bandcamp, Apple Music, Deezer and Spotify, or paste a link from any of them, Tidal, Qobuz or Amazon Music.
- **Play** with a queue, the lock screen, Control Center and AirPlay; the colours follow the artwork of what's playing.
- **Download** as FLAC, MP3, AAC, Opus, ALAC, WAV or Ogg Vorbis, with tags and cover art. Downloads show in the Files app.
- **Send** downloads to your NAS or computer over SFTP, FTPS or FTP, into Artist or Artist/Album folders.
- **Keep** favourites, saved tracks, playlists and your listening history, and back them up — the backup opens in KultrDL for Android too.
- **No yt-dlp or ffmpeg needed:** streams, YouTube's challenges and conversion are built in, and YouTube's clients update themselves (Settings → Engine).

## Install

Download **KultrDL.ipa** below and install it with **Sideloadly** (Windows, Mac), **AltStore** (Windows, Mac) or **Impactor** (Linux) — or with no computer at all, through **SideStore**. New to this? Follow the step-by-step guide: https://github.com/evropiani/KultrDL_iOS/blob/main/docs/INSTALL.md

Or add the source `https://gist.githubusercontent.com/evropiani/6e3a3c18525a228d03924674430c4d48/raw/evropiani.json` to AltStore or SideStore, and new versions arrive as updates.
"""####),
]
