import ClerkKit
import SwiftUI

struct ProfileScreen: View {
  let username: String?
  @State private var revision = 0
  @State private var tab = "Posts"
  var body: some View {
    Resource(
      key: "\(username ?? "me")-\(revision)",
      unavailableTitle: "Profile unavailable", load: {
        try await API.fetch("user/\(username ?? "me")")
      }
    ) { (user: Profile) in
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          HStack(alignment: .top) {
            Group {
              if let avatar = user.avatarUrl {
                AsyncImage(url: avatar) { image in
                  image.resizable().scaledToFill()
                } placeholder: {
                  Color(.secondarySystemBackground)
                }
              } else {
                Text(String(user.username.prefix(1)).uppercased()).font(.largeTitle.bold())
                  .foregroundStyle(.white)
                  .frame(maxWidth: .infinity, maxHeight: .infinity)
                  .background(Color(white: 0.12))
              }
            }.frame(width: 68, height: 68).clipShape(Circle())
            Spacer()
            if username == nil {
              NavigationLink("Edit profile") { EditProfile(profile: user) { revision += 1 } }
                .font(.custom("DMSans-Bold", size: 14, relativeTo: .subheadline)).buttonStyle(.bordered)
            }
          }
          Text(user.displayName ?? user.username).font(.system(.title2, weight: .bold))
          Text("@\(user.username)").foregroundStyle(.secondary)
          if let bio = user.bio { Text(bio) }
          HStack {
            stat("Posts", user.postsCount)
            stat("Followers", user.followersCount)
            stat("Following", user.followingCount)
            stat("Points", user.points)
          }
          if username == nil {
            Divider()
            NavigationLink { UploadStatusScreen() } label: { ActionLine(title: "Upload status", icon: "icloud.and.arrow.up") }.accessibilityIdentifier("account.uploads")

          } else {
            Resource(load: { try await API.fetch("user/me") }) { (me: Profile) in
              if me.username != user.username {
                TaskButton(title: user.isFollowing == true ? "Unfollow" : "Follow") {
                  try await API.change("user/\(user.username)/follow")
                  revision += 1
                }
              }
            }
          }
        }.padding()
        VStack {
          SectionTabs(titles: ["Posts", "Challenges", "Check-ins"], values: ["Posts", "Challenges", "Check-ins"], selection: $tab).padding(.horizontal)
          PagedRows(
            path: "user/\(user.username)/posts", refreshID: revision, gridColumns: 3, emptyTitle: "No \(tab.lowercased()) yet",
            accepts: { (post: Post) in
              tab == "Posts" || (tab == "Challenges" ? post.isChallenge == true || post.type == "challenge" : post.type == "persistent")
            }
          ) { (post: Post) in
            NavigationLink {
              PostScreen(id: post.id)
            } label: {
              DiscoveryThumbnail(post: post)
                .accessibilityLabel(post.name)
            }
          }
        }
      }.background(Color(.systemBackground)).navigationTitle(username == nil ? "Profile" : "Photographer").navigationBarTitleDisplayMode(.inline)
        .toolbar { if username == nil { NavigationLink { SettingsScreen(profile: user) { revision += 1 } } label: { Label("Settings", systemImage: "slider.horizontal.3") } } }.refreshable { revision += 1 }
    }
  }
  private func stat(_ label: String, _ count: Int) -> some View {
    VStack {
      Text("\(count)").font(.headline)
      Text(label).font(.caption).foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity)
  }

}

