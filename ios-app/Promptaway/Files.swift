import PhotosUI
import SwiftUI

/// Adds photos and files to a prompt. `key` is the session, or `AppModel.new`.
struct AttachButton: View {
    @Environment(AppModel.self) private var model
    let key: String
    @State private var photos: [PhotosPickerItem] = []
    @State private var picking = false
    @State private var choosing = false
    @State private var shooting = false

    var body: some View {
        Group {
            if let why = model.whyNoFiles {
                Button { model.fileProblem[key] = why } label: { Icon(.plus).frame(width: 22, height: 22).frame(width: 44, height: 48) }.buttonStyle(ClearButton()).accessibilityLabel("Add a photo or file")
            } else {
                Menu {
                    Button("Photo library", systemImage: "photo.on.rectangle") { picking = true }
                    if UIImagePickerController.isSourceTypeAvailable(.camera) { Button("Take photo", systemImage: "camera") { shooting = true } }
                    Button("Choose file", systemImage: "folder") { choosing = true }
                    Button("Paste", systemImage: "doc.on.clipboard") { Task { await paste() } }
                } label: { Icon(.plus).frame(width: 22, height: 22).frame(width: 44, height: 48) }
                    .buttonStyle(ClearButton()).accessibilityLabel("Add a photo or file")
            }
        }
        .photosPicker(isPresented: $picking, selection: $photos, maxSelectionCount: Attachment.most, matching: .images)
        .onChange(of: photos) {
            guard !photos.isEmpty else { return }
            let chosen = photos
            photos = []; model.fileProblem[key] = nil
            Task {
                for (index, item) in chosen.enumerated() {
                    if let data = try? await item.loadTransferable(type: Data.self) { await model.attach(data, name: chosen.count == 1 ? "Photo" : "Photo \(index + 1)", to: key) }
                    else { model.fileProblem[key] = "This photo couldn’t be opened. It may still be in iCloud." }
                }
            }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            model.fileProblem[key] = nil
            Task { for url in urls { await add(url) } }
        }
        .fullScreenCover(isPresented: $shooting) {
            Camera { image in
                shooting = false
                if let data = image?.jpegData(compressionQuality: 0.95) { model.fileProblem[key] = nil; Task { await model.attach(data, name: "Photo", to: key) } }
            }.ignoresSafeArea()
        }
    }

    private func add(_ url: URL) async {
        let name = url.lastPathComponent
        let data = await Task.detached { () -> Data? in
            let open = url.startAccessingSecurityScopedResource()
            defer { if open { url.stopAccessingSecurityScopedResource() } }
            // Photos are made smaller, so they may start larger than what's allowed. Nothing useful is larger than this.
            guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 60 << 20 else { return nil }
            return try? Data(contentsOf: url)
        }.value
        if let data { await model.attach(data, name: name, to: key) } else { model.fileProblem[key] = "“\(name)” couldn’t be opened, or is too large." }
    }

    /// iOS asks the person first when something was copied in another app.
    private func paste() async {
        model.fileProblem[key] = nil
        let board = UIPasteboard.general
        var found = false
        for item in board.itemProviders {
            // A copied file or photo offers several forms. Take the real one before a picture or text of it.
            guard let type = [UTType.pdf, .commaSeparatedText, .image].lazy.compactMap({ wanted in item.registeredContentTypes.first { $0.conforms(to: wanted) } }).first
                    ?? item.registeredContentTypes.first(where: { item.suggestedName != nil && $0.conforms(to: .data) && !$0.conforms(to: .url) }) else { continue }
            let data: Data? = await withCheckedContinuation { done in _ = item.loadDataRepresentation(for: type) { data, _ in done.resume(returning: data) } }
            guard let data else { continue }
            found = true
            let name = item.suggestedName ?? (type.conforms(to: .image) ? "Pasted photo" : "Pasted file"), end = type.preferredFilenameExtension
            await model.attach(data, name: (name as NSString).pathExtension.isEmpty ? name + (end.map { ".\($0)" } ?? "") : name, to: key)
        }
        guard !found else { return }
        if key != AppModel.new, let text = board.string, !text.isEmpty { model.typed[key] = (model.typed[key] ?? "") + text }
        else { model.fileProblem[key] = "There’s no photo or file to paste. Copy one first." }
    }
}

private struct ClearButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.foregroundStyle(Theme.ink).background(configuration.isPressed ? Theme.high : .clear, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)).contentShape(Rectangle())
    }
}

/// What will go with the prompt, each with a button to take it out again.
struct AttachStrip: View {
    @Environment(AppModel.self) private var model
    let key: String

    var body: some View {
        let files = model.attached[key] ?? []
        if let problem = model.fileProblem[key] {
            Fault(text: problem).transition(.opacity)
        }
        if !files.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: 8) { ForEach(files) { file in Tile(file: file) { withAnimation(Theme.ease) { model.detach(file.id, from: key) } } } }
            }.scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        }
    }

    private struct Tile: View {
        @Environment(AppModel.self) private var model
        let file: Attachment, remove: () -> Void
        @State private var picture: UIImage?

        var body: some View {
            HStack(spacing: 0) {
                if file.kind == .photo {
                    ZStack { Theme.high; if let picture { Image(uiImage: picture).resizable().scaledToFill() } }.frame(width: 64, height: 64).clipped()
                } else {
                    HStack(spacing: 10) {
                        Icon(.page).frame(width: 24, height: 24)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(file.name).face(.medium, weight: 500).lineLimit(1).truncationMode(.middle)
                            Text(Attachment.size(file.size)).face(.small).foregroundStyle(Theme.soft)
                        }.frame(maxWidth: 150, alignment: .leading)
                    }.padding(.leading, 14)
                }
                Button(action: remove) { Icon(.close).frame(width: 18, height: 18).frame(width: 44, height: 64).contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundStyle(Theme.soft).accessibilityLabel("Remove \(file.name)")
            }
            .fixedSize().framed(Theme.corner)
            .task(id: file.id) {
                guard file.kind == .photo, let data = model.preview(file.id) else { return }
                picture = await UIImage(data: data)?.byPreparingThumbnail(ofSize: Self.fill(data))
            }
        }

        /// Enough pixels to fill the tile, whatever the photo's shape.
        private static func fill(_ data: Data) -> CGSize {
            let size = UIImage(data: data)?.size ?? CGSize(width: 1, height: 1), scale = 192 / max(1, min(size.width, size.height))
            return CGSize(width: size.width * scale, height: size.height * scale)
        }
    }
}

private struct Camera: UIViewControllerRepresentable {
    let done: (UIImage?) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(done) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let camera = UIImagePickerController()
        camera.sourceType = .camera
        camera.delegate = context.coordinator
        return camera
    }
    func updateUIViewController(_ camera: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let done: (UIImage?) -> Void
        init(_ done: @escaping (UIImage?) -> Void) { self.done = done }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) { done(info[.originalImage] as? UIImage) }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { done(nil) }
    }
}
