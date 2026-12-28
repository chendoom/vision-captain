# Vision Captain

Vision Captain is a pair of apps, one for the Mac and one for Apple Vision
Pro, for playing console and Mac games on a large screen in the headset.

The project, its Xcode targets and its schemes are still named "Vision HDMI",
the app's earlier name.

![The Mac app with PS5 chosen: each part the game travels through is graded, here with the Vision Pro's Wi-Fi as the one compromise. Sample data.](docs/images/mac-ps5.png)

## What it does

- **Says whether your setup can play, and what holds it back.** You choose a
  platform (PlayStation, Xbox, Mac). The app shows each part the game travels
  through, in order, and grades it: red, you can't play this way now; yellow,
  you can with a compromise; green, as good as it gets. Each part has its own
  tests, fixes and settings. Both apps show the same screen from shared code.
- **Shows a capture card's picture in the headset.** A USB capture card on a
  Developer Strap is shown in a viewer with low lag. The viewer can smooth
  30 fps to 60, curve the screen, and show the picture in 3D from an estimate
  of depth.
- **Relays a capture card's sound from the Mac.** visionOS gives an app no
  sound from a capture card, so the Mac app can send that sound to the headset
  over an encrypted link between the two apps.
- **Plays a PS5 by Remote Play.** The Vision Pro app signs in to PlayStation
  Network, pairs with a PS5 on the home network and plays it with a
  controller. No capture card or Mac is needed for this. The Mac app can do
  the sign-in and pairing instead and send them across. It is built on
  [chiaki-ng's core](https://github.com/chiaki-ng/chiaki-ng-core), an
  open-source library that speaks Sony's Remote Play. See
  [RemotePlay/README.md](RemotePlay/README.md) for what has been tried and
  what has not.
- **Tests the network.** Speed and steadiness between the Mac and the headset,
  the internet connection, hardware encode time on the Mac, and a sound and
  picture sync test.

Vision Captain is not affiliated with Sony, Microsoft or Apple.

## Supported hardware

| | Needs |
|---|---|
| Mac app | macOS 26 or later. Tried on Apple silicon; built for Intel too, untried |
| Vision Pro app | visionOS 26 or later. Some picture features need visionOS 27 |
| Capture | A Developer Strap and a USB (UVC) capture card. One card has been tried: the Elgato 4K X, on a second-generation strap |
| Remote Play | A PS5 on the same network, a PlayStation Network account, and a controller connected to the device that plays |

What other cards, straps and headsets do is recorded with its sources in
[docs/visionos-capture-capabilities.md](docs/visionos-capture-capabilities.md).

## What you need to build

- A Mac with Xcode 27. The project is checked with Xcode 27.2 (Swift 6.4).
- The visionOS SDK that comes with Xcode, and the visionOS simulator if you
  want to run the headset app without a headset.
- `git`, to fetch the submodule.
- For `RemotePlay/build.zsh`: `cmake` 3.28 or later, `ninja`, `pkgconf` and
  `python3`. With Homebrew:

  ```sh
  brew install cmake ninja pkgconf
  ```

  `python3` comes with Xcode's command line tools.
- A network connection for the first build. It downloads the sources of
  OpenSSL, curl, nghttp2 and Opus from the addresses pinned in
  `RemotePlay/build-deps.py` and checks each by SHA-256.

No Apple developer account is needed to build, to run the tests, or to run
the Mac app and the simulator.

## Build and test

```sh
git clone --recurse-submodules <this repository>
cd <the folder>
scripts/verify.sh
```

If you cloned without `--recurse-submodules`:

```sh
git submodule update --init
```

`scripts/verify.sh` does everything, and ends with `All passed`:

1. Checks that the two copies of the catalogue are the same.
2. Runs `RemotePlay/build.zsh`, which builds
   `Core/Binaries/VCRemotePlay.xcframework`.
3. Runs the tests in `Core` (`swift test`).
4. Builds the Mac app (Debug and Release) and the Vision Pro app (simulator,
   device, and device in Release), all unsigned.

It takes an optional folder for build output:

```sh
scripts/verify.sh /tmp/vision-captain-build
```

### The Remote Play framework

```sh
RemotePlay/build.zsh
```

This builds chiaki-ng's core, the project's bridge over it and the four
libraries under it into one static framework, for the Mac (Apple silicon and
Intel), Vision Pro and the visionOS simulator. The first run takes several
minutes. After that the finished framework is copied from a cache in
`~/Library/Caches/vision-captain-remote-play`, keyed by everything it is built
from. Set `VC_REMOTE_PLAY_CACHE` to use another folder. `--force` builds
again.

The framework is not in git, and the `Core` package cannot be opened in Xcode
until it exists. Run `RemotePlay/build.zsh` or `scripts/verify.sh` once before
opening `VisionHDMI.xcodeproj`.

The build never changes the submodule. It copies the core into the cache,
puts the patches in `RemotePlay/patches` on the copy and builds the copy.

### Running

- **Tests only:** `cd Core && swift test`.
- **Mac app:** open `VisionHDMI.xcodeproj`, choose the scheme "Vision HDMI
  Mac", and run.
- **Vision Pro app:** choose the scheme "Vision HDMI" and a visionOS simulator
  or a Vision Pro.

### Signing

The default build signs nothing, and that is what `scripts/verify.sh` makes.

Signing settings are not in the Xcode project. They are in
[Config/Project.xcconfig](Config/Project.xcconfig), which leaves the team
empty. To sign, for a Vision Pro or for a Mac build that keeps its pairing in
the data protection Keychain:

```sh
cp Config/Local.example.xcconfig Config/Local.xcconfig
```

Then set your own team and your own bundle identifier in
`Config/Local.xcconfig`. That file is not tracked; never commit it.

The Vision Pro app asks for Apple's low-latency streaming entitlement. A team
that has not been given it cannot sign with it. `Local.example.xcconfig` shows
how to build without it; Wi-Fi play is then less smooth.

## Simulator and hardware

| | Simulator or Mac alone | Needs hardware |
|---|---|---|
| The one screen, its verdicts and its rows | Yes, with made-up facts from the Debug launch options (`--sample-…`) | Real verdicts need a real setup |
| Pairing the two apps and the link between them | Yes. The Mac app's Debug launch options (`MacApp/DebugLaunch.swift`) include pairing with nobody there to press | |
| The tests in `Core`, including the link over loopback | Yes | |
| The capture viewer | Only with a made-up picture | A Vision Pro, a Developer Strap and a capture card. The simulator has no USB capture |
| Smoothing (frame interpolation) | No. Apple's interpolation is not in the simulator | A Vision Pro |
| 3D from depth, at speed | Not representative | A Vision Pro (the Neural Engine) |
| Sound relayed from the Mac | The link, yes | A capture device with sound on the Mac |
| Remote Play | It builds for the simulator and the Mac | A PS5 and a PlayStation Network account. Play in the headset needs a Vision Pro |
| The Keychain | The simulator falls back to memory when it has no Keychain | Signed builds keep keys in the Keychain |

## The main directories

| Path | What is there |
|---|---|
| `Core/` | A Swift package. `VisionHDMICore`: the rules behind the screen, the network tests, the catalogue reader, and the paired, encrypted link between the apps. `RemotePlayKit`: the Swift face of Remote Play. No views. Its tests are in `Core/Tests` |
| `MacApp/` | The Mac app: what it detects about the Mac, the encode test, the sound relay |
| `VisionApp/` | The Vision Pro app: the viewer, which plays a capture card or Remote Play, its smoothing and depth, and the sharpness and smoothness tests |
| `SharedUI/` | SwiftUI both apps use: the one screen, its panels, and Remote Play's steps |
| `RemotePlay/` | chiaki-ng's core as a submodule, the patches put on it, the C++ bridge over it, and the scripts that build the framework. See [RemotePlay/README.md](RemotePlay/README.md) |
| `catalogue/` | `v2.json`: the facts about hardware, the rules' inputs and every word the apps show. The apps carry a copy and can download a newer one |
| `Config/` | Build settings that differ between developers. See "Signing" |
| `scripts/` | `verify.sh`, the check for every change, and `sync-catalogue.sh`, which copies the catalogue into the app |
| `tools/` | Small command-line probes: what a Mac can detect about itself, which capture APIs the visionOS SDK has, and hardware encode time |
| `docs/` | Notices, measurements and the record of what visionOS allows |

### The catalogue

`scripts/verify.sh` checks `catalogue/v2.json` with the same content checks
the apps run on a download. After editing it, raise `catalogueVersion` and run
`scripts/sync-catalogue.sh`.

## Security

### Pairing

Pairing is by comparing a short code, as Bluetooth's numeric comparison does.

1. The Vision Pro sends a hash of a one-time public key and a random number.
2. The Mac answers with its own one-time key and number.
3. The Vision Pro then reveals what it committed to.
4. Both work out six digits from all four values and show them. The person
   says on each device that the two codes are the same.
5. Only then does the Mac send its random long-term key, sealed with a key
   agreed from the two one-time keys. The Vision Pro keeps it only if its own
   person said yes.

After that every connection is TLS 1.2 with that 256-bit key
(`TLS_ECDHE_PSK_WITH_CHACHA20_POLY1305_SHA256`).

A device on the network that poses as the Mac, the Vision Pro or both has to
fix its values before it sees the other side's, so it can't make the two codes
equal. It has one chance in a million each time a person starts a pairing, and
nothing it can work on afterwards.

The pairing connection itself is encrypted with a key that is the same in
every copy of the app. That hides it from someone who only listens, and proves
nothing. The proof is the two presses. Both are needed because the code isn't
secret: each press proves the other device to the one pressed on.

What this rests on: the person really comparing the codes, and saying no when
they differ.

Each Vision Pro gets a long-term key of its own, and the Mac listens for
each separately, so one can be forgotten in the Mac's Settings without the
others. A Vision Pro paired before that shares one older key with any other
paired then; the Mac goes on taking it, and they are forgotten together.

Up to version 1.1 pairing was by a typed code that keyed the TLS connection,
which a device posing as the Mac could have broken by trying every code
offline. A pairing made then is worth making again.

### What the link carries

The link carries set-up facts, test data and, from 1.1, a capture device's
sound from the Mac, which is private. With Remote Play it also carries the
PlayStation sign-in and the PS5 pairing keys, when a person chooses to send
them from the Mac to the Vision Pro.

The Mac sends only a capture device's own sound input: never its microphone,
and not a webcam's (the catalogue's `notCaptureCards`). It sends it only after
macOS's own microphone permission has been given at the Mac, and says so for
as long as it does, beside macOS's microphone light. Where the sound goes is a
Sound picker under the Vision Pro's capture viewer: the Vision Pro (the
default), the Mac's own output, or off.

