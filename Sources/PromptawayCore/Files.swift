import CoreGraphics
import Foundation
import ImageIO

/// A photo, PDF or text file that a phone added to a prompt.
public struct Attached: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case photo, pdf, text }
    public var id: String
    public var name: String
    public var kind: Kind
    public var size: Int
    /// What kind of picture it is, for Claude.
    var media: String?
    /// Too much for the conversation, which is sent again with every message. Claude gets the path and reads what it needs.
    public var large = false
}

/// Keeps files from a phone until their prompt has gone to Claude, readable only by this user. Large ones stay two weeks, because Claude reads them from here.
/// The hub's queue only.
final class Files {
    static let most = 10, mostBytes = 20 << 20          // for one prompt
    static let largestPhoto = 3_750_000                 // Claude takes 5 MB, counted after it's been turned into text
    static let largestText = 100_000, largestPdf = 10 << 20, mostPages = 100
    private static let mostKept = 500 << 20, days = 14.0

    let folder: URL
    init(_ folder: URL) { self.folder = folder }

    private func info(_ id: String) -> URL { folder.appendingPathComponent(id + ".json") }
    private func place(_ file: Attached) -> URL { folder.appendingPathComponent(file.id).appendingPathComponent(file.name) }

    func find(_ id: String) -> Attached? {
        guard UUID(uuidString: id) != nil, let data = try? Data(contentsOf: info(id)), let file = try? JSONDecoder().decode(Attached.self, from: data),
              FileManager.default.fileExists(atPath: place(file).path) else { return nil }
        return file
    }

    /// A repeat of an earlier upload changes nothing.
    func add(id: String, name: String, _ data: Data) -> Result<Attached, HubError> {
        guard UUID(uuidString: id) != nil else { return .failure(HubError(400, "That request was incomplete.")) }
        if let earlier = find(id) { return .success(earlier) }
        let file: Attached
        switch Self.look(id: id, name: name, data) { case .success(let one): file = one; case .failure(let error): return .failure(error) }
        guard kept() + data.count < Self.mostKept else { return .failure(HubError(507, "Too many files are waiting on your Mac. Send or remove some first.")) }
        do {
            let fm = FileManager.default, only = [FileAttributeKey.posixPermissions: 0o700]
            try fm.createDirectory(at: folder.appendingPathComponent(id), withIntermediateDirectories: true, attributes: only)
            try fm.setAttributes(only, ofItemAtPath: folder.path)
            try data.write(to: place(file), options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: place(file).path)
            try JSONEncoder().encode(file).write(to: info(id), options: .atomic)       // last, so a half-saved one doesn't count
        } catch {
            remove(id)
            log("could not keep a file: \(error.localizedDescription)")
            return .failure(HubError(507, "Your Mac couldn’t save this file. Its disk may be full."))
        }
        return .success(file)
    }

