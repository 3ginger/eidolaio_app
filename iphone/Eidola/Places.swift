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

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
    }
    func request() {
        requested = true
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse: manager.requestLocation()
        default: error = "Location access is off. Enable it in iPhone Settings to use your position."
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
        self.error = error.localizedDescription
    }
}

struct LocationPicker: View {
    @Binding var place: Place?
    @Binding var address: String
    @StateObject private var locator = Locator()
    @State private var position: MapCameraPosition = .automatic
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack {
                MapReader { proxy in
                    Map(position: $position) {
                        if let place { Marker("Discovery", coordinate: place.coordinate) }
                    }.onTapGesture { point in
                        if let c = proxy.convert(point, from: .local) {
                            place = Place(lat: c.latitude, lng: c.longitude)
                        }
                    }
                }
                TextField("Place or address", text: $address).textFieldStyle(.roundedBorder).padding(.horizontal)
                Button("Use my location") { locator.request() }
                if place != nil {
                    Button("Remove location", role: .destructive) {
                        place = nil
                        address = ""
                        dismiss()
                    }
                }
            }
            .navigationTitle("Choose a spot").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .onChange(of: locator.place) { _, point in if let point { place = point } }
            .onChange(of: place, initial: true) { _, point in
                if let point {
                    position = .region(
                        MKCoordinateRegion(center: point.coordinate, latitudinalMeters: 800, longitudinalMeters: 800))
                }
            }.errorAlert($locator.error)
        }
    }
}

struct ExploreScreen: View {
    @StateObject private var locator = Locator()
    @State private var list = false
    @State private var chosen: Int?
    @State private var position: MapCameraPosition = .region(MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 51.505, longitude: -0.09),
        span: MKCoordinateSpan(latitudeDelta: 30, longitudeDelta: 30)))

    var body: some View {
        Resource(key: "\(locator.place?.lat ?? 0)-\(locator.place?.lng ?? 0)") {
            try await API.fetch("feed/map", locator.place?.query ?? [:])
        } content: { (posts: [Post]) in
            if posts.isEmpty {
                ContentUnavailableView("No discoveries yet", systemImage: "mappin",
                    description: Text("Be the first to share a pareidolia discovery in your area!"))
            } else if list {
                ScrollView {
                    LazyVGrid(columns: [.init(.flexible()), .init(.flexible())], spacing: 8) {
                        ForEach(posts) { post in
                            NavigationLink { PostScreen(id: post.id) } label: {
                                Color.clear.aspectRatio(1, contentMode: .fit).overlay {
                                    thumbnail(post)
                                }.overlay(alignment: .bottomLeading) {
                                    VStack(alignment: .leading) {
                                        Text("@"+(post.author ?? ""))
                                        if let address = post.address { Label(address, systemImage: "mappin") }
                                    }.font(.caption).foregroundStyle(.white).lineLimit(1).padding(8)
                                        .frame(maxWidth: .infinity,alignment: .leading)
                                        .background(LinearGradient(colors: [.clear,.black.opacity(0.7)],startPoint: .top,endPoint: .bottom))
                                }.overlay(alignment:.topTrailing) { count(post) }.clipShape(RoundedRectangle(cornerRadius:12))
                            }.buttonStyle(.plain)
                        }
                    }.padding(8)
                }
            } else {
                Map(position: $position) {
                    UserAnnotation()
                    ForEach(posts) { post in
                        if let place = post.location {
                            Annotation(post.title ?? "Discovery", coordinate: place.coordinate) {
                                Button {
                                    chosen = chosen == post.id ? nil : post.id
                                } label: {
                                    thumbnail(post).frame(width:48,height:48).clipShape(Circle())
                                        .overlay(Circle().strokeBorder(.white,lineWidth:4))
                                        .shadow(radius:3).overlay(alignment:.topTrailing) {count(post)}
                                }.buttonStyle(.plain).accessibilityLabel(post.name)
                            }.annotationTitles(.hidden)
                        }
                    }
                }.safeAreaInset(edge:.bottom) {
                    if let post = posts.first(where: { $0.id == chosen }) {
                        HStack(alignment:.top) {
                            NavigationLink { PostScreen(id: post.id) } label: {
                                HStack {
                                    thumbnail(post).frame(width:96,height:84).clipped().cornerRadius(8)
                                    VStack(alignment:.leading,spacing:4) {
                                        Text(post.title ?? "What do you see?").font(.headline)
                                        Text("by @"+(post.author ?? "")).font(.subheadline)
                                        if let address = post.address { Text(address).font(.caption) }
                                    }.foregroundStyle(.primary)
                                    Spacer()
                                }
                            }.buttonStyle(.plain)
                            Button { chosen = nil } label: {Image(systemName:"xmark.circle.fill")}
                                .accessibilityLabel("Close preview")
                        }.padding(12).background(.regularMaterial,in:RoundedRectangle(cornerRadius:14)).padding(8)
                    }
                }
            }
        }.navigationTitle("Explore").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Picker("View",selection:$list) {
                    Image(systemName:"map").tag(false).accessibilityLabel("Map")
                    Image(systemName:"list.bullet").tag(true).accessibilityLabel("List")
                }.pickerStyle(.segmented).frame(width:100)
            }
            .task { locator.request() }
            .onChange(of:locator.place) { _,place in
                if let place { position = .region(MKCoordinateRegion(center:place.coordinate,latitudinalMeters:4500,longitudinalMeters:4500)) }
            }
    }

    private func thumbnail(_ post: Post) -> some View {
        GeometryReader { size in
            AsyncImage(url:post.thumbnailUrl ?? post.imageUrl) { image in
                image.resizable().scaledToFill()
            } placeholder: { Color(.secondarySystemBackground) }
                .frame(width:size.size.width,height:size.size.height)
                .blur(radius:post.isNsfw == true ? 12 : 0).clipped()
        }
    }
    @ViewBuilder private func count(_ post: Post) -> some View {
        if let visits = post.checkinsCount, visits > 0 {
            Text("\(visits)").font(.caption2.bold()).foregroundStyle(.white)
                .padding(4).background(Color.orange,in:Capsule())
        }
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
                Section("Original discovery") { FeedCard(post: post) }
            }
            Resource(key: "\(revision)", load: { try await API.fetch("chain/\(id)") }) { (chain: Chain) in
                ForEach(chain.entries) { entry in
                    VStack(alignment: .leading) {
                        NavigationLink("#\(entry.position) · @\(entry.user.username)") {
                            ProfileScreen(username: entry.user.username)
                        }
                        Photo(url: entry.photoUrl)
                        if let caption = entry.caption { Text(caption) }
                    }.buttonStyle(.borderless)
                }
            }
            Resource(
                key: "\(revision)-\(String(describing: locator.place))",
                load: {
                    try await API.fetch("chain/\(id)/can-join", locator.place?.query ?? [:])
                }
            ) { (eligibility: Eligibility) in
                if eligibility.canJoin {
                    Button("Join this chain") { compose = true }
                } else {
                    Text(
                        eligibility.reason == "too_far"
                            ? "Come within 100 m to join." : "You have already joined this chain.")
                }
                if let distance = eligibility.distance { Text("\(Int(distance)) m away") }
            }
        }.navigationTitle("Photo chain")
            .task { locator.request() }
            .errorAlert($locator.error)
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
