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
            root.environment(Clerk.shared).font(.custom("DMSans-Regular", size: 16, relativeTo: .body)).tint(.primary)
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
    @State private var sharedPost: Int?
    @State private var signingIn = false
    @State private var error: String?
    var body: some View {
        Group {
            if clerk.isAuthFlowComplete, let session = clerk.session {
                Home(sharedPost: $sharedPost).id(session.id)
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
            if let id = sharedDiscoveryID(url) {
                sharedPost = id
                return
            }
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
    @State private var tracing = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                BrandSignature().padding(.vertical, 10)
                Image("TreeStudy").resizable().aspectRatio(1, contentMode: .fit)
                    .overlay { if tracing { Image("TreeTracing").resizable().accessibilityHidden(true) } }
                    .overlay(alignment: .bottomTrailing) {
                        Button { tracing.toggle() } label: {
                            Label(tracing ? "View original" : "Reveal tracing", systemImage: "square.2.layers.3d")
                                .font(.caption.bold()).padding(10).foregroundStyle(.white)
                                .background(.black.opacity(0.74), in: Capsule())
                        }.padding(10)
                    }.clipShape(RoundedRectangle(cornerRadius: 6))
                Text("What do you see?").font(.custom("DMSans-Bold", size: 23, relativeTo: .title2))
                Text("Find the face. Trace what caught your eye. Share the original for someone else to discover.")
                    .font(.subheadline)
            }.padding(.horizontal, 18)
        }.safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                Button("Continue to Eidola", action: signIn).buttonStyle(SolidAction())
                    .accessibilityIdentifier("welcome.signIn")
                Text("Terms of Service · Privacy Policy").font(.caption).foregroundStyle(.secondary)
            }.padding(18)
        }
    }
}

private struct BrandSignature: View {
    var body: some View {
        HStack(spacing: 6) {
            Image("EidolaMark").renderingMode(.template).resizable().frame(width: 29, height: 23)
            Text("eidola").font(.custom("DMSans-Bold", size: 26, relativeTo: .title2)).tracking(-1.7)
        }.accessibilityElement(children: .ignore).accessibilityLabel("Eidola")
    }
}

struct Home: View {
    var feedPath = "feed"
    @Binding var sharedPost: Int?

    init(feedPath: String = "feed", sharedPost: Binding<Int?> = .constant(nil)) {
        self.feedPath = feedPath
        _sharedPost = sharedPost
    }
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
                tabButton(0, "Feed", "rectangle.stack")
                tabButton(1, "Explore", "map")
                tabButton(4, "Create", "plus")
                tabButton(2, "Challenges", "flag")
                tabButton(3, "Profile", "person")
            }
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(Color(.systemBackground).ignoresSafeArea(edges: .bottom))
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
        .onChange(of: sharedPost, initial: true) { _, id in
            guard let id else { return }
            compose = false
            selected = 0
            path = [id]
            sharedPost = nil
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
                        PagedRows(path: feedPath, refreshID: revision, emptyButton: "Create a discovery", onEmpty: { compose = true }) { (post: Post) in FeedCard(post: post, openPhoto: { path.append(post.id) }) }
                    }
                }.background(Color(.systemBackground)).navigationTitle("Eidola").navigationBarTitleDisplayMode(.inline)
                    .refreshable { revision += 1 }
                    .toolbar(.hidden, for: .navigationBar)
                    .safeAreaInset(edge: .top, spacing: 0) {
                        HStack {
                            BrandSignature()
                            Spacer()
                            NavigationLink { NotificationsScreen() } label: {
                                Image(systemName: unread > 0 ? "bell.badge" : "bell").frame(width: 44, height: 44)
                            }.accessibilityLabel("Notifications (\(unread) unread)")
                        }.padding(.horizontal, 18).background(Color(.systemBackground))
                    }
                    .navigationDestination(for: Int.self) { PostScreen(id: $0) }
            }
        }
    }

    private func tabButton(_ tab: Int, _ label: String, _ icon: String) -> some View {
        Button {
            if tab == 4 { compose = true }
            else { visited.insert(tab); selected = tab }
        } label: {
            VStack(spacing: 3) {
                Image(systemName: icon).resizable().scaledToFit()
                    .frame(width: tab == 4 ? 15 : 21, height: tab == 4 ? 15 : 21)
                    .frame(width: 38, height: 28)
                    .foregroundStyle(tab == 4 ? Color(.systemBackground) : (selected == tab ? .primary : .secondary))
                    .background {
                        if tab == 4 { RoundedRectangle(cornerRadius: 8).fill(Color.primary) }

                    }
                Text(label).font(.caption2.weight(selected == tab ? .bold : .medium))
                    .foregroundStyle(Color.primary)
            }.frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(label)
            .accessibilityAddTraits(selected == tab ? .isSelected : [])
    }

}
