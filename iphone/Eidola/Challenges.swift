import PencilKit
import SwiftUI

struct ChallengesScreen: View {
  @State private var filter = "all"
  @State private var creating = false
  @State private var loadedPhotos: Set<Int> = []
  @State private var published: Int?
  @State private var revision = 0
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        SectionTabs(titles: ["All", "Drawing", "Text"], values: ["all", "draw", "text"], selection: $filter)
        PagedRows(path: "challenges", query: filter == "all" ? [:] : ["type": filter],
                  refreshID: revision, gridColumns: 2, emptyTitle: "No challenges yet", emptyButton: "Create a challenge", onEmpty: { creating = true }) { (post: Post) in
          NavigationLink { PostScreen(id: post.id) } label: {
            VStack(alignment: .leading, spacing: 5) {
              DiscoveryThumbnail(post: post, ratio: 0.90) { loadedPhotos.insert(post.id) }.clipShape(RoundedRectangle(cornerRadius: 6))
              Text(post.title ?? post.address ?? "What do you see?").font(.custom("DMSans-Bold", size: 14, relativeTo: .subheadline)).lineLimit(2)
              Text([post.challengeType == "text" ? "Text" : "Drawing", post.challengeDifficulty?.capitalized]
                .compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
              if post.hasSubmitted == true { Label("Completed", systemImage: "checkmark.circle").font(.caption) }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 3).padding(.bottom, 12)
          }.buttonStyle(.plain).accessibilityIdentifier("eidola.challenge.\(post.id)")
            .accessibilityValue(loadedPhotos.contains(post.id) ? "Photo loaded" : "Photo loading")
        }
      }.padding(.horizontal, 14)
    }.navigationTitle("Challenges").navigationBarTitleDisplayMode(.inline).refreshable { revision += 1 }
      .toolbar { Button { creating = true } label: { Label("New challenge", systemImage: "plus") } }
      .fullScreenCover(isPresented: $creating) {
        NavigationStack { Composer(startsAsChallenge: true) { id in creating = false; published = id; revision += 1 } }
      }
      .navigationDestination(item: $published) { PostScreen(id: $0) }
  }
}

struct ChallengePreview: View {
  let post: Post
  let expand: () -> Void
  let updated: () -> Void
  var body: some View {
    if post.hasSubmitted == true { ChallengeDetail(post: post, updated: updated) }
    else {
      VStack(alignment: .leading, spacing: 16) {
        Text("What do you see?").font(.custom("DMSans-Bold", size: 23, relativeTo: .title2))
        Text("Submit your interpretation to reveal the original and the other entries.").font(.subheadline)
        if let n = post.submissionsCount { Text("\(n) entries").font(.caption).foregroundStyle(.secondary) }
        NavigationLink { ChallengeDetail(post: post, updated: updated).onAppear(perform: expand) } label: {
          Text(post.challengeType == "text" ? "Write your answer" : "Draw your answer")
        }.buttonStyle(SolidAction())
        Spacer()
      }.padding(20).navigationTitle("Challenge").navigationBarTitleDisplayMode(.inline)
    }
  }
}

struct ChallengeDetail: View {
  let post: Post
  let updated: () -> Void
  @State private var text = ""
  @State private var drawing = PKDrawing()
  @State private var score: Score?
  @State private var revealed = false
  @State private var practicing = false
  var path: String { "challenges/\(post.id)" }
  var isText: Bool { post.challengeType == "text" }
  var completed: Bool { score != nil || post.hasSubmitted == true }
  var title: String { completed && !practicing ? "Challenge result" : isText ? "Text challenge" : "Drawing challenge" }

  func submit(_ body: [String: Any]) async throws {
    if practicing { practicing = false; return }
    score = try await API.write("\(path)/submit", body)
    updated()
  }

  var body: some View {
    Group {
      if post.isNsfw == true && !revealed {
        Button("Show sensitive challenge") { revealed = true }
      } else if completed && !practicing { results }
      else {
        VStack(spacing: 0) {
          if practicing { Text("Practice · unranked").font(.footnote.bold()).padding(8) }
          if isText {
            ScrollView {
              Photo(url: post.imageUrl)
              VStack(alignment: .leading, spacing: 12) {
                Text("What do you see?").font(.headline)
                TextField("Your interpretation", text: $text, axis: .vertical).accessibilityIdentifier("challenge.answer").lineLimit(3...6).textFieldStyle(.roundedBorder)
                TaskButton(title: practicing ? "View original" : "Submit answer") {
                  try await submit(["textGuess": text])
                }.buttonStyle(SolidAction()).disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
              }.padding()
            }
          } else {
            Resource(load: {
              let (data, response) = try await URLSession.shared.data(from: post.imageUrl)
              guard (response as? HTTPURLResponse)?.statusCode == 200, let image = UIImage(data: data)
              else { throw ServiceError(message: "Couldn’t open the challenge photo.") }
              return image
            }) { photo in
              VStack(spacing: 0) {
                InkStudio(photo: photo, drawing: $drawing)
                TaskButton(title: practicing ? "View original" : "Submit drawing") {
                  guard let payload = try InkStudio.payload(photo: photo, drawing: drawing) else { return }
                  try await submit(["drawingData": payload])
                }.buttonStyle(SolidAction()).disabled(drawing.strokes.isEmpty).padding(.horizontal)
              }
            }
          }
          rankingLink.padding(10)
        }
      }
    }.navigationTitle(title).navigationBarTitleDisplayMode(.inline)
  }

