import ClerkKit
import MapKit
import PencilKit
import PhotosUI
import SwiftUI

private struct Draft: Codable {
    var title = ""
    var caption = ""
    var type = "persistent"
    var tags: [String] = []
    var sensitive = false
    var hours = 24
    var challenge = "draw"
    var difficulty = "medium"
    var place: Place?
    var address = ""
    var image: Data?
    var strokes: Data?
}

struct Composer: View {
    var chainID: Int? = nil
    var checkIn: Place? = nil
    let published: (Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(Clerk.self) private var clerk
    @State private var draft = Draft()
    @State private var photo: UIImage?
    @State private var source: UIImage?
    @State private var drawing = PKDrawing()
    @State private var selection: PhotosPickerItem?
    @State private var camera = false
    @State private var cropping = false
    @State private var locating = false
    @State private var editing = false
    @State private var leaving = false
    @State private var error: String?
    @State private var uploaded: URL?
    @State private var submitting = false
    @State private var availableTags = [Tag]()
    @State private var customTag = ""

    var draftURL: URL {
        URL.applicationSupportDirectory.appending(
            path: "eidola-\(clerk.user?.id ?? "guest")-\(chainID.map(String.init) ?? "new").json")
    }
    func pick(_ image: UIImage) {
        source = image
        cropping = true
    }
    func restore() {
        guard let data = try? Data(contentsOf: draftURL),
            let saved = try? JSONDecoder().decode(Draft.self, from: data)
        else { return }
        draft = saved
        photo = saved.image.flatMap { UIImage(data: $0) }
        if let ink = saved.strokes { drawing = (try? PKDrawing(data: ink)) ?? PKDrawing() }
    }
    func save() throws {
        draft.image = photo?.jpegData(compressionQuality: 0.9)
        draft.strokes = drawing.dataRepresentation()
        try FileManager.default.createDirectory(
            at: draftURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(draft).write(to: draftURL, options: [.atomic, .completeFileProtection])
    }

    func publish() async throws {
        guard !submitting, let photo, let bytes = photo.jpegData(compressionQuality: 0.87) else { return }
        submitting = true
        defer { submitting = false }
        let url: URL
        if let uploaded {
            url = uploaded
        } else {
            url = try await API.upload(bytes)
            uploaded = url
        }
        var body: [String: Any] = [:]
        body["userDrawing"] = try InkStudio.payload(photo: photo, drawing: drawing)
        let destination: Int
        if let chainID {
            body["photoUrl"] = url.absoluteString
            body["caption"] = draft.caption
            body["userLat"] = checkIn?.lat
            body["userLng"] = checkIn?.lng
            try await API.change("chain/\(chainID)/join", body)
            destination = chainID
        } else {
            body["imageUrl"] = url.absoluteString
            body["title"] = draft.title.isEmpty ? nil : draft.title
            body["userCaption"] = draft.caption
            body["type"] = draft.type
            body["userMarkedNsfw"] = draft.sensitive
            body["tags"] = draft.tags
            body["isChallenge"] = draft.type == "challenge"
            switch draft.type {
            case "challenge":
                body["challengeType"] = draft.challenge
                body["challengeDifficulty"] = draft.difficulty
            case "temporary":
                body["expiresAt"] = ISO8601DateFormatter().string(
                    from: Date().addingTimeInterval(Double(draft.hours) * 3600))
            default:
                if let point = draft.place {
                    body["location"] = ["lat": point.lat, "lng": point.lng]
                    body["address"] = draft.address
                }
            }
            let result: Identifier = try await API.write("posts", body)
            destination = result.id
        }
        try? FileManager.default.removeItem(at: draftURL)
        published(destination)
    }

    var body: some View {
        Form {
            Section {
                if let photo {
                    PhotoPreview(photo: photo, drawing: drawing)
                    Button("Edit drawing") { editing = true }
                }
                PhotosPicker(selection: $selection, matching: .images) { Label("Choose photo", systemImage: "photo") }
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button("Take photo") { camera = true }
                }
            }
            if photo != nil {
                TextField("What do you see?", text: $draft.caption, axis: .vertical)
                if chainID == nil { details }
                TaskButton(title: chainID == nil ? "Publish discovery" : "Join chain") { try await publish() }
                    .disabled(
                        draft.type == "challenge"
                            && (draft.challenge == "draw"
                                ? drawing.strokes.isEmpty
                                : draft.caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    )
            }
        }.disabled(submitting)
            .navigationTitle(chainID == nil ? "New discovery" : "Join photo chain")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if photo == nil { dismiss() } else { leaving = true } }.disabled(submitting)
                }
            }
            .interactiveDismissDisabled(photo != nil || submitting)
            .confirmationDialog("Keep this discovery?", isPresented: $leaving) {
                Button("Save draft") {
                    do {
                        try save()
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }
                Button("Discard", role: .destructive) {
                    try? FileManager.default.removeItem(at: draftURL)
                    dismiss()
                }
            }
            .sheet(isPresented: $camera, onDismiss: { if source != nil { cropping = true } }) {
                CameraPicker { image in source = image }
            }
            .sheet(isPresented: $cropping, onDismiss: { source = nil }) {
                if let source {
                    CropStudio(photo: source) { image in
                        photo = image
                        drawing = PKDrawing()
                        uploaded = nil
                        cropping = false
                    }
                }
            }
            .sheet(isPresented: $editing) {
                if let photo {
                    NavigationStack {
                        InkStudio(photo: photo, drawing: $drawing).padding().navigationTitle("Draw what you see")
                            .toolbar { Button("Done") { editing = false } }
                    }
                }
            }
            .sheet(isPresented: $locating) { LocationPicker(place: $draft.place, address: $draft.address) }
            .task {
                restore()
                availableTags = (try? await API.fetch("user/tags/all")) ?? []
            }
            .task(id: selection) {
                guard let selection else { return }
                do {
                    guard let data = try await selection.loadTransferable(type: Data.self),
                        let image = UIImage(data: data)
                    else { throw ServiceError(message: "This photo could not be opened.") }
                    try Task.checkCancellation()
                    pick(image)
                } catch  where !Task.isCancelled { self.error = error.localizedDescription } catch {}
            }.errorAlert($error)
    }

