import AppKit
import CryptoKit
import ImageIO
import MinervaKit
import SwiftUI

/// Box art from libretro-thumbnails, downscaled once and kept in ~/Library/Caches/Relic/covers.
@MainActor
final class Covers {
    static let shared = Covers()
    private let folder = URL.cachesDirectory.appending(path: "Relic/covers")
    private let memory = NSCache<NSString, NSImage>()
    /// Games without art on libretro, so they aren't asked for again this session.
    private var missing: Set<String> = []

    func image(for game: Game, on platform: Platform) async -> NSImage? {
        await image(key: platform.id + "/" + game.id, candidates: GameCatalog.coverURLs(for: game, on: platform))
    }

    /// The first candidate that exists, downscaled and cached under `key`.
    func image(key: String, candidates: [URL]) async -> NSImage? {
        if let image = memory.object(forKey: key as NSString) { return image }
        if missing.contains(key) { return nil }
        let file = folder.appending(path: SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined() + ".png")
        if let image = NSImage(contentsOf: file) {
            memory.setObject(image, forKey: key as NSString)
            return image
        }
        for url in candidates {
            guard let data = await Self.fetch(url), let small = Self.downscale(data) else { continue }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? small.write(to: file)
            if let image = NSImage(data: small) {
                memory.setObject(image, forKey: key as NSString)
                return image
            }
        }
        missing.insert(key)
        return nil
    }

    /// The PNG, following one git symlink: libretro stores some names as a tiny text file holding the real name.
    private nonisolated static func fetch(_ url: URL, followLink: Bool = true) async -> Data? {
        guard let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        if data.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return data }
        guard followLink, data.count < 512, let target = String(data: data, encoding: .utf8) else { return nil }
        return await fetch(url.deletingLastPathComponent().appending(path: target), followLink: false)
    }

    private nonisolated static func downscale(_ data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceThumbnailMaxPixelSize: 512,
              ] as CFDictionary) else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }
}

/// A game's box art, or a neutral tile while it loads or when there is none.
struct CoverView: View {
    let game: Game
    let platform: Platform
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10).fill(.quaternary)
            if let image {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                Image(systemName: "gamecontroller").font(.largeTitle).foregroundStyle(.tertiary)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .accessibilityHidden(true)
        .task(id: game.id) { image = await Covers.shared.image(for: game, on: platform) }
    }
}
