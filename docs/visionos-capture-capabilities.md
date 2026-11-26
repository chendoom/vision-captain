# visionOS capture capabilities

Desk research from 1 November 2026, using Xcode 27.2 and the visionOS 27.2 SDK. **No capture card or strap has been tested yet.** Add results here as tests run, and record the visionOS build each time.

Status key:

- **Confirmed:** Apple's documents, the SDK compiler, or a run on this Mac.
- **Reported:** a developer, vendor or reviewer says so, unverified here.
- **Worked out:** a calculation or reasoning from the facts here.
- **Unknown:** no evidence found.

## Ten questions

| # | Question | Answer | Status | Sources |
|---|---|---|---|---|
| 1 | Does visionOS allow direct UVC capture through the strap? | Yes. Apple documents it and ships a sample | Confirmed | [1], [2] |
| 2 | Which strap generation is required? | Apple's pages say only "Developer Strap". Gen 2 works with M2 and M5. Early beta code suggested Gen 1 may be limited on M5. Apple's own strap page needs a login, so this wasn't read directly | Reported | [3], [4], [5] |
| 3 | Can the capture device run at USB 3 speed? | Probably on Gen 2. HDMI Link claims 4K120 on Gen 2, and ALVR-PyroWave mentions a USB 3 Ethernet adapter at 3.2 to 3.5 Gbps, apparently on the strap. Apple's older entitlement page says USB2 and 500 mA | Reported | [6], [7], [35], [36] |
| 4 | Does the headset expose 3840×2160? | Yes on a Gen 2 strap: visionOS 27.2.1 lists 2160p60 for the Elgato 4K X, seen 19 Nov 2026 in the viewer's logs. Earlier reports conflicted: HDMI Link claimed it on Gen 2, it was seen on 26.0.1 and gone on 26.1, and HDMIViewer says 1080p | Confirmed | viewer log of 19 Nov 2026 (see [measurements.md](measurements.md)), [8], [9], [35] |
| 5 | 60 fps at that resolution? | Listed at 60 on visionOS 27.2.1 (2160p60), 19 Nov 2026; the viewer's 1440p60 and 1080p60 were shown. HDMI Link claims up to 120 Hz at 4K on Gen 2 | Confirmed as listed | viewer log of 19 Nov 2026 (see [measurements.md](measurements.md)), [35] |
| 6 | Which pixel and compression formats? | The Elgato 4K X offers only `420v` and `420f` (8-bit 4:2:0, video and full range) on visionOS 27.2.1, and the viewer gets `420v`. No MJPEG or 10-bit format is listed | Confirmed, 19 Nov 2026 | viewer log of 19 Nov 2026 (see [measurements.md](measurements.md)), [2] |
| 7 | Is resolution restricted by visionOS? | Reported yes by HDMIViewer, no on Gen 2 by HDMI Link. Apple doesn't state a limit | Conflicting | [9], [35] |
| 8 | Differences between M2 and M5? | Display modes and AV1 differ, see the table below. No UVC comparison exists | Confirmed for display, Unknown for UVC | [11], [12] |
| 9 | USB power or bandwidth limits? | 500 mA on the older Apple page. Spatial Display Pro warns of USB or power limits. The Elgato is reported working regardless | Reported | [6], [13], [14] |
| 10 | Special entitlements? | Not since visionOS 26, only `NSCameraUsageDescription`. Seen for ourselves on 19 Nov 2026: Vision Captain's TestFlight build 1.1 (3), with no entitlements file, showed an Elgato 4K X's picture on a Gen 2 strap. Before that it was an enterprise entitlement with a licence file | Confirmed | [1], [8], [15] |

## Headset comparison

| | M2 Vision Pro | M5 Vision Pro | Status | Sources |
|---|---|---|---|---|
| Refresh rates | 90, 96, 100 Hz | 90, 96, 100, 120 Hz | Confirmed | [11], [12] |
| 120 Hz use | None | Apple names surroundings and Mac Virtual Display | Confirmed | [16] |
| App request for a rate | `AVDisplayCriteria` through `window.avDisplayManager` (hint only) | Same. ALVR defaults to 120 Hz on chips with AV1 decode and offers 90, 96, 100, 120 | Confirmed in SDK and ALVR code, effect untested | [37] |
| Forced rate | Reported 100 Hz under 50 Hz light flicker | Same report | Reported | [36] |
| 60 fps fit | 90 ÷ 60 = 1.5 and 100 ÷ 60 = 1.67, so uneven | 120 ÷ 60 = 2, clean if the app gets 120 Hz | Worked out | |
| Wi-Fi | Wi-Fi 6 | Wi-Fi 6 | Confirmed | [11], [12] |
| Listed video playback | HEVC, MV-HEVC, H.264 | Adds AV1 | Confirmed | [11], [12] |
| Direct UVC behaviour | Unknown | Unknown | Unknown | |
| Direct UVC format list | To test | To test | Unknown | |

