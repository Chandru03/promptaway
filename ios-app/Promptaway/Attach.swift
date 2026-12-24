import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A photo, PDF or text file that goes with a prompt. Its content is in a file of our own until the Mac has it.
struct Attachment: Codable, Identifiable, Equatable {
    enum Kind: String, Codable { case photo, pdf, text }
    var id = UUID().uuidString
    var name: String, kind: Kind, size: Int
    /// The Mac has it.
    var sent = false

    static let most = 10, mostBytes = 20 << 20

    /// Why one more doesn't fit, or nil.
    static func full(_ now: [Attachment], adding size: Int) -> String? {
        if now.count >= most { return "A prompt can have up to \(most) files." }
        return now.reduce(size) { $0 + $1.size } > mostBytes ? "The files are too large together. A prompt can have up to 20 MB." : nil
    }
    static func size(_ bytes: Int) -> String { bytes < 1_000_000 ? "\(max(1, bytes / 1000)) KB" : String(format: "%.1f MB", Double(bytes) / 1_000_000) }
}

/// Reads what the person picked, and says why if Claude couldn't use it. The Mac checks again.
enum Picked {
    static func read(_ data: Data, name: String) -> Result<(Attachment, Data), Trouble> {
        func no(_ why: String) -> Result<(Attachment, Data), Trouble> { .failure(Trouble(text: why)) }
        guard !data.isEmpty else { return no("“\(name)” is empty.") }
        if data.starts(with: Data("%PDF".utf8)) {
            guard data.count <= Attachment.mostBytes else { return no("“\(name)” is larger than 20 MB.") }
            return .success((Attachment(name: name, kind: .pdf, size: data.count), data))
        }
        if let photo = shrink(data) {
            let title = (name as NSString).deletingPathExtension
            return .success((Attachment(name: "\(title.isEmpty ? "Photo" : title).\(photo.png ? "png" : "jpg")", kind: .photo, size: photo.data.count), photo.data))
        }
        let wide = data.starts(with: [0xff, 0xfe]) || data.starts(with: [0xfe, 0xff])       // text from Windows
        guard wide || !data.contains(0) else { return no("Claude can’t use “\(name)”. Photos, PDFs, CSV and other text files work. Save Excel and Word files as CSV or PDF first.") }
        guard data.count <= Attachment.mostBytes else { return no("“\(name)” is larger than 20 MB.") }
        return .success((Attachment(name: name, kind: .text, size: data.count), data))
    }

    /// iPhone photos are large, and in a format Claude doesn't take. 2000 pixels is the most Claude accepts when a conversation has many photos.
    /// Drawing it again also leaves out where it was taken.
    static func shrink(_ data: Data, to side: Int = 2000) -> (data: Data, png: Bool)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                                          kCGImageSourceThumbnailMaxPixelSize: side] as CFDictionary) else { return nil }
        func save(_ type: UTType, _ quality: Double) -> Data? {
            let out = NSMutableData()
            guard let target = CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(target, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
            return CGImageDestinationFinalize(target) ? out as Data : nil
        }
        // Screenshots stay exact while that's small.
        if CGImageSourceGetType(source) as String? == UTType.png.identifier, let exact = save(.png, 1), exact.count < 1_200_000 { return (exact, true) }
        for quality in [0.82, 0.6, 0.35] { if let jpeg = save(.jpeg, quality), jpeg.count < 3_500_000 { return (jpeg, false) } }
        return nil
    }
}

/// The picked files, kept out of backups until the Mac has their prompt.
struct Shelf {
    let folder: URL
    private func place(_ id: String) -> URL { folder.appendingPathComponent(id) }
    func put(_ file: Attachment, _ data: Data) -> Bool {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #if os(iOS)
        return (try? data.write(to: place(file.id), options: [.atomic, .completeFileProtection])) != nil
        #else
        return (try? data.write(to: place(file.id), options: .atomic)) != nil
        #endif
    }
    func data(_ id: String) -> Data? { try? Data(contentsOf: place(id)) }
    func remove(_ ids: [String]) { ids.forEach { try? FileManager.default.removeItem(at: place($0)) } }
    /// What's left from prompts that were never sent.
    func tidy(keeping ids: Set<String>) { remove(((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { !ids.contains($0) }) }
}
