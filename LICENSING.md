# Licensing

This file says which licence Vision Captain is under, what it is built from,
and what has been changed in the parts that came from elsewhere. The licence
text itself is in [LICENSE](LICENSE). Notices for third-party work are in
[docs/third-party.md](docs/third-party.md).

This file was written by the project, not by a lawyer. It follows the
licence's own text and the practice of the project it builds on.

## The licence

Copyright © 2026 Chendoom.

Vision Captain is free software. You can redistribute it and modify it under
the terms of the GNU Affero General Public License as published by the Free
Software Foundation, either version 3 of the License, or (at your option) any
later version (SPDX: `AGPL-3.0-or-later`).

It is distributed in the hope that it will be useful, but without any
warranty; without even the implied warranty of merchantability or fitness for
a particular purpose. See [LICENSE](LICENSE) for the details.

## Why this licence

Both apps link [chiaki-ng's core](https://github.com/chiaki-ng/chiaki-ng-core),
the library that speaks PS5 Remote Play. The core is under the GNU Affero
General Public License, version 3 or later, with two additional permissions.
The licence asks that a work which links the core is offered under the
same licence, so Vision Captain is.

## The core's additional permissions

The core's `LICENSE` file (`RemotePlay/chiaki-ng-core/LICENSE`, at the commit
this repository pins) ends with the text below. It is quoted exactly and
belongs to chiaki-ng's copyright holders. It applies to their work.

> chiaki-ng licensing and additional permissions
>
> chiaki-ng is free software: you can redistribute it and/or modify it under the
> terms of the GNU Affero General Public License as published by the Free
> Software Foundation, either version 3 of the License, or (at your option) any
> later version, with the following additional permissions.
>
> Additional permission under GNU AGPL version 3 section 7: OpenSSL
>
> If you modify this program, or any covered work, by linking or
> combining it with the OpenSSL project's OpenSSL library (or a
> modified version of that library), containing parts covered by the
> terms of the OpenSSL or SSLeay licenses, the Free Software Foundation
> grants you additional permission to convey the resulting work.
> Corresponding Source for a non-source form of such a combination
> shall include the source code for the parts of OpenSSL used as well
> as that of the covered work.
>
> Additional permission under GNU AGPL version 3 section 7: application stores
>
> The copyright holders of chiaki-ng grant you additional permission to convey
> the covered work in object code form through an application store or similar
> distribution service, such as the Apple App Store and TestFlight, that requires
> the work to be distributed subject to the service's own terms of service, usage
> rules, technical protection measures or limits on the devices or accounts on
> which it may be installed, even where those terms would otherwise be further
> restrictions under sections 7 and 10 of this License. This permission applies
> only to distribution through such a service; it does not permit any other
> restriction, and every recipient keeps all rights this License grants,
> including the right to receive the Corresponding Source of the conveyed version
> at no charge under this License with these same additional permissions.

Source: chiaki-ng-core, `LICENSE`, the section after the GNU licence text,
copyright the chiaki-ng authors.

## Additional permissions for Vision Captain's own code

The core's permissions are granted by chiaki-ng's copyright holders for their
work. Vision Captain's own code is a separate work by other copyright holders.
So that the combined apps can be distributed in the same ways, Vision
Captain's copyright holders grant the same two permissions for its own code,
in the core's own words with the project's name in place of chiaki-ng's.
Section 7 of the licence lets a copyright holder add permissions of this kind
to their own work:

> Additional permission under GNU AGPL version 3 section 7: OpenSSL
>
> If you modify Vision Captain, or any covered work, by linking or combining
> it with the OpenSSL project's OpenSSL library (or a modified version of that
> library), containing parts covered by the terms of the OpenSSL or SSLeay
> licenses, the copyright holders of Vision Captain grant you additional
> permission to convey the resulting work. Corresponding Source for a
> non-source form of such a combination shall include the source code for the
> parts of OpenSSL used as well as that of the covered work.
>
> Additional permission under GNU AGPL version 3 section 7: application stores
>
> The copyright holders of Vision Captain grant you additional permission to
> convey the covered work in object code form through an application store or
> similar distribution service, such as the Apple App Store and TestFlight,
> that requires the work to be distributed subject to the service's own terms
> of service, usage rules, technical protection measures or limits on the
> devices or accounts on which it may be installed, even where those terms
> would otherwise be further restrictions under sections 7 and 10 of this
> License. This permission applies only to distribution through such a
> service; it does not permit any other restriction, and every recipient keeps
> all rights this License grants, including the right to receive the
> Corresponding Source of the conveyed version at no charge under this License
> with these same additional permissions.

Contributions carry the same permissions: see
[CONTRIBUTING.md](CONTRIBUTING.md).

## Modified versions: chiaki-ng's core

This is the notice of modification that section 5(a) of the licence asks for.

Vision Captain does not build the core as its authors published it. It builds
the core at commit `083f6e36deda83396e443ed48387844d660bcaee` (version 2.0.0)
with the patches in [RemotePlay/patches](RemotePlay/patches) put on. The
submodule in this repository stays at the unmodified commit. The build copies
it, patches the copy and builds from that
(see [RemotePlay/build.zsh](RemotePlay/build.zsh)).

| Patch | Date | What it changes |
|---|---|---|
| `0001-resend-input-history-at-20-50-100-200-ms.patch` | 26 November 2026 | In `src/core/net/protocol/remote_play/stream/limits.hpp` and `controller_delivery.hpp`: the last controller input packet is sent again four times, 20, 50, 100 and 200 ms after it. The unmodified core sends it again twice, 20 ms apart. The aim is that a button release lost in a short network pause is repaired by a later resend. |

Every built framework carries the same notice: `MODIFIED.txt` and a copy of
the patches, beside the core's licence, in the `Licences` folder described in
[docs/third-party.md](docs/third-party.md).

When a patch is added, changed or removed, update this table in the same
change.

## Source for a build

Each distributed build is made from one commit of this repository. The source
for that build is that commit, with:

- the submodule `RemotePlay/chiaki-ng-core` at the commit the repository pins;
- the patches in `RemotePlay/patches`;
- the build scripts `RemotePlay/build.zsh`, `RemotePlay/build-deps.py` and
  `RemotePlay/CMakeLists.txt`, which fetch OpenSSL, curl, nghttp2 and Opus
  from the pinned archives named in `build-deps.py` and check each by SHA-256.

Each build released through an application store is tagged in the public
repository, and the app's support section links to that repository and shows
the build's version, so anyone with the app can get the source of the build
they have, at no charge.

## Names

PlayStation, PS5 and DualSense are trademarks of Sony Interactive
Entertainment. Xbox is a trademark of Microsoft. Apple Vision Pro is a
trademark of Apple. Vision Captain is not affiliated with, or endorsed by, any
of them.