## Direct capture

| Item | Result | Status | Sources |
|---|---|---|---|
| Elgato 4K X with Xbox through the strap | Video displayed in an app. No resolution or frame rate stated | Reported, Sep 2026 | [14] |
| Elgato HDMI or USB audio on visionOS | Unanswered forum question. Reviewers and apps say video only | Reported | [14], [13], [17] |
| `AVCaptureAudioDataOutput` | Doesn't compile for visionOS | Confirmed | tools |
| `.microphone` device type | Doesn't compile for visionOS | Confirmed | tools |
| `AVAudioSession.availableInputs`, `.usbAudio`, `AVAudioEngine` input | Compile. Whether a USB capture device appears is untested | Compiles, behaviour Unknown | tools |
| Capture when an Immersive Space opens | Reported stopping in Oct 2025. Apple couldn't reproduce it and the reporter then confirmed it works | Reported, resolved | [8] |
| Two UVC devices at once | Both listed, only one delivers frames | Reported on 26.4 | [10b] |
| No other route to USB | `IOUSBHost` absent, CoreMediaIO has no headers, no DriverKit framework in the SDK | Confirmed | tools |
| Low-latency display | `LowLevelTexture` sample. Needs a real device, not the simulator | Confirmed | [18] |
| Multitasking camera access | Not available on visionOS | Confirmed | tools |
| Format-change notification, `transportType` | Not available on visionOS | Confirmed | tools |

Possible link between reports (a theory): a developer lost 4K between 26.0.1 and 26.1 [8], and an ALVR user says the Gen 2 strap needed 26.0.1 or 26.2 beta 3, with versions in between broken [7]. If 26.1 dropped the strap to USB 2 speed, the Elgato would fall back to 1080p, which is also the limit HDMI Link gives for Gen 1 [35]. HDMIViewer's "system limitation" might date from the same time, or from a Gen 1 strap.

None of the visionOS release notes that could be opened mention UVC or the strap: 26, 26.1 to 26.5, 27 and 27.2. The only USB mention is a fixed `RemoteImmersiveSpace` bug about moving from a wired USB link to Wi-Fi, in the 26 notes. The notes for 26.0.1, 27.0.1 and 27.1 returned 404, so a change could be recorded there.

## Video tools on the headset

For the capture viewer's features suggested by P5M (frame generation, 3D from any game, colour and HDR). Checked on 19 November 2026 against the visionOS 27.2 SDK, then measured on a Vision Pro (M5, `RealityDevice17,1`, visionOS 27.2.1) with a small probe app that is not in this repository, and made-up frames, no capture card. Raw output: [results/2026-11-19-headset-probe.txt](../results/2026-11-19-headset-probe.txt).

