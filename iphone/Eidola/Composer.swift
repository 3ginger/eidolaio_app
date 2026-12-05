import AVFoundation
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
  var difficulty = "easy"
  var place: Place?
  var address = ""
  var image: Data?
  var original: Data?
  var placement: CropPlacement?
  var strokes: Data?
}

struct Composer: View {
  var chainID: Int? = nil
  var checkIn: Place? = nil
  var startsAsChallenge = false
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
  @State private var openingLibrary = false
  @State private var libraryAfterCamera = false
  private enum Step { case upload, position, draw, details }
  @State private var step: Step = .upload
  @State private var locating = false
  @State private var savedDraft = false
  @State private var pickingTags = false
  private enum Choice: String, Identifiable { case duration, difficulty; var id: Self { self } }
  @State private var choice: Choice?
  @State private var publishingError: ServiceError?
  @State private var cameraUnavailable = false
  @State private var leaving = false
  @State private var error: String?
  @State private var uploaded: URL?
  @State private var submitting = false
  @State private var availableTags = [Tag]()
  @State private var customTag = ""

  private func requestCamera() async {
    guard UIImagePickerController.isSourceTypeAvailable(.camera) else { cameraUnavailable = true; return }
    let granted: Bool
    switch AVCaptureDevice.authorizationStatus(for: .video) {
    case .authorized: granted = true
    case .notDetermined: granted = await AVCaptureDevice.requestAccess(for: .video)
    default: granted = false
    }
    if granted { camera = true } else { cameraUnavailable = true }
  }
  private func attemptPublish() async {
    do { try await publish() }
    catch let issue as ServiceError { publishingError = issue }
    catch { publishingError = ServiceError(message: error.localizedDescription) }
  }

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
    source = saved.original.flatMap { UIImage(data: $0) } ?? photo
    placement = saved.placement ?? CropPlacement()
    appliedPlacement = placement
    if photo == nil && source != nil { step = .position }
    if let ink = saved.strokes { drawing = (try? PKDrawing(data: ink)) ?? PKDrawing() }
  }
  func save() throws {
    draft.original = source?.jpegData(compressionQuality: 0.9)
    draft.placement = placement
    draft.image = (source.flatMap { appliedPlacement != placement ? placement.render($0) : photo })?.jpegData(compressionQuality: 0.9)
    draft.strokes = appliedPlacement == placement ? drawing.dataRepresentation() : nil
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
  private var invalidAnswer: Bool {
    chainID == nil && isChallenge && (draft.challenge == "draw" ? drawing.strokes.isEmpty : draft.caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
  }
  private var editingPhoto: Bool { step == .draw || step == .position }
  private var title: String {
    switch step {
    case .upload: return chainID == nil ? "New discovery" : "Join chain"
    case .position: return "Position your image"
    case .draw: return "Draw what you see"
    case .details: return chainID == nil ? "Post Details" : "Join Chain"
    }
  }

  var body: some View {
    Group {
      switch step {
      case .upload:
        ScrollView {
          VStack(alignment: .leading, spacing: 16) {
            if let chainID { chainContext(chainID) }
            else {
              Color(white: 0.12).aspectRatio(1.14, contentMode: .fit)
                .overlay { Image("CreateStudy").resizable().scaledToFill() }
                .clipShape(RoundedRectangle(cornerRadius: 6)).accessibilityHidden(true)
            }
            Text(chainID == nil ? "What did you spot?" : "Revisit this spot").font(.custom("DMSans-Bold", size: 23, relativeTo: .title2))
            Text(chainID == nil ? "Start with the photo. You can draw your interpretation next." : "Add your view of this spot to the chain.").font(.subheadline)
            if savedDraft { Button { restore() } label: { ActionLine(title: "Continue editing", detail: "Saved draft", icon: "square.and.pencil") } }
          }.padding(18)
        }.safeAreaInset(edge: .bottom) {
          VStack(spacing: 8) {
            Button {
              Task { await requestCamera() }
            } label: { Label("Take a photo", systemImage: "camera") }
              .buttonStyle(SolidAction()).accessibilityLabel("Camera")
            PhotosPicker(selection: $selection, matching: .images) {
              Label("Choose from Photos", systemImage: "photo.on.rectangle").font(.custom("DMSans-Bold", size: 14, relativeTo: .subheadline))
                .frame(maxWidth: .infinity, minHeight: 46)
                .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(.secondary.opacity(0.4)) }
            }.accessibilityLabel("Gallery")
          }.padding(18)
        }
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
              Button { step = .draw } label: {
                HStack {
                  PhotoPreview(photo: photo, drawing: drawing).frame(width: 52, height: 52).clipShape(RoundedRectangle(cornerRadius: 5))
                  Text("Edit drawing").font(.custom("DMSans-Bold", size: 14, relativeTo: .subheadline))
                }
              }
            }
            Text("What do you see?").font(.headline)
            TextField("I see a face in this cloud…", text: $draft.caption, axis: .vertical)
              .accessibilityIdentifier("composer.caption")
              .lineLimit(3...5).padding(10).background(
                Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
            if chainID == nil { details }
            Button("Close draft") { leaving = true }.font(.subheadline).frame(minHeight: 44)
            if invalidAnswer { Text(draft.challenge == "draw" ? "Add a tracing to share this challenge." : "Add your interpretation to share this challenge.").font(.footnote) }
          }.padding()
        }
      }
    }
    .disabled(submitting)
    .overlay {
      if submitting {
        VStack(spacing: 12) { ProgressView(); Text("Checking your discovery").font(.headline) }
          .padding(22).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
      }
    }
    .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
    .toolbarColorScheme(editingPhoto ? .dark : nil, for: .navigationBar)
    .toolbarBackground(editingPhoto ? Color(white: 0.085) : Color(.systemBackground), for: .navigationBar)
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
          TaskButton(title: chainID == nil ? "Share" : "Join") { await attemptPublish() }
            .disabled(invalidAnswer)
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
    .sheet(isPresented: $cameraUnavailable, onDismiss: {
      if libraryAfterCamera { libraryAfterCamera = false; openingLibrary = true }
    }) {
      VStack(spacing: 16) {
        Label("Camera unavailable", systemImage: "camera.fill").font(.headline)
        Text("Choose a photo from your library or enable camera access in Settings.").font(.subheadline)
        Button("Choose from Photos") { libraryAfterCamera = true; cameraUnavailable = false }.buttonStyle(SolidAction())
      }.padding().presentationDetents([.medium])
    }
    .photosPicker(isPresented: $openingLibrary, selection: $selection, matching: .images)
    .sheet(isPresented: Binding(get: { publishingError != nil }, set: { if !$0 { publishingError = nil } })) {
      NavigationStack {
        VStack(alignment: .leading, spacing: 16) {
          Text(publishingError?.status == 422 ? "Upload rejected" : "Couldn’t publish").font(.headline)
          Text(publishingError?.message ?? "").font(.subheadline)
          NavigationLink("View upload status") { UploadStatusScreen() }
          if publishingError?.status != 422 {
            Button("Try again") { publishingError = nil; Task { await attemptPublish() } }.buttonStyle(SolidAction())
          }
          Button("Back to draft") { publishingError = nil }
        }.padding().navigationTitle("Upload status").navigationBarTitleDisplayMode(.inline)
      }.presentationDetents([.medium, .large])
    }
    .fullScreenCover(isPresented: $camera) {
      CameraPicker { pick($0) }
        .ignoresSafeArea()
        .background(Color.black.ignoresSafeArea())
        .statusBarHidden()
    }
    .sheet(item: $choice) { option in
      NavigationStack {
        List {
          if option == .duration {
            ForEach([1, 6, 24, 72, 168], id: \.self) { hours in
              choiceRow(durationLabel(hours), selected: draft.hours == hours) { draft.hours = hours }
            }
          } else {
            ForEach(["easy", "medium", "hard"], id: \.self) { difficulty in
              choiceRow(difficulty.capitalized, selected: draft.difficulty == difficulty) { draft.difficulty = difficulty }
            }
          }
        }.listStyle(.plain).navigationTitle(option == .duration ? "Expires in" : "Difficulty").navigationBarTitleDisplayMode(.inline)
      }.presentationDetents([.medium]).presentationDragIndicator(.visible)
    }
    .sheet(isPresented: $locating) { LocationPicker(place: $draft.place, address: $draft.address) }
    .task {
      if startsAsChallenge { draft.type = "challenge" }
      savedDraft = FileManager.default.fileExists(atPath: draftURL.path)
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

  private func durationLabel(_ hours: Int) -> String {
    switch hours {
    case 1: return "1 hour"
    case 72: return "3 days"
    case 168: return "1 week"
    default: return "\(hours) hours"
    }
  }
  private func choiceRow(_ title: String, selected: Bool, apply: @escaping () -> Void) -> some View {
    Button { apply(); choice = nil } label: { HStack { Text(title); Spacer(); Image(systemName: selected ? "checkmark.circle.fill" : "circle") } }
      .accessibilityAddTraits(selected ? .isSelected : [])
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
    Text("Discovery type").font(.headline)
    DraftOptions(
      options: [("persistent", "Persistent"), ("temporary", "Temporary"), ("challenge", "Challenge")],
      selection: Binding(get: { draft.type }, set: { type in
        if draft.type != type { draft.type = type; draft.challengeEnabled = false }
      })
    )
    switch draft.type {
    case "persistent":
      Button(draft.place == nil ? "Add location" : "Edit location") { locating = true }
      if !draft.address.isEmpty { Text(draft.address) }
    case "temporary":
      Button { choice = .duration } label: { LabeledContent("Expires in", value: durationLabel(draft.hours)).frame(minHeight: 44) }
    default: EmptyView()
    }
    if draft.type != "challenge" {
      Toggle(
        "Challenge Mode",
        isOn: Binding(get: { draft.challengeEnabled == true }, set: { draft.challengeEnabled = $0 })
      )
    }
    if isChallenge {
      Text("Answer with").font(.headline)
      DraftOptions(options: [("draw", "Drawing"), ("text", "Text")], selection: $draft.challenge)
      Button { choice = .difficulty } label: { LabeledContent("Difficulty", value: draft.difficulty.capitalized).frame(minHeight: 44) }
    }
    Button { pickingTags = true } label: {
      ActionLine(title: "Tags", detail: draft.tags.map { "#" + $0 }.joined(separator: "  "), icon: "number")
    }.sheet(isPresented: $pickingTags) {
      NavigationStack {
        List {
          HStack {
            TextField("New tag", text: $customTag)
            Button("Add") { addTag(customTag); customTag = "" }
          }
          ForEach(Array(Set(availableTags.map(\.name) + draft.tags)).sorted(), id: \.self) { tag in
            Button {
              if draft.tags.contains(tag) { draft.tags.removeAll { $0 == tag } } else { addTag(tag) }
            } label: { HStack { Text("#" + tag); Spacer(); if draft.tags.contains(tag) { Image(systemName: "checkmark") } } }
          }
        }.listStyle(.plain).navigationTitle("Tags")
          .toolbar { Button("Done") { pickingTags = false } }
      }
    }
    Toggle("Sensitive content", isOn: $draft.sensitive)
  }
  private func addTag(_ input: String) {
    let tag = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if !tag.isEmpty && !draft.tags.contains(tag) { draft.tags.append(tag) }
  }
}

private struct DraftOptions: View {
  let options: [(String, String)]
  @Binding var selection: String

  var body: some View {
    HStack(spacing: 6) {
      ForEach(options.indices, id: \.self) { index in
        let (value, title) = options[index]
        let selected = value == selection
        Button { selection = value } label: {
          Text(title).font(.subheadline.weight(selected ? .bold : .regular))
            .frame(maxWidth: .infinity, minHeight: 34)
            .foregroundStyle(selected ? Color(.systemBackground) : Color.primary)
            .background(selected ? Color.primary : Color.clear, in: RoundedRectangle(cornerRadius: 6))
            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Color.secondary.opacity(0.3)) }
            .frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
      }
    }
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
