# Third-party work in Vision Captain

What Vision Captain contains that its own authors did not write, under which
licence, and where the licence text is. Vision Captain's own licence is in
[LICENSE](../LICENSE) and explained in [LICENSING.md](../LICENSING.md).

## Where the notices are in a built app

`RemotePlay/build.zsh` collects the licence texts of everything it builds and
puts them in two places:

- `Core/Binaries/VCRemotePlay.xcframework/Licences/`, beside the library, so
  the framework is never without them.
- `Core/Notices/Licences/`, which the `RemotePlayNotices` target of the `Core`
  package copies whole into its resource bundle. `RemotePlayKit` depends on
  that target, so both apps carry the bundle
  (`VisionHDMICore_RemotePlayNotices.bundle`, with the folder `Licences`
  inside). Besides the third-party texts under `ThirdParty/`, it holds
  Vision Captain's own `LICENSE`, `LICENSING.md`, this file and the Apache
  License text.

Neither folder is in git: both are made by the build.

| In `Licences/ThirdParty/` | What |
|---|---|
| `chiaki-ng-core/LICENSE` | The core's licence, with its additional permissions |
| `chiaki-ng-core/MODIFIED.txt` | The commit built, and the statement that it was modified |
| `chiaki-ng-core/patches/` | The patches that were put on it |
| `chiaki-ng-core/lib/` | The licence of each library the core carries in its source, and the core's own list of them |
| `openssl/`, `curl/`, `nghttp2/`, `opus/` | Each library's licence file, taken from the source archive that was built |

## chiaki-ng's core (Remote Play)