| Item | Result | Status | Sources |
|---|---|---|---|
| VideoToolbox frame processors | Only low-latency frame interpolation and low-latency super resolution. Frame-rate conversion, optical flow, motion blur, full super resolution and the temporal noise filter are marked unavailable on visionOS | Confirmed in the SDK | tools |
| How the interpolation works | It makes frames between the previous and the current frame, so each made frame waits for the next real one | Confirmed | [51] |
| Its largest picture | 1920 on the longest side and 2,073,600 pixels, so 1080p. 1440p and 4K start a session but fail on the first frame ("Processor is not initialized"). With its 2x upscale, only 640 on the longest side | Confirmed on the headset | probe |
| 30 to 60 fps (one made frame) | Median 3.4 ms at 720p (95% under 6.1), 14.7 ms at 1080p (95% under 19.2) | Confirmed on the headset | probe |
| 30 to 120 fps (three made frames) | Median 12.1 ms at 720p. 46.4 ms at 1080p, longer than the 33 ms between a 30 fps game's frames | Confirmed on the headset | probe |
| Session start | 2.2 s the first time in the app, then 26 to 780 ms | Confirmed on the headset | probe |
| Lag it adds | For a 30 fps game: one 60 Hz frame (16.7 ms) plus the call. About 20 ms at 720p and 32 ms at 1080p for 60 fps out; about 37 ms for 120 fps out at 720p | Worked out | |
| Low-latency super resolution | Scale factors 1.5, 2 and 4, but at 2x only up to 960 on the longest side. 720p up 1.5x to 1080p takes a median 2.4 ms; 1080p is offered no factor. It can't make 1440p or 4K, so the player's Sharpen stays with MetalFX | Confirmed on the headset | probe |
| Depth model | Depth Anything V2 Small, Apple's Core ML copy, Apache 2.0, input 518×392. Median 25.4 ms on the Neural Engine, 29.8 ms on the GPU. The 24 MB INT8 copy is as fast as the 48 MB F16 one (25.9 ms). The first Neural Engine load takes about 6 s | Confirmed on the headset | probe, [52] |
| Interpolation and depth together | 1080p interpolation rose to a median 37.2 ms and depth to 27.8 ms, so 1080p frame generation can't keep up while depth runs | Confirmed on the headset | probe |
| Heat | Nominal before and after the three-minute run | Confirmed on the headset | probe |
| Live 2D-to-3D from Apple | None. RealityKit's spatial scenes (`ImagePresentationComponent.Spatial3DImage`) take still images only | Confirmed in the SDK | tools |
| A picture for each eye | A RealityKit `LowLevelTexture` with a ShaderGraph material, as in Apple's visionOS 27 article, which shows a stereo pair from a strap camera. `AVSampleBufferDisplayLayer` shows one picture | Confirmed from Apple's pages | [18], [53] |
| HDR from the Elgato 4K X | None on visionOS: the headset lists only 8-bit `420v` and `420f`, and Elgato says the 4K X turns HDR into SDR before a Mac sees it, with HDR capture needing Windows (still so in Elgato Studio 1.1, May 2026). So the viewer gets no HDR switch | Confirmed, 19 Nov 2026 | viewer log of 19 Nov 2026 (see [measurements.md](measurements.md)), [54], [55] |
| Colour in today's viewer | Every frame is tagged BT.709 for its primaries, transfer and matrix (`ITU_R_709_2`), at 1080p and 1440p, and `AVSampleBufferDisplayLayer` follows the tags, so P5M's fault (the headset assuming the wrong colours) doesn't arise. Left to judge by eye: black level, the PS5's RGB Range (Automatic, Limited or Full) against the card. A player that draws through Metal must convert with the frames' own tags and range | Tags confirmed, 19 Nov 2026; black level not yet | viewer log of 19 Nov 2026 (see [measurements.md](measurements.md)), [56] |

## Elgato 4K X

| Item | Value | Status | Sources |
|---|---|---|---|
| Connection | USB 3.2 Gen 2, 10 Gbps | Elgato | [19], [20] |
| Uncompressed | Up to 4K60 on 10 Gbps | Elgato | [20] |
| 4K120 and 4K144 | Compressed, MJPG | Elgato | [20] |
| On 5 Gbps | Compressed to 4K144, uncompressed to 4K30 | Elgato | [20] |
| On USB 2.0 | Tops out at 1080p120 | Elgato | [20] |
| HDR capture | 4K30, 1440p60 or 1080p120, Windows only with an NVIDIA GPU | Elgato | [20], [21] |
| HDR tone-mapping | Can map HDR input to SDR on the device | Elgato | [21] |
| HDMI input | "Unencrypted", so HDCP sources won't capture | Elgato | [19] |
| Systems | macOS 11+, iPadOS 17+ | Elgato | [21] |
| Exact format list | Not published, as far as could be found. List it from a Mac | Unknown | |
| Latency | No figures published | Unknown | [21] |
| Power | Not stated on the product page | Unknown | [21] |

Elgato's help centre blocked direct reading, so its specification page was only seen through search results. The explainer page [20] and product page [21] were read directly.

Bandwidth check (worked out, 8-bit):

| Format | Rate | Fits |
|---|---|---|
| 1080p60 4:2:0 (NV12) | 1.49 Gbit/s | 5 and 10 Gbps, not USB 2 |
| 4K30 4:2:0 | 2.99 Gbit/s | 5 and 10 Gbps |
| 4K30 4:2:2 (YUY2) | 3.98 Gbit/s | 5 and 10 Gbps |
| 4K60 4:2:0 | 5.97 Gbit/s | 10 Gbps only |
| 4K60 4:2:2 | 7.96 Gbit/s | 10 Gbps only |

