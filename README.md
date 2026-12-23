<p align="center">
  <img src="docs/app-icon.png" width="112" alt="Gevun app icon">
</p>

<h1 align="center">Gevun</h1>

<p align="center">
  <img src="https://img.shields.io/badge/iOS-27%2B-007AFF?style=flat-square" alt="Requires iOS 27 or later">
</p>

A music player for your Navidrome library on iPhone and iPad.

## Screenshots

<picture>
  <source media="(max-width: 600px)" srcset="docs/screenshots/gevun-phone.png">
  <img src="docs/screenshots/gevun-wide.png" width="100%" alt="Gevun library, album, playlist, now playing, lyrics and queue screens">
</picture>

## Features

- Browse albums, artists, songs, and genres, or search your library. Offline, search finds your downloads.
- Choose which sections the Library page shows.
- Favorite songs, albums, and artists, synced with Navidrome and available offline.
- Create, edit, and play playlists, and keep them downloaded as they change.
- See an artist's top songs, biography, and similar artists.
- Stream in original quality or a lower quality, set separately for Wi-Fi and mobile data.
- Background playback and lock-screen controls. Streams carry on by themselves after a dropped connection.
- Follow synced lyrics and tap a line to jump to it.
- Download songs and albums for offline listening, in original quality or a smaller supported format.
- Export downloaded songs to Files or share them with other apps.
- Add songs to your queue, play next, shuffle, reorder, remove or clear what's up next, and repeat tracks or albums.
- Crossfade between songs, with an adjustable length.
- Even out the volume between songs with ReplayGain.
- Offline, albums and playlists play the songs you've downloaded and skip the rest.
- Automatically save your queue and restore it paused, with offline recovery and Navidrome sync.
- Share listening links for songs and albums when enabled on your server.
- Switch between multiple Navidrome servers.
- Use it on iPhone and iPad, with a sidebar, a two-pane player and keyboard shortcuts on larger screens.
- Dark, light or automatic appearance. Album, playlist, artist and player screens take their colors from the artwork.

## Install

Requires **iOS 27 or later** and a Navidrome server.

Download **Gevun.ipa** from a [release with an IPA attached](https://github.com/DjangoCustard225/Gevun/releases). The IPA is unsigned; sign it with your sideloading tool before installing.

Open Gevun and sign in with your server address, username, and password. You can add more servers in Settings.

Music streams in its original format unless you pick a lower quality in Settings. Download songs or albums from their menus, then find them under Library → Downloaded to listen offline. Converted downloads depend on your server's transcoders and native format support on your device.

Export saved songs from their menus, or export everything from Library → Downloaded or Settings → Downloads. Gevun prepares the files with a progress bar, then opens the share sheet. FLAC, AAC, and MP3 exports include available song details, cover artwork, and lyrics without encoding the audio again. FLAC and MP3 keep their existing tags. AAC uses M4A; MP3 and FLAC can also include timed lyrics. Exports include available composer, tempo, and comments, and retain JPEG/PNG cover bytes. MP3 and FLAC also carry available MusicBrainz and ReplayGain tags.

Manage automatic queue sync or manually transfer a queue from Settings → Listening queue.

## Privacy

No ads or analytics. Passwords stay in Keychain. Listening history sharing is optional and off by default.

Licensed under the [MIT License](LICENSE).
