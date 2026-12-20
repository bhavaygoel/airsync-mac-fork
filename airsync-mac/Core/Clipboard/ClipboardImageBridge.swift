//
//  ClipboardImageBridge.swift
//  airsync-mac
//
//  Moves images between the Mac pasteboard and PeerHub's clipboardImage messages.
//

import AppKit

nonisolated enum ClipboardImageBridge {
    /// Reads an image the user copied on the Mac, if the pasteboard holds one and nothing that
    /// should win over it: text is synced as text, and copied files go by Quick Share.
    static func copiedImageSource(from pasteboard: NSPasteboard) -> MacPasteboardImage? {
        let types = pasteboard.types ?? []
        guard !types.contains(.fileURL), !types.contains(.string) else { return nil }
        if let png = pasteboard.data(forType: .png) { return .png(png) }
        if let tiff = pasteboard.data(forType: .tiff) { return .tiff(tiff) }
        return nil
    }

    enum MacPasteboardImage {
        case png(Data)
        case tiff(Data)
    }

    /// Turns a pasteboard image into a payload under the size limit. Slow for big images, so call
    /// it off the main thread. PNGs that already fit are sent as they are (crisp screenshots);
    /// anything else becomes JPEG, shrunk until it fits.
    static func makePayload(from source: MacPasteboardImage) -> ClipboardImagePayload? {
        switch source {
        case .png(let data):
            if let payload = ClipboardImagePayload(format: .png, data: data) { return payload }
            return jpegPayload(from: data)
        case .tiff(let data):
            return jpegPayload(from: data)
        }
    }

    private static func jpegPayload(from data: Data) -> ClipboardImagePayload? {
        guard let source = NSBitmapImageRep(data: data) else { return nil }
        let fitted = ImageSizeFitter.fit(maxBytes: ClipboardImagePayload.maxBytes) { attempt in
            encodeJPEG(source, scale: attempt.scale, quality: attempt.quality)
        }
        return fitted.flatMap { ClipboardImagePayload(format: .jpeg, data: $0) }
    }

    private static func encodeJPEG(_ source: NSBitmapImageRep, scale: Double, quality: Double) -> Data? {
        let rep: NSBitmapImageRep
        if scale >= 1 {
            rep = source
        } else {
            let width = max(1, Int(Double(source.pixelsWide) * scale))
            let height = max(1, Int(Double(source.pixelsHigh) * scale))
            guard let scaled = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
            ), let context = NSGraphicsContext(bitmapImageRep: scaled) else { return nil }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            context.imageInterpolation = .high
            source.draw(in: NSRect(x: 0, y: 0, width: width, height: height))
            NSGraphicsContext.restoreGraphicsState()
            rep = scaled
        }
        return rep.representation(using: .jpeg, properties: [.compressionFactor: quality])
    }
}

/// Writes images from devices to the Mac pasteboard through AppState.
final class AppStateClipboardImageSink: ClipboardImageSink {
    func applyClipboardImage(_ payload: ClipboardImagePayload, from device: DeviceDescriptor) {
        DispatchQueue.main.async {
            switch payload.origin {
            case .clipboard:
                AppState.shared.updateClipboardImageFromDevice(payload, sourceName: device.name)
            case .screenshot:
                ScreenshotInbox.receive(payload, from: device.name)
            }
        }
    }
}
