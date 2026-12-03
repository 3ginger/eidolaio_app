import SwiftUI

struct FeedCard: View {
  let post: Post
  @State private var annotated = false
  @State private var refreshed: Post?
  @State private var failure: String?
  private var current: Post { refreshed ?? post }
  private func refresh() async throws { refreshed = try await API.fetch("posts/\(post.id)") }
  private func act(_ verb: String) async throws {
    try await API.change("posts/\(post.id)/\(verb)")
    try await refresh()
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        if let author = post.author {
          NavigationLink {
            ProfileScreen(username: author)
          } label: {
            HStack {
              if let avatar = post.user?.avatarUrl {
                AsyncImage(url: avatar) { image in
                  image.resizable().scaledToFill()
                } placeholder: {
                  Color.secondary.opacity(0.1)
                }
                .frame(width: 34, height: 34).clipShape(Circle())
              } else {
                Text(String(author.prefix(1)).uppercased()).font(.system(.headline, design: .serif)).foregroundStyle(.white)
                  .frame(width: 34, height: 34).background(Color.journalForest, in: Circle())
              }
              VStack(alignment: .leading) {
                Text(post.user?.displayName?.nonEmpty ?? author).font(.subheadline.weight(.semibold)).lineLimit(1)
                if let address = post.address {
                  Label(address, systemImage: "mappin").font(.caption).foregroundStyle(.secondary)
                }
              }
            }
          }
        }
        Spacer()
        if post.isChallenge == true {
          Label("Challenge", systemImage: "trophy").font(.caption.weight(.semibold))
            .foregroundStyle(.white).padding(.horizontal, 9).padding(.vertical, 5)
            .background(Color.journalForest, in: Capsule())
        }
        if let end = post.expiresAt { Label(displayDate(end), systemImage: "clock").font(.caption) }
      }.padding(.horizontal, 14).padding(.vertical, 10)
      Photo(
        url: post.imageUrl, drawing: annotated ? post.userDrawing : nil,
        sensitive: post.isNsfw == true
      )
      .frame(maxWidth: .infinity).overlay(alignment: .bottomTrailing) {
        if post.userDrawing?.dataUrl != nil && post.isChallenge != true {
          Button {
            annotated.toggle()
          } label: {
            Image(systemName: annotated ? "photo" : "pencil.tip").padding(10).background(
              .regularMaterial, in: Circle())
          }.accessibilityLabel(annotated ? "Show original" : "Show drawing").padding(10)
        }
      }
      .simultaneousGesture(
        TapGesture(count: 2).onEnded {
          guard current.isLiked != true else { return }
          Task { do { try await act("like") } catch { failure = error.localizedDescription } }
        })
      VStack(alignment: .leading, spacing: 5) {
        HStack(spacing: 16) {
          TaskButton(title: "\(current.likesCount ?? 0)", icon: current.isLiked == true ? "heart.fill" : "heart") {
            try await act("like")
          }.foregroundStyle(current.isLiked == true ? Color.red : .primary)
            .accessibilityLabel("Likes: \(current.likesCount ?? 0)")
          NavigationLink {
            CommentsScreen(id: post.id) { Task { try? await refresh() } }
          } label: {
            Label("\(current.commentsCount ?? 0)", systemImage: "bubble.right")
          }.accessibilityLabel("Comments: \(current.commentsCount ?? 0)")
          if post.type == "persistent" {
            NavigationLink {
              ChainScreen(id: current.chainParentId ?? post.id)
            } label: {
              Label("\(current.checkinsCount ?? 0)", systemImage: "mappin.and.ellipse")
            }.foregroundStyle(.teal).accessibilityLabel("Photo chain")
          }
          if post.isChallenge == true {
            NavigationLink {
              ChallengeDetail(post: current) { Task { try? await refresh() } }
            } label: {
              Label("\(current.submissionsCount ?? 0)", systemImage: "trophy")
            }.foregroundStyle(.purple).accessibilityLabel("Open challenge")
          }
          Spacer(minLength: 0)
          ShareLink(item: URL(string: "https://eidola.io/post/\(post.id)")!) {
            Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44)
          }.accessibilityLabel("Share discovery")
        }.labelStyle(FeedActionLabel())
        if current.isBusted == true {
          Label("Author confirmed AI use", systemImage: "sparkles").font(.subheadline)
        } else {
          HStack(spacing: 8) {
            vote("Real", action: "real", icon: "checkmark.circle", color: .green, active: current.isReal == true)
            vote("AI?", action: "sus", icon: "sparkles", color: .purple, active: current.isSus == true)
            Spacer()
            if let real = current.realCount, let sus = current.susCount, real + sus > 0 {
              Text("\(real) real · \(sus) AI?").font(.caption).foregroundStyle(.secondary)
            }
          }
          if current.isOwner == true && (current.realCount ?? 0) + (current.susCount ?? 0) > 0 {
            Confession(path: "posts/\(post.id)") { Task { try? await refresh() } }
          }
        }
        NavigationLink {
          PostScreen(id: post.id)
        } label: {
          VStack(alignment: .leading, spacing: 4) {
            Text(post.title?.nonEmpty ?? (post.isChallenge == true ? "Open challenge" : "Open discovery"))
              .font(.system(.title2, design: .serif, weight: .bold))
            if post.isChallenge != true, let caption = post.userCaption?.nonEmpty { Text(caption).font(.subheadline) }
          }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6)
        }
      }.padding(.horizontal, 14).padding(.bottom, 9)
      Divider()
    }.foregroundStyle(Color.journalInk).background(Color.journalPaper).buttonStyle(.plain).errorAlert($failure)
  }

  private func vote(_ title: String, action: String, icon: String, color: Color, active: Bool) -> some View {
    TaskButton(title: title, icon: icon) { try await act(action) }
      .font(.caption.bold()).foregroundStyle(active ? Color.white : .primary)
      .padding(.horizontal, 12).padding(.vertical, 7)
      .background(active ? color : Color(.secondarySystemBackground), in: Capsule())
      .accessibilityAddTraits(active ? .isSelected : [])
  }
}

