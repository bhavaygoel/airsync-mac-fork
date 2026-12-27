//
//  RecentPhotosStore.swift
//  airsync-mac
//
//  Fork: holds the main device's newest photo thumbnails and fetches a photo in full when it is
//  dragged out. Full photos are written to a private temporary folder only while a drag needs
//  them; the folder is emptied when the list refreshes and when the app quits. Wi-Fi only.
//

import AppKit
import Combine
import Foundation

final class RecentPhotosStore: ObservableObject {
    static let shared = RecentPhotosStore()

    @Published private(set) var photos: [RecentPhotos.Photo] = []
    @Published private(set) var isLoading = false

    private var waiting: [String: [(URL?) -> Void]] = [:]
    private static let fetchTimeout: TimeInterval = 45

    private let folder: URL = FileManager.default.temporaryDirectory
        .appendingPathComponent("AirSyncRecentPhotos", isDirectory: true)

    /// The connected main device, if it can list photos.
    var mainDevice: ConnectedDevice? {
        WebSocketServer.shared.connectedDevices.first {
            $0.role == .primary && $0.descriptor.capabilities.contains(.recentPhotos)
        }
    }

    func refresh() {
        guard let device = mainDevice else {
            photos = []
            return
        }
        clearFolder()
        isLoading = WebSocketServer.shared.peerHub.send(.recentPhotos(limit: RecentPhotos.defaultLimit), to: device.session)
    }

    func receiveList(_ list: [RecentPhotos.Photo]) {
        photos = list
        isLoading = false
    }

    /// Fetches the photo and hands back a file URL, or nil if the phone couldn't send it in time.
    func fetch(_ photo: RecentPhotos.Photo, completion: @escaping (URL?) -> Void) {
        guard let device = mainDevice else {
            completion(nil)
            return
        }
        let alreadyAsked = waiting[photo.id] != nil
        waiting[photo.id, default: []].append(completion)
        guard !alreadyAsked else { return }
        guard WebSocketServer.shared.peerHub.send(.photo(id: photo.id), to: device.session) else {
            finish(id: photo.id, url: nil)
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.fetchTimeout) { [weak self] in
            self?.finish(id: photo.id, url: nil)
        }
    }

    func receivePhoto(_ result: RecentPhotos.PhotoResult) {
        switch result {
        case .failed(let id):
            finish(id: id, url: nil)
        case .photo(let photo):
            // Only photos the Mac asked for are written anywhere.
            guard waiting[photo.id] != nil else { return }
            finish(id: photo.id, url: write(photo))
        }
    }

    private func write(_ photo: RecentPhotos.FullPhoto) -> URL? {
        do {
            let dir = folder.appendingPathComponent(photo.id, isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let url = dir.appendingPathComponent(photo.name)
            try photo.data.write(to: url, options: .atomic)
            return url
        } catch {
            print("[photos] Couldn't save photo: \(error.localizedDescription)")
            return nil
        }
    }

    private func finish(id: String, url: URL?) {
        guard let completions = waiting.removeValue(forKey: id) else { return }
        completions.forEach { $0(url) }
    }

    func clearFolder() {
        try? FileManager.default.removeItem(at: folder)
    }
}
