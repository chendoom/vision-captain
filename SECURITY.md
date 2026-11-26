# Security

## Reporting a vulnerability

Please report it privately. Do not open a public issue or pull request for it.

Use GitHub's private vulnerability reporting on this repository: open the
**Security** tab, then **Report a vulnerability**. The report is visible only
to the maintainers and to you.

Include what you can of:

- what an attacker can do, and what they need to be able to do it (for
  example: be on the same Wi-Fi network, or have a paired device);
- the version or commit, and which app (Mac, Vision Pro, or both);
- steps to reproduce it, or a proof of concept;
- any logs, with names, addresses and keys removed.

Never include a real PlayStation sign-in, a pairing key or a registration
key in a report. Describe where it leaked and leave the value out.

## What is in scope

Faults in this repository's code that put a person's data, account or devices
at risk. In particular:

- **Pairing** between the Mac app and the Vision Pro app: anything that lets a
  device that is not one of the two complete a pairing, learn the long-term
  key, or make the two compared codes match.
- **The link between the Mac and the headset** after pairing: reading or
  changing what it carries, replaying it, or connecting without the key. The
  link carries set-up facts, test data, a capture device's sound and, for
  Remote Play, the PlayStation sign-in and PS5 pairing keys when a person
  sends them from the Mac to the headset.
- **PlayStation sign-in and keys**: how the apps obtain, store (the Keychain),
  hand over and remove the PlayStation Network sign-in, the console
  registration keys and the pairing keys, and whether any of them reach a log,
  a crash report or a file outside the Keychain.
- **Handling of untrusted input**: data from the network, from a console, from
  a capture device, or from the downloaded catalogue, that makes either app
  crash, read or write memory it should not, or act on content it should have
  refused.
- **The build**: a way for the build scripts to fetch or run something other
  than the pinned sources they check.

The design the pairing rests on is described under "Security" in the
[README](README.md). A report that the design itself is weaker than that
section says is in scope.

## What is out of scope

- Faults in chiaki-ng's core itself, in OpenSSL, curl, nghttp2 or Opus, or in
  Apple's or Sony's software. Report those to their own projects. If the fault
  is in how Vision Captain uses or patches them, it is in scope here.
- Attacks that need a device that is already unlocked and in the attacker's
  hands, or malware already running as the same user.
- A person approving a pairing when the two codes differ.

## What to expect

This is a small project with no paid security team. The maintainers aim to:

- acknowledge a report within seven days;
- say within thirty days whether they can reproduce it and what they plan to
  do;
- fix confirmed faults in the next release where that is practical, and
  publish an advisory on this repository when the fix is out;
- credit the reporter in the advisory, unless the reporter asks not to be
  named.

These are aims, not promises. If a fix needs a new pairing or a new sign-in
from everyone, the advisory will say so. Please allow time for a fixed build
to reach people through TestFlight and the App Store before publishing
details.

There is no bug bounty.
