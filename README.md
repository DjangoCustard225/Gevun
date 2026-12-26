<p align="center">
  <img src="docs/app-icon.png" width="112" alt="Gevun app icon">
</p>

<h1 align="center">Gevun</h1>

<p align="center">
  <img src="https://img.shields.io/badge/iOS-27%2B-007AFF?style=flat-square" alt="Requires iOS 27 or later">
</p>

Play the music on your [Navidrome](https://www.navidrome.org) server, on iPhone and iPad.

<picture>
  <source media="(max-width: 600px)" srcset="docs/screenshots/gevun-phone.png">
  <img src="docs/screenshots/gevun-wide.png" width="100%" alt="Gevun library, album, playlist, now playing, lyrics and queue screens">
</picture>

## Features

- Browse and search your albums, artists, songs, genres and playlists.
- Download music and keep listening offline.
- Stream in original quality, or pick a smaller size for Wi-Fi and mobile data.
- Follow synced lyrics, word by word if your server has the timing, and tap a line to jump to it.
- See artist photos and animated album covers from Apple Music.
- Make playlists and star favorites. Both sync with your server.
- Pick up your queue where you left off.
- Crossfade between songs and even out their volume with ReplayGain.
- Export downloads to Files or share them with other apps.
- Choose a light, dark or automatic theme.
- Use more than one server.

## Install

You need iOS or iPadOS 27 and a Navidrome server.

1. Download `Gevun.ipa` from the [latest release](https://github.com/DjangoCustard225/Gevun/releases/latest).
2. Sign and install it with your sideloading tool. The file is unsigned, so it won't install by itself.
3. Open Gevun and enter your server address, username and password.

Smaller streams and downloads are converted by your server, so it needs transcoding set up.

To build the app yourself, see [Building Gevun](docs/BUILDING.md).

## Privacy

No ads or analytics. Your password stays in the Keychain. Your listening history and queue are saved to your Navidrome server, which can pass your plays on to Last.fm or ListenBrainz if you linked them there. You can turn both off in Settings.

Gevun sends artist and album names to Apple to find photos and animated covers. Turn off Enrich Artist Page in Settings to stop this.

[MIT License](LICENSE)
