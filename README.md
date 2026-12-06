# Relic

Native macOS client for [Minerva Archive](https://minerva-archive.org): browse the collections (No-Intro, Redump, TOSEC…), download games over BitTorrent, seed them back, keep track of your collection and copy games to your handhelds and flash carts.

Status: early development. Roadmap: [docs/PLAN.md](docs/PLAN.md) (French).

- macOS 26+, Apple Silicon
- SwiftUI, libtorrent 2.x, GRDB
- MIT license

## Install

```bash
brew tap opperiesen/relic https://github.com/Opperiesen/relic
brew trust --cask opperiesen/relic/relic   # Homebrew asks you to trust casks from third-party taps
brew install --cask relic
```

Or download `Relic.zip` from the [latest release](https://github.com/Opperiesen/relic/releases/latest) and move `Relic.app` to Applications.
Relic updates itself afterwards (Relic › Check for Updates…).

**First launch.** Relic is ad-hoc signed, not notarized by Apple. The Homebrew cask clears the quarantine flag for you.
With the zip, macOS refuses to open it the first time: open System Settings › Privacy & Security, click *Open Anyway* under the Relic message, or run:

```bash
xattr -dr com.apple.quarantine /Applications/Relic.app
```

**Please seed.** Minerva has no download servers: every file comes from other users. Relic keeps seeding each torrent until it has shared as much as it downloaded (ratio 1.0, configurable in Settings › Network). Leave it running in the menu bar when you can.

## Build

```bash
brew install xcodegen cmake ninja boost openssl@3 rom-tools
./scripts/build-libtorrent.sh   # once, ~5 min: builds Packages/RelicCore/Vendor/RelicTorrent.xcframework
xcodegen generate
open Relic.xcodeproj
```

Each build puts `chdman` (from `rom-tools`, MAME's CHD tool, GPL-2.0, source at https://github.com/mamedev/mame) inside the app, with its license, so converting discs needs nothing installed (`scripts/embed-chdman.sh`).

Core logic lives in `Packages/RelicCore` and is tested with:

```bash
swift test --package-path Packages/RelicCore
RELIC_NETWORK_TESTS=1 swift test --package-path Packages/RelicCore   # also downloads a real 3 MB file from the swarm
RELIC_LIVE=1 swift test --package-path Packages/RelicCore            # Internet Archive mirror and libretro game sheets
```

## Release

One-time: `./scripts/setup-sparkle-keys.sh` (creates the update signing key, stores it as a repo secret, writes the public key into `project.yml`).

Then tag: `git tag v0.1.0 && git push origin v0.1.0`. `release.yml` builds, signs the update, and publishes `Relic.zip` and `appcast.xml` to a GitHub Release.
