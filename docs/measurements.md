# Measurements

Comments in the source cite measurements by date, such as "measured 20 Nov
2026". This file says what each of those measurements was, so the reason for
a number in the code can be followed.

The raw logs are not in this repository. They hold device names, network
names and addresses, and stay private. What is here is the result, the
conditions that matter, and where the code relies on it. Nothing here names a
person, a device or a network.

Treat every figure as one setup on one day, not as a specification. Where a
figure decides a default, a test in `Core` pins the default, and the comment
beside it gives the date to look up here.

## The setup

Unless a row says otherwise:

- An Apple Vision Pro with the M5 chip, on visionOS 27.2.1, with a
  second-generation Developer Strap.
- A Mac with Apple silicon on macOS 27, on the same home network. The Mac was
  on a cable or on Wi-Fi, as each row says. The headset was on Wi-Fi.
- An Elgato 4K X capture card, the only card tried.
- A PS5 as the source, playing a test video made by the app (see
  `SyncTestVideo` in `Core`): a picture that flashes with a tone that steps
  in time with it.
- "Waits" means gaps between arrivals of sound at the headset that were
  longer than 30 ms, counted in each 30 seconds.

## Sound from the Mac to the headset

The Mac can relay a capture device's sound to the headset over the apps' own
link. These measurements shaped how it is sent and how it is judged.

| Date | What was measured | Result | Where the code uses it |
|---|---|---|---|
| 19 Nov 2026 | Age of the sound when the Mac reads it straight from the device, 128 frames at a time, against the capture session's 512 frames | About 4 ms old against about 12.5 ms | `MacApp/SoundRelay.swift` reads from the device |
| 19 Nov 2026 | Lag saved by asking the Mac to capture in smaller pieces | About 8 ms less | `Facts.swift`, the smaller-pieces switch, kept as a test in the viewer's Logs |
| 20 Nov 2026 | Level of the test video's tone as a PS5 plays it | About 22 dB down | `SyncMeter.swift`: a step counts only in sound above a floor set well under this |
| 20 Nov 2026 | Arrival of sound at the headset over Wi-Fi, with the headset's radio otherwise idle | 58 waits over 30 ms in 30 s, the longest 99 ms. None while Mac Virtual Display kept the radio busy | `Link/SoundStream.swift`: something is sent back, marked as voice, to keep the radio awake |
| 20 Nov 2026 | Sound sent over the connection that resends lost data, while Mac Virtual Display was open | A third or more of the sound was sent twice, resends queued behind fresh sound, and the Mac had to drop most of it | `Link/SoundDatagrams.swift`: sound goes in datagrams, numbered and sealed, with no resending |
| 20 Nov 2026 | Where the buffer rested with the earlier sizing rule | A 40 ms buffer rested at up to 80 ms, and the played sound hardly followed the setting | `SoundRing.swift`: what may wait beyond the start size before it is dropped is 10 ms (`lateMargin`), not the start size again |
| 20 Nov 2026 | Sound against picture with Mac Virtual Display open and closed | Open: sound arrived in gulps and settled about 70 ms behind the picture. Closed: within 10 ms | `PlatformFocus.swift`: Mac Virtual Display has its own row |
| 20 Nov 2026 | The Mac's leg by cable against Wi-Fi, for the sound | A cable was steadier | `SharedUI/HomeScene.swift`: the Mac's leg is green by cable and yellow on Wi-Fi |
| 22 Nov 2026 | The Mac on a cable with its Wi-Fi also switched on | Sound reached the headset in clumps, with pauses of 416 ms whenever the Mac's screen or Wi-Fi changed state, and a steady trickle was lost. With the Mac's Wi-Fi off: 31 minutes with nothing lost | `PlatformFocus.swift`: a row of its own that says to turn the Mac's Wi-Fi off, which the app cannot do itself |
| 22 Nov 2026 | A clean run of the sync test | Sound arrived about 12 ms before the picture and was played about 20 ms after it. Four rounds with no breaks | `CaptureViewer.swift`: the made-up sample shown in the simulator copies this run |
| 26 Nov 2026 | The Mac on Wi-Fi alone against the Mac on a cable | Wi-Fi: sound in bursts about twice a second, 57 to 59 waits over 30 ms in each half minute, up to 93 ms, played 82 ms after the picture. Cable: 0 or 1 waits, and 20 ms. Nothing was lost either way | `PlatformFocus.swift`: a row of its own for sound sent from a Mac on Wi-Fi alone, graded as could be better |

