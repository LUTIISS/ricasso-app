import AppKit
import RicassoCore
import UniformTypeIdentifiers

/// A clip carried out of the panel by the mouse: a file stays a file, a picture stays a picture.
enum ClipDrag {
    static func provider(for clip: Clip, contents: ClipContents?) -> NSItemProvider {
        guard let contents else { return NSItemProvider() }
        // One provider carries one file. Clips with several are not offered for dragging.
        if let file = contents.fileURLs.first { return NSItemProvider(object: file as NSURL) }
        if clip.kind == .image, let data = contents.imageData {
            let type = contents.items.lazy.compactMap { item in PasteboardType.images.first { item[$0] != nil } }.first ?? PasteboardType.png
            let provider = NSItemProvider()
            provider.suggestedName = L("Картинка", "Picture")
            provider.registerDataRepresentation(forTypeIdentifier: type, visibility: .all) { completion in
                completion(data, nil)
                return nil
            }
            return provider
        }
        if clip.kind == .link, let url = URL(string: clip.text) { return NSItemProvider(object: url as NSURL) }
        return NSItemProvider(object: (contents.plainText ?? clip.text) as NSString)
    }
}