struct UploadStatusScreen: View {
  private struct Upload: Decodable, Identifiable {
    let key, status, createdAt: String
    var id: String { key }
  }
  @State private var revision = 0
  var body: some View {
    Resource(key: String(revision), load: { try await API.fetch("upload/status") }) {
      (uploads: [Upload]) in
      List {
        if uploads.isEmpty { ContentUnavailableView("All caught up", systemImage: "checkmark", description: Text("No pending or rejected uploads.")) }
        ForEach(uploads) { upload in
          NavigationLink {
            VStack(spacing: 16) {
              Image(systemName: upload.status == "pending" ? "clock" : "nosign").font(.title)
              Text(upload.status == "pending" ? "Checking photo" : "Upload rejected").font(.custom("DMSans-Bold", size: 23, relativeTo: .title2))
              Text(upload.status == "pending" ? "The discovery is private until the review finishes." : "This upload did not pass content review. Only you can see this status.").font(.subheadline)
              if upload.status == "pending" {
                TaskButton(title: "Check again") {
                  try await API.change("upload/\(upload.key)/retry")
                  revision += 1
                }
              }
            }.padding().multilineTextAlignment(.center).navigationTitle("Upload status").navigationBarTitleDisplayMode(.inline)
          } label: {
            VStack(alignment: .leading, spacing: 4) {
              Label(upload.status == "pending" ? "Checking photo" : "Upload rejected", systemImage: upload.status == "pending" ? "clock" : "nosign")
              Text(displayDate(upload.createdAt)).font(.caption).foregroundStyle(.secondary)
            }
          }
        }
      }.listStyle(.plain).refreshable { revision += 1 }
    }.navigationTitle("Upload status")
  }
}

struct SettingsScreen: View {
  let profile: Profile
  let updated: () -> Void
  @Environment(Clerk.self) private var clerk
  var body: some View {
    List {
      NavigationLink {
        EditProfile(profile: profile, updated: updated)
      } label: {
        Label("Edit Profile", systemImage: "person")
      }
      NavigationLink {
        EditInterests(profile: profile, updated: updated)
      } label: {
        Label("Interests", systemImage: "tag")
      }
      NavigationLink { UploadStatusScreen() } label: { Label("Upload status", systemImage: "icloud.and.arrow.up") }
      if profile.isAdmin == true {
        NavigationLink { AdminScreen() } label: { Label("Moderation", systemImage: "shield") }
      }
      TaskButton(title: "Sign out", icon: "rectangle.portrait.and.arrow.right", role: .destructive)
      { try await clerk.auth.signOut() }
    }.listStyle(.plain).navigationTitle("Settings")
  }
}

private struct EditProfile: View {
  let profile: Profile
  let updated: () -> Void
  @State private var username: String
  @State private var displayName: String
  @State private var bio: String
  @Environment(\.dismiss) private var dismiss
  init(profile: Profile, updated: @escaping () -> Void) {
    self.profile = profile; self.updated = updated
    _username = State(initialValue: profile.username)
    _displayName = State(initialValue: profile.displayName ?? "")
    _bio = State(initialValue: profile.bio ?? "")
  }
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 10) {
        PersonAvatar(name: profile.username, url: profile.avatarUrl)
        Text("Username").font(.caption.bold())
        TextField("Username", text: $username).textInputAutocapitalization(.never).autocorrectionDisabled()
        Text("Display name").font(.caption.bold())
        TextField("Display name", text: $displayName)
        Text("Bio").font(.caption.bold())
        TextField("Bio", text: $bio, axis: .vertical).lineLimit(3...6)
      }.textFieldStyle(.roundedBorder).padding()
    }.navigationTitle("Edit profile").toolbar {
      TaskButton(title: "Save") {
        try await API.change("user/me", ["username": username, "displayName": displayName, "bio": bio], method: "PATCH")
        updated(); dismiss()
      }.disabled(username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
  }
}

private struct EditInterests: View {
  let updated: () -> Void
  @State private var selected: Set<String>
  @Environment(\.dismiss) private var dismiss
  init(profile: Profile, updated: @escaping () -> Void) {
    self.updated = updated
    _selected = State(initialValue: Set(profile.interests ?? []))
  }
  var body: some View {
    Resource(load: { try await API.fetch("user/tags/all") }) { (tags: [Tag]) in
      List(tags) { tag in
        Button {
          if selected.contains(tag.name) { selected.remove(tag.name) } else { selected.insert(tag.name) }
        } label: { HStack { Text(tag.name); Spacer(); Image(systemName: selected.contains(tag.name) ? "checkmark.circle.fill" : "circle") } }
          .accessibilityAddTraits(selected.contains(tag.name) ? .isSelected : [])
      }.listStyle(.plain)
    }.navigationTitle("Interests").toolbar {
      TaskButton(title: "Save") {
        try await API.change("user/me/interests", ["interests": selected.sorted()], method: "PUT")
        updated(); dismiss()
      }
    }
  }
}