## Picture processing on the headset

Measured with made-up frames, with no capture card attached, over a
three-minute run. The headset's heat state was nominal before and after.

| Date | What was measured | Result | Where the code uses it |
|---|---|---|---|
| 19 Nov 2026 | Apple's low-latency frame interpolation, one made frame between two real ones (30 to 60 fps) | Median 3.4 ms at 720p (95% under 6.1 ms). Median 14.7 ms at 1080p (95% under 19.2 ms) | `FrameSmoother.swift`: about 15 ms a frame at 1080p, so each real frame shows about that plus 1/60 s later |
| 19 Nov 2026 | The same, three made frames (30 to 120 fps) | Median 12.1 ms at 720p. 46.4 ms at 1080p, longer than the 33 ms between a 30 fps game's frames | Background to the row above |
| 19 Nov 2026 | The largest picture the interpolation takes | 1920 on the longest side and 2,073,600 pixels. 1440p and 4K start a session and fail on the first frame | `FrameSmoother.swift`: 1920 is the largest side assumed when visionOS does not say |
| 19 Nov 2026 | Starting an interpolation session | 2.2 s the first time in the app, then 26 to 780 ms | `FrameSmoother.swift`: the processor is started off the capture queue |
| 19 Nov 2026 | Low-latency super resolution | 720p to 1080p (1.5x) in a median 2.4 ms. At 2x only up to 960 on the longest side. No factor offered for 1080p | Background: the viewer's sharpening does not use it |
| 19 Nov 2026 | Depth Anything V2 Small, input 518 by 392 | Median 25.4 ms on the Neural Engine, 29.8 ms on the GPU. The 24 MB INT8 copy was as fast as the 48 MB one (25.9 ms). The first Neural Engine load took about 6 s | `DepthEstimator.swift`: depth about 30 times a second, on the newest frame |
| 19 Nov 2026 | Interpolation and depth at once | 1080p interpolation rose to a median 37.2 ms and depth to 27.8 ms | Background: 1080p frame generation cannot keep up while depth runs |

More on what visionOS offers, with sources, is in
[visionos-capture-capabilities.md](visionos-capture-capabilities.md).

## Capture formats

| Date | What was measured | Result |
|---|---|---|
| 19 Nov 2026 | Formats visionOS 27.2.1 lists for the Elgato 4K X on a second-generation strap | Up to 2160p60. Only 8-bit 4:2:0 (`420v` and `420f`). No MJPEG, no 10-bit, no HDR |
| 19 Nov 2026 | Colour tags on the frames the viewer receives | BT.709 for primaries, transfer and matrix, at 1080p and 1440p |
| 19 Nov 2026 | Whether an app needs a special entitlement for a capture card | No. A TestFlight build with no entitlements file showed the card's picture |

## Remote Play

| Date | What was measured | Result | Where the code uses it |
|---|---|---|---|
| 25 Nov 2026 | Pauses on the headset's Wi-Fi while streaming from a PS5 | About 110 ms | `Core/Sources/RemotePlayCenterKit/RemotePlayCenter.swift`: with the steadier-on-Wi-Fi setting, a frame is set to show 130 ms ahead and the sound keeps 150 ms in reserve |

## The link's tests on a busy Mac

The tests of the link over loopback, on a Mac with other builds running.

| Date | What was measured | Result | Where the code uses it |
|---|---|---|---|
| 19 Nov 2026 | The stream test over loopback at 5 and 20 Mbps, under a load average near 40 | Two frames more than 50 ms late at 5 Mbps, so no rate counted as steady | `LinkLoopbackTests.swift`: the test gets three goes at a steady result, with a warning for each that is not |
| 18 Dec 2026 | A pairing exchange held to a 0.6 s window, under a load average near 70 | The window could close before the Mac had shown the headset's match | `LinkLoopbackTests.swift`: the exchange runs under the usual window, which is shortened only afterwards |

## Adding a measurement

When a comment cites a new measurement:

1. Give the date in the comment, in the same form: "measured 20 Nov 2026".
2. Add a row here: what was measured, the conditions that matter, the result,
   and the file that relies on it.
3. Leave out names, device names and identifiers, network names and
   addresses. Describe the kind of device and network instead.
