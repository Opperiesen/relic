# Relic

Native macOS client for [Minerva Archive](https://minerva-archive.org): browse the collections (No-Intro, Redump, TOSEC…), download games over BitTorrent, seed them back, keep track of your collection and copy games to your handhelds and flash carts.

Status: early development. Roadmap: [docs/PLAN.md](docs/PLAN.md) (French).

- macOS 26+, Apple Silicon
- SwiftUI, libtorrent 2.x, GRDB
- MIT license

## Build

```bash
brew install xcodegen cmake ninja boost openssl@3
./scripts/build-libtorrent.sh   # once, ~5 min: builds Packages/RelicCore/Vendor/RelicTorrent.xcframework
xcodegen generate
open Relic.xcodeproj
```

Core logic lives in `Packages/RelicCore` and is tested with:

```bash
swift test --package-path Packages/RelicCore
RELIC_NETWORK_TESTS=1 swift test --package-path Packages/RelicCore   # also downloads a real 3 MB file from the swarm
```
