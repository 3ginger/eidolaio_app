import SwiftUI

struct FeedCard: View {
  let post: Post
  var expanded = false
  var openPhoto: (() -> Void)?
  var removed: () -> Void = {}
  private enum Panel: String, Identifiable {
    case actions, comments, challenge, chain
    var id: Self { self }
  }
  @State private var panel: Panel?
  @State private var tracing = false
  @State private var expandPanel: PresentationDetent = .medium
  @State private var refreshed: Post?
  @State private var deleted = false
  @State private var refreshAfterChallenge = false
  @State private var error: String?
  private func present(_ target: Panel) {
    expandPanel = target == .actions || (target == .challenge && current.hasSubmitted != true) ? .medium : .large
    panel = target
  }
  private var current: Post { refreshed ?? post }
  private var canReveal: Bool { current.isChallenge != true || current.hasSubmitted == true || current.isOwner == true }
  private var endpoint: String { "posts/\(post.id)" }
  private func refresh() async throws { refreshed = try await API.fetch(endpoint) }
  private func act(_ verb: String) async throws { try await API.change("\(endpoint)/\(verb)"); try await refresh() }

  var body: some View {
    if !deleted {
      VStack(alignment: .leading, spacing: 0) {
        header
        Photo(url: current.imageUrl, drawing: canReveal ? current.userDrawing : nil, sensitive: current.isNsfw == true, showsDrawing: tracing)
          .simultaneousGesture(TapGesture(count: 2).exclusively(before: TapGesture()).onEnded { gesture in
            switch gesture {
            case .first:
              guard current.isLiked != true else { return }
              Task { do { try await act("like") } catch { self.error = error.localizedDescription } }
            case .second:
              if current.isNsfw != true { openPhoto?() }
            }
          })
          .overlay(alignment: .bottomTrailing) {
            if canReveal, current.userDrawing?.dataUrl != nil {
              Button { tracing.toggle() } label: {
                Label(tracing ? "Original" : "Drawing", systemImage: "square.2.layers.3d")
                  .font(.caption.bold()).padding(9).foregroundStyle(.white).background(.black.opacity(0.74), in: Capsule())
              }.accessibilityLabel(tracing ? "Show original" : "Show drawing").padding(9)
            }
          }
        VStack(alignment: .leading, spacing: 6) {
          HStack(spacing: 18) {
            TaskButton(title: "\(current.likesCount ?? 0)", icon: current.isLiked == true ? "heart.fill" : "heart") {
              try await act("like")
            }.accessibilityLabel("Likes: \(current.likesCount ?? 0)")
            if expanded {
              NavigationLink { CommentsScreen(id: post.id) { Task { try? await refresh() } } } label: { commentLabel }
                .accessibilityLabel("Comments (\(current.commentsCount ?? 0))")
            } else {
              Button { present(.comments) } label: { commentLabel }.accessibilityLabel("Comments: \(current.commentsCount ?? 0)")
            }
            Spacer()
            ShareLink(item: URL(string: "https://eidola.io/post/\(post.id)")!) {
              Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44)
            }.accessibilityLabel("Share discovery")
          }.labelStyle(ReactionLabel())
          if expanded { metadata } else {
            NavigationLink { PostScreen(id: post.id) } label: {
              Text(current.title ?? (canReveal ? current.userCaption : nil) ?? current.address ?? "View discovery")
                .font(.subheadline).frame(maxWidth: .infinity, minHeight: 34, alignment: .leading).contentShape(Rectangle())
            }
          }
          if current.type == "persistent" && (expanded || current.isChallenge != true) {
            Divider()
            Button { present(.chain) } label: { ActionLine(title: "Photo chain", detail: expanded ? current.address : nil, icon: "link") }
          }
          if current.isChallenge == true && current.isOwner != true {
            Divider()
            Button { present(.challenge) } label: {
              ActionLine(title: current.hasSubmitted == true ? "View interpretations" : "Try the challenge",
                         detail: current.challengeType == "text" ? "Write what you see" : "Draw what you see", icon: "flag")
            }.accessibilityLabel("Challenge · \(current.challengeDifficulty ?? "")")
          }
          if expanded {
            Divider()
            Button { present(.actions) } label: { ActionLine(title: "Discovery actions", detail: "Authenticity and reporting", icon: "ellipsis") }
          }
        }.padding(.horizontal, 18).padding(.bottom, 12)
        Divider()
      }.buttonStyle(.plain).sheet(item: $panel, onDismiss: {
        expandPanel = .medium
        if refreshAfterChallenge { refreshAfterChallenge = false; Task { try? await refresh() } }
      }) { shown in
        NavigationStack {
          switch shown {
          case .actions:
            DiscoveryActions(post: current, expand: { expandPanel = .large }, updated: { Task { try? await refresh() } }) {
              panel = nil
              deleted = true
              removed()
            }
          case .comments: CommentsScreen(id: post.id) { Task { try? await refresh() } }
          case .chain: ChainPreview(id: current.chainParentId ?? post.id)
          case .challenge: ChallengePreview(post: current, expand: { expandPanel = .large }, updated: { refreshAfterChallenge = true })
          }
        }.presentationDetents(shown == .challenge && current.hasSubmitted != true || shown == .actions ? [.medium, .large] : [.large], selection: $expandPanel)
          .presentationDragIndicator(.visible)
      }.errorAlert($error)
    }
  }

  private var commentLabel: some View { Label("\(current.commentsCount ?? 0)", systemImage: "bubble.right") }

  @ViewBuilder private var metadata: some View {
    if let title = current.title { Text(title).font(.headline) }
    if canReveal, let caption = current.userCaption { Text(caption).font(.body) }
    if let tags = current.tags, !tags.isEmpty { Text(tags.map { "#\($0)" }.joined(separator: "  ")).font(.footnote).foregroundStyle(.secondary) }
    if let address = current.address { Label(address, systemImage: "mappin").font(.footnote).foregroundStyle(.secondary) }
  }

  private var header: some View {
    HStack(spacing: 10) {
      if let author = current.author {
        NavigationLink { ProfileScreen(username: author) } label: {
          HStack(spacing: 10) {
            PersonAvatar(name: author, url: current.user?.avatarUrl)
            VStack(alignment: .leading, spacing: 2) {
              Text(current.user?.displayName ?? author).font(.custom("DMSans-Bold", size: 14, relativeTo: .subheadline)).lineLimit(1)
              if let address = current.address { Text(address).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
          }
        }
      }
      Spacer()
      if let expires = current.expiresAt { Label(displayDate(expires), systemImage: "clock").font(.caption2) }
      Button { present(.actions) } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44) }
        .accessibilityLabel("More discovery actions")
    }.padding(.horizontal, 18).frame(minHeight: 55)
  }
}