struct NotificationsScreen: View {
  @State private var revision = 0
  var body: some View {
    List {
      PagedRows(path: "notifications", refreshID: revision, emptyTitle: "No notifications yet") { (notice: Notice) in
        VStack(alignment: .leading, spacing: 6) {
          if let actor = notice.actor {
            NavigationLink("@\(actor.username)") { ProfileScreen(username: actor.username) }
          }
          Text(notice.message ?? "New activity").fontWeight(notice.isRead ? .regular : .bold)
          if let post = notice.post { NavigationLink("View discovery") { PostScreen(id: post.id) } }
          if !notice.isRead {
            TaskButton(title: "Mark read") {
              try await API.change("notifications/\(notice.id)/read")
              revision += 1
            }
          }
        }.buttonStyle(.borderless)
      }
    }.listStyle(.plain).toolbar {
      TaskButton(title: "Read all") {
        try await API.change("notifications/read-all"); revision += 1
      }
    }.navigationTitle("Activity").navigationBarTitleDisplayMode(.inline).refreshable { revision += 1 }
  }
}

struct AdminScreen: View {
  @State private var filter = "pending"
  @State private var revision = 0
  private func metric(_ name: String, _ count: NumericValue) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      Text("\(Int(count.value))").font(.headline)
      Text(name).font(.caption).foregroundStyle(.secondary)
    }.frame(maxWidth: .infinity, alignment: .leading)
  }
  var body: some View {
    List {
      Resource(key: "\(revision)", load: { try await API.fetch("admin/stats") }) { (stats: Stats) in
        VStack(alignment: .leading, spacing: 14) {
          Text("Overview").font(.headline)
          HStack {
            metric("Users", stats.totalUsers)
            metric("Posts", stats.totalPosts)
            metric("Reports", stats.pendingReports)
            metric("Flagged", stats.flaggedPosts)
          }
        }
      }
      Picker("Reports", selection: $filter) {
        Text("Pending").tag("pending")
        Text("All").tag("all")
      }.pickerStyle(.segmented)
      PagedRows(
        path: "admin/reports", query: filter == "all" ? [:] : ["status": filter],
        refreshID: revision, emptyTitle: "No reports found"
      ) {
        (report: Report) in
        NavigationLink {
          ReportCase(report: report) { revision += 1 }
        } label: {
          VStack(alignment: .leading) {
            Text(report.reason.capitalized).font(.custom("DMSans-Bold", size: 14, relativeTo: .subheadline))
            Text(report.status.capitalized + " · @" + report.reporter.username).font(.caption).foregroundStyle(.secondary)
          }
        }
      }
    }.listStyle(.plain).navigationTitle("Moderation").navigationBarTitleDisplayMode(.inline)
  }
}

private struct ReportCase: View {
  let report: Report
  let updated: () -> Void
  @State private var resolution: String?
  @State private var deleting = false
  @State private var error: String?
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    List {
      if let resolution {
        Label(resolution == "sustained" ? "Report upheld" : "Report dismissed", systemImage: "checkmark.circle")
      } else {
        Text(report.reason.capitalized).font(.headline)
        Text("Reported by @\(report.reporter.username)")
        if let description = report.description { Text(description) }
        NavigationLink("View reported post") { PostScreen(id: report.postId) }
        if report.status == "pending" {
          ForEach(["dismissed", "sustained"], id: \.self) { status in
            TaskButton(title: status == "dismissed" ? "Dismiss report" : "Uphold and mark sensitive") {
              try await API.change("admin/reports/\(report.id)", ["status": status], method: "PATCH")
              resolution = status
            }
          }
        }
        Button("Delete post", role: .destructive) { deleting = true }
      }
    }.listStyle(.plain).navigationTitle("Report details").onDisappear { if resolution != nil { updated() } }
      .confirmationDialog("Delete this reported discovery?", isPresented: $deleting) {
        Button("Delete discovery", role: .destructive) {
          Task {
            do { try await API.change("admin/posts/\(report.postId)", method: "DELETE"); updated(); dismiss() }
            catch { self.error = error.localizedDescription }
          }
        }
      }.errorAlert($error)
  }
}