    @ViewBuilder private var details: some View {
        TextField("Title", text: $draft.title)
        Picker("Post type", selection: $draft.type) {
            ForEach(["persistent", "temporary", "challenge"], id: \.self) { Text($0.capitalized).tag($0) }
        }
        switch draft.type {
        case "persistent":
            Button(draft.place == nil ? "Add location" : "Edit location") { locating = true }
            if !draft.address.isEmpty { Text(draft.address) }
        case "temporary":
            Picker("Expires in", selection: $draft.hours) {
                ForEach([1, 6, 24, 72, 168], id: \.self) { Text("\($0) hours").tag($0) }
            }
        default:
            Picker("Answer with", selection: $draft.challenge) {
                Text("Drawing").tag("draw")
                Text("Text").tag("text")
            }
            Picker("Difficulty", selection: $draft.difficulty) {
                ForEach(["easy", "medium", "hard"], id: \.self) { Text($0.capitalized).tag($0) }
            }
        }
        Section("Tags") {
            Menu("Choose tag") { ForEach(availableTags) { tag in Button(tag.name) { addTag(tag.name) } } }
            HStack {
                TextField("New tag", text: $customTag)
                Button("Add") {
                    addTag(customTag)
                    customTag = ""
                }
            }
            ForEach(draft.tags, id: \.self) { tag in Button("#\(tag)   ×") { draft.tags.removeAll { $0 == tag } } }
        }
        Toggle("Sensitive content", isOn: $draft.sensitive)
    }
    private func addTag(_ input: String) {
        let tag = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !tag.isEmpty && !draft.tags.contains(tag) { draft.tags.append(tag) }
    }
}

private struct PhotoPreview: View {
    let photo: UIImage
    let drawing: PKDrawing
    var body: some View {
        ZStack {
            Image(uiImage: photo).resizable().scaledToFit()
            Image(uiImage: drawing.image(from: CGRect(origin: .zero, size: InkStudio.size(for: photo)), scale: 2))
                .resizable().scaledToFit()
        }.accessibilityLabel("Discovery preview")
    }
}
