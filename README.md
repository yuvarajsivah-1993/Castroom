# Castroom

Stream movies, share photo slideshows, or mirror a Mac window to Android TV over your home network. Pick files on the sender or let someone choose a title with the TV remote. The TV streams the media without keeping a movie library.

**[Published builds and checksums](https://github.com/yuvarajsivah-1993/Castroom/releases/latest)** · [Walkthrough](docs/walkthrough.mp4)

Install **both** the [Mac app](https://github.com/yuvarajsivah-1993/Castroom/releases/download/v1.3.0/Castroom-1.3.dmg) and [TV receiver](https://github.com/yuvarajsivah-1993/Castroom/releases/download/v1.3.0/Castroom.apk) at version 1.3 for mirroring with audio. The [complete bundle](https://github.com/yuvarajsivah-1993/Castroom/releases/download/v1.3.0/Castroom-1.3-bundle.zip) includes both apps and the illustrated guide.

![TV playback controls with a sample video](docs/screenshots/player.png)

## First movie

1. Install **Castroom.apk** on Android TV 8 or later and open Castroom. With ADB configured, run `adb install -r Castroom.apk`. Use a trusted installer if sideloading on the TV.
2. Open the DMG on an Intel or Apple silicon Mac running macOS 12 or later. Drag Castroom into Applications. The disk image also contains the TV APK and silent MP4 guide.
3. Connect both devices to the same trusted network. Allow local network access. Check the discovered TV address against the one on the TV, or enter its IPv4 address manually. Enter the six digits shown there.
4. Drop files into Castroom, choose **Play on TV** and keep the Mac awake with the lid open. **Share folder** instead opens a library on the TV. Playback begins when you choose a title.
5. Choose **Stop playback** to close the session. Sleeping the sender or leaving the network interrupts playback.

This is a preview release. The Mac app is ad hoc signed and has no Apple notarization. Gatekeeper may block the download. Build from source below if preferred. The APK uses a development signing key. An existing installation signed with another key cannot be updated in place. Uninstalling clears its saved pairings and progress.

<img src="docs/screenshots/mac.png" alt="The Mac connection and sharing window" width="530">

## Mirror a window or display

Use version 1.3 on both devices. On macOS 14 or later, enter the TV address and code, optionally enable **Share audio**, then click **Mirror screen**. Choose a window or display in the macOS sharing picker. Select **Stop mirroring** when done. Share a single window to keep unrelated apps and notifications private.

Live mirroring targets up to 1920 × 1080 at 30 fps using H.264. Actual resolution follows the selection’s aspect ratio. Frame rate depends on motion, network and decoder speed. Still windows refresh less often. Optional 48 kHz stereo carries app or display audio, including other sounds from the selected app. The microphone is never captured. Protected windows may appear blank. For movies, choose the file directly for original quality and better audio synchronization. Castroom uses its own receiver and does not appear in AirPlay or iOS Screen Mirroring.

## Playback and sharing settings

| Setting | What it does |
| --- | --- |
| Adaptive · Wi-Fi | Encodes eligible MP4, M4V and MOV videos on demand with VideoToolbox. The TV chooses among 480p, 720p and 1080p HLS streams. Three-second segments, two ahead and up to seven cached per encoder limit temporary storage. |
| Original quality | Streams byte ranges directly. Choose this for native 4K, multiple audio tracks or embedded captions. Your TV must decode the original container, video and audio. |
| Convert to 1080p, 720p or Compact video | Prepares one movie in temporary Mac storage before playback. Allow time and free space for the export. |
| Photo duration | Choose 3, 6, 10 or 20 seconds, or Manual. Photos are resized for the display and sent as JPEG. |
| Share folder | Includes supported media in subfolders and matching UTF-8 .srt files up to 2 MB. Pair Movie.mp4 with Movie.srt. The folder scan skips hidden files and symbolic links and allows up to 5,000 items. Select the folder again to rescan. |
| Add files | Append media while playing in Adaptive or Original mode. Open TV library to change the queue. |
| Remember TV | Optional. Pair once with the code, then leave it blank on the same TV address. Use Castroom → Forget TV on Mac or Menu on the TV pairing screen to clear trust. |
| Resume | The TV remembers progress locally for the same file path and size. Choose Start from beginning in playback options to restart. |
| Show on Watch Next | Optional generic Castroom card on compatible Android TV launchers, including Zephyr where enabled. Reopen the session or reconnect the sender to play. Launcher support varies. |

![TV library with sample items](docs/screenshots/library.png)

## Remote controls

| Action | TV remote |
| --- | --- |
| Pause or resume | OK during playback |
| Seek | Tap Left or Right for 10 seconds. Tap twice for 20 seconds. Hold to scan with preview thumbnails when available, release to seek. |
| Playback controls | Down, then Left or Right and OK for previous, rewind, play, forward, speed, mute or next |
| Playback options | Menu during a movie, or Down twice. Choose restart, 0.5×, 0.75×, 1×, 1.25×, 1.5× or 2×, Watch Next, available captions or audio tracks. |
| Open library | Up during playback when controls are unfocused, or TV library on Mac |
| In library | Up and Down select, OK plays, Right queues, Left removes, Back closes |
| Slideshow | Left or Right changes photo. OK pauses or resumes. |

On Mac, select a title, drag the timeline, change volume, mute, repeat, adjust speed or set slide duration. Keyboard shortcuts include Space for pause, arrows for seeking or changing photos, M for mute and 2 for speed.

![TV options screen](docs/screenshots/settings.png)

## iPhone and iPad

The repository includes an iOS 17+ sender. Open **Castroom.xcodeproj** in Xcode, choose your signing team and a unique bundle identifier, and run on your device. There is no pre-signed IPA. Choose Photos or Files, confirm the TV address, enter the code and tap Play on TV. Imports use temporary device storage. Clear the selection to remove those copies. Keep the app in the foreground. Use the mobile controls or the TV remote. Screen sharing is Mac-only.

## Privacy and troubleshooting

- Use a trusted private LAN. Pairing and media use unencrypted local connections. The code, session URL and first trust exchange can be observed on an untrusted network. Do not forward ports. Remembered credentials use the Apple Keychain and TV app preferences.
- If discovery fails, check the address manually. Disable guest-network isolation for these devices or use a shared private network. Allow the TV connection on TCP 49716 and the return connection to the sender's temporary port.
- A short control connection failure triggers a reconnect attempt. If pairing expires, reopen the receiver and enter the current code. Keep both apps open.
- For buffering, try Adaptive on a fast Mac or a wired TV connection. Adaptive works best with unrotated video and a single AAC track. Try Original for other formats or preconvert one file. Seeking, subtitle support and playback speed depend on the TV decoder.
- Test coverage includes short OnePlus Android 11 playback sessions with two 4K HEVC/AAC sources, seeking, switching quality, reconnecting and mirroring both a dedicated Mac test window and an entire display. On the OnePlus, the dedicated window averaged 28.7 fps. A short full-display sample reached 30 fps. Audio playback showed occasional buffer underruns and the TV reported about 275–304 ms of audio latency. End-to-end lip sync, iOS hardware, full-length endurance, audio track switching and Watch Next need further device testing.

## Build and test

Use macOS with recent Xcode and the macOS 14+ SDK. For Android, install JDK 17, Android SDK platform 34 and build-tools 34.0.0. Set ANDROID_HOME or CASTROOM_SDK if needed. The build generates a local development keystore unless KEYSTORE is set. Supply CASTROOM_KEY_PASSWORD for a custom keystore with matching key and store passwords. Keep signing keys private and stable across updates.

```sh
bash build.sh mac
python3 tests/stream.py
bash build.sh tv
bash package.sh
(cd dist && shasum -a 256 -c SHA256SUMS)
```

Run both builds before packaging. Outputs are in dist. The loopback test exercises pairing, input validation, photo caching, concurrent byte ranges and reconnects. For an interactive test receiver session, run from the repository root with a sample media directory.

```sh
bash tests/device/build.sh
build/receiver-test TV_IP once SAMPLE_FOLDER TV_CODE
# Substitute --mirror for SAMPLE_FOLDER to send sample screenshots.
# Commands on standard input include ITEM 0, SEEK 30000, DROP and STOP.
```

The iOS project can be regenerated with XcodeGen from project.yml. The silent guide is built from the included screenshots by running `swift tools/walkthrough.swift` with a fresh build directory and copying build/walkthrough.mp4 to docs.

[MIT license](LICENSE)

### Live window test

On macOS 14.4 or newer, open Castroom on the TV. The test shares only its own moving window for 35 seconds and plays three system sounds. It never selects your desktop. Use a trusted network.

```sh
swiftc -O -DCASTROOM_TEST -module-cache-path build/cache mac/{Adaptive,Discovery,Library,Mirror,Pairing,Prepare,Preview,Relay,Stream,Transport}.swift tests/live/main.swift -o build/live
build/live TV_IP TV_CODE
```

TV status reports time, SCREEN, rendered frame count, dimensions, audio playback head in stereo frames, non-silent audio blocks and submitted video frames. Measure differences between reports after startup.
