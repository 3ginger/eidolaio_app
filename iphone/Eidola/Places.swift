import MapKit
import SwiftUI

extension Place {
  var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lng) }
  var query: [String: String] { ["lat": String(lat), "lng": String(lng)] }
}

@MainActor
final class Locator: NSObject, ObservableObject, CLLocationManagerDelegate {
  private let manager = CLLocationManager()
  @Published var place: Place?
  @Published var error: String?
  private var requested = false

  private let forExplore: Bool

  init(forExplore: Bool = false) {
    self.forExplore = forExplore
    super.init()
    manager.delegate = self
    manager.desiredAccuracy = forExplore ? kCLLocationAccuracyHundredMeters : kCLLocationAccuracyBest
  }
  func request() {
    requested = true
    error = nil
    switch manager.authorizationStatus {
    case .notDetermined: manager.requestWhenInUseAuthorization()
    case .authorizedAlways, .authorizedWhenInUse:
      if forExplore {
        if let cached = manager.location, cached.horizontalAccuracy >= 0,
          cached.horizontalAccuracy <= 1000, abs(cached.timestamp.timeIntervalSinceNow) < 300 {
          place = Place(lat: cached.coordinate.latitude, lng: cached.coordinate.longitude)
        } else {
          place = nil
        }
      }
      manager.requestLocation()
    default:
      requested = false
      place = nil
      error = "Location access is off. Enable it in iPhone Settings to use your position."
    }
  }
  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    if requested && manager.authorizationStatus != .notDetermined { request() }
  }
  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    guard let location = locations.last else { return }
    requested = false
    place = Place(lat: location.coordinate.latitude, lng: location.coordinate.longitude)
  }
  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    requested = false
    switch (error as? CLError)?.code {
    case .denied:
      self.error = "Location access is off. Enable it in iPhone Settings to use your position."
    case .locationUnknown:
      self.error = "Your iPhone couldn’t get a location fix. Try again in a moment."
    default:
      self.error = "Your location is unavailable. Try again."
    }
  }
}

struct LocationPicker: View {
  @Binding var place: Place?
  @Binding var address: String
  @StateObject private var locator = Locator()
  @State private var position: MapCameraPosition = .automatic
  @State private var followNextFix = false
  @State private var selected: Place?
  @State private var label = ""
  @State private var search = ""
  @State private var matches: [MKMapItem] = []
  @FocusState private var searching: Bool
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      VStack(spacing: 0) {
        HStack {
          Image(systemName: "magnifyingglass")
          TextField("Search for a place…", text: $search).focused($searching)
        }.padding(12).background(
          Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12)
        ).padding(10)
        if !matches.isEmpty {
          ScrollView {
            VStack(alignment: .leading) {
              ForEach(matches.prefix(5), id: \.self) { item in
                Button {
                  followNextFix = false
                  search = ""
                  searching = false
                  select(item.placemark.coordinate, name: item.placemark.title ?? item.name)
                } label: {
                  Label(item.placemark.title ?? item.name ?? "Place", systemImage: "mappin")
                    .frame(maxWidth: .infinity, alignment: .leading).padding(8)
                }
              }
            }
          }.frame(maxHeight: 180)
        }
        MapReader { proxy in
          Map(position: $position) {
            if let selected { Marker("Discovery", coordinate: selected.coordinate) }
          }.onTapGesture { point in
            if let coordinate = proxy.convert(point, from: .local) {
              searching = false
              followNextFix = false
              select(coordinate)
            }
          }
        }
        .overlay(alignment: .bottomTrailing) {
          Button {
            followNextFix = true
            locator.request()
          } label: {
            Image(systemName: "location.fill").padding(12).background(
              .regularMaterial, in: Circle())
          }.padding().accessibilityLabel("Use my location")
        }
        if let selected {
          HStack {
            Image(systemName: "mappin").foregroundStyle(.teal)
            VStack(alignment: .leading) {
              TextField("Place or address", text: $label)
              Text(String(format: "%.6f, %.6f", selected.lat, selected.lng)).font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
          }.padding()
        }
      }
      .navigationTitle("Select Location").navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") {
            place = selected
            address = label
            dismiss()
          }.disabled(selected == nil)
        }
      }
      .onAppear {
        if let place { select(place.coordinate, name: address) }
        else {
          followNextFix = true
          locator.request()
        }
      }
      .onReceive(locator.$place) { point in
        guard followNextFix, let point else { return }
        followNextFix = false
        select(point.coordinate)
      }
      .task(id: search) {
        matches = []
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard term.count >= 2 else { return }
        do {
          try await Task.sleep(for: .milliseconds(300))
          let request = MKLocalSearch.Request()
          request.naturalLanguageQuery = term
          if let region = position.region { request.region = region }
          let response = try await MKLocalSearch(request: request).start()
          try Task.checkCancellation()
          matches = response.mapItems
        } catch {}
      }
      .task(id: selected) {
        guard let selected, label.isEmpty else { return }
        let location = CLLocation(latitude: selected.lat, longitude: selected.lng)
        if let marks = try? await CLGeocoder().reverseGeocodeLocation(location),
          let first = marks.first, !Task.isCancelled, label.isEmpty
        {
          label = [first.name, first.locality].compactMap { $0 }.joined(separator: ", ")
        }
      }.errorAlert($locator.error)
    }
  }

  private func select(_ coordinate: CLLocationCoordinate2D, name: String? = nil) {
    label = name ?? ""
    selected = Place(lat: coordinate.latitude, lng: coordinate.longitude)
    position = .region(
      MKCoordinateRegion(center: coordinate, latitudinalMeters: 800, longitudinalMeters: 800))
  }
}