private struct FeedActionLabel: LabelStyle {
  func makeBody(configuration: Configuration) -> some View {
    HStack(spacing: 5) {
      configuration.icon.font(.system(size: 20))
      configuration.title.font(.subheadline.weight(.medium)).monospacedDigit()
    }.frame(minHeight: 44).contentShape(Rectangle())
  }
}

private extension String {
  var nonEmpty: String? { isEmpty ? nil : self }
}

struct PostScreen: View {
  let id: Int
  @State private var revision = 0
  @State private var showDrawing = false
  @State private var report = false
  @State private var confirmDelete = false
  @State private var error: String?
  @Environment(\.dismiss) private var dismiss
  var endpoint: String { "posts/\(id)" }
  func act(_ action: String) async throws {
    try await API.change("\(endpoint)/\(action)")
    revision += 1
  }
  var body: some View {
    Resource(key: "\(revision)", load: { try await API.fetch(endpoint) }) { (post: Post) in
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          if let author = post.author {
            NavigationLink { ProfileScreen(username: author) } label: {
              HStack(spacing: 10) {
                Text(String(author.prefix(1)).uppercased()).font(.system(.headline, design: .serif))
                  .frame(width: 34, height: 34).foregroundStyle(.white)
                  .background(Color.journalForest, in: Circle())
                Text(post.user?.displayName?.nonEmpty ?? "@\(author)").font(.subheadline.bold())
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
              }.frame(minHeight: 44)
            }.buttonStyle(.plain).padding(.horizontal, 18).padding(.vertical, 5)
          }
          Photo(url: post.imageUrl, drawing: maySeeInterpretation(post) && showDrawing ? post.userDrawing : nil,
                sensitive: post.isNsfw == true)
            .overlay(alignment: .bottomTrailing) {
              if maySeeInterpretation(post), post.userDrawing?.dataUrl != nil {
                Button { showDrawing.toggle() } label: {
                  Label(showDrawing ? "Show original" : "Show drawing",
                        systemImage: showDrawing ? "photo" : "pencil.tip")
                    .font(.caption.bold()).padding(.horizontal, 14).frame(minHeight: 44)
                    .background(.regularMaterial, in: Capsule())
                }.padding(8).buttonStyle(.plain)
              }
            }
          VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 20) {
              TaskButton(title: "\(post.likesCount ?? 0)", icon: post.isLiked == true ? "heart.fill" : "heart") {
                try await act("like")
              }.accessibilityLabel("Likes: \(post.likesCount ?? 0)")
              NavigationLink { CommentsScreen(id: id) { revision += 1 } } label: {
                Label("\(post.commentsCount ?? 0)", systemImage: "bubble.right")
              }.accessibilityLabel("Comments (\(post.commentsCount ?? 0))")
              Spacer()
              ShareLink(item: URL(string: "https://eidola.io/post/\(id)")!) {
                Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44)
              }.accessibilityLabel("Share discovery")
            }.labelStyle(FeedActionLabel())
            if let title = post.title?.nonEmpty {
              Text(title).font(.system(.title, design: .serif, weight: .bold))
            }
            if maySeeInterpretation(post), let caption = post.userCaption?.nonEmpty {
              Text(caption).font(.system(.title3, design: .serif))
            }
            if let tags = post.tags, !tags.isEmpty {
              Text(tags.map { "#\($0)" }.joined(separator: "  ")).font(.subheadline.weight(.semibold))
            }
            if let address = post.address { Label(address, systemImage: "mappin.and.ellipse").font(.subheadline) }
            if let end = post.expiresAt { Text("Expires \(displayDate(end))").font(.caption) }
            if post.type == "persistent" {
              NavigationLink { ChainScreen(id: post.chainParentId ?? id) } label: {
                Label("Location chain", systemImage: "link").font(.subheadline.bold()).frame(minHeight: 44)
              }
            }
            if post.isChallenge == true { challengeLink(post) }
            Divider()
            authenticity(post)
            if post.isOwner == true {
              Button("Delete discovery", role: .destructive) { confirmDelete = true }.frame(minHeight: 44)
            }
          }.buttonStyle(.plain).padding(.horizontal, 18).padding(.bottom, 22)
        }.frame(maxWidth: .infinity, alignment: .leading)
      }.background(Color.journalPaper).foregroundStyle(Color.journalInk)
      .safeAreaInset(edge: .bottom, spacing: 0) {
        Button { report = true } label: {
          Label("Report discovery", systemImage: "flag")
            .font(.subheadline).frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(.secondary)
        .background(Color.journalPaper)
        .overlay(alignment: .top) { Divider() }
      }
      .navigationTitle(post.title ?? "Discovery").navigationBarTitleDisplayMode(.inline)
        .refreshable { revision += 1 }
    }
    .sheet(isPresented: $report) { NavigationStack { ReportScreen(id: id) } }
    .confirmationDialog("Delete this discovery?", isPresented: $confirmDelete) {
      Button("Delete discovery", role: .destructive) {
        Task {
          do {
            try await API.change(endpoint, method: "DELETE")
            dismiss()
          } catch { self.error = error.localizedDescription }
        }
      }
    }.errorAlert($error)
  }

  private func maySeeInterpretation(_ post: Post) -> Bool {
    post.isChallenge != true || post.hasSubmitted == true || post.isOwner == true
  }

  private func challengeLink(_ post: Post) -> some View {
    NavigationLink { ChallengeDetail(post: post) { revision += 1 } } label: {
      HStack(spacing: 12) {
        Image("TabPennant").renderingMode(.template).resizable().frame(width: 28, height: 28)
        VStack(alignment: .leading, spacing: 4) {
          Text("Open challenge").font(.system(.title3, design: .serif, weight: .bold))
          if let difficulty = post.challengeDifficulty { Text(difficulty.capitalized).font(.subheadline) }
        }
        Spacer()
        Image(systemName: "arrow.up.right")
      }.padding(16).foregroundStyle(.white)
        .background(Color.journalForest, in: RoundedRectangle(cornerRadius: 10))
    }.accessibilityLabel("Challenge · \(post.challengeDifficulty ?? "")")
  }

  private func authenticity(_ post: Post) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("Authenticity").font(.system(.title3, design: .serif, weight: .bold))
      Text("\(post.realCount ?? 0) real · \(post.susCount ?? 0) suspicious")
        .font(.subheadline).foregroundStyle(.secondary)
      if post.isBusted == true {
        Label("Author confirmed AI use", systemImage: "sparkles").font(.subheadline.weight(.medium))
      } else {
        HStack(spacing: 12) {
          TaskButton(title: "Real", icon: post.isReal == true ? "checkmark.circle.fill" : "checkmark.circle") {
            try await act("real")
          }
          TaskButton(title: "Sus", icon: post.isSus == true ? "flag.fill" : "flag") { try await act("sus") }
        }.buttonStyle(.bordered).controlSize(.large)
        if post.isOwner == true && (post.susCount ?? 0) + (post.realCount ?? 0) > 0 {
          Confession(path: endpoint) { revision += 1 }
        }
      }
    }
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
          if comments.isEmpty { Text("No comments yet.") }
          ForEach(comments) { comment in
            VStack(alignment: .leading, spacing: 6) {
              NavigationLink("@\(comment.user.username)") {
                ProfileScreen(username: comment.user.username)
              }
              Text(comment.content)
              TaskButton(
                title: "\(comment.likesCount)",
                icon: comment.isLiked == true ? "heart.fill" : "heart"
              ) {
                try await API.change("\(path)/\(comment.id)/like")
                revision += 1
              }
            }.buttonStyle(.borderless)
          }
        }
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
    }.navigationTitle("Comments")
  }
}

struct ReportScreen: View {
  let id: Int
  @State private var reason = "spam"
  @State private var details = ""
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    Form {
      Picker("Reason", selection: $reason) {
        ForEach(["spam", "nsfw", "harassment", "copyright", "other"], id: \.self) {
          Text($0.capitalized).tag($0)
        }
      }
      TextField("Details (optional)", text: $details, axis: .vertical)
      TaskButton(title: "Send report") {
        try await API.change("posts/\(id)/report", ["reason": reason, "description": details])
        dismiss()
      }
    }.navigationTitle("Report discovery")
  }
}
