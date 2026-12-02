import ClerkKit
import SwiftUI

struct ProfileScreen: View {
  let username: String?
  @State private var revision = 0
  @State private var tab = "Posts"
  var body: some View {
    Resource(
      key: "\(username ?? "me")-\(revision)",
      load: {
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
                  .background(
                    LinearGradient(
                      colors: [.orange, .purple], startPoint: .topLeading, endPoint: .bottomTrailing
                    ))
              }
            }.frame(width: 76, height: 76).clipShape(Circle()).shadow(radius: 2)
            Spacer()
            if username == nil {
              NavigationLink {
                SettingsScreen(profile: user) { revision += 1 }
              } label: {
                Image(systemName: "gearshape").padding(10).background(.thinMaterial, in: Circle())
              }.accessibilityLabel("Settings")
            }
          }
          Text(user.displayName ?? user.username).font(.title2.bold())
          Text("@\(user.username)").foregroundStyle(.secondary)
          if let bio = user.bio { Text(bio) }
          HStack {
            stat("Posts", user.postsCount)
            stat("Followers", user.followersCount)
            stat("Following", user.followingCount)
            stat("Points", user.points)
          }
          if username == nil {
            NavigationLink("Upload status") { UploadStatusScreen() }
            if user.isAdmin == true { NavigationLink("Moderation") { AdminScreen() } }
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
          Picker("Discoveries", selection: $tab) {
            ForEach(["Posts", "Challenges", "Check-ins"], id: \.self) { Text($0).tag($0) }
          }.pickerStyle(.segmented)
          PagedRows(
            path: "user/\(user.username)/posts", refreshID: revision, gridColumns: 3,
            accepts: { (post: Post) in
              tab == "Posts" || post.type == (tab == "Challenges" ? "challenge" : "persistent")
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
      }.navigationTitle("Profile").refreshable { revision += 1 }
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

private struct UploadStatusScreen: View {
  private struct Upload: Decodable, Identifiable {
    let key, status, createdAt: String
    var id: String { key }
  }
  @State private var revision = 0
  var body: some View {
    Resource(key: String(revision), load: { try await API.fetch("upload/status") }) {
      (uploads: [Upload]) in
      List {
        if uploads.isEmpty { Text("No pending or rejected uploads.") }
        ForEach(uploads) { upload in
          VStack(alignment: .leading, spacing: 4) {
            Label(
              upload.status == "rejected" ? "Rejected" : "Checking photo",
              systemImage: upload.status == "rejected" ? "nosign" : "clock")
            Text(displayDate(upload.createdAt)).font(.caption).foregroundStyle(.secondary)
            if upload.status == "pending" {
              TaskButton(title: "Check again") {
                try await API.change("upload/\(upload.key)/retry")
                revision += 1
              }
            }
          }
        }
      }.refreshable { revision += 1 }
    }.navigationTitle("Upload status")
  }
}

struct SettingsScreen: View {
  let profile: Profile
  let updated: () -> Void
  @State private var username: String
  @State private var displayName: String
  @State private var bio: String
  @State private var interests: Set<String>
  @State private var status = ""
  @Environment(Clerk.self) private var clerk

  init(profile: Profile, updated: @escaping () -> Void) {
    self.profile = profile
    self.updated = updated
    _username = State(initialValue: profile.username)
    _displayName = State(initialValue: profile.displayName ?? "")
    _bio = State(initialValue: profile.bio ?? "")
    _interests = State(initialValue: Set(profile.interests ?? []))
  }

  var body: some View {
    List {
      NavigationLink {
        Form {
          TextField("Username", text: $username).textInputAutocapitalization(.never)
            .autocorrectionDisabled()
          TextField("Display name", text: $displayName)
          TextField("Bio", text: $bio, axis: .vertical)
          TaskButton(title: "Save profile") {
            try await API.change(
              "user/me", ["username": username, "displayName": displayName, "bio": bio],
              method: "PATCH")
            updated()
            status = "Profile saved."
          }.disabled(username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          if status == "Profile saved." { Text(status) }
        }.navigationTitle("Edit Profile")
      } label: {
        Label("Edit Profile", systemImage: "person")
      }
      NavigationLink {
        Form {
          Resource(load: { try await API.fetch("user/tags/all") }) { (tags: [Tag]) in
            ForEach(tags) { tag in
              Toggle(
                tag.name,
                isOn: Binding(
                  get: { interests.contains(tag.name) },
                  set: { enabled in
                    if enabled { interests.insert(tag.name) } else { interests.remove(tag.name) }
                  }))
            }
          }
          TaskButton(title: "Save interests") {
            try await API.change(
              "user/me/interests", ["interests": interests.sorted()], method: "PUT")
            updated()
            status = "Interests saved."
          }
          if status == "Interests saved." { Text(status) }
        }.navigationTitle("Interests")
      } label: {
        Label("Interests", systemImage: "tag")
      }
      TaskButton(title: "Sign out", icon: "rectangle.portrait.and.arrow.right", role: .destructive)
      { try await clerk.auth.signOut() }
    }.navigationTitle("Settings")
  }
}

struct NotificationsScreen: View {
  @State private var revision = 0
  var body: some View {
    List {
      TaskButton(title: "Mark all as read") {
        try await API.change("notifications/read-all")
        revision += 1
      }
      PagedRows(path: "notifications", refreshID: revision) { (notice: Notice) in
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
    }.navigationTitle("Notifications").refreshable { revision += 1 }
  }
}

struct AdminScreen: View {
  @State private var filter = "pending"
  @State private var revision = 0
  @State private var deletion: Int?
  @State private var error: String?
  var body: some View {
    List {
      Resource(key: "\(revision)", load: { try await API.fetch("admin/stats") }) { (stats: Stats) in
        Section("Overview") {
          LabeledContent("Users", value: "\(Int(stats.totalUsers.value))")
          LabeledContent("Posts", value: "\(Int(stats.totalPosts.value))")
          LabeledContent("Pending reports", value: "\(Int(stats.pendingReports.value))")
          LabeledContent("Flagged posts", value: "\(Int(stats.flaggedPosts.value))")
        }
      }
      Picker("Reports", selection: $filter) {
        Text("Pending").tag("pending")
        Text("All").tag("all")
      }.pickerStyle(.segmented)
      PagedRows(
        path: "admin/reports", query: filter == "all" ? [:] : ["status": filter],
        refreshID: revision
      ) {
        (report: Report) in
        VStack(alignment: .leading, spacing: 8) {
          Text("\(report.reason.capitalized) · \(report.status)").font(.headline)
          Text("Reported by @\(report.reporter.username)")
          if let description = report.description { Text(description) }
          NavigationLink("View reported post") { PostScreen(id: report.postId) }
          if report.status == "pending" {
            ForEach(["dismissed", "sustained"], id: \.self) { status in
              TaskButton(
                title: status == "dismissed" ? "Dismiss report" : "Uphold and mark sensitive"
              ) {
                try await API.change(
                  "admin/reports/\(report.id)", ["status": status], method: "PATCH")
                revision += 1
              }
            }
          }
          Button("Delete post", role: .destructive) { deletion = report.postId }
        }.buttonStyle(.borderless)
      }
    }.navigationTitle("Moderation")
      .confirmationDialog(
        "Delete this reported discovery?",
        isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } }),
        presenting: deletion
      ) { id in
        Button("Delete discovery", role: .destructive) {
          Task {
            do {
              try await API.change("admin/posts/\(id)", method: "DELETE")
              revision += 1
            } catch { self.error = error.localizedDescription }
          }
        }
      }.errorAlert($error)
  }
}
