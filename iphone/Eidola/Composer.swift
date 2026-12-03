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
  var challengeEnabled: Bool?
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
  @State private var placement = CropPlacement()
  @State private var appliedPlacement: CropPlacement?
  @State private var drawing = PKDrawing()
  @State private var selection: PhotosPickerItem?
  @State private var camera = false
  private enum Step { case upload, position, draw, details }
  @State private var step: Step = .upload
  @State private var locating = false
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
    placement = CropPlacement()
    appliedPlacement = nil
    step = .position
  }
  func restore() {
    guard let data = try? Data(contentsOf: draftURL),
      let saved = try? JSONDecoder().decode(Draft.self, from: data)
    else { return }
    draft = saved
    if saved.image != nil { step = .details }
    photo = saved.image.flatMap { UIImage(data: $0) }
    source = photo
    placement = CropPlacement()
    appliedPlacement = placement
    if let ink = saved.strokes { drawing = (try? PKDrawing(data: ink)) ?? PKDrawing() }
  }
  func save() throws {
    draft.image = photo?.jpegData(compressionQuality: 0.9)
    draft.strokes = drawing.dataRepresentation()
    try FileManager.default.createDirectory(
      at: draftURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try JSONEncoder().encode(draft).write(
      to: draftURL, options: [.atomic, .completeFileProtection])
  }

  func publish() async throws {
    guard !submitting, let photo, let bytes = photo.jpegData(compressionQuality: 0.87) else {
      return
    }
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
      body["isChallenge"] = isChallenge
      if isChallenge {
        body["challengeType"] = draft.challenge
        body["challengeDifficulty"] = draft.difficulty
      }
      switch draft.type {
      case "challenge": break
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

  private var isChallenge: Bool { draft.type == "challenge" || draft.challengeEnabled == true }
  private var title: String {
    switch step {
    case .upload: return ""
    case .position: return "Position your image"
    case .draw: return "Draw what you see"
    case .details: return chainID == nil ? "Post Details" : "Join Chain"
    }
  }

  var body: some View {
    Group {
      switch step {
      case .upload:
        VStack(spacing: 16) {
          if let chainID { chainContext(chainID) }
          Text(chainID == nil ? "What did you spot?" : "Add your photo").font(.title.bold())
          Text(
            chainID == nil
              ? "Take a photo or upload an image of a pareidolia you’ve discovered"
              : "Take a photo at this location to join the chain"
          )
          .multilineTextAlignment(.center).foregroundStyle(.secondary)
          HStack(spacing: 16) {
            Button {
              if UIImagePickerController.isSourceTypeAvailable(.camera) {
                camera = true
              } else {
                error = "The camera is unavailable on this device."
              }
            } label: {
              sourceTile("Camera", icon: "camera")
                .foregroundStyle(.white)
                .background(
                  LinearGradient(
                    colors: [
                      Color(red: 1, green: 0.55, blue: 0.26),
                      Color(red: 0.61, green: 0.35, blue: 0.71),
                    ], startPoint: .topLeading, endPoint: .bottomTrailing)
                ).clipShape(RoundedRectangle(cornerRadius: 16))
            }
            PhotosPicker(selection: $selection, matching: .images) {
              sourceTile("Gallery", icon: "square.and.arrow.up")
                .foregroundStyle(.primary).background(Color(.secondarySystemBackground)).clipShape(
                  RoundedRectangle(cornerRadius: 16))
            }
          }.buttonStyle(.plain).padding(.top, 10)
        }.padding(24)
      case .position:
        if let source {
          CropStudio(photo: source, placement: $placement) {
            if appliedPlacement != placement {
              photo = placement.render(source)
              drawing = PKDrawing()
              uploaded = nil
              appliedPlacement = placement
            }
            step = .draw
          }
        }
      case .draw:
        if let photo {
          InkStudio(photo: photo, drawing: $drawing)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
      case .details:
        ScrollView {
          VStack(alignment: .leading, spacing: 18) {
            if let chainID { chainContext(chainID) }
            if let photo {
              PhotoPreview(photo: photo, drawing: drawing).aspectRatio(1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            Text("What do you see?").font(.headline)
            TextField("I see a face in this cloud…", text: $draft.caption, axis: .vertical)
              .lineLimit(3...5).padding(10).background(
                Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
            if chainID == nil { details }
          }.padding()
        }
      }
    }
    .disabled(submitting)
    .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
    .toolbarBackground(Color(.systemBackground), for: .navigationBar)
    .toolbarBackground(.visible, for: .navigationBar)
    .toolbar {
      ToolbarItemGroup(placement: .topBarLeading) {
        Button {
          if step == .upload { dismiss() } else { leaving = true }
        } label: {
          Image(systemName: "xmark")
        }.accessibilityLabel("Close")
        if step != .upload {
          Button {
            switch step {
            case .details: step = .draw
            case .draw: step = .position
            case .position:
              step = .upload
              selection = nil
            case .upload: break
            }
          } label: {
            Image(systemName: "chevron.left")
          }.accessibilityLabel("Back")
        }
      }
      ToolbarItem(placement: .topBarTrailing) {
        if step == .draw { Button("Next") { step = .details } }
        if step == .details {
          TaskButton(title: chainID == nil ? "Share" : "Join") { try await publish() }
            .disabled(
              isChallenge
                && (draft.challenge == "draw"
                  ? drawing.strokes.isEmpty
                  : draft.caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            )
        }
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
    .fullScreenCover(isPresented: $camera) {
      CameraPicker { pick($0) }
        .ignoresSafeArea()
        .background(Color.black.ignoresSafeArea())
        .statusBarHidden()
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

  private func sourceTile(_ title: String, icon: String) -> some View {
    VStack(spacing: 8) {
      Image(systemName: icon).font(.title)
      Text(title).font(.headline)
    }.frame(width: 108, height: 108).contentShape(Rectangle())
  }
  private func chainContext(_ id: Int) -> some View {
    Resource(load: { try await API.fetch("posts/\(id)") }) { (post: Post) in
      HStack {
        AsyncImage(url: post.thumbnailUrl ?? post.imageUrl) { phase in
          switch phase {
          case .success(let image): image.resizable().scaledToFill()
          case .failure: Image(systemName: "photo").accessibilityLabel("Photo unavailable")
          default: PhotoPlaceholder()
          }
        }
        .frame(width: 48, height: 48).clipped().cornerRadius(8)
        VStack(alignment: .leading) {
          Text("Joining Photo Chain").font(.caption)
          Text(post.name).font(.headline)
        }
        Spacer()
      }.padding(12).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
  }
  @ViewBuilder private var details: some View {
    Text("Title (optional)").font(.headline)
    TextField("Give your discovery a name", text: $draft.title).textFieldStyle(.roundedBorder)
    Text("Post Type").font(.headline)
    HStack(spacing: 8) {
      ForEach(["persistent", "temporary", "challenge"], id: \.self) { type in
        Button {
          draft.type = type
        } label: {
          VStack(spacing: 6) {
            Image(
              systemName: type == "persistent" ? "mappin" : type == "temporary" ? "clock" : "trophy"
            )
            Text(type.capitalized).font(.caption)
          }.frame(maxWidth: .infinity).padding(.vertical, 12)
            .foregroundStyle(draft.type == type ? Color.white : .primary)
            .background(
              draft.type == type ? Color.teal : Color(.secondarySystemBackground),
              in: RoundedRectangle(cornerRadius: 10))
        }.buttonStyle(.plain)
      }
    }
    .onChange(of: draft.type) { _, _ in draft.challengeEnabled = false }
    switch draft.type {
    case "persistent":
      Button(draft.place == nil ? "Add location" : "Edit location") { locating = true }
      if !draft.address.isEmpty { Text(draft.address) }
    case "temporary":
      Picker("Expires in", selection: $draft.hours) {
        ForEach([1, 6, 24, 72, 168], id: \.self) { Text("\($0) hours").tag($0) }
      }
    default: EmptyView()
    }
    if draft.type != "challenge" {
      Toggle(
        "Challenge Mode",
        isOn: Binding(get: { draft.challengeEnabled == true }, set: { draft.challengeEnabled = $0 })
      )
    }
    if isChallenge {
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
      ForEach(draft.tags, id: \.self) { tag in
        Button("#\(tag)   ×") { draft.tags.removeAll { $0 == tag } }
      }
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
      Image(
        uiImage: drawing.image(
          from: CGRect(origin: .zero, size: InkStudio.size(for: photo)), scale: 2)
      )
      .resizable().scaledToFit()
    }.accessibilityLabel("Discovery preview")
  }
}