struct ExploreScreen: View {
  var isActive = true
  @Environment(\.scenePhase) private var phase
  @StateObject private var locator = Locator(forExplore: true)
  @State private var posts: [Post] = []
  @State private var loading = false
  @State private var feedError: String?
  @State private var retry = 0
  @State private var browseWithoutLocation = false
  @State private var hasCenter = false
  @State private var recenterRequested = true
  @State private var list = false
  @State private var loadedGrid = Set<Int>()
  @State private var loadedPreview: Int?
  @State private var chosen: Int?
  @State private var visibleRegion: MKCoordinateRegion?
  @State private var position: MapCameraPosition = .automatic

  var body: some View {
    Group {
      if !hasCenter && !browseWithoutLocation {
        if let error = locator.error {
          ContentUnavailableView {
            Label("Location unavailable", systemImage: "location.slash")
          } description: {
            Text(error)
          } actions: {
            Button("Try again") { locate() }
            Button("Browse all discoveries") { browseWithoutLocation = true }
          }
        } else {
          ProgressView("Finding your location…")
        }
      } else if list && posts.isEmpty {
        if loading { ProgressView() }
        else if feedError == nil {
          ContentUnavailableView("No discoveries nearby", systemImage: "mappin")
        }
      } else if list {
        ScrollView {
          LazyVGrid(columns: [.init(.flexible()), .init(.flexible())], spacing: 3) {
            ForEach(posts) { post in
              NavigationLink {
                PostScreen(id: post.id)
              } label: {
                Color.clear.aspectRatio(1, contentMode: .fit).overlay {
                  thumbnail(post) { loadedGrid.insert(post.id) }
                }.overlay(alignment: .topTrailing) { count(post) }.contentShape(Rectangle())
              }.buttonStyle(.plain)
                .accessibilityLabel(post.title ?? post.address ?? "Discovery by @" + (post.author ?? "unknown"))
                .accessibilityIdentifier("eidola.grid.\(post.id)")
                .accessibilityValue(loadedGrid.contains(post.id) ? "Photo loaded" : "Photo loading")
            }
          }.padding(3)
        }
      } else {
        MapReader { proxy in
          Map(position: $position) { UserAnnotation() }
            .onMapCameraChange(frequency: .continuous) { visibleRegion = $0.region }
            .overlay {
              GeometryReader { geometry in
                if visibleRegion != nil {
                  ForEach(posts) { post in
                    if let place = post.location,
                      let point = proxy.convert(place.coordinate, to: .local),
                      CGRect(origin: .zero, size: geometry.size).insetBy(dx: -24, dy: -48).contains(
                        point)
                    {
                      Button {
                        chosen = post.id
                      } label: {
                        thumbnail(post).frame(width: 48, height: 48).clipShape(Circle())
                          .overlay(Circle().strokeBorder(.white, lineWidth: 4))
                          .shadow(radius: 3).overlay(alignment: .topTrailing) { count(post) }
                          .contentShape(Circle())
                      }.buttonStyle(.plain)
                        .accessibilityLabel(
                          "Discovery by @\(post.author ?? "unknown"): \(post.name)"
                        )
                        .accessibilityIdentifier("eidola.marker.\(post.id)")
                        .position(x: point.x, y: point.y - 24)
                    }
                  }
                }
              }
            }
        }.overlay(alignment: .topTrailing) {
          Button { locate() } label: {
            Image(systemName: "location.fill").frame(width: 44, height: 44)
              .background(.regularMaterial, in: Circle())
          }.padding(10).accessibilityLabel("Center on my location")
            .accessibilityIdentifier("explore.recenter")
            .accessibilityValue(viewportDescription)
        }.overlay(alignment: .bottom) {
          if let post = posts.first(where: { $0.id == chosen }) {
            HStack(alignment: .top) {
              NavigationLink {
                PostScreen(id: post.id)
              } label: {
                HStack {
                  thumbnail(post) { loadedPreview = post.id }.frame(width: 64, height: 64).clipped()
                    .cornerRadius(8)
                  VStack(alignment: .leading, spacing: 4) {
                    Text(post.title ?? post.address ?? "View discovery").font(.system(.headline, weight: .bold))
                    Text("by @" + (post.author ?? "")).font(.subheadline)
                    if let address = post.address { Text(address).font(.caption) }
                  }.foregroundStyle(.primary)
                  Spacer()
                }
              }.buttonStyle(.plain).accessibilityIdentifier("eidola.openDiscovery")
                .accessibilityValue(loadedPreview == post.id ? "Photo loaded" : "Photo loading")
              Button {
                chosen = nil
              } label: {
                Image(systemName: "xmark.circle.fill")
              }
              .accessibilityLabel("Close preview")
            }.padding(12).background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 10))
              .padding(8)
          }
        }
      }
    }
    .overlay(alignment: .topLeading) {
      if let feedError {
        Button { retry += 1 } label: { Label("Retry loading photos", systemImage: "arrow.clockwise") }
          .padding(8).background(.regularMaterial, in: Capsule()).padding(8)
          .accessibilityHint(feedError)
      }
    }
    .navigationTitle("Explore").navigationBarTitleDisplayMode(.inline)
      .safeAreaInset(edge: .top, spacing: 0) {
        SectionTabs(titles: ["Map", "Photos"], values: [false, true], selection: $list).padding(.horizontal, 16)
          .background(Color(.systemBackground))
      }
      .task(id: isActive && phase == .active) {
        if isActive && phase == .active { locate() }
      }
      .onReceive(locator.$place) { place in
        guard let place else { hasCenter = false; return }
        guard recenterRequested || !position.positionedByUser else { return }
        position = .region(MKCoordinateRegion(center: place.coordinate,
          latitudinalMeters: 2200, longitudinalMeters: 2200))
        hasCenter = true
        recenterRequested = false
        browseWithoutLocation = false
      }
      .task(id: feedKey) {
        guard let feedKey else { return }
        loading = true
        feedError = nil
        do {
          let nearby: [Post] = try await API.fetch("feed/map", locator.place?.query ?? [:])
          try Task.checkCancellation()
          posts = nearby
        } catch {
          guard !Task.isCancelled else { return }
          feedError = error.localizedDescription
        }
        if !Task.isCancelled && feedKey == self.feedKey { loading = false }
      }
  }

  private func locate() {
    recenterRequested = true
    chosen = nil
    locator.request()
  }

  private var feedKey: String? {
    if let place = locator.place { return "\(place.lat),\(place.lng):\(retry)" }
    return browseWithoutLocation ? "all:\(retry)" : nil
  }

  private var viewportDescription: String {
    guard let region = visibleRegion else { return "" }
    let width = region.span.longitudeDelta * 111.32 * cos(region.center.latitude * .pi / 180)
    return String(format: "Center %.4f, %.4f; width %.2f km", locale: Locale(identifier: "en_US_POSIX"),
                  region.center.latitude, region.center.longitude, width)
  }

  private func thumbnail(_ post: Post, loaded: @escaping () -> Void = {}) -> some View {
    GeometryReader { size in
      AsyncImage(url: post.thumbnailUrl ?? post.imageUrl) { phase in
        switch phase {
        case .success(let image): image.resizable().scaledToFill().onAppear(perform: loaded)
        case .failure:
          Image(systemName: "photo.badge.exclamationmark").accessibilityLabel("Photo unavailable")
        default: PhotoPlaceholder()
        }
      }
      .frame(width: size.size.width, height: size.size.height)
      .blur(radius: post.isNsfw == true ? 12 : 0).clipped()
    }
  }
  @ViewBuilder private func count(_ post: Post) -> some View {
    if let visits = post.checkinsCount, visits > 0 {
      Text("\(visits)").font(.caption2.bold()).foregroundStyle(.white)
        .padding(4).background(Color(white: 0.18), in: Capsule())
    }
  }
}

