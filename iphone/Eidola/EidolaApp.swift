import ClerkKit
import ClerkKitUI
import SwiftUI

extension Color {
    static let eidolaOrange = Color(red: 0.82, green: 0.34, blue: 0.12)
}

@main
struct EidolaApp: App {
    init() {
        let key = Bundle.main.object(forInfoDictionaryKey: "ClerkPublishableKey") as? String ?? ""
        Clerk.configure(publishableKey: key)
    }
    var body: some Scene {
        WindowGroup {
            root.environment(Clerk.shared).tint(.eidolaOrange)
        }
    }
    @ViewBuilder private var root: some View {
        #if targetEnvironment(simulator)
        switch ProcessInfo.processInfo.environment["EIDOLA_REFERENCE_SCENE"] {
        case "home": Home(feedPath: "feed/explore")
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
    var body: some View {
        GeometryReader { frame in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(spacing: 9) {
                        Image("FeedLogo").resizable().scaledToFit().frame(width: 50, height: 44)
                        Text("Eidola").font(.system(.title, design: .serif, weight: .bold))
                    }.accessibilityElement(children: .ignore).accessibilityLabel("Eidola")
                    Image("WelcomePrint").resizable().scaledToFit()
                        .padding(6).background(.white)
                        .overlay { Rectangle().strokeBorder(.black.opacity(0.15)) }
                        .rotationEffect(.degrees(-2))
                        .accessibilityLabel("Two sockets and a curved cable form a smiling face.")
                        .padding(.vertical, 8)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Welcome to Eidola")
                            .font(.system(.largeTitle, design: .serif, weight: .bold))
                        Text("Share the faces and patterns you see in everyday objects.")
                            .font(.title3)
                    }
                    Spacer(minLength: 0)
                    Button(action: signIn) {
                        HStack {
                            Text("Sign In")
                            Spacer()
                            Image(systemName: "arrow.right")
                        }
                        .font(.headline).padding(.horizontal, 22).frame(minHeight: 54)
                        .background(Color.journalForest, in: Capsule()).foregroundStyle(.white)
                    }.buttonStyle(.plain).accessibilityIdentifier("welcome.signIn")
                    Text("By continuing, you agree to our Terms of Service and Privacy Policy")
                        .font(.footnote).foregroundStyle(.secondary)
                }.foregroundStyle(Color.journalInk)
                    .padding(24).frame(maxWidth: 560, minHeight: frame.size.height)
                    .frame(maxWidth: .infinity)
            }
        }.background(Color.journalPaper.ignoresSafeArea())
    }
}

struct Home: View {
    var feedPath = "feed"
    @State private var selected = 0
    @State private var visited: Set<Int> = [0]
    @State private var compose = false
    @State private var path: [Int] = []
    @State private var revision = 0
    @State private var unread = 0
    @Environment(\.scenePhase) private var phase
    private struct Count: Decodable { let count: Int }
    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                ForEach(visited.sorted(), id: \.self) { tab in
                    screen(tab)
                        .opacity(selected == tab ? 1 : 0)
                        .allowsHitTesting(selected == tab)
                        .accessibilityHidden(selected != tab)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 0) {
                tabButton(0, "Feed", "TabJournal")
                tabButton(1, "Explore", "TabAtlas")
                tabButton(4, "Create", "TabCapture")
                tabButton(2, "Challenges", "TabPennant")
                tabButton(3, "Profile", "TabPortrait")
            }
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(Color.journalPaper.ignoresSafeArea(edges: .bottom))
            .overlay(alignment: .top) { Divider() }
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

    @ViewBuilder private func screen(_ tab: Int) -> some View {
        switch tab {
        case 1: NavigationStack { ExploreScreen(isActive: selected == 1) }
        case 2: NavigationStack { ChallengesScreen() }
        case 3: NavigationStack { ProfileScreen(username: nil) }
        default:
            NavigationStack(path: $path) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        PagedRows(path: feedPath, refreshID: revision) { (post: Post) in FeedCard(post: post) }
                    }
                }.background(Color.journalPaper).navigationTitle("Eidola").navigationBarTitleDisplayMode(.inline)
                    .refreshable { revision += 1 }
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            HStack(spacing: 4) {
                                Image("FeedLogo").resizable().scaledToFit().frame(width: 34, height: 32)
                                Text("Eidola").font(.system(.title3, design: .serif, weight: .bold))
                            }.accessibilityElement(children: .combine)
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
            }
        }
    }

    private func tabButton(_ tab: Int, _ label: String, _ icon: String) -> some View {
        Button {
            if tab == 4 { compose = true }
            else { visited.insert(tab); selected = tab }
        } label: {
            VStack(spacing: 3) {
                Image(icon).renderingMode(.template).resizable().scaledToFit()
                    .frame(width: 24, height: 24)
                    .frame(width: 44, height: 31)
                    .foregroundStyle(tab == 4 ? Color.white : Color.journalInk)
                    .background {
                        if tab == 4 { Capsule().fill(Color.journalForest) }
                        else if selected == tab { Capsule().fill(Color.eidolaOrange.opacity(0.22)) }
                    }
                Text(label).font(.caption2.weight(selected == tab ? .bold : .medium))
                    .foregroundStyle(Color.journalInk)
            }.frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(label)
            .accessibilityAddTraits(selected == tab ? .isSelected : [])
    }

}
