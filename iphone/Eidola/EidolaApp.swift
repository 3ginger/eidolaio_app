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
        WindowGroup {
            root.environment(Clerk.shared).tint(Color(red: 0.82, green: 0.34, blue: 0.12))
        }
    }
    @ViewBuilder private var root: some View {
        #if targetEnvironment(simulator)
        switch ProcessInfo.processInfo.environment["EIDOLA_REFERENCE_SCENE"] {
        case "create": NavigationStack { Composer { _ in } }
        case "explore": NavigationStack { ExploreScreen() }
        case "challenges": NavigationStack { ChallengesScreen() }
        default: SessionView()
        }
        #else
        SessionView()
        #endif
    }
}

struct SessionView: View {
    @Environment(Clerk.self) private var clerk
    @State private var signingIn = false
    @State private var error: String?
    var body: some View {
        Group {
            if clerk.isAuthFlowComplete, let session = clerk.session {
                Home().id(session.id)
            } else {
                WelcomeScreen { signingIn = true }
            }
        }
        .sheet(isPresented: $signingIn) {
            AccountSignIn().environment(clerk)
        }
        .onChange(of: clerk.session?.tasks?.isEmpty, initial: true) { _, empty in
            if empty == false { signingIn = true }
        }
        .onOpenURL { url in
            guard !signingIn else { return } // AuthView handles callbacks while presented.
            Task { do { try await clerk.handle(url) } catch { self.error = "Couldn’t complete sign-in. Please try again." } }
        }
        .errorAlert($error)
    }
}

private struct AccountSignIn: View {
    @Environment(Clerk.self) private var clerk
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        if clerk.environment != nil {
            AuthView()
        } else {
            VStack(spacing: 16) {
                if failed {
                    Text("Couldn’t connect to Eidola sign-in.")
                    Button("Try again") { attempt += 1 }
                } else { ProgressView("Opening sign-in…") }
            }.task(id: attempt) {
                failed = false
                do { _ = try await clerk.refreshEnvironment() }
                catch { if !Task.isCancelled { failed = true } }
            }
        }
    }
}

private struct WelcomeScreen: View {
    let signIn: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    private let orange = Color(red: 1, green: 0.55, blue: 0.26)
    private let magenta = Color(red: 0.61, green: 0.35, blue: 0.71)
    private let teal = Color(red: 0.10, green: 0.74, blue: 0.61)

    var body: some View {
        GeometryReader { frame in
            ZStack {
                Color(red: 0.973, green: 0.965, blue: 0.953)
                LinearGradient(colors: [orange, magenta, teal], startPoint: .topLeading, endPoint: .bottomTrailing)
                    .opacity(0.2)
                ZStack {
                    glow(orange, size: 288).position(x: 64, y: 64)
                    glow(magenta, size: 384).position(x: frame.size.width - 112, y: 352)
                    glow(teal, size: 320).position(x: frame.size.width / 3 + 160, y: frame.size.height - 80)
                }.opacity(reduceMotion || !pulse ? 1 : 0.55)
            }.ignoresSafeArea()
            ScrollView {
                VStack(spacing: 0) {
                    Image("WelcomeLogo").resizable().scaledToFit().frame(height: 160)
                        .shadow(color: .black.opacity(0.15), radius: 10, y: 6)
                        .accessibilityLabel("Eidola")
                    Text("Welcome to Eidola").font(.largeTitle.weight(.bold)).padding(.top, 32)
                        .foregroundStyle(Color(red: 0.176, green: 0.216, blue: 0.282))
                    Text("Share the faces and patterns you see in everyday objects")
                        .font(.title3).foregroundStyle(.black.opacity(0.65)).frame(maxWidth: 384).padding(.top, 12)
                    Button(action: signIn) {
                        Label("Sign In", systemImage: "rectangle.portrait.and.arrow.right")
                            .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 16)
                            .foregroundStyle(.white).background(.black, in: Capsule())
                    }.buttonStyle(.plain).frame(maxWidth: 320).padding(.top, 40)
                        .accessibilityIdentifier("welcome.signIn")
                    Text("Sign in securely with your existing account")
                        .font(.caption).foregroundStyle(.black.opacity(0.58)).padding(.top, 12)
                    Text("By continuing, you agree to our Terms of Service and Privacy Policy")
                        .font(.subheadline).foregroundStyle(.black.opacity(0.58)).frame(maxWidth: 320).padding(.top, 32)
                }.multilineTextAlignment(.center).padding(.horizontal, 24).padding(.vertical, 32)
                    .frame(maxWidth: .infinity, minHeight: frame.size.height)
            }
        }.onAppear {
            if !reduceMotion { withAnimation(.easeInOut(duration: 2).repeatForever(autoreverses: true)) { pulse = true } }
        }
    }

    private func glow(_ color: Color, size: CGFloat) -> some View {
        Circle().fill(color.opacity(0.3)).frame(width: size, height: size).blur(radius: 60)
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
        TabView(selection: Binding(get: { selected }, set: { tab in
            if tab == 4 { compose = true } else { selected = tab }
        })) {
            NavigationStack(path: $path) {
                List {
                    PagedRows(path: "feed", refreshID: revision) { (post: Post) in FeedCard(post: post) }
                }.listStyle(.plain).navigationTitle("Eidola").navigationBarTitleDisplayMode(.inline)
                    .refreshable { revision += 1 }
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Image("FeedLogo").resizable().scaledToFit().frame(height: 38).accessibilityLabel("Eidola")
                        }
                        ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1) }
                        ToolbarItem(placement: .topBarTrailing) {
                            NavigationLink {
                                NotificationsScreen()
                            } label: {
                                Label(
                                    "Notifications (\(unread) unread)",
                                    systemImage: unread > 0 ? "bell.badge.fill" : "bell")
                            }
                        }
                    }.navigationDestination(for: Int.self) { PostScreen(id: $0) }
            }.tabItem { Label("Feed", systemImage: "house") }.tag(0)
            NavigationStack { ExploreScreen() }.tabItem { Label("Explore", systemImage: "map") }.tag(1)
            Color.clear.tabItem { Label("Create", systemImage: "plus.square") }.tag(4)
            NavigationStack { ChallengesScreen() }.tabItem { Label("Challenges", systemImage: "trophy") }.tag(2)
            NavigationStack { ProfileScreen(username: nil) }.tabItem { Label("Profile", systemImage: "person") }.tag(3)
        }
        .fullScreenCover(isPresented: $compose) {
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
