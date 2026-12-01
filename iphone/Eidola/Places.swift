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
    @State private var revision = 0
    var body: some View {
        VStack {
            Picker("View", selection: $list) {
                Text("Map").tag(false)
                Text("List").tag(true)
            }
            .pickerStyle(.segmented).padding(.horizontal)
            Resource(
                key: "\(locator.place?.query ?? [:])-\(revision)",
                load: {
                    try await API.fetch("feed/map", locator.place?.query ?? [:])
                }
            ) { (posts: [Post]) in
                if posts.isEmpty {
                    ContentUnavailableView("No discoveries here yet", systemImage: "map")
                } else if list {
                    List(posts) { post in
                        NavigationLink(post.title ?? post.address ?? "Discovery") { PostScreen(id: post.id) }
                    }
                } else {
                    Map(selection: $chosen) {
                        UserAnnotation()
                        ForEach(posts) { post in
                            if let place = post.location {
                                Marker(post.title ?? "Discovery", coordinate: place.coordinate).tag(post.id)
                            }
                        }
                    }
                    if let id = chosen { NavigationLink("Open selected discovery") { PostScreen(id: id) }.padding() }
                }
            }
        }.navigationTitle("Explore")
            .toolbar {
                Button {
                    locator.request()
                } label: {
                    Label("Nearby", systemImage: "location")
                }
                Button {
                    revision += 1
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
            }.errorAlert($locator.error)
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
            .sheet(isPresented: $compose) {
                NavigationStack {
                    Composer(chainID: id, checkIn: locator.place) { _ in
                        compose = false
                        revision += 1
                    }
                }
            }
    }
}
