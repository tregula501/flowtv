# FlowTV: Flutter 3.50.4 upgrade plan

Written 2026-12-26. Current: Flutter 3.41.2. Target: **3.50.4** (latest stable, released 2026-12-21).

## Verdict

Go, and go straight to 3.50.4. No feature is lost. The whole upgrade was built and run in an isolated copy on Windows and on a Fire tablet (Android 11). It needs under 100 changed lines outside `pubspec.lock`, about 30 of which are automatic import swaps.

The bigger problem is not Flutter. The review found bugs that already lose data or break playback today. Fix those first, otherwise they will look like upgrade regressions.

## What was tested on 3.50.4

| Check | Result |
|---|---|
| Unit tests | All 354 pass, with old and new packages |
| Windows playback, panel and fullscreen | Works, picture confirmed |
| Windows stress: 4 min live video, 452 resizes, 19 channel changes | No crash, no frozen video |
| Tablet playback, fast channel switching, background and return | Works |
| Tablet fullscreen | Works once bug 1 below is fixed |
| Tablet release build (R8), SDK step only | Installs, plays, exits cleanly |
| Bundled ffmpeg used for casting | Runs, hardware encoder present |
| Newest packages + `material_ui`, debug, both platforms | Works |

**Not tested:** a real cast to a TV, MultiView with live streams, Picture-in-Picture, phones, sessions longer than a few minutes, and a release build with the newest packages.

## Step 1: Fix what is already broken (on 3.41.2)

Small separate PRs, each with tests. Line numbers are as of commit `1cd2983`. **Fixed on 2026-12-26**, and part of version 0.5.0. Casting was tested on a real TV that day.

| # | Bug | Where |
|---|---|---|
| 1 | Fullscreen is black since v0.4.0: the `Stack` collapses to 0x0. On a tablet, Back then removes the only page and leaves a blank app | `fullscreen_player_screen.dart:199,223` |
| 2 | Every playlist refresh erases favorites and Recently Watched. The star sets `channels.is_favorite`, but refresh restores from the `favorites` table, which nothing writes to | `playlist_provider.dart:497` |
| 3 | A refresh that returns no channels deletes the whole playlist | `playlist_provider.dart:487,637` |
| 4 | Leaving MultiView with Esc or Back leaves its streams playing with no way to stop them. All slots also play sound at once, over the main channel | `multiview_screen.dart:44`, `multiview_provider.dart:304` |
| 5 | A reconnect in progress ignores Stop and channel changes, so the old channel can start playing again. It also reports success without checking, so retries 2 and 3 never run | `retry_controller.dart:84,95` |
| 6 | "Stop casting" never resumes local playback. Fixed upstream: pin `flutter_chrome_cast: '>=1.4.8 <1.5.0'` | `cast_service_android.dart:341` |
| 7 | If a cast ends any other way, the proxy, ffmpeg and provider connection keep running. Four upstream errors end a cast with no message | `cast_service_android.dart:157`, `hls_proxy_service.dart:471` |
| 8 | The guide stores every channel the provider lists. In testing 99.5% of 611,803 rows were for channels not in the playlist: a 219 MB database and low-memory warnings on the tablet. Keep only channels in the user's playlists | `epg_repository.dart` |
| 9 | "Refresh on launch" and the guide interval settings are ignored at startup | `playlist_provider.dart:68`, `epg_provider.dart:232` |
| 10 | Log redaction hides only part of some playlist URLs. Dart does not expand `$1` in `replaceAll` | `logger.dart:35` |

Also in this step: make CI build Android, and let a broken Windows build fail the run (`ci.yml` has `continue-on-error: true`).

**Done when:** a favorite survives a refresh, fullscreen and Back work on both devices, nothing plays after leaving a screen, and one channel has been cast to a TV for 10 minutes. Google switched its default Cast receiver to another HLS player between April and September 2026, so cast **before** step 2. Otherwise a change on the TV looks like an upgrade regression.

## Step 2: Flutter 3.50.4 and the Android toolchain only