struct PersonAvatar: View {
  let name: String
  let url: URL?
  var body: some View {
    ZStack {
      Circle().fill(Color(.secondarySystemBackground))
      Text(String(name.prefix(1)).uppercased()).font(.custom("DMSans-Bold", size: 14, relativeTo: .subheadline))
      if let url { AsyncImage(url: url) { if let image = $0.image { image.resizable().scaledToFill() } } }
    }.frame(width: 34, height: 34).clipShape(Circle()).accessibilityHidden(true)
  }
}

private struct ReactionLabel: LabelStyle {
  func makeBody(configuration: Configuration) -> some View {
    HStack(spacing: 6) { configuration.icon.font(.system(size: 20)); configuration.title.font(.subheadline).monospacedDigit() }
      .frame(minHeight: 44).contentShape(Rectangle())
  }
}

struct PostScreen: View {
  let id: Int
  @State private var revision = 0
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    Resource(key: "\(id)-\(revision)", unavailableTitle: "Discovery unavailable", load: { try await API.fetch("posts/\(id)") }) { (post: Post) in
      ScrollView { FeedCard(post: post, expanded: true, removed: { dismiss() }).id(revision) }
        .refreshable { revision += 1 }.navigationTitle("Discovery").navigationBarTitleDisplayMode(.inline)
    }
  }
}

private struct DiscoveryActions: View {
  let post: Post
  let expand: () -> Void
  let updated: () -> Void
  let removed: () -> Void
  @State private var confirm = false
  @State private var error: String?
  var body: some View {
    List {
      NavigationLink {
        AuthenticityScreen(id: post.id, updated: updated).onAppear(perform: expand)
      } label: { Label("Authenticity", systemImage: "viewfinder") }
      if post.isOwner == true, post.isBusted != true, (post.realCount ?? 0) + (post.susCount ?? 0) > 0 {
        Confession(path: "posts/\(post.id)", done: updated)
      }
      NavigationLink { ReportScreen(id: post.id).onAppear(perform: expand) } label: { Label("Report discovery", systemImage: "flag").frame(minHeight: 44) }
      if post.isOwner == true {
        Button("Delete discovery", role: .destructive) { confirm = true }
      }
    }.listStyle(.plain).navigationTitle("Discovery actions").navigationBarTitleDisplayMode(.inline)
      .confirmationDialog("Delete discovery?", isPresented: $confirm) {
        Button("Delete discovery", role: .destructive) {
          Task { do { try await API.change("posts/\(post.id)", method: "DELETE"); removed() } catch { self.error = error.localizedDescription } }
        }
      }.errorAlert($error)
  }
}

