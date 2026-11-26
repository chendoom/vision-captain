# Contributing

Thank you for looking. This file says how to build and test Vision Captain,
how to propose a change, and what terms a contribution comes under.

## Before you start

- For a fault that affects security, do not open an issue. See
  [SECURITY.md](SECURITY.md).
- For anything larger than a small fix, open an issue first and say what you
  want to change and why. It saves you writing something that cannot be
  merged.
- Much of the app can only be tried on hardware: a Vision Pro, a capture card,
  a PS5. Say in the pull request what you tried and on what. "Built, not tried
  on a headset" is a useful thing to say.

## Build and test

The [README](README.md) lists what you need and what each command does. In
short:

```sh
git clone --recurse-submodules <this repository>
cd <the folder>
brew install cmake ninja pkgconf
scripts/verify.sh
```

`scripts/verify.sh` is the check for every change. It compares the two copies
of the catalogue, builds the Remote Play framework (several minutes the first
time), runs the tests in `Core`, and builds both apps unsigned, the Vision Pro
app for the simulator and for the device, in Debug and Release. It must end
with `All passed`.

To run only the tests in `Core` after the framework exists:

```sh
cd Core && swift test
```

Signing is not needed to build or to run the tests. To run on a device, see
"Signing" in the README. Never commit `Config/Local.xcconfig` or a team
identifier.

There are no hosted checks on this repository at present, and none is
promised: whether to run them is undecided. Your own run of
`scripts/verify.sh` is the check. Paste its last lines into the pull request.

## Proposing a change

1. Fork the repository and make a branch from `main`.
2. Make the change, with tests where the code can be tested without hardware.
3. Run `scripts/verify.sh`.
4. Open a pull request. Say what changed, why, what you ran, and what you
   could not try.

Keep a pull request to one subject. A change that moves code and a change
that alters behaviour are easier to review apart.

## Conventions in this code

These are the conventions the existing code follows. Match them.

**Where things go**

- `Core` holds everything that can be decided without a screen: rules, tests
  of the network, the link between the apps, the catalogue. It has no SwiftUI
  views. If logic can live in `Core`, it goes there, with tests.
- `SharedUI` holds the screens both apps show. `MacApp` and `VisionApp` hold
  only what belongs to one platform.
- Swift reaches chiaki-ng's core only through the `RemotePlayKit` module. The
  apps never call C or C++ directly.

**Words on screen**

- Words the apps show come from the catalogue, `catalogue/v2.json`, not from
  literals in the code. Some Remote Play screens still use literals; new work
  should not add more.
- After editing `catalogue/v2.json`, raise its `catalogueVersion` and run
  `scripts/sync-catalogue.sh`, which copies it into the app. `verify.sh`
  fails if the two copies differ.

**Swift**

- Swift 6 language mode with strict concurrency. Say which actor owns state.
  `@unchecked Sendable` needs a comment that says why it is safe.
- Tests use Swift Testing (`@Suite`, `@Test`, `#expect`), with test names that
  read as a sentence about behaviour, such as
  `subnetIsNoWiderThanTwentyFourBits`.
- Four spaces, no tabs. Follow the file you are in.
- Comments say why: an invariant, a platform limit, a unit, a measured
  trade-off. A comment that cites a measurement gives its date, and the
  figure goes in [docs/measurements.md](docs/measurements.md). Do not put
  people's names, device names or request history in comments.

**Data that must not be in the repository**

- No real names, device identifiers, network names, addresses, account
  details or keys, in code, tests, comments, logs or screenshots.
- Test addresses come from the ranges kept for documentation: `192.0.2.0/24`,
  `198.51.100.0/24` and `203.0.113.0/24`.
- Anything the apps write to a log goes through the cleaning the diary
  already does (`Diary.clean`), so addresses and emails are removed.

**The core and its patches**

- Do not edit files inside `RemotePlay/chiaki-ng-core`. It is a submodule
  pinned to one upstream commit.
- A change to the core is a patch file in `RemotePlay/patches`, applied by
  `RemotePlay/build.zsh` to a copy. Add a row for it to the table in
  [LICENSING.md](LICENSING.md), with its date and what it changes. Consider
  offering the change upstream as well.

## Licence of contributions

Vision Captain is under the GNU Affero General Public License, version 3 or
later. See [LICENSE](LICENSE) and [LICENSING.md](LICENSING.md).

A contribution must come under the same licence, and must carry the same
additional permissions as the rest of the project's own code (the OpenSSL
permission and the application-store permission set out in LICENSING.md).
Without them the contributed part could not be distributed in the same ways as
the rest.

You agree to this by signing off each commit (`git commit -s`), which adds a
line like this to the commit message:

```
Signed-off-by: Your Name <you@example.com>
```

The sign-off means two things:

1. You certify the [Developer Certificate of Origin, version 1.1](https://developercertificate.org):
   the work is yours to offer, or you have the right to pass it on under the
   project's licence.
2. You offer the contribution under the GNU Affero General Public License,
   version 3 or later, **with the two additional permissions in
   [LICENSING.md](LICENSING.md)**, the same terms as the rest of the
   project's own code.

A pull request whose commits are not signed off can't be merged.

Do not copy code into a pull request from a project whose licence is not
compatible with the GNU Affero General Public License, version 3 or later.
If you bring in third-party work, add its notice to
[docs/third-party.md](docs/third-party.md).

## Conduct

Be plain and civil. Discuss the work, not the person.
