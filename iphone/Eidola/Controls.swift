import SwiftUI

struct TaskButton: View {
  let title: String
  var icon: String?
  var role: ButtonRole?
  let action: () async throws -> Void
  @State private var busy = false
  @State private var failure: String?

  var body: some View {
    Button(role: role) {
      guard !busy else { return }
      busy = true
      Task {
        defer { busy = false }
        do { try await action() } catch { failure = error.localizedDescription }
      }
    } label: {
      Group {
        if let icon { Label(title, systemImage: icon) } else { Text(title) }
      }.opacity(busy ? 0 : 1).overlay { if busy { ProgressView().accessibilityHidden(true) } }
    }
    .disabled(busy)
    .errorAlert($failure)
  }
}

extension View {
  func errorAlert(_ message: Binding<String?>) -> some View {
    alert(
      "Eidola",
      isPresented: Binding(
        get: { message.wrappedValue != nil },
        set: {
          if !$0 { message.wrappedValue = nil }
        })
    ) {
      Button("OK") { message.wrappedValue = nil }
    } message: {
      Text(message.wrappedValue ?? "")
    }
  }
}

struct Resource<Value, Content: View>: View {
  var key = ""
  var unavailableTitle = "Unavailable"
  let load: () async throws -> Value
  @ViewBuilder let content: (Value) -> Content
  @State private var value: Value?
  @State private var error: String?
  @State private var missing = false
  @State private var retry = 0

  var body: some View {
    Group {
      if let value {
        content(value)
      } else if let error {
        ContentUnavailableView {
          Label(missing ? unavailableTitle : "Couldn’t load", systemImage: missing ? "rectangle.slash" : "wifi.exclamationmark")
        } description: {
          Text(error)
        } actions: {
          if !missing { Button("Try again") { retry += 1 } }
        }
      } else {
        ProgressView()
      }
    }.task(id: "\(key)-\(retry)") {
      error = nil
      do {
        let response = try await load()
        try Task.checkCancellation()
        value = response
      } catch  where !Task.isCancelled {
        missing = (error as? ServiceError)?.status == 404
        self.error = error.localizedDescription
        value = nil
      } catch {}
    }
  }
}

struct PagedRows<Item: Decodable & Identifiable, Row: View>: View where Item.ID == Int {
  let path: String
  var query: [String: String] = [:]
  var refreshID = 0
  var gridColumns: Int?
  var emptyTitle = "No discoveries yet"
  var emptyButton = ""
  var onEmpty: (() -> Void)?
  var accepts: (Item) -> Bool = { _ in true }
  @ViewBuilder let row: (Item) -> Row
  @State private var items: [Item] = []
  @State private var page = 0
  @State private var more = false
  @State private var loaded = false
  @State private var busy = false
  @State private var error: String?
  @State private var requestID = UUID()

  func fetch(reset: Bool) async {
    if !reset && busy { return }
    let id = UUID()
    requestID = id
    busy = true
    error = nil
    defer { if requestID == id { busy = false } }
    let next = reset ? 1 : page + 1
    do {
      var params = query
      params["page"] = String(next)
      let result: Page<Item> = try await API.fetch(path, params)
      guard requestID == id, !Task.isCancelled else { return }
      let previous = reset ? [] : items
      var ids = Set(previous.map(\.id))
      items = previous + result.items.filter { ids.insert($0.id).inserted }
      page = next
      more = result.hasMore
      loaded = true
    } catch  where requestID == id && !Task.isCancelled {
      self.error = error.localizedDescription
    } catch {}
  }