That fits Elgato's limits of uncompressed 4K30 at 5 Gbps and 4K60 at 10 Gbps, but doesn't show which pixel format the card uses. USB 2's 480 Mbit/s can't carry uncompressed 1080p60, so 1080p120 over USB 2 must be compressed.

An earlier version of this table overstated the 4K figures by half. These are the corrected values.

## Mac route

| Item | Result | Status | Sources |
|---|---|---|---|
| Mac Virtual Display size | Standard up to 5120×2880 on Apple silicon. Wide 6720×2880, Ultrawide 10240×2880 | Confirmed | [22] |
| How Mac Virtual Display appears on the Mac | A display named "Sidecar Display (AirPlay)", 6720×2880, connection type AirPlay, virtual device, with the physical displays gone. Seen on macOS 27.0.1. Taken to be Mac Virtual Display from its size, not confirmed. Standard and Ultrawide sizes not seen. An iPad using Sidecar may share this name | Worked out | [test log](../results/test-log.md) |
| Mac Virtual Display sound | Mac audio plays in the headset (macOS 15.2+, visionOS 2.2+). System sounds stay on the Mac | Confirmed | [22] |
| Mac Virtual Display needs | Same Apple Account with 2FA, iCloud Keychain, Wi-Fi and Bluetooth on, within 10 m, no internet sharing | Confirmed | [22], [23] |
| Mac Virtual Display by strap | One user reports 20 Gbps in System Information, sharper than Gen 1 and very low lag. Gen 1 was too blurry | Reported | [6] |
| `RemoteImmersiveSpace` | macOS 26+, Metal only, full and progressive immersion, one headset, Wi-Fi or strap | Confirmed by Apple staff | [24], [25] |
| Strap as a network path | Gen 2: about 19 Gbps with iperf3 and 18.5 Gbps to disk, using BSD sockets over link-local IPv6. Gen 1: about 240 Mbps | Reported, code public | [7], [38] |
| Strap interfaces | A fast USB4 interface plus a slow one at about 35 Mbps. Network.framework reportedly tops out near 5 Gbps | Reported | [38] |
| Strap links seen on this Mac | Gen 2 strap, M5 headset, 40 Gbps cable, MacBook Air M4 port 2: a 20 Gb/s Thunderbolt link (`RealityDevice17,1`, `en2` in the Thunderbolt Bridge) beside a USB link that stayed at 480 Mbps (`anri2`, `en9`). The USB link's speed isn't the strap's. Mac Virtual Display went over `anri2`, the USB link, with the fast link idle. When the USB link later dropped and the fast link stayed up, it moved to Wi-Fi (`llw0`) | Seen once, 5 Nov 2026 | [test log](../results/test-log.md) |
| Measured latency on a headset | ALVR-PyroWave at 1.9 Gbps: total 40 to 51 ms, encode 3.5 to 4, network 6.3, decode about 1, no packets lost. An earlier run also showed compositor 3.4 to 5.1 and vsync queue about 20 | Reported | [36] |
| USB Ethernet on the strap | Reported working since visionOS 26. ALVR-PyroWave mentions a 5GbE adapter at 3.2 to 3.5 Gbps | Reported | [7], [36] |
| Wi-Fi to the headset | One user averaged 960 Mbps, dropping to about 300 Mbps with head movement | Reported | [7] |

## New MacBook Pro

| Item | Value | Status | Sources |
|---|---|---|---|
| Chips | M5 Pro or M5 Max, not M6 | Confirmed | [26] |
| Media engine | H.264, HEVC, ProRes. AV1 decode only | Confirmed | [26] |
| Encoders | M5 Pro one, M5 Max two | Confirmed | [26] |
| Ports | 3 Thunderbolt 5, HDMI, SD, MagSafe, headphone jack | Confirmed | [26] |
| HDMI input | Not listed, output only | Confirmed by absence | [26] |
| Ethernet | None | Confirmed by absence | [26] |
| Wireless | Wi-Fi 7, Apple N1 | Confirmed | [26] |
| Sale date | 6 November 2026, from $2,899 | Reported by MacRumors | [27] |

## Wi-Fi 7 routers

