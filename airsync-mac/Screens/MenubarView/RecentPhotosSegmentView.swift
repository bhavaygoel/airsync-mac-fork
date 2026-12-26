//
//  RecentPhotosSegmentView.swift
//  airsync-mac
//
//  Fork: the phone's newest photos in the menu bar. Drag one into Finder, Mail or any app; the
//  full photo comes over Wi-Fi only when it's dropped.
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct RecentPhotosSegmentView: View {
    @ObservedObject private var store = RecentPhotosStore.shared
    @ObservedObject private var server = WebSocketServer.shared
    @State private var expanded = false

    private let columns = Array(repeating: GridItem(.fixed(64), spacing: 6), count: 5)

    var body: some View {
        if store.mainDevice != nil {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Label("Recent Photos", systemImage: "photo.on.rectangle")
                        .font(.headline)
                    Spacer()
                    if store.isLoading { ProgressView().controlSize(.small) }
                    Button {
                        expanded.toggle()
                        if expanded { store.refresh() }
                    } label: {
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                    }
                    .buttonStyle(.borderless)
                    .help(expanded ? "Hide photos" : "Show your phone's newest photos")
                }

                if expanded {
                    if store.photos.isEmpty && !store.isLoading {
                        Text("No photos yet. If you expected some, allow Photos access in AirSync on your phone.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    } else {
                        LazyVGrid(columns: columns, spacing: 6) {
                            ForEach(store.photos) { photo in
                                RecentPhotoTile(photo: photo)
                            }
                        }
                        Text("Drag a photo out to save or share it.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }
            .padding(12)
            .segmentStyle()
            .transition(.opacity)
        }
    }
}

private struct RecentPhotoTile: View {
    let photo: RecentPhotos.Photo

    var body: some View {
        Group {
            if let image = NSImage(data: photo.thumbnail) {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                Color.secondary.opacity(0.2)
            }
        }
        .frame(width: 64, height: 64)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .help(photo.name)
        .onDrag { itemProvider() }
    }

    /// The file is fetched from the phone only when the drop target asks for it.
    private func itemProvider() -> NSItemProvider {
        let provider = NSItemProvider()
        provider.suggestedName = photo.name
        let type = photo.name.hasSuffix(".png") ? UTType.png : UTType.jpeg
        let photo = self.photo
        provider.registerFileRepresentation(forTypeIdentifier: type.identifier, fileOptions: [], visibility: .all) { completion in
            DispatchQueue.main.async {
                RecentPhotosStore.shared.fetch(photo) { url in
                    if let url {
                        completion(url, false, nil)
                    } else {
                        completion(nil, false, CocoaError(.fileReadUnknown))
                    }
                }
            }
            return nil
        }
        return provider
    }
}
