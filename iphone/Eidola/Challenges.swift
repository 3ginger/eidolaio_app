import PencilKit
import SwiftUI

struct ChallengesScreen: View {
    @State private var filter = "all"
    @State private var revision = 0
    var body: some View {
        ScrollView {
          LazyVStack(spacing:12) {
            Picker("Answer type", selection: $filter) {
                Text("All").tag("all")
                Text("Drawing").tag("draw")
                Text("Text").tag("text")
            }.pickerStyle(.segmented)
            PagedRows(path: "challenges", query: filter == "all" ? [:] : ["type": filter], refreshID: revision) {
                (post: Post) in
                NavigationLink {
                    PostScreen(id: post.id)
                } label: {
                    VStack(alignment: .leading,spacing:0) {
                        DiscoveryThumbnail(post:post,ratio:16/9)
                            .overlay(alignment:.topLeading) {
                                Label(post.challengeType == "draw" ? "Draw" : "Guess",systemImage:post.challengeType == "draw" ? "pencil" : "textformat")
                                    .font(.caption.bold()).padding(6).background(.regularMaterial,in:Capsule()).padding(8)
                            }.overlay(alignment:.topTrailing) {
                                if let difficulty=post.challengeDifficulty { Text(difficulty.capitalized).font(.caption.bold())
                                    .padding(6).background(.regularMaterial,in:Capsule()).padding(8) }
                            }
                        VStack(alignment:.leading,spacing:6) {
                            Text(post.title ?? "What do you see?").font(.headline)
                            HStack {
                                Text("by @"+(post.author ?? "")); Spacer()
                                Text("\(post.submissionsCount ?? 0) submissions")
                            }.font(.caption).foregroundStyle(.secondary)
                            if post.hasSubmitted == true { Label("Completed",systemImage:"checkmark.circle.fill").foregroundStyle(.green) }
                        }.padding(12)
                    }.background(Color(.secondarySystemBackground),in:RoundedRectangle(cornerRadius:16))
                        .clipShape(RoundedRectangle(cornerRadius:16))
                }
            }
          }.padding(.horizontal)
        }.navigationTitle("Challenges").refreshable { revision += 1 }
    }
}

struct ChallengeDetail: View {
    let post: Post
    let updated: () -> Void
    @State private var text = ""
    @State private var drawing = PKDrawing()
    @State private var score: Score?
    @State private var showingRanks = false
    @State private var revealed = false
    var path: String { "challenges/\(post.id)" }

    func submit(_ body: [String: Any]) async throws {
        score = try await API.write("\(path)/submit", body)
        updated()
    }
    var body: some View {
        List {
            if let score { Text("Rank #\(score.rank) · +\(score.points) points").font(.headline) }
            if post.hasSubmitted == true || score != nil {
                Resource(load: { try await API.fetch("\(path)/submissions") }) { (result: Results) in
                    Section("Original interpretation") {
                        Photo(url: post.imageUrl, drawing: result.original?.drawingData, sensitive: post.isNsfw == true)
                        if let caption = result.original?.caption { Text(caption) }
                    }
                    Section("Entries") { entries(result.submissions) }
                }
            } else if post.isNsfw == true && !revealed {
                Button("Show sensitive challenge") { revealed = true }
            } else if post.challengeType == "text" {
                Photo(url: post.imageUrl)
                TextField("What do you see?", text: $text, axis: .vertical)
                TaskButton(title: "Submit answer") { try await submit(["textGuess": text]) }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } else {
                Resource(load: {
                    let (data, response) = try await URLSession.shared.data(from: post.imageUrl)
                    guard (response as? HTTPURLResponse)?.statusCode == 200, let image = UIImage(data: data) else {
                        throw ServiceError(message: "Couldn’t open the challenge photo.")
                    }
                    return image
                }) { photo in
                    InkStudio(photo: photo, drawing: $drawing)
                    TaskButton(title: "Submit drawing") {
                        guard let payload = try InkStudio.payload(photo: photo, drawing: drawing) else { return }
                        try await submit(["drawingData": payload])
                    }.disabled(drawing.strokes.isEmpty)
                }
            }
            DisclosureGroup("Leaderboard", isExpanded: $showingRanks) {
                if showingRanks {
                    Resource(load: { try await API.fetch("\(path)/leaderboard") }) { (result: Results) in
                        entries(result.submissions)
                    }
                }
            }
        }.navigationTitle(post.challengeType == "draw" ? "Drawing challenge" : "Text challenge")
    }
    @ViewBuilder func entries(_ submissions: [Submission]) -> some View {
        if submissions.isEmpty { Text("No entries yet.") }
        ForEach(submissions) { entry in
            VStack(alignment: .leading) {
                NavigationLink("#\(entry.rank) · @\(entry.user.username)") {
                    ProfileScreen(username: entry.user.username)
                }
                if let value = entry.similarityScore {
                    Text(value.value.formatted(.percent.precision(.fractionLength(0))))
                }
                if let guess = entry.textGuess { Text(guess) }
                if let ink = entry.drawingData {
                    Photo(url: post.imageUrl, drawing: ink, sensitive: post.isNsfw == true)
                }
            }
        }
    }
}