struct ChainPreview: View {
  let id: Int
  var body: some View {
    Resource(load: { try await API.fetch("chain/\(id)") }) { (chain: Chain) in
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          if chain.entries.isEmpty { Text("No one has joined this chain yet.") }
          ForEach(chain.entries) { entry in
            NavigationLink { ScrollView { ChainEntryCard(entry: entry).padding() }.navigationTitle("Chain entry") } label: { VisitRow(entry: entry) }
          }
          NavigationLink { ChainScreen(id: id) } label: { Text("View photo chain") }.buttonStyle(SolidAction())
        }.padding()
      }
    }.navigationTitle("Photo chain").navigationBarTitleDisplayMode(.inline)
  }
}

private struct VisitRow: View {
  let entry: Entry
  var body: some View {
    HStack {
      Image(systemName: "link").frame(width: 32)
      VStack(alignment: .leading) {
        Text("Visit #\(entry.position)").font(.custom("DMSans-Bold", size: 14, relativeTo: .subheadline))
        Text("@\(entry.user.username)").font(.caption).foregroundStyle(.secondary)
      }
      Spacer()
      AsyncImage(url: entry.photoUrl) { image in image.resizable().scaledToFill() } placeholder: { PhotoPlaceholder() }
        .frame(width: 48, height: 48).clipped().cornerRadius(5)
    }.frame(minHeight: 54).contentShape(Rectangle())
  }
}

