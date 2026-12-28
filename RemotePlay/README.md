# Remote Play

Vision Captain plays a PS5 through [chiaki-ng's core](https://github.com/chiaki-ng/chiaki-ng-core),
the open-source library that speaks Sony's Remote Play.

Everything in this folder, and everything that links it, is under the GNU Affero General
Public License, version 3 or later. The core carries two additional permissions (see
`chiaki-ng-core/LICENSE`). [LICENSING.md](../LICENSING.md) says how they apply to this
project and lists the changes made to the core.

| Path | What |
|---|---|
| `chiaki-ng-core/` | The core, a git submodule pinned to one commit. Nothing in it is ever changed |
| `patches/` | The project's changes to the core. `build.zsh` copies the core into its cache and puts them on the copy. One so far: the last controller input packet is resent 20, 50, 100 and 200 ms after it, as chiaki-ng 1.10.1 does, where the core resent it twice 20 ms apart |
| `bridge/` | The project's C++ over the core, with a plain C face in `bridge/include/vc_remote_play.h` |
| `CMakeLists.txt` | Builds the core and the bridge as static libraries |
| `build-deps.py` | Builds OpenSSL, nghttp2, curl and Opus from pinned sources for one platform |
| `build.zsh` | Builds it all into `Core/Binaries/VCRemotePlay.xcframework`, with the licence texts of everything in it |

Swift reaches it through the `RemotePlayKit` module in `Core`, so the apps never touch C++.

## Building

```sh
git submodule update --init
brew install cmake ninja pkgconf
RemotePlay/build.zsh
```

`build.zsh` also needs `python3`, and `cmake` must be 3.28 or later.

`scripts/verify.sh` runs `build.zsh` first. The first build takes several minutes. After
that the finished framework comes from `~/Library/Caches/vision-captain-remote-play`, keyed
by the core's commit, the patches, the bridge and the compiler, so every checkout shares
one build. Set `VC_REMOTE_PLAY_CACHE` to keep the cache somewhere else, for example to try
a build from nothing. The framework isn't in git. Xcode can't open the project's `Core`
package until it exists.

The submodule is never changed by a build. Each build copies the core as it stands into
the cache, puts the patches on the copy and builds the copy, so a build that is stopped
leaves nothing behind, and two builds can't get in each other's way: a second build of the
same inputs waits for the first and then uses its result.

The licence texts of what is in the framework go with it: in
`VCRemotePlay.xcframework/Licences`, and in `Core/Notices/Licences`, which the
`RemotePlayNotices` target of the `Core` package copies into both apps. See
[docs/third-party.md](../docs/third-party.md).

It builds for the Mac (Apple silicon and Intel), the Vision Pro and the visionOS simulator
(Apple silicon only).

## Trying it

Let's play's steps and the viewer are in every build. The Mac's window for playing at the
desk is in Debug builds only.

- **Vision Pro:** open PS5, choose "Remote Play in Vision Captain" in Ways to play, tap
  Let's play. Its four pages are Get ready, Sign in to PlayStation, Pair with your PS5
  (on the PS5: Settings, System, Remote Play, Link Device, then its eight digits) and Play.
  Play opens the viewer, which plays the PS5 with the controller connected to the Vision
  Pro. Once all is set up, Let's play starts the game at once. No Mac is needed.
- **Mac:** Let's play for the same way shows the sign-in and the pairing, then a third step,
  "Send to your Vision Pro", which hands both over the apps' own link. The Vision Pro asks
  before it takes them. The QR code for Sony's page only shows on the Mac, where a phone
  can scan it.
- **Mac, to play at the desk:** run the Debug app with `--remote-play` for a plain window
  with the steps and the picture. `--find-ps5` prints the consoles for six seconds.

The sign-in, the consoles and the pairing keys are kept in the Keychain, under the service
`dev.chendoom.visioncaptain.remote-play`.

## What has been tried

This is what this repository records, as of 28 December 2026: its files, the dated comments
in its source and its commits. The latest dated trial of Remote Play in it is of
26 November 2026. A trial that isn't recorded here may still have happened.

**On the Mac's plain window, with a PS5** (recorded 25 November 2026): sign-in by QR code,
pairing by code, picture, sound and controller.

**In the Vision Pro, with a PS5:**

| Date | What the record says | Where |
|---|---|---|
| 25 Nov 2026 | A PS5 was streamed to the headset over Wi-Fi, which paused for about 110 ms at a time | [docs/measurements.md](../docs/measurements.md) |
| 25 Nov 2026 | The picture stuttered when each frame was shown as it arrived. Frames are now shown at a steady beat | `CapturePipe.swift` |
| 25 Nov 2026 | Rumble failed: the system's haptics service dropped every engine as it started, and the controller's presses stopped arriving. The code now uses the plain haptics player and limits its tries | `RemotePlayController.swift` |
| 26 Nov 2026 | Started before the PS5 had answered on the home network, a game went through PlayStation Network and took half a minute to show a picture. The app now waits up to three seconds for an answer first | `RemotePlayCenter.swift` |
| 26 Nov 2026 | The PS button opened the Vision Pro's Home. It is the game's only when the person's Home-button setting lets apps handle it | `RemotePlayController.swift` |
| 26 Nov 2026 | With the screen curved, the controller's presses didn't arrive. The curved screen can now be looked at, which is what sends them to the viewer | `PictureScreen.swift` |
| 26 Nov 2026 | A PS5 that refused to play showed only a black picture, as the words over it were not seen. They now float in front of the window | `CaptureViewerView.swift` |
| Not dated | A little judder on fast pans over Wi-Fi, which a network cable into the headset removes. The way is marked as tested | `catalogue/v2.json`, `ps5-vision-captain` |

Also found in play on 26 November 2026, without saying on which device: Play straight after
Stop was refused as "in use", so the app now tries again by itself (`PlayStart.swift`).

These say what was found and what the code does about it now. Nothing here records a second
trial after a change.

**Built, and not recorded as tried on a PS5:**

- In the Vision Pro: signing in and pairing on its own pages, the stream's sound, 3D and
  Smooth on the PS5's picture, Steadier on Wi-Fi, and the hand-over from the Mac.
- On either device: rumble since the change above, trigger effects, the light bar, tilt and
  turn, the microphone, the PS5's keyboard, surround and 3D audio, HDR, the choice of data
  rate, play away from home, an account id in place of signing in, pairing through the
  PlayStation account, waking the PS5, resting it on Stop, the patched resends of
  controller input, and the NAT check (in the bridge, not yet on a screen).

**Not known:** whether visionOS lets the app broadcast to find the PS5 ("Try every address
in turn" is the fallback), and whether rumble and trigger effects reach a controller
connected to the Vision Pro.

## What is in the bridge

| C (`vc_remote_play.h`) | Swift (`RemotePlayKit`) | What |
|---|---|---|
| `vcrp_open_saved` | `RemotePlay.open(saved:)` | Opens the core, with what it saved before |
| `vcrp_search_*` | `RemotePlay.search`, `RemotePlayFinder` | Consoles on the home network |
| `vcrp_sign_in_*` | `RemotePlay.signIn` | Signing in to PlayStation Network with a code |
| `vcrp_add_player`, `vcrp_pair`, `vcrp_wake`, `vcrp_forget_console` | `RemotePlay.addPlayer`, `pair`, `wake`, `forget` | Who plays, and pairing |
| `vcrp_session_*` | `RemotePlaySession` | One go at playing: frames, sound, events, statistics |
| `vcrp_controller_state` | `RemotePlayControllerState`, `RemotePlayControllerFeed` | The controller |

The picture arrives as H.264 or HEVC in Annex B form; `AnnexB.swift` turns it into samples
an `AVSampleBufferDisplayLayer` decodes and shows at once. The core decodes the sound
(Opus) and `RemotePlaySound` plays it with a 60 ms reserve.

The viewer draws decoded frames, so `RemotePlayDecoder` (VideoToolbox) sits between the
session and the viewer's `CapturePipe`. `Core/Sources/RemotePlayCenterKit/RemotePlayCenter.swift` is the one model
both apps use.

Not built yet: the DualSense's fine haptics as themselves (they are played as rumble), the
controller's speaker, more than one controller, and Remote Play's own numbers in the app's
red, yellow and green verdict. Most of the words of the steps, the overlay and the
viewer's PS5 controls are in the catalogue. Some in the viewer's menu are still plain
English in the code, among them its tab names, its statistics line, the note under Sound
and Test rumble.

## Licence and releases

Both app targets link `RemotePlayKit`, so every build carries the AGPL core, Release
builds too. A build that is given to anyone else must come with its source under the same
licence: this repository at the commit it was built from, the pinned core, the patches and
these build scripts. See [LICENSING.md](../LICENSING.md).