  var body: some View {
    Section {
      if let gridColumns {
        LazyVGrid(
          columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: gridColumns),
          spacing: 2
        ) {
          ForEach(items.filter(accepts)) { item in row(item) }
        }
      } else {
        ForEach(items.filter(accepts)) { item in row(item) }
      }
      if busy || (!loaded && error == nil) {
        ProgressView()
      } else if let error {
        Text(error)
        Button("Try again") { Task { await fetch(reset: page == 0) } }
      } else {
        if items.filter(accepts).isEmpty {
          ContentUnavailableView {
            Label(emptyTitle, systemImage: "rectangle.stack")
          } actions: { if let onEmpty { Button(emptyButton, action: onEmpty) } }
        }
        if more { Button("Load more") { Task { await fetch(reset: false) } } }
      }
    }
    .task(id: "\(path)-\(query.sorted { $0.key < $1.key })-\(refreshID)") {
      await fetch(reset: true)
    }
  }
}

// The slot takes its size from the card width. Loading, errors, drawings and
// the remote image only paint inside it, including for older non-square photos.
struct Photo: View {
  let url: URL
  var drawing: Drawing?
  var sensitive = false
  var showsDrawing: Bool?
  @State private var reveal = false
  @State private var requestVersion = 0

  var body: some View {
    Color(.secondarySystemBackground).aspectRatio(1, contentMode: .fit)
      .overlay {
        if sensitive && !reveal {
          Button { reveal = true } label: {
            Label("Show sensitive photo", systemImage: "eye.slash")
              .frame(maxWidth: .infinity, maxHeight: .infinity)
          }
        } else if let showsDrawing {
          // The original stays mounted while the second image loads and between toggles.
          remotePhoto(url).overlay {
            if let source = drawing?.dataUrl {
              DrawingOverlay(source: source, visible: showsDrawing).id(source)
            }
          }
        } else if let bytes = drawing?.imageBytes, let image = UIImage(data: bytes) {
          fitted(Image(uiImage: image))
        } else {
          remotePhoto(drawing?.dataUrl.flatMap { $0.hasPrefix("https://") ? URL(string: $0) : nil } ?? url)
        }
      }
      .clipped()
  }

  private func fitted(_ image: Image) -> some View {
    image.resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("Discovery photo").accessibilityIdentifier("discovery.photo.loaded.\(url.lastPathComponent)")
  }

  #if targetEnvironment(simulator)
  @State private var releasedURL: URL?
  #endif

  @ViewBuilder private func remotePhoto(_ url: URL) -> some View {
    #if targetEnvironment(simulator)
    if ProcessInfo.processInfo.environment["EIDOLA_TEST_SLOW_PHOTOS"] == "1" {
      imageRequest(releasedURL == url ? url : nil).task(id: url) {
        do {
          try await Task.sleep(for: .seconds(8))
          releasedURL = url
        } catch {}
      }
    } else {
      imageRequest(url)
    }
    #else
    imageRequest(url)
    #endif
  }

  private func imageRequest(_ url: URL?) -> some View {
    AsyncImage(url: url) { phase in
      switch phase {
      case .success(let image): fitted(image)
      case .failure: VStack { Label("Photo unavailable", systemImage: "photo"); Button("Retry") { requestVersion += 1 } }
      default: PhotoPlaceholder().accessibilityIdentifier("discovery.photo.loading.\(self.url.lastPathComponent)")
      }
    }.id(requestVersion)
  }
}

private struct DrawingOverlay: View {
  let source: String
  let visible: Bool
  @State private var image: UIImage?
  @State private var attempt = 0
  @State private var failed = false

  var body: some View {
    ZStack {
      if let image {
        Image(uiImage: image).resizable().scaledToFit()
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .accessibilityLabel("Discovery drawing").accessibilityIdentifier("discovery.drawing.loaded")
      } else if failed {
        Button("Retry drawing") { attempt += 1 }
          .buttonStyle(.borderedProminent)
      } else if visible {
        ProgressView().tint(.white).padding(8).background(.black.opacity(0.6), in: Circle())
          .accessibilityLabel("Loading drawing")
      }
    }
    .opacity(visible ? 1 : 0)
    .allowsHitTesting(visible && failed)
    .accessibilityHidden(!visible)
    .onChange(of: visible, initial: true) { _, showing in
      if showing && attempt == 0 { attempt = 1 }
    }
    .task(id: attempt) {
      guard attempt > 0 else { return }
      failed = false
      do {
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["EIDOLA_TEST_SLOW_PHOTOS"] == "1" {
          try await Task.sleep(for: .seconds(8))
        }
        #endif
        let data: Data
        if source.hasPrefix("data:image/"), let bytes = Drawing(dataUrl: source).imageBytes {
          data = bytes
        } else if let url = URL(string: source), url.scheme == "https" {
          let (bytes, response) = try await URLSession.shared.data(from: url)
          guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
          }
          data = bytes
        } else { throw URLError(.unsupportedURL) }
        guard let decoded = UIImage(data: data) else { throw URLError(.cannotDecodeContentData) }
        let prepared = await decoded.byPreparingForDisplay() ?? decoded
        try Task.checkCancellation()
        image = prepared
      } catch {
        if !Task.isCancelled { failed = true }
      }
    }
  }
}