struct ChainScreen: View {
  let id: Int
  @StateObject private var locator = Locator()
  @State private var compose = false
  @State private var revision = 0
  var body: some View {
    List {
      Resource(load: { try await API.fetch("posts/\(id)") }) { (post: Post) in
        VStack(alignment: .leading, spacing: 8) {
          Photo(url: post.imageUrl, sensitive: post.isNsfw == true)
          NavigationLink(post.title ?? post.address ?? "Original discovery") { PostScreen(id: post.id) }
            .font(.headline)
        }
      }
      Resource(key: "\(revision)", load: { try await API.fetch("chain/\(id)") }) { (chain: Chain) in
        if chain.entries.isEmpty {
          ContentUnavailableView(
            "No one has joined this chain yet", systemImage: "mappin",
            description: Text("Be the first to visit this spot!"))
        }
        ForEach(chain.entries) { entry in
          NavigationLink { ScrollView { ChainEntryCard(entry: entry).padding() }.navigationTitle("Chain entry") }
          label: { VisitRow(entry: entry) }
        }
      }
      Resource(
        key: "\(revision)-\(String(describing: locator.place))",
        load: {
          try await API.fetch("chain/\(id)/can-join", locator.place?.query ?? [:])
        }
      ) { (eligibility: Eligibility) in
        if eligibility.reason == "not_persistent" {
          Text("This discovery does not have a photo chain.")
        } else if locator.place == nil && eligibility.reason != "already_joined" {
          Button("Check location to join") { locator.request() }
          if let error = locator.error { Text(error).font(.footnote) }
        } else if eligibility.canJoin {
          Button("Join this chain") { compose = true }
        } else {
          Text(
            eligibility.reason == "too_far"
              ? "Come within 100 m to join." : "You have already joined this chain.")
        }
        if let distance = eligibility.distance { Text("\(Int(distance)) m away") }
      }
    }.listStyle(.plain).navigationTitle("Photo chain").navigationBarTitleDisplayMode(.inline)
      .fullScreenCover(isPresented: $compose) {
        NavigationStack {
          Composer(chainID: id, checkIn: locator.place) { _ in
            compose = false
            revision += 1
          }
        }
      }
  }
}

private struct ChainEntryCard: View {
  let entry: Entry
  @State private var annotated = false

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        NavigationLink {
          ProfileScreen(username: entry.user.username)
        } label: {
          VStack(alignment: .leading) {
            Text("@" + entry.user.username).font(.headline)
            if let date = entry.createdAt {
              Text(displayDate(date)).font(.caption).foregroundStyle(.secondary)
            }
          }
        }
        Spacer()
        Text("#\(entry.position)").font(.custom("DMSans-Bold", size: 14, relativeTo: .subheadline)).padding(6).background(
          .thinMaterial, in: Capsule())
      }
      Photo(url: entry.photoUrl, drawing: entry.userDrawing, showsDrawing: annotated)
        .overlay(alignment: .bottomTrailing) {
          if entry.userDrawing?.dataUrl != nil {
            Button {
              annotated.toggle()
            } label: {
              Image(systemName: annotated ? "photo" : "pencil.tip").padding(10).background(
                .regularMaterial, in: Circle())
            }.accessibilityLabel(annotated ? "Show original" : "Show drawing").padding(8)
          }
        }
      if let caption = entry.caption { Text(caption) }
    }.buttonStyle(.borderless)
  }
}
