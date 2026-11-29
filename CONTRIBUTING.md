# Contributing

Thank you for helping. Open an issue before a change that adds a command, a setting, a Problem
type or any new noun: those are public API or product decisions, and are cheaper to discuss
before the code exists. Bug fixes and small improvements can go straight to a pull request.

Read [ARCHITECTURE.md](ARCHITECTURE.md) first.

## Build and test from a clean clone

Needs macOS 14 or later and Swift 6.0 or later (Xcode, or only the Command Line Tools). No Rust and
no certificate.

```sh
git clone https://github.com/AlmanacCode/front-desk && cd front-desk
swift build && swift test    # with Xcode
scripts/test                 # with only the Command Line Tools: adds swift-testing's search paths
scripts/check                # the repository's rules (CI runs the same)
```

`swift build` fetches one dependency, Sparkle, at the exact version in `Package.resolved`; its
binary carries a checksum SwiftPM verifies.

The sandbox tests ad hoc sign temporary runner copies with a fresh signing identifier for each
copy. macOS would otherwise ask whether to open a rebuilt runner with a different signature in
the same sandbox container. The tests exercise the real sandbox locally and in CI, remove the
temporary executables when they finish, and leave the small test containers macOS creates.

## Build and run the app

The app embeds the engine. You don't build it: CI builds it from the pinned source with our
patches, and `scripts/fetch-engine` downloads that build and checks it against
`vendor/cua-driver/engine.sha256`. The engine is a release asset for published versions. For an
unreleased build, fetching the Actions artifact requires `gh` signed in to GitHub.

macOS keeps the Accessibility and Screen Recording switches only for an app with a stable
identity, so sign with your own Developer ID certificate and your own bundle ID:

```sh
scripts/fetch-engine
scripts/build-app --team <YOUR_TEAM_ID> --bundle-id <your.reverse.domain>.computeruse.dev --install
open -b <your.reverse.domain>.computeruse.dev
```

`--adhoc` signs without a certificate (CI does this); macOS then forgets the switches after every
build. Always launch the app with `open` (LaunchServices), never from a terminal or `swift run`:
macOS charges a process's permissions to the app that launched it, and a terminal launch makes the
terminal responsible.

## Checks

CI runs these on every pull request; run them before you push.

1. `scripts/check`: swift-format, licence headers, file size caps, banned names and patterns, the
   escape-hatch ratchet, words people and agents must not see, the public-tree reference check
   and the notices' licence check. Each failure names the rule and the line.
2. `swift build -c release -Xswiftc -warnings-as-errors --explicit-target-dependency-import-check error -Xswiftc -require-explicit-sendable`
3. `scripts/test`
4. `scripts/build-app --adhoc` and its signature check.

Anything that sends input, brings a window forward or opens scratch apps runs only in a macOS
account made for testing (Fast User Switching, with its own switches) or a VM, never in the
session someone is working in: one stray background key once sent its owner's typing into a
hidden Save panel. `scripts/acceptance/keyboard-stays-yours` checks that the person's keyboard,
front app and clipboard stay theirs, and `scripts/acceptance/pointer-and-keys-stay-yours` that the
person's pointer, held keys, clicks, drags, menus, clipboard and input sources stay theirs while an
agent clicks, types and scrolls behind them; both refuse to start without that account's marker
file.

## Style

- **Name things by what they are.** `Sessions`, `UserActivityTap`, `ProtectedApps`. No `Manager`,
  `Helper`, `Util`, `Service`, `Broker` or `Coordinator`: a type that needs one has no single job.
- **One primary type per file**, named after it; extensions as `Type+Concern.swift`. Files stay
  under 600 lines in `Sources/` and 800 in `Tests/`.
- **Comments say why**, never what or when. No history, no `// MARK:`, no commented-out code.
- **No protocol with one implementation**, except at a process boundary a test must fake.
- **Errors are Problems.** No failure turned into an empty success (`try?`, `?? ""`); no logic on
  message text; catch broad errors only at a boundary.
- **Every duration in a `Timing.swift`**, every cap in `Limits`, with its unit and reason.
- **Escape hatches are counted.** `try?`, `Task {`, `Task.sleep`, `@unchecked Sendable`,
  `@preconcurrency` and locks are listed per file in `scripts/allowances.txt` with a reason. Add
  the line with the code, or remove the hatch.
- **Never name the engine in text a person or agent reads.** UI strings, CLI output, Problems,
  the skill and per-app instructions say what happens, not which library does it.
- **Golden transcripts are the contract.** Change `Tests/Transcripts` only with the code that
  changes the contract, never to make a test pass.
- **Docs follow code in the same pull request**, and describe the present.

A pull request answers three questions: which test shows the new behaviour and its failure; which
lines of `allowances.txt`, `size-exceptions.txt` or golden files changed and why; and whether
ARCHITECTURE, `docs/problems.md` or the public API changed.

## Releases

Maintainers only. `scripts/release --dry-run` builds the universal app, the zip, the DMG, their
checksums, the appcast and the cask on a Mac with the project's Developer ID certificate and the
update-signing key in its keychain. `scripts/release` does the same with notarization and refuses
to run without credentials or from a dirty checkout. Publishing (the tag, the GitHub release, the
tap) is a separate, manual step. `scripts/publish-check` lists what is still missing before the
repository or a release goes public.

Bump `ProductVersion.current` and add a `CHANGELOG.md` section in the same commit. A change to the
public API ([docs/public-api.md](docs/public-api.md)) is a major version.