A tri-band Wi-Fi 7 router offers 2.4, 5 and 6 GHz. The headset can't use 6 GHz because it has Wi-Fi 6, not 6E, so for the headset a Wi-Fi 7 router is a 5 GHz router. Check the wired ports on your own unit: listings for one model showed 10G, 2.5G and 1G ports where the maker's own page wasn't found.

## How much the headset can show

iFixit estimates about 34 pixels per degree, assuming a 100° view. Other estimates vary, and Apple publishes neither figure [30].

| Source width | Screen width where 1 source pixel ≈ 1 headset pixel |
|---|---|
| 1920 | about 56° |
| 2560 | about 75° |
| 3840 | about 113°, wider than the view |

Worked out from the estimate. Extra source pixels may still reduce shimmer and jagged edges, so compare by eye.

## Existing apps

| App | Route | Price | Claims | Sources |
|---|---|---|---|---|
| HDMIViewer | Direct | Free | 1080p limit. Reviewer says screen size is fixed | [9] |
| UVSee | Direct | $9.99 | "Ultra-low latency", no figures | [31] |
| Spatial Display Pro | Direct | Free, extras $25 | Video only, USB or power limits | [13] |
| CaptureLinker | Mac or iPad to headset, plus Direct UVC mode | Free, Pro $9.99 | Up to 4K60, H.265. Last listed release Sep 2025 | [32] |



## Remote Play routes

Pages read on 1 November 2026. No route here has been tested.

