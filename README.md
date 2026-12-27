<img src="design/flowtv-icon.svg" width="96" alt="The FlowTV logo">

# FlowTV

An IPTV player for Windows and Android that opens with the games that are on now. Bring your own playlist.

[![Latest release](https://img.shields.io/github/v/release/tregula501/flowtv)](https://github.com/tregula501/flowtv/releases/latest)
[![CI](https://github.com/tregula501/flowtv/actions/workflows/ci.yml/badge.svg)](https://github.com/tregula501/flowtv/actions/workflows/ci.yml)
[![License: GPL v3](https://img.shields.io/badge/license-GPL%20v3-blue.svg)](LICENSE)
![Platform](https://img.shields.io/badge/platform-Windows%20%7C%20Android-lightgrey)

FlowTV does not come with any channels. You need a playlist from a service that you are allowed to use.

## Features

### Finding something to watch
- **Today** - The app opens with the games that are on now, later today and tomorrow. It finds them in the channel names of your playlist and in the TV guide. Each game lists all channels that show it, so you can try another one when a channel freezes.
- **TV guide** - What is on now and in the evenings to come, for the stations of your playlist that have a guide. A table on PCs and tablets, also next to the player, and a list on phones.
- **Search** - Teams, channels, categories and what is on now.
- **Favorites and recently watched channels** - They stay when the playlist is refreshed.

### Watching
- **Reconnects by itself** when a stream drops, and waits for a free connection if your plan allows only a few at once.
- **Multi-View** - Up to 4 channels at the same time. You choose which one you hear. Each channel uses a connection of your plan.
- **Fullscreen with a channel list**, and picture-in-picture on Windows.
- **Buffer size** from 3 to 60 seconds (30 on Android), for connections that are not always steady.
- **Casting from Android** to Chromecast and TVs with Google Cast. The sound is converted for the TV where that is needed.

### Playlists
- **M3U addresses and Xtream Codes accounts** (live channels).
- **Several playlists** - One of them is active. A click switches to another.
- **Always up to date** - The playlist and the guide are refreshed by themselves. If a playlist cannot be loaded, FlowTV says so, and why.

### Privacy
- No account, no ads, no analytics.
- Xtream logins are kept in the secure storage of the system. The address of an M3U playlist, which may contain a login, is stored in the app's own database.
- Addresses and logins are hidden in logs and error messages.

## Installation

Download the files from the [latest release](https://github.com/tregula501/flowtv/releases/latest).

| Platform | File | How |
|----------|------|-----|
| Windows 10 or 11 (64-bit) | `flowtv-x.x.x-windows-x64.zip` | Extract it to a folder of its own and start `flowtv.exe` |
| Android 7 or newer: phones, tablets, Fire tablets | `flowtv-x.x.x.apk` | Open it on the device and allow the installation |

To update, extract the new version over the old one, or open the new APK. Playlists, favorites and settings stay.

If Windows reports a missing file such as `MSVCP140.dll`, install the [Microsoft Visual C++ Redistributable](https://aka.ms/vs/17/release/vc_redist.x64.exe).

Casting needs a 64-bit ARM device, which nearly all current Android phones and tablets are.

## Usage

### Adding a playlist

1. Open **Settings** and choose **Add Playlist**.
2. Choose **M3U URL** and enter the address of your playlist, or choose **Xtream Codes** and enter the server, the user name and the password.
3. If your provider has a separate address for the TV guide, enter it as well. Many playlists already contain it.

The first playlist is active at once. If you add another, click it to switch to it.

### Managing playlists

In **Settings**, under **Playlists**:

- **Click a playlist** to make it the active one.
- The menu next to it has **Edit**, **Refresh** and **Delete**. A new address loads its channels when you save it.
- **Refresh playlists on launch** can be turned off.

If "update failed" appears on the start page or next to a playlist, the reason is shown with the playlist in the settings. Often the address has changed or the login in it has expired.

### Keyboard shortcuts on a PC

| Key | Action |
|-----|--------|
| `Space` | Play or pause |
| `F` | Fullscreen |
| `C` | Show or hide the channel list (in fullscreen) |
| `Backspace` | Back to the previous channel |
| `M` | Mute |
| `A` | Change the aspect ratio |
| `P` | Picture-in-picture |
| `Ctrl+F` | Search, then `Enter` for the first result |
| Arrow keys, `Enter` | Move through the TV guide, watch or read about a program |
| `Esc` | Clear the search, close the channel list, leave fullscreen |
| `1` to `4` | Choose which channel you hear (in Multi-View) |

## Building from source

You need [Flutter](https://docs.flutter.dev/get-started/install) **3.41.2**, the version that CI uses, and

- for Windows: Visual Studio with the workload "Desktop development with C++"
- for Android: the Android SDK and JDK 21

```bash
git clone https://github.com/tregula501/flowtv.git
cd flowtv
flutter pub get

# The code for the database is generated
dart run build_runner build --delete-conflicting-outputs

flutter run -d windows

flutter build windows --release
flutter build apk --release
```

Before opening a pull request, run `flutter analyze` and `flutter test`. CI does the same and builds both platforms.

### Project structure

```
lib/
├── core/           # Themes, errors, logging, time zones, helpers
├── data/           # Database (Drift), downloads and parsers (M3U, XMLTV, Xtream)
├── domain/         # Games and guide, casting, connection handling
├── l10n/           # Texts (English)
└── presentation/   # Screens, widgets and Riverpod providers
```

### Built with

- [Flutter](https://flutter.dev) and [Riverpod](https://riverpod.dev)
- [media_kit](https://github.com/media-kit/media-kit) (libmpv) for playback
- [Drift](https://drift.simonbinder.eu) (SQLite) for storage
- [flutter_chrome_cast](https://pub.dev/packages/flutter_chrome_cast) and FFmpeg for casting

## Not there yet

These are ideas, not promises:

- Recording, and pausing live TV
- Movies and series, and the TV guide, of Xtream accounts
- Choosing subtitles and audio tracks
- Profiles with a PIN
- Android TV and remote controls, macOS, Linux and iOS

## Contributing

Bug reports and ideas are welcome: [report a bug](https://github.com/tregula501/flowtv/issues/new?template=bug_report.md) or [suggest a feature](https://github.com/tregula501/flowtv/issues/new?template=feature_request.md). Please never post the address of your playlist, because it may contain your login. For security problems, see [SECURITY.md](SECURITY.md).

## License

FlowTV is free software under the [GNU General Public License v3.0](LICENSE).

## Disclaimer

FlowTV is a media player. It does not provide any TV content. You are responsible for having the right to watch what you open with it.