Both apps link [chiaki-ng-core](https://github.com/chiaki-ng/chiaki-ng-core),
the open-source library that speaks PS5 Remote Play. It is the git submodule
`RemotePlay/chiaki-ng-core`, pinned at commit
`083f6e36deda83396e443ed48387844d660bcaee` (version 2.0.0).

- **It is modified.** The submodule is the unmodified upstream commit, but the
  build puts the patches in `RemotePlay/patches` on a copy of it and builds
  the copy. The patches, their dates and what they change are listed in
  [LICENSING.md](../LICENSING.md). There is one at present.
- Licence: GNU Affero General Public License, version 3 or later, with
  additional permissions for linking OpenSSL and for distribution through
  application stores. The text is in the submodule's `LICENSE`, and the
  permissions are quoted in [LICENSING.md](../LICENSING.md).
- Copyright: the chiaki-ng authors.
- Added 25 November 2026. To update it, move the submodule to the new commit,
  check that each patch still applies, run `RemotePlay/build.zsh` and
  `scripts/verify.sh`, and record the commit here and in LICENSING.md.

### Libraries the core carries in its own source

These are in `src/lib` of the core and are built into it. Parts of the core
therefore carry MIT, Apache-2.0 and other notices of their own. The versions
are those the core's `src/lib/README.md` gives at the pinned commit.

| Library | Version | Licence | Notice |
|---|---|---|---|
| [Glaze](https://github.com/stephenberry/glaze) | 9.0.0 | MIT | `src/lib/glaze/LICENSE` |
| [magic_enum](https://github.com/Neargye/magic_enum) | 0.9.8 | MIT | `src/lib/magic_enum/LICENSE` |
| [simdutf](https://github.com/simdutf/simdutf) | 9.2.1 | Apache-2.0 or MIT | `src/lib/simdutf/LICENSE-APACHE`, `LICENSE-MIT` |
| [SPSCQueue](https://github.com/rigtorp/SPSCQueue) and [MPMCQueue](https://github.com/rigtorp/MPMCQueue) | 1.1, and a pinned commit | MIT | `src/lib/rigtorp/LICENSE` |
| [picohttpparser](https://github.com/h2o/picohttpparser) | a pinned commit | MIT (offered as MIT or the Perl licence) | In the head of `src/lib/picohttpparser/picohttpparser.h` |
| [sml](https://github.com/boost-ext/sml) | 1.2.0 | Boost Software License 1.0 | `src/lib/boost/LICENSE_1_0.txt` |
| [nanopb](https://github.com/nanopb/nanopb) | 0.4.9.2 | zlib | `src/lib/nanopb/LICENSE.txt` |
| [micro-ecc](https://github.com/kmackay/micro-ecc) | as the core carries it | BSD 2-clause | `src/lib/microecc/LICENSE.txt` |
| [gf-complete](http://jerasure.org/jerasure/gf-complete) | a pinned commit of chiaki-ng's fork | BSD 3-clause | `src/lib/gf-complete/License.txt` |
| [Jerasure](http://jerasure.org/jerasure/jerasure) | 2.0, a pinned commit of chiaki-ng's fork | BSD 3-clause | `src/lib/jerasure/License.txt` |

One file of the core itself, `src/platform/crypto/armv8/gmac.cpp`, carries an
Apache-2.0 notice in its head. The Apache License text is in
[licences/Apache-2.0.txt](licences/Apache-2.0.txt).

## Libraries built for the core

`RemotePlay/build-deps.py` builds these from their pinned source archives,
each checked by SHA-256, and links them into both apps as static libraries.
The versions and sums are the ones chiaki-ng's own Mac app pins. None is
modified.

| Library | Version | Licence | Copyright | Source archive |
|---|---|---|---|---|
| [OpenSSL](https://www.openssl.org) | 3.6.4 | Apache License 2.0 | The OpenSSL Project Authors | `github.com/openssl/openssl`, release `openssl-3.6.4` |
| [curl](https://curl.se) | 8.22.0 | curl licence (MIT style) | Daniel Stenberg and many contributors | `curl.se/download/curl-8.22.0.tar.bz2` |
| [nghttp2](https://nghttp2.org) | 1.70.0 | MIT | Tatsuhiro Tsujikawa and the nghttp2 contributors | `github.com/nghttp2/nghttp2`, release `v1.70.0` |
| [Opus](https://opus-codec.org) | 1.6.1 | BSD 3-clause | Xiph.Org, Skype Limited, Octasic, Jean-Marc Valin, Timothy B. Terriberry, CSIRO, Gregory Maxwell, Mark Borgerding, Erik de Castro Lopo and others | `downloads.xiph.org/releases/opus/opus-1.6.1.tar.gz` |

Each library's full licence file (`LICENSE.txt` for OpenSSL, `COPYING` for the
others) is copied from the archive that was built into the `Licences` folder
described above. Opus's licence asks that its notice be reproduced with binary
distributions; that folder is how the apps do it.

The exact addresses and SHA-256 sums are in
[RemotePlay/build-deps.py](../RemotePlay/build-deps.py).

## Depth Anything V2 Small, Core ML (the 3D switch)

The Vision Pro app's 3D uses
`VisionApp/DepthModel/DepthAnythingV2SmallF16INT8.mlpackage`, unchanged, from
Apple's Core ML conversion at
[huggingface.co/apple/coreml-depth-anything-v2-small](https://huggingface.co/apple/coreml-depth-anything-v2-small).

- Model: Depth Anything V2, introduced in
  [Depth Anything V2](https://arxiv.org/abs/2406.09414) by Lihe Yang, Bingyi
  Kang, Zilong Huang, Zhen Zhao, Xiaogang Xu, Jiashi Feng and Hengshuang Zhao,
  from [Depth Anything](https://github.com/LiheYoung/Depth-Anything).
- Converted to Core ML by Apple. The INT8 variant, 24 MB.
- Licence: Apache License 2.0. The text is in
  [licences/Apache-2.0.txt](licences/Apache-2.0.txt).
- Modified: no.
- Added 19 November 2026. To update it, download the same three files
  (`Manifest.json`, `Data/com.apple.CoreML/model.mlmodel`,
  `Data/com.apple.CoreML/weights/weight.bin`) from that page into the
  `.mlpackage` and record the change here.

## Read for ideas, with no code taken

[P5M](https://github.com/beecrepaldi-afk/P5M), a Remote Play app for another
headset (AGPL), was read for ideas about the viewer's switches. No code from
it is in Vision Captain.

## Names

PlayStation, PS5 and DualSense are trademarks of Sony Interactive
Entertainment. Xbox is a trademark of Microsoft. Apple, Vision Pro and
TestFlight are trademarks of Apple. Elgato is a trademark of Corsair. Vision
Captain is not affiliated with, or endorsed by, any of them.