struct PhotoPlaceholder: View {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    let base = colorScheme == .dark ? Color(white: 0.17) : Color(white: 0.86)
    Rectangle().fill(base).overlay {
      let glow = LinearGradient(colors: [.white.opacity(0.28), .clear], startPoint: .topLeading, endPoint: .bottomTrailing)
      if reduceMotion { glow }
      else {
        glow.phaseAnimator([false, true]) { gradient, bright in
          gradient.opacity(bright ? 1 : 0.25)
        } animation: { _ in .easeInOut(duration: 1.5) }
      }
    }
    .accessibilityElement(children: .ignore).accessibilityLabel("Loading photo")
  }
}

struct DiscoveryThumbnail: View {
  let post: Post
  var ratio: CGFloat = 1
  var onLoad: () -> Void = {}
  var body: some View {
    Color.clear.aspectRatio(ratio, contentMode: .fit).overlay {
      GeometryReader { frame in
        AsyncImage(url: post.thumbnailUrl ?? post.imageUrl) { phase in
          switch phase {
          case .success(let image): image.resizable().scaledToFill().onAppear(perform: onLoad)
          case .failure: Image(systemName: "photo").accessibilityLabel("Photo unavailable")
          default: PhotoPlaceholder()
          }
        }
        .frame(width: frame.size.width, height: frame.size.height)
        .blur(radius: post.isNsfw == true ? 12 : 0).clipped()
      }
    }.clipped()
  }
}

struct SolidAction: ButtonStyle {
  @Environment(\.isEnabled) private var enabled
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.font(.custom("DMSans-Bold", size: 14, relativeTo: .subheadline)).frame(maxWidth: .infinity, minHeight: 46)
      .foregroundStyle(Color(.systemBackground))
      .background(Color.primary, in: RoundedRectangle(cornerRadius: 9))
      .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
  }
}

struct ActionLine: View {
  let title: String
  var detail: String?
  let icon: String
  var body: some View {
    HStack(spacing: 12) {
      Image(systemName: icon).frame(width: 34, height: 34)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
      VStack(alignment: .leading, spacing: 3) {
        Text(title).font(.custom("DMSans-Bold", size: 14, relativeTo: .subheadline))
        if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
      }
      Spacer()
      Image(systemName: "arrow.up.right").font(.caption)
    }.frame(minHeight: 48).contentShape(Rectangle())
  }
}

struct SectionTabs<Value: Hashable>: View {
  let titles: [String]
  let values: [Value]
  @Binding var selection: Value
  var body: some View {
    HStack(spacing: 18) {
      ForEach(values.indices, id: \.self) { index in
        let value = values[index]
        let title = titles[index]
        Button { selection = value } label: {
          Text(title).font(.subheadline.weight(selection == value ? .bold : .regular))
            .foregroundStyle(selection == value ? Color.primary : .secondary)
            .frame(minHeight: 44)
            .overlay(alignment: .bottom) { if selection == value { Rectangle().fill(.primary).frame(height: 2) } }
        }.buttonStyle(.plain).accessibilityAddTraits(selection == value ? .isSelected : [])
      }
      Spacer(minLength: 0)
    }.overlay(alignment: .bottom) { Divider() }
  }
}