  private var rankingLink: some View {
    NavigationLink {
      Resource(load: { try await API.fetch(completed ? "\(path)/submissions" : "\(path)/leaderboard") }) { (result: Results) in
        List {
          if result.submissions.isEmpty { ContentUnavailableView("No entries yet", systemImage: "flag") }
          ForEach(result.submissions) { entry in
            NavigationLink {
              if completed { InterpretationViewer(url: post.imageUrl, drawing: entry.drawingData, caption: entry.textGuess, title: "@\(entry.user.username) · #\(entry.rank)") }
              else { ProfileScreen(username: entry.user.username) }
            } label: { EntryRank(entry: entry) }
          }
        }.listStyle(.plain)
      }.navigationTitle("Leaderboard")
    } label: { Label("Leaderboard", systemImage: "list.number").font(.custom("DMSans-Bold", size: 14, relativeTo: .subheadline)) }
  }

  private var results: some View {
    Resource(load: { try await API.fetch("\(path)/submissions") }) { (result: Results) in
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          NavigationLink {
            InterpretationViewer(url: post.imageUrl, drawing: result.original?.drawingData, caption: result.original?.caption, title: "Original interpretation")
          } label: { Photo(url: post.imageUrl, drawing: result.original?.drawingData) }
          VStack(alignment: .leading, spacing: 14) {
            if let score {
              Text("Rank #\(score.rank) · +\(score.points) points").font(.headline)
              if let match = score.similarityScore { Text("\(match.value.formatted(.percent.precision(.fractionLength(0)))) match") }
            }
            Text("Original interpretation").font(.headline)
            if let caption = result.original?.caption { Text(caption) }
            NavigationLink {
              EntryGallery(post: post, entries: result.submissions)
            } label: { ActionLine(title: "Other interpretations", detail: "\(result.submissions.count) entries", icon: "square.grid.2x2") }
            rankingLink
            Button("Practice again") { text = ""; drawing = PKDrawing(); practicing = true }.frame(minHeight: 44)
          }.padding(.horizontal)
        }
      }
    }
  }
}

private struct EntryRank: View {
  let entry: Submission
  var body: some View {
    HStack {
      Text("#\(entry.rank)").font(.caption.bold())
      Text(entry.isOwn == true ? "You" : "@\(entry.user.username)").font(.custom("DMSans-Bold", size: 14, relativeTo: .subheadline)).lineLimit(1)
      Spacer()
      if let score = entry.similarityScore { Text(score.value.formatted(.percent.precision(.fractionLength(0)))).font(.caption) }
    }
  }
}

private struct EntryGallery: View {
  let post: Post
  let entries: [Submission]
  var body: some View {
    ScrollView {
      if entries.isEmpty { ContentUnavailableView("No entries yet", systemImage: "flag") }
      LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: post.challengeType == "text" ? 1 : 2), spacing: 16) {
        ForEach(entries) { entry in
          NavigationLink {
            InterpretationViewer(url: post.imageUrl, drawing: entry.drawingData, caption: entry.textGuess, title: "@\(entry.user.username) · #\(entry.rank)")
          } label: {
            VStack(alignment: .leading, spacing: 8) {
              if post.challengeType != "text" { Photo(url: post.imageUrl, drawing: entry.drawingData) }
              EntryRank(entry: entry)
              if let text = entry.textGuess { Text(text).font(.subheadline) }
            }
          }.buttonStyle(.plain)
        }
      }.padding()
    }.navigationTitle("Interpretations")
  }
}

private struct InterpretationViewer: View {
  let url: URL
  let drawing: Drawing?
  let caption: String?
  let title: String
  var body: some View {
    VStack {
      Spacer()
      Photo(url: url, drawing: drawing)
      Spacer()
      if let caption { Text(caption).padding() }
    }.frame(maxWidth: .infinity).background(.black).foregroundStyle(.white)
      .navigationTitle(title).toolbarColorScheme(.dark, for: .navigationBar)
  }
}