| App or setting | Claim | Status | Sources |
|---|---|---|---|
| Portal | Named "Portal: Remote Play", by OverSoul Ltd. Free to download, with in-app purchases. Lists Apple Vision, and needs visionOS 26 or later | Confirmed from the App Store listing | [39], [40] |
| Portal | Streams PS5, PS4 and Xbox, at home or over the internet, with a giant curved screen on Vision Pro | Vendor's claim | [39] |
| Portal | Subscription prices aren't on its own site. The App Store listing shows them, and a review gives another set, so they vary by store. This app quotes none of them | Confirmed | [39], [40], [41] |
| Portal | Not affiliated with Sony or Microsoft | Vendor's statement | [39] |
| Portal | Also takes a console through a USB capture card on Mac, iPad and Vision Pro. Not yet used by any route here | Vendor's claim. MacStories also expected this | [39], [17] |
| Portal | A May 2026 AppleInsider hands-on says using 3D and Super Frame Rate together will "hard crash" the Apple Vision Pro | Reported. Seen as a quote in search results, because the page itself refused direct reading | [AppleInsider](https://appleinsider.com/articles/26/05/27/apple-vision-pro-playstation-5-are-the-perfect-combo-with-portal-remote-play-app) |
| Asobi | Lists Vision Pro and PS5 Remote Play, on a curved display. No price on its site. Not affiliated with Sony | Vendor's claim | [42] |
| Sony's PS Remote Play | Lists macOS Monterey, Ventura, Sonoma, Sequoia and Tahoe. macOS 27 isn't listed | Confirmed from Sony's page | [43] |
| Sony's PS Remote Play | PS5 setup: Settings > System > Remote Play > Enable Remote Play. Rest mode: Settings > System > Power Saving > Features Available in Rest Mode, then Stay Connected to the Internet and Enable Turning On PS5 from Network. USB controller, same account as the PS5 | Confirmed from Sony's page | [43] |
| Sony's PS Remote Play | Free. Sony's page doesn't state a price, so this is an assumption | Not confirmed on Sony's page | [43] |
| PS5 HDCP setting | Settings > System > HDMI, then turn HDCP off. The PS5 must be connected directly to a TV or monitor, not through a capture card | Elgato documents this. No Sony page found | [44] |
| PS5 sound over HDMI | Game sound reaches a capture card over HDMI. An analog headset plugged into the controller moves it there, and the card gets no sound | Elgato | [44] |
| Sony's PS Remote Play | "At least 5 Mbps" upload and download, and "at least 15 Mbps" for best performance. Resolution and frame rate are set in the app's Settings. The page doesn't list the values | Confirmed from Sony's page, read 3 November 2026 | [45] |
| PS5 Remote Play | Tops out at 1080p and 60 fps | Reported by several sites. No Sony page found that says so | [46] |
| Xbox Remote Play | Needs about 10 Mbps download, with 5 GHz Wi-Fi preferred | Reported. Microsoft's own page wasn't found | [47] |
| Portal | Super Resolution upscales to 4K on the headset, and Super Frame Rate turns 60 fps into 120. Free, with in-app purchases | Vendor's claim, from the App Store listing | [39] |

## Cloud gaming

Pages read on 3 November 2026. Not tested here.

| Item | Claim | Status | Sources |
|---|---|---|---|
| GeForce NOW on Vision Pro | Runs in Safari at play.geforcenow.com. There's no native app | Confirmed by NVIDIA's support page, as quoted in search results, and MacStories | [48], [49] |
| GeForce NOW on Vision Pro | Up to 4K at 90 fps on the Ultimate membership, from version 2.0.83. Needs 55 Mbps, and 4K must be turned on by hand in the streaming settings | NVIDIA's support page, as quoted in search results, because the page refused direct reading. MacStories says the same | [48], [49] |
| GeForce NOW on Vision Pro | Hand gestures don't work while streaming, so a supported game controller is needed | NVIDIA's support page, as quoted in search results | [48] |
| GeForce NOW in a browser | 720p at 60 fps needs 15 Mbps and 1080p at 60 fps needs 25 Mbps. Latency to an NVIDIA data centre must be under 80 ms, and under 40 ms is recommended. Ethernet or 5 GHz Wi-Fi is recommended | Confirmed from NVIDIA's requirements page, which doesn't mention Vision Pro | [50] |

## Sources

1. [Displaying video from connected devices](https://developer.apple.com/documentation/visionos/displaying-video-from-connected-devices), Apple
2. Same page, capture and render sections
3. [Gen 2 strap report](https://www.uploadvr.com/apple-developer-strap-upgrade/), UploadVR
4. [Vision Pro Developer Strap](https://www.heise.de/en/news/Vision-Pro-Developer-Strap-Apple-releases-new-version-10794066.html), heise
5. [M5 and strap beta code](https://9to5mac.com/2025/10/20/apple-vision-pro-m5-developer-strap/), 9to5Mac
6. [UVC Device Access](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.avfoundation.uvc-device-access), Apple, listed for visionOS 2.1 to 26.0. Also [20 Gbps report](https://justin.searls.co/shots/2025-10-25-12h35m39s/), Justin Searls
7. [ALVR issue 106](https://github.com/alvr-org/alvr-visionos/issues/106)
8. [UVC Capture stops when open Immersive Space](https://developer.apple.com/forums/thread/805485), Apple forums
9. [HDMIViewer](https://apps.apple.com/app/id6753173244), App Store
10. Apple forums search result, thread not read in full. 10b. [Two UVC cameras](https://developer.apple.com/forums/thread/823696), Apple forums
11. [Vision Pro M2 specs](https://support.apple.com/en-us/117810), Apple
12. [Vision Pro M5 specs](https://support.apple.com/en-us/125436), Apple
13. [Spatial Display Pro](https://apps.apple.com/ca/app/spatial-display-pro/id6748366119), App Store
14. [UVC video works, audio question](https://developer.apple.com/forums/thread/844791), Apple forums. No replies when read
15. [Problem with UVC Device Access](https://developer.apple.com/forums/thread/773985), Apple forums
16. [Vision Pro upgraded with M5](https://www.apple.com/newsroom/2025/10/apple-vision-pro-upgraded-with-the-m5-chip-and-dual-knit-band/), Apple
17. [visionOS 26 review](https://www.macstories.net/stories/visionos-26-the-macstories-review/8/), MacStories
18. [Displaying low-latency connected video](https://developer.apple.com/documentation/realitykit/displaying-low-latency-connected-video), Apple, visionOS 27+
19. [4K X technical specifications](https://help.elgato.com/hc/en-us/articles/23658118721421-Elgato-Game-Capture-4K-X-Technical-Specifications), Elgato
20. [4K X and 4K Pro compared](https://www.elgato.com/us/en/explorer/products/capture/what-is-the-difference-between-elgato-game-capture-4k-x-and-4k-pro/), Elgato
21. [Game Capture 4K X](https://www.elgato.com/us/en/p/game-capture-4k-x), Elgato
22. [Use your Mac with Apple Vision Pro](https://support.apple.com/en-us/118521), Apple
23. [Use Mac Virtual Display](https://support.apple.com/en-gb/guide/apple-vision-pro/tan357ede966/visionos), Apple
24. [RemoteImmersiveSpace](https://developer.apple.com/documentation/swiftui/remoteimmersivespace), Apple
25. [RemoteImmersiveSpace forum thread](https://developer.apple.com/forums/thread/787528), Apple staff reply, June 2025
26. [MacBook Pro with PROLED XDR Display specs](https://www.apple.com/macbook-pro/proled-xdr-display/specs/), Apple
27. [OLED MacBook Pro announced](https://www.macrumors.com/2026/10/28/apple-new-macbook-pro/), MacRumors
28. Not used
29. Not used
30. [Vision Pro teardown part 2](https://www.ifixit.com/News/90409/vision-pro-teardown-part-2-whats-the-display-resolution), iFixit
31. [UVSee](https://apps.apple.com/us/app/uvsee/id6748104723), App Store
32. [CaptureLinker](https://apps.apple.com/app/capturelinker/id6667107864), App Store
33. [Foveated Streaming](https://developer.apple.com/documentation/foveatedstreaming), Apple
34. [Virtual Desktop macOS streamer](https://www.uploadvr.com/virtual-desktop-macos-streamer-update/), UploadVR, April 2025
35. [HDMI Link](https://apps.apple.com/gb/app/hdmi-link/id6755496628), App Store
36. [ALVR-PyroWave overview](https://github.com/TobiH-GE/ALVR-PyroWave/blob/HEAD/PYROWAVE-OVERVIEW.md), project's own measurements
37. [alvr-visionos VideoHandler.swift](https://github.com/alvr-org/alvr-visionos/blob/HEAD/ALVRClient/VideoHandler.swift), plus `AVDisplayCriteria.h` and `AVDisplayManager.h` in the SDK
38. [VisionDrop](https://github.com/rebelancap/VisionDrop), project's own measurements
39. [Portal](https://portalgaming.app), vendor's site
40. [Portal: Remote Play](https://apps.apple.com/app/id6737148404), App Store
41. [Portal review](https://www.applesfera.com/analisis/he-encontrado-mejor-forma-jugar-a-playstation-apple-vision-pro), Applesfera
42. [Asobi](https://asobiapp.com), vendor's site
43. [PS Remote Play for Mac](https://remoteplay.dl.playstation.net/remoteplay/lang/en/1100002.html), Sony
44. [Set up Game Capture 4K S with PlayStation 5](https://www.elgato.com/us/en/explorer/products/capture/how-to-set-up-game-capture-4k-s-with-playstation-5-and-playstation-5-pro/), Elgato
45. [PS Remote Play on PC and Mac](https://www.playstation.com/en-us/support/games/playstation-remote-play-on-pc-and-mac/), Sony
46. [PS5 Remote Play 1080p](https://www.thegamer.com/ps5-remote-play-1080p/), TheGamer
47. [Xbox Remote Play setup guide](https://blog.eklipse.gg/streaming-tips/xbox-remote-play-setup-guide.html), Eklipse
48. [How do I set up GeForce NOW on my Apple Vision Pro headset?](https://nvidia.custhelp.com/app/answers/detail/a_id/5607/~/how-do-i-set-up-geforce-now-on-my-apple-vision-pro-headset), NVIDIA
49. [GeForce NOW adds 4K 90 FPS game streaming on Apple Vision Pro](https://www.macstories.net/news/nvidia-geforce-now-adds-4k-90-fps-game-streaming-on-apple-vision-pro/), MacStories
50. [GeForce NOW system requirements](https://www.nvidia.com/en-me/geforce-now/system-reqs/), NVIDIA
51. [VTLowLatencyFrameInterpolationConfiguration](https://developer.apple.com/documentation/videotoolbox/vtlowlatencyframeinterpolationconfiguration), Apple. Also [supported sizes](https://developer.apple.com/forums/thread/805338), Apple forums
52. [Depth Anything V2 Core ML models](https://huggingface.co/apple/coreml-depth-anything-v2-small), Apple on Hugging Face
53. [Camera index switch](https://developer.apple.com/documentation/shadergraph/realitykit/camera-index-switch-(realitykit)), Apple
54. [4K X and HDR on macOS](https://help.elgato.com/hc/en-us/articles/23479175821069), Elgato
55. [Elgato Studio 1.1 release notes](https://help.elgato.com/hc/en-us/articles/46819009416337-Elgato-Studio-1-1-Release-Notes), Elgato
56. [P5M](https://github.com/beecrepaldi-afk/P5M), a Quest 3 Remote Play app (AGPL). Read for ideas only