    func remove(_ id: String) {
        guard UUID(uuidString: id) != nil else { return }
        try? FileManager.default.removeItem(at: info(id))
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(id))
    }

    /// Forgets files nobody sent, and large ones after two weeks.
    func tidy(keeping used: Set<String>) {
        let old = Date().addingTimeInterval(-Self.days * 86_400)
        for url in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
            let id = url.deletingPathExtension().lastPathComponent
            guard !used.contains(id), let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, date < old else { continue }
            remove(id)
        }
    }

    private func kept() -> Int {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(".json") }
            .compactMap { find(String($0.dropLast(5)))?.size }.reduce(0, +)
    }

    // MARK: What it is

    /// Goes by what's inside, because names can be wrong. Says why, if Claude can't use it: a broken file would stay in the conversation and spoil every later turn.
    static func look(id: String, name: String, _ data: Data) -> Result<Attached, HubError> {
        let name = clean(name)
        func no(_ reason: String) -> Result<Attached, HubError> { .failure(HubError(415, reason)) }
        guard !data.isEmpty else { return no("“\(name)” is empty.") }
        if let media = picture(data) {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil), let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let w = facts[kCGImagePropertyPixelWidth] as? Int, let h = facts[kCGImagePropertyPixelHeight] as? Int else { return no("“\(name)” can’t be read as a photo.") }
            guard data.count <= largestPhoto, max(w, h) <= 8000 else { return no("“\(name)” is too large for Claude. Make it smaller first.") }
            return .success(Attached(id: id, name: name, kind: .photo, size: data.count, media: media))
        }
        if data.starts(with: Data("%PDF".utf8)) {
            guard let provider = CGDataProvider(data: data as CFData), let pdf = CGPDFDocument(provider), pdf.numberOfPages > 0 || !pdf.isUnlocked else { return no("“\(name)” can’t be read as a PDF.") }
            guard pdf.isUnlocked else { return no("“\(name)” is locked with a password. Save a copy without one first.") }
            return .success(Attached(id: id, name: name, kind: .pdf, size: data.count, large: data.count > largestPdf || pdf.numberOfPages > mostPages))
        }
        guard text(data) != nil else { return no("Claude can’t use “\(name)”. Photos, PDFs, CSV and other text files work. Save Excel and Word files as CSV or PDF first.") }
        return .success(Attached(id: id, name: name, kind: .text, size: data.count, large: data.count > largestText))
    }

    private static func picture(_ data: Data) -> String? {
        let start = [UInt8](data.prefix(12))
        if start.starts(with: [0xff, 0xd8, 0xff]) { return "image/jpeg" }
        if start.starts(with: [0x89, 0x50, 0x4e, 0x47]) { return "image/png" }
        if start.starts(with: Array("GIF8".utf8)) { return "image/gif" }
        return start.count == 12 && start.starts(with: Array("RIFF".utf8)) && Array(start[8...]) == Array("WEBP".utf8) ? "image/webp" : nil
    }

    /// Excel on Windows still writes older encodings.
    static func text(_ data: Data) -> String? {
        if data.starts(with: [0xff, 0xfe]) || data.starts(with: [0xfe, 0xff]) { return String(data: data, encoding: .utf16) }
        guard !data.contains(0) else { return nil }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) ?? String(data: data, encoding: .isoLatin1)
    }

    /// One safe file name, which also fits inside the tag below.
    static func clean(_ name: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:<>&\"").union(.controlCharacters).union(.newlines)
        let text = name.components(separatedBy: bad).joined(separator: "_").trimmingCharacters(in: .whitespaces)
        let safe = text.hasPrefix(".") ? "_" + text.dropFirst() : text
        guard safe.utf8.count > 120 else { return safe.isEmpty ? "file" : safe }
        let end = (safe as NSString).pathExtension.prefix(10)
        var start = String((safe as NSString).deletingPathExtension)
        while start.utf8.count > 100 { start.removeLast() }
        return end.isEmpty ? start : "\(start).\(end)"
    }

    // MARK: For Claude

    /// The parts of a message, in the order and form VS Code's extension uses, so it shows them too. Nothing if a file is gone.
    func content(_ text: String, _ files: [Attached]) -> [[String: Any]]? {
        var parts: [[String: Any]] = []
        for file in files {
            if file.large {
                parts.append(["type": "text", "text": "<attached_file name=\"\(file.name)\" path=\"\(place(file).path)\">The person attached this \(file.kind == .pdf ? "PDF" : "file"). It’s too large to include (\(file.size / 1000) KB). Read the parts you need from its path.</attached_file>"])
                continue
            }
            guard let data = try? Data(contentsOf: place(file)) else { return nil }
            switch file.kind {
            case .photo: parts.append(["type": "image", "source": ["type": "base64", "media_type": file.media ?? "image/jpeg", "data": data.base64EncodedString()]])
            case .pdf: parts.append(["type": "document", "source": ["type": "base64", "media_type": "application/pdf", "data": data.base64EncodedString()], "title": file.name])
            case .text: parts.append(["type": "document", "source": ["type": "text", "media_type": "text/plain", "data": Self.text(data) ?? ""], "title": file.name])
            }
        }
        if !text.isEmpty { parts.append(["type": "text", "text": text]) }
        return parts
    }
}