### What is kept

The pairing key, the PlayStation sign-in, the consoles and their pairing keys
are kept in the Keychain. The apps' logs stay on the device, and addresses,
hardware addresses and emails are removed from the viewer's diary before it is
saved.

### Reporting a fault

See [SECURITY.md](SECURITY.md). Please do not open a public issue for a
security fault.

## Tools

Check which capture APIs the installed visionOS SDK has. Run it after each
Xcode update; a line marked `CHANGED` means Apple has opened or removed an
API.

```sh
tools/sdk-probes/run.sh
```

See what can be detected on a Mac. It never opens a camera or microphone. Its
output can include your name from device labels, so check it before sharing.

```sh
xcrun swiftc -O -o /tmp/doctor tools/hardware-doctor/doctor.swift
/tmp/doctor
```

Measure hardware encode time on a Mac. It takes about 4 minutes. Close other
heavy work first, because it affects the result.

```sh
cd tools/vt-encode-bench
xcrun swiftc -O -o /tmp/vtbench vtbench.swift
/tmp/vtbench
```

## Licence

Copyright © 2026 Chendoom. Vision Captain is free software under the GNU Affero General Public License,
version 3 or later. The text is in [LICENSE](LICENSE). It comes with no
warranty.

It links chiaki-ng's core, which is under the same licence with two additional
permissions, and builds it with one patch. [LICENSING.md](LICENSING.md) says
what that means and lists the patch. Third-party notices are in
[docs/third-party.md](docs/third-party.md).

## Further reading

| | |
|---|---|
| [CONTRIBUTING.md](CONTRIBUTING.md) | How to propose a change, and the conventions in the code |
| [SECURITY.md](SECURITY.md) | How to report a vulnerability |
| [LICENSING.md](LICENSING.md) | The licence, the additional permissions, the patch to the core |
| [docs/third-party.md](docs/third-party.md) | Third-party work and where its notices are in a build |
| [docs/measurements.md](docs/measurements.md) | The measurements that comments in the source cite by date |
| [docs/visionos-capture-capabilities.md](docs/visionos-capture-capabilities.md) | What visionOS allows for capture, with evidence and sources |
| [RemotePlay/README.md](RemotePlay/README.md) | How Remote Play is built and what is in the bridge |
