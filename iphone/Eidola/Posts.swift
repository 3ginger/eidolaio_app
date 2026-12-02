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
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                if let author = post.author {
                    NavigationLink {
                        ProfileScreen(username:author)
                    } label: {
                        HStack {
                            if let avatar=post.user?.avatarUrl {
                                AsyncImage(url:avatar) { image in image.resizable().scaledToFill() } placeholder: {Color.secondary.opacity(0.1)}
                                    .frame(width:34,height:34).clipShape(Circle())
                            } else {
                                Text(String(author.prefix(1)).uppercased()).font(.headline)
                                    .frame(width:34,height:34).background(.thinMaterial,in:Circle())
                            }
                            VStack(alignment:.leading) {
                                Text(author).font(.headline)
                                if let address=post.address { Label(address,systemImage:"mappin").font(.caption).foregroundStyle(.secondary) }
                            }
                        }
                    }
                }
                Spacer()
                if post.isChallenge == true {Image(systemName:"trophy").foregroundStyle(.purple)}
                if let end=post.expiresAt {Label(displayDate(end),systemImage:"clock").font(.caption)}
            }
            Photo(url:post.imageUrl,drawing:annotated ? post.userDrawing : nil,sensitive:post.isNsfw == true)
                .frame(maxWidth:.infinity).overlay(alignment:.bottomTrailing) {
                    if post.userDrawing?.dataUrl != nil && post.isChallenge != true {
                        Button { annotated.toggle() } label: {
                            Image(systemName:annotated ? "photo" : "pencil.tip").padding(10).background(.regularMaterial,in:Circle())
                        }.accessibilityLabel(annotated ? "Show original" : "Show drawing").padding(10)
                    }
                }
                .simultaneousGesture(TapGesture(count:2).onEnded {
                    guard current.isLiked != true else { return }
                    Task { do {try await act("like")} catch {failure=error.localizedDescription} }
                })
            NavigationLink {
                PostScreen(id: post.id)
            } label: {
                VStack(alignment: .leading) {
                    Text(post.title ?? (post.isChallenge == true ? "Open challenge" : "Open discovery")).bold()
                    if post.isChallenge != true, let caption = post.userCaption { Text(caption) }

                }
            }
            HStack {
                TaskButton(title: "\(current.likesCount ?? 0)", icon: current.isLiked == true ? "heart.fill" : "heart")
                { try await act("like") }
                NavigationLink {
                    CommentsScreen(id: post.id) { Task { try? await refresh() } }
                } label: {
                    Label("\(current.commentsCount ?? 0)", systemImage: "text.bubble")
                }
                Spacer()
                ShareLink(item: URL(string: "https://eidola.io/post/\(post.id)")!) {
                    Image(systemName: "square.and.arrow.up")
                }
            }
            if current.isBusted == true {
                Label("Author confirmed AI use", systemImage: "sparkles")
            } else {
                HStack {
                    TaskButton(
                        title: "Real · \(current.realCount ?? 0)",
                        icon: current.isReal == true ? "checkmark.circle.fill" : "checkmark.circle"
                    ) { try await act("real") }
                    TaskButton(
                        title: "Sus · \(current.susCount ?? 0)", icon: current.isSus == true ? "flag.fill" : "flag"
                    ) { try await act("sus") }
                }
                if let real=current.realCount, let sus=current.susCount, real+sus>0 {
                    ProgressView(value:Double(real),total:Double(real+sus)).tint(.green)
                        .accessibilityLabel("Real votes").accessibilityValue("\(real) of \(real+sus)")
                }
                if current.isOwner == true && (current.realCount ?? 0) + (current.susCount ?? 0) > 0 {
                    Confession(path: "posts/\(post.id)") { Task { try? await refresh() } }
                }
            }
            if post.type == "persistent" {
                NavigationLink("Photo chain") { ChainScreen(id: current.chainParentId ?? post.id) }
            }
        }.padding(.vertical, 8).buttonStyle(.borderless).errorAlert($failure)
    }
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
            List {
                Section {
                    if let author = post.author { NavigationLink("@\(author)") { ProfileScreen(username: author) } }
                    Photo(
                        url: post.imageUrl, drawing: showDrawing ? post.userDrawing : nil,
                        sensitive: post.isNsfw == true)
                    if post.isChallenge != true || post.hasSubmitted == true || post.isOwner == true {
                        if post.userDrawing?.dataUrl != nil { Toggle("Show drawing", isOn: $showDrawing) }
                        if let caption = post.userCaption { Text(caption) }
                    }
                    if let tags = post.tags, !tags.isEmpty { Text(tags.map { "#\($0)" }.joined(separator: "  ")) }
                    if let address = post.address { Label(address, systemImage: "mappin") }
                    if let end = post.expiresAt { Text("Expires \(displayDate(end))").font(.caption) }
                    TaskButton(
                        title: "\(post.likesCount ?? 0) likes", icon: post.isLiked == true ? "heart.fill" : "heart"
                    ) { try await act("like") }
                    NavigationLink("Comments (\(post.commentsCount ?? 0))") { CommentsScreen(id: id) { revision += 1 } }
                    ShareLink(item: URL(string: "https://eidola.io/post/\(id)")!)
                }
                if post.type == "persistent" {
                    NavigationLink("Location chain") { ChainScreen(id: post.chainParentId ?? id) }
                }
                if post.isChallenge == true {
                    NavigationLink("Challenge · \(post.challengeDifficulty ?? "")") {
                        ChallengeDetail(post: post) { revision += 1 }
                    }
                }
                Section("Authenticity") {
                    Text("\(post.realCount ?? 0) real · \(post.susCount ?? 0) suspicious")
                    if post.isBusted == true {
                        Label("Author confirmed AI use", systemImage: "sparkles")
                    } else {
                        TaskButton(
                            title: "Real", icon: post.isReal == true ? "checkmark.circle.fill" : "checkmark.circle"
                        ) { try await act("real") }
                        TaskButton(title: "Sus", icon: post.isSus == true ? "flag.fill" : "flag") {
                            try await act("sus")
                        }
                        if post.isOwner == true && (post.susCount ?? 0) + (post.realCount ?? 0) > 0 {
                            Confession(path: endpoint) { revision += 1 }
                        }
                    }
                }
                Button("Report discovery") { report = true }
                if post.isOwner == true { Button("Delete discovery", role: .destructive) { confirmDelete = true } }
            }.navigationTitle(post.title ?? "Discovery").navigationBarTitleDisplayMode(.inline)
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
}

func displayDate(_ text: String) -> String {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return (formatter.date(from: text) ?? ISO8601DateFormatter().date(from: text))?.formatted() ?? text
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
                                title: "\(comment.likesCount)", icon: comment.isLiked == true ? "heart.fill" : "heart"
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
