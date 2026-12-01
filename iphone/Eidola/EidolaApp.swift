import ClerkKit
import ClerkKitUI
import SwiftUI

@main
struct EidolaApp: App {
    init() {
        let key = Bundle.main.object(forInfoDictionaryKey: "ClerkPublishableKey") as? String ?? ""
        Clerk.configure(publishableKey: key)
    }
    var body: some Scene {
        WindowGroup { SessionView().environment(Clerk.shared).tint(Color(red: 0.66, green: 0.27, blue: 0.07)) }
    }
}

struct SessionView: View {
    @Environment(Clerk.self) private var clerk
    @State private var signingIn = false
    @State private var error: String?
    var body: some View {
        Group {
            if !clerk.isLoaded {
                VStack(spacing: 16) {
                    ProgressView("Opening Eidola…")
                    TaskButton(title: "Retry connection") {
                        _ = try await clerk.refreshEnvironment()
                        _ = try await clerk.refreshClient()
                    }
                }
            } else if let session = clerk.session, session.tasks?.isEmpty != false {
                Home().id(session.id)
            } else {
                VStack(spacing: 24) {
                    Image(systemName: "eye").font(.system(size: 56)).foregroundStyle(.indigo)
                    Text("Eidola").font(.largeTitle.bold())
                    Text("Share the faces and patterns you see in everyday objects.").multilineTextAlignment(.center)
                    TaskButton(title: "Continue to Eidola") {
                        if clerk.session?.tasks?.isEmpty == false {
                            signingIn = true
                        } else {
                            try await clerk.auth.startHostedAuth()
                        }
                    }.buttonStyle(.borderedProminent)
                }.padding(36)
            }
        }
        .sheet(isPresented: $signingIn) { AuthView().environment(clerk) }
        .onChange(of: clerk.session?.tasks?.isEmpty, initial: true) { _, empty in
            if empty == false { signingIn = true }
        }
        .onChange(of: clerk.user?.id) { _, user in
            if user != nil && clerk.session?.tasks?.isEmpty != false { signingIn = false }
        }
        .onOpenURL { url in
            Task { do { try await clerk.handle(url) } catch { self.error = error.localizedDescription } }
        }
        .errorAlert($error)
    }
}

struct Home: View {
    @State private var selected = 0
    @State private var compose = false
    @State private var path: [Int] = []
    @State private var revision = 0
    @State private var unread = 0
    @Environment(\.scenePhase) private var phase
    private struct Count: Decodable { let count: Int }
    var body: some View {
        TabView(selection: $selected) {
            NavigationStack(path: $path) {
                List {
                    PagedRows(path: "feed", refreshID: revision) { (post: Post) in FeedCard(post: post) }
                }.listStyle(.plain).navigationTitle("Eidola")
                    .refreshable { revision += 1 }
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            NavigationLink {
                                NotificationsScreen()
                            } label: {
                                Label(
                                    "Notifications (\(unread) unread)",
                                    systemImage: unread > 0 ? "bell.badge.fill" : "bell")
                            }
                        }
                        ToolbarItem(placement: .primaryAction) {
                            Button {
                                compose = true
                            } label: {
                                Label("Create discovery", systemImage: "plus")
                            }
                        }
                    }.navigationDestination(for: Int.self) { PostScreen(id: $0) }
            }.tabItem { Label("Feed", systemImage: "rectangle.stack") }.tag(0)
            NavigationStack { ExploreScreen() }.tabItem { Label("Explore", systemImage: "map") }.tag(1)
            NavigationStack { ChallengesScreen() }.tabItem { Label("Challenges", systemImage: "trophy") }.tag(2)
            NavigationStack { ProfileScreen(username: nil) }.tabItem { Label("Profile", systemImage: "person") }.tag(3)
        }
        .sheet(isPresented: $compose) {
            NavigationStack {
                Composer { id in
                    compose = false
                    selected = 0
                    path = [id]
                    revision += 1
                }
            }
        }
        .task(id: phase) {
            guard phase == .active else { return }
            while !Task.isCancelled {
                if let result: Count = try? await API.fetch("notifications/count") { unread = result.count }
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
            }
        }
    }
}
