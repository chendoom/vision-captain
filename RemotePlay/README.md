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

Signed Debug builds only, at present.

- **Vision Pro:** open PS5, choose the way "Vision Captain" (first in Ways to play), tap
  Let's play. It lists what is left: 1. Sign in to PlayStation, 2. Pair with the PS5
  (Settings, System, Remote Play, Link Device, then its eight digits). Play opens the
  viewer, which plays the PS5 with the controller connected to the Vision Pro. No Mac is
  needed.
- **Mac:** the same Let's play shows the same two steps and a third, "Send to your Vision
  Pro", which hands the sign-in and the pairing over the apps' own link. The QR code for
  Sony's page only shows on the Mac, where a phone can scan it.
- **Mac, to play at the desk:** run the Debug app with `--remote-play` for a plain window
  with the steps and the picture. `--find-ps5` prints the consoles for six seconds.

The sign-in, the consoles and the pairing keys are kept in the Keychain, under the service
`dev.chendoom.visioncaptain.remote-play`.

## What has been tried

As recorded on 25 November 2026. Check the code and the issue list for anything newer.

- Tried on the Mac's plain window with a PS5: sign-in by QR code, pairing by code,
  picture, sound and controller.
- Built and **not recorded here as tried on a PS5 or on the headset**: everything in the
  Vision Pro (the way, Let's play's steps, the viewer as the player with Curved, 3D and
  Smooth), the hand-over from the Mac, rumble, trigger effects, the light bar, the
  microphone, the PS5's keyboard, surround and 3D audio, HDR, the data rate, play away from
  home, pairing through the PlayStation account, and the NAT check (in the bridge, not yet
  on a screen).
- Not known: whether visionOS lets the app broadcast to find the PS5 ("Try every address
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
controller's speaker, more than one controller, wording in the catalogue (the steps, the
viewer's PS5 menu and overlay are plain English in the code), and Remote Play's own numbers
in the app's red, yellow and green verdict.

## Licence and releases

Both app targets link `RemotePlayKit`, so every build carries the AGPL core, Release
builds too. A build that is given to anyone else must come with its source under the same
licence: this repository at the commit it was built from, the pinned core, the patches and
these build scripts. See [LICENSING.md](../LICENSING.md).