- `settings.gradle.kts`: AGP 9.3.1, Kotlin 2.4.20
- `gradle-wrapper.properties`: Gradle 9.5.0
- `app/build.gradle.kts`: replace `kotlinOptions` with `kotlin { compilerOptions { jvmTarget = JvmTarget.JVM_17 } }`
- `gradle.properties`: `android.newDsl=false`, `android.builtInKotlin=false` (Flutter adds these itself)
- `app.dart:285`: `axisAlignment: -1` becomes `alignment: Alignment.topCenter`
- `ci.yml`: all three Flutter pins to 3.50.4, plus a temporary `--no-fatal-infos`
- `app/build.gradle.kts`: write `targetSdk = 36` instead of taking Flutter's default. 37 needs a new permission to reach devices on the home network, and casting is built on that
- `pubspec.yaml`: raise the Dart limit from `<3.12.0`. It is there so that Dependabot only proposes packages that fit the Flutter in use
- Use `flutter pub get`, not `pub upgrade`
- Use JDK 21, and leave Android Studio as it is until this step is done

Install 3.50.4 next to 3.41.2 instead of replacing it, so going back stays easy.

**Done when:** release builds run on both devices, including 30 minutes of Windows video and a 10 minute cast with the screen off.

## Step 3: Newest packages

- **3a:** wakelock_plus 1.8, flutter_secure_storage 11, drift 2.36, flutter_riverpod 3.5, cached_network_image 4, shimmer 4. Remove `flutter_svg` (unused). Check that `sqlite3` resolves to 3.3.1 or newer.
- **3b, on its own:** flutter_chrome_cast 2.0. Needs `compileSdk = 37`. Delete `build/flutter_chrome_cast` first: after a version change its old output causes "Unresolved reference" errors in Kotlin. An earlier version of this plan blamed those on the Kotlin plugin and asked for `android.builtInKotlin=true`. That was wrong. The coroutine workaround in `windows/CMakeLists.txt` can then go.
- **3c, on its own:** the ffmpeg used for casting, from 7.1.1 to [7.1.5](https://github.com/yearsyan/ffmpeg-android-build/releases/tag/v7.1.5-r2). It fixes known security holes.

Keep `window_manager` at 0.5.2. Version 0.7 is a rewrite and can wait.

**Done when:** 3a opens an existing database after an in-place install. 3b and 3c pass a real cast: connect, change channel, stop, reconnect.

## Step 4: New Material library

`flutter/material.dart` is deprecated and due to be removed from Flutter during 2027. Run `flutter pub add material_ui`, then `dart fix --apply` (29 files), then drop `--no-fatal-infos`. The one visible change expected is lighter dimming behind dialogs.

After this step the project no longer works on 3.41.2.

## Risks

| Risk | Plan |
|---|---|
| **Windows graphics crash.** 3.50.x only partly fixes a known crash ([flutter#197238](https://github.com/flutter/flutter/issues/197238)). The full fix is due in the next stable, early 2027 | Passed a 4 minute stress test here. Keep the default renderer (Impeller), because the reported crashes on 3.50.2 were with it turned off. If it crashes in step 2, fall back to 3.47.9 |
| **media_kit** has had no release since December 2025. Its repository is still active | Works today on both platforms. It brings FFmpeg 6.0 from 2023, and pinning to its repository does not change that. Watch for a release |
| **Casting** depends on one small plugin and is untested on 3.50.4 | Upgrade it alone (step 3b) and test on a real TV |
| **Going back.** An older app opening a newer database can leave it unable to open again | Fixed with step 1. Copy `flowtv.db` before each step anyway |

Do not use 3.50.0 or 3.50.1. They crash on Windows.

## Features advertised but not there

The README and the store listing named these until version 0.5.0, which removed the claims. The upgrade does not affect them.

- **DVR recording:** code exists but no screen leads to it, and its ffmpeg settings would produce broken files
- **Timeshift, PIN locks and profiles:** not implemented
- **Xtream movies and series:** not implemented (live channels only). The app does not find the guide of an Xtream playlist itself. It works if its address is entered under Edit
- **TV remotes, macOS, Linux, iOS:** not supported by this project

About 1,900 lines of app code are never used, mostly recording and the pop-out player.
