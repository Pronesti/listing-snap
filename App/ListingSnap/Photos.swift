import ImageIO
import ListingSnapCore
import SwiftUI

@MainActor
enum PhotoFile {
    /// Returns the listing's copy of the photo, downloading it if needed, or nil
    /// if it can't be had.
    static func get(_ photo: URL, of listing: Listing, in store: Store) async -> URL? {
        let file = store.photoFile(for: photo, of: listing)
        if FileManager.default.fileExists(atPath: file.path) { return file }
        guard let (data, response) = try? await URLSession.shared.data(from: photo),
              (response as? HTTPURLResponse)?.statusCode == 200,
              // Removal also runs on the main actor, so it can't happen between this check and the write.
              (try? store.isTracked(listing)) == true
        else { return nil }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        return (try? data.write(to: file, options: .atomic)) == nil ? nil : file
    }

    /// Decodes an image no larger than it will be shown.
    nonisolated static func thumbnail(of file: URL, maxPixels: Int) async -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ] as CFDictionary)
    }
}

/// One of the listing's photos, filling or fitting the space it's given.
struct ListingPhoto: View {
    let model: AppModel
    let listing: Listing
    let photo: URL?
    var contentMode = ContentMode.fill
    var maxPixels = 800

    @State private var image: CGImage?
    @State private var isLoading = true

    var body: some View {
        ZStack {
            Rectangle().fill(.quaternary)
            if let image {
                Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: contentMode)
            } else if isLoading, photo != nil {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: "photo").font(.largeTitle).foregroundStyle(.secondary).accessibilityHidden(true)
            }
        }
        .task(id: photo) {
            image = nil
            isLoading = true
            if let photo, let file = await PhotoFile.get(photo, of: listing, in: model.store) {
                let loaded = await PhotoFile.thumbnail(of: file, maxPixels: maxPixels)
                guard !Task.isCancelled else { return }
                image = loaded
            }
            isLoading = false
        }
    }
}

/// A large photo with the rest below it. The arrow keys move between them.
struct PhotoGallery: View {
    let model: AppModel
    let listing: Listing
    let photos: [URL]
    @State private var index = 0

    /// A new version of the listing may have fewer photos.
    private var current: Int { min(index, max(photos.count - 1, 0)) }

    var body: some View {
        VStack(spacing: 10) {
            Color.clear
                .aspectRatio(3 / 2, contentMode: .fit)
                .overlay {
                    ListingPhoto(
                        model: model, listing: listing, photo: photos.isEmpty ? nil : photos[current],
                        contentMode: .fit, maxPixels: 1600
                    )
                }
                .clipShape(.rect(cornerRadius: 12))
                .overlay { if photos.count > 1 { controls } }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(photos.isEmpty ? "No photos" : "Photo \(current + 1) of \(photos.count)")
            if photos.count > 1 { strip }
        }
    }

    private var controls: some View {
        HStack {
            arrow("Previous Photo", "chevron.left", by: -1).keyboardShortcut(.leftArrow, modifiers: [])
            Spacer()
            arrow("Next Photo", "chevron.right", by: 1).keyboardShortcut(.rightArrow, modifiers: [])
        }
        .padding(12)
        .frame(maxHeight: .infinity)
        .overlay(alignment: .bottom) {
            Text("\(current + 1) of \(photos.count)")
                .font(.callout.monospacedDigit())
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(.thickMaterial, in: .capsule)
                .padding(12)
        }
    }

    private func arrow(_ label: String, _ symbol: String, by step: Int) -> some View {
        Button { index = (current + step + photos.count) % photos.count } label: {
            Image(systemName: symbol)
                .font(.title3.bold())
                .frame(width: 44, height: 44)
                .background(.thickMaterial, in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(label)
    }

    private var strip: some View {
        ScrollViewReader { scroll in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 8) {
                    ForEach(photos.indices, id: \.self) { item in
                        Button { index = item } label: {
                            ListingPhoto(model: model, listing: listing, photo: photos[item], maxPixels: 240)
                                .frame(width: 84, height: 60)
                                .clipShape(.rect(cornerRadius: 6))
                                .overlay {
                                    if item == current {
                                        RoundedRectangle(cornerRadius: 6).strokeBorder(.tint, lineWidth: 3)
                                    }
                                }
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Photo \(item + 1)")
                        .accessibilityAddTraits(item == current ? .isSelected : [])
                    }
                }
            }
            .scrollIndicators(.never)
            .frame(height: 60)
            .onChange(of: current) { _, item in scroll.scrollTo(item) }
        }
    }
}
