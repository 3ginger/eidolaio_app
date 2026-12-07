import Foundation

// Run alongside Models.swift with swiftc, on macOS or Linux.
@main
enum Contracts {
    static func main() throws {
        for link in ["https://eidola.io/post/73", "io.eidola.app://post/73"] {
            precondition(sharedDiscoveryID(URL(string: link)!) == 73)
        }
        for link in ["https://eidola.io/sso-callback", "https://other.invalid/post/73", "https://eidola.io/post/0", "https://eidola.io/post/73/other"] {
            precondition(sharedDiscoveryID(URL(string: link)!) == nil)
        }
        let decoder = JSONDecoder()
        let historical = Data(#"""
          {"posts":[{"id":3,"imageUrl":"https://example.org/photo.jpg",
            "userDrawing":{"version":"6.9.0","objects":[],"dataUrl":"data:image/png;base64,AQID"},
            "user":{"username":"earlier"},"location":{"lat":0,"lng":0}}],
            "page":1,"hasMore":false}
          """#.utf8)
        let postPage = try decoder.decode(Page<Post>.self, from: historical)
        precondition(postPage.items.first?.userDrawing?.imageBytes == Data([1,2,3]))
        precondition(postPage.items.first?.author == "earlier" && !postPage.hasMore)

        let compact = Data(#"{"challenges":[{"id":1,"imageUrl":"https://example.org/a","hasSubmitted":false}],"hasMore":true}"#.utf8)
        let challenges = try decoder.decode(Page<Post>.self, from: compact)
        precondition(challenges.items.first?.hasSubmitted == false && challenges.hasMore)

        let results = Data(#"{"submissions":[{"id":1,"rank":1,"similarityScore":"0.7","user":{"username":"a"},"drawingData":null}]}"#.utf8)
        let leaderboard = try decoder.decode(Results.self, from: results)
        precondition(leaderboard.submissions.first?.similarityScore?.value == 0.7)

        let notification = Data(#"{"notifications":[{"id":9,"isRead":false,"actor":null,"post":null}],"hasMore":false}"#.utf8)
        let notices = try decoder.decode(Page<Notice>.self, from: notification)
        precondition(notices.items.first?.id == 9)
        let counts = Data(#"{"totalPosts":"14","totalUsers":3,"pendingReports":0,"flaggedPosts":"2"}"#.utf8)
        let stats = try decoder.decode(Stats.self, from: counts)
        precondition(stats.totalPosts.value == 14 && stats.flaggedPosts.value == 2)
        print("Drawing, challenge, leaderboard, notification and moderation contracts passed.")
    }
}