private struct AuthenticityScreen: View {
  let id: Int
  let updated: () -> Void
  @State private var revision = 0
  var body: some View {
    Resource(key: "\(revision)", load: { try await API.fetch("posts/\(id)") }) { (post: Post) in
      VStack(alignment: .leading, spacing: 12) {
        if post.isBusted == true { Label("Author confirmed AI use", systemImage: "sparkles") }
        else {
          Text("Does this look like an observed, real-world discovery?").font(.subheadline)
          vote("Looks real", count: post.realCount, selected: post.isReal, action: "real")
          vote("Possibly AI", count: post.susCount, selected: post.isSus, action: "sus")
        }
        Spacer()
      }.padding().frame(maxWidth: .infinity, alignment: .leading)
    }.navigationTitle("Authenticity")
  }
  private func vote(_ title: String, count: Int?, selected: Bool?, action: String) -> some View {
    TaskButton(title: "\(title) · \(count ?? 0)", icon: selected == true ? "checkmark.circle.fill" : "circle") {
      try await API.change("posts/\(id)/\(action)")
      revision += 1
      updated()
    }.frame(minHeight: 44).accessibilityAddTraits(selected == true ? .isSelected : [])
  }
}

func displayDate(_ text: String) -> String {
  let formatter = ISO8601DateFormatter()
  formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
  return (formatter.date(from: text) ?? ISO8601DateFormatter().date(from: text))?.formatted()
    ?? text
}

private struct Confession: View {
  let path: String
  let done: () -> Void
  private struct Points: Decodable { let points: Int }
  @State private var confirm = false
  @State private var error: String?
  var body: some View {
    Resource(load: { try await API.fetch("\(path)/confess-points") }) { (result: Points) in
      Button("Disclose AI use (+\(result.points) points)") { confirm = true }
    }.confirmationDialog("Confirm this discovery used AI?", isPresented: $confirm) {
      Button("Confirm AI use") {
        Task {
          do {
            try await API.change("\(path)/confess")
            done()
          } catch { self.error = error.localizedDescription }
        }
      }
    }.errorAlert($error)
  }
}

struct CommentsScreen: View {
  let id: Int
  let updated: () -> Void
  @State private var revision = 0
  @State private var text = ""
  var path: String { "posts/\(id)/comments" }
  var body: some View {
    VStack {
      Resource(key: "\(revision)", load: { try await API.fetch(path) }) { (comments: [Comment]) in
        List {
          if comments.isEmpty { ContentUnavailableView("No comments yet", systemImage: "bubble.right", description: Text("Be the first to share what you see.")) }
          ForEach(comments) { comment in
            HStack(alignment: .top, spacing: 10) {
              PersonAvatar(name: comment.user.username, url: comment.user.avatarUrl)
              VStack(alignment: .leading, spacing: 4) {
                NavigationLink("@\(comment.user.username)") { ProfileScreen(username: comment.user.username) }
                  .font(.custom("DMSans-Bold", size: 14, relativeTo: .subheadline))
                Text(comment.content).font(.subheadline)
              }
              Spacer()
              TaskButton(title: "\(comment.likesCount)", icon: comment.isLiked == true ? "heart.fill" : "heart") {
                try await API.change("\(path)/\(comment.id)/like")
                revision += 1
              }.font(.caption)
            }.buttonStyle(.borderless)
          }
        }.listStyle(.plain)
      }
      HStack {
        TextField("Add a comment", text: $text, axis: .vertical)
        TaskButton(title: "Send") {
          try await API.change(path, ["content": text])
          text = ""
          revision += 1
          updated()
        }.disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }.padding()
    }.navigationTitle("Comments").navigationBarTitleDisplayMode(.inline)
  }
}

struct ReportScreen: View {
  let id: Int
  @State private var reason = "spam"
  @State private var details = ""
  @Environment(\.dismiss) private var dismiss
  @State private var sent = false
  var body: some View {
    Group {
      if sent {
        ContentUnavailableView {
          Label("Report sent", systemImage: "checkmark.circle")
        } description: {
          Text("Your report is in the moderation queue.")
        } actions: { Button("Done") { dismiss() } }
      } else {
        ScrollView {
          VStack(alignment: .leading, spacing: 12) {
            Text("Reason").font(.caption.bold())
            ForEach(["spam", "nsfw", "harassment", "copyright", "other"], id: \.self) { option in
              Button { reason = option } label: {
                HStack { Text(option == "nsfw" ? "Sensitive content" : option.capitalized); Spacer()
                  Image(systemName: reason == option ? "checkmark.circle.fill" : "circle")
                }.frame(minHeight: 44).contentShape(Rectangle())
              }
              Divider()
            }
            TextField("Details (optional)", text: $details, axis: .vertical).lineLimit(3...6).textFieldStyle(.roundedBorder)
          }.padding(18)
        }.safeAreaInset(edge: .bottom) {
          TaskButton(title: "Send report") {
            try await API.change("posts/\(id)/report", ["reason": reason, "description": details])
            sent = true
          }.buttonStyle(SolidAction()).padding()
        }
      }
    }.navigationTitle("Report discovery").navigationBarTitleDisplayMode(.inline)
  }
}
