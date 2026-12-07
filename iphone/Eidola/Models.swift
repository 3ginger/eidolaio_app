import Foundation

struct Person: Decodable {
    let username: String
    let displayName: String?
    let avatarUrl: URL?
}

struct Place: Codable, Equatable {
    let lat, lng: Double
}

struct Drawing: Codable {
    let dataUrl: String?
    var imageBytes: Data? {
        guard let url = dataUrl, url.hasPrefix("data:image/"),
            let comma = url.firstIndex(of: ",")
        else { return nil }
        return Data(base64Encoded: String(url[url.index(after: comma)...]))
    }
}

struct Post: Decodable, Identifiable {
    let id: Int
    let imageUrl: URL
    let thumbnailUrl: URL?
    let title, type, userCaption, address, expiresAt: String?
    let userDrawing: Drawing?
    let user: Person?
    let username: String?
    let tags: [String]?
    let location: Place?
    let likesCount, commentsCount, checkinsCount, submissionsCount, realCount, susCount, chainParentId: Int?
    let isNsfw, isLiked, isReal, isSus, isBusted, isOwner, hasSubmitted, isChallenge: Bool?
    let challengeType, challengeDifficulty: String?
    var name: String { title ?? userCaption ?? "Discovery" }
    var author: String? { user?.username ?? username }
}
struct Profile: Decodable {
    let username: String
    let avatarUrl: URL?
    let displayName, bio: String?
    let points, postsCount, followersCount, followingCount: Int
    let isAdmin, isFollowing: Bool?
    let interests: [String]?
}
struct Comment: Decodable, Identifiable {
    let id: Int
    let content: String
    let user: Person
    let likesCount: Int
    let isLiked: Bool?
}
struct Entry: Decodable, Identifiable {
    let id, position: Int
    let photoUrl: URL
    let userDrawing: Drawing?
    let createdAt, caption: String?
    let user: Person
}
struct Chain: Decodable { let entries: [Entry] }
struct Eligibility: Decodable {
    let canJoin: Bool
    let reason: String?
    let distance: Double?
}
struct Submission: Decodable, Identifiable {
    let isOwn: Bool?
    let id, rank: Int
    let drawingData: Drawing?
    let textGuess: String?
    let similarityScore: NumericValue?
    let user: Person
}
// PostgreSQL numeric and count columns can arrive as JSON numbers or strings.
struct NumericValue: Decodable {
    let value: Double
    init(from decoder: Decoder) throws {
        let field = try decoder.singleValueContainer()
        if let number = try? field.decode(Double.self) {
            value = number
        } else if let number = Double(try field.decode(String.self)) {
            value = number
        } else {
            throw DecodingError.dataCorruptedError(in: field, debugDescription: "Invalid number")
        }
    }
}
struct Results: Decodable {
    struct Original: Decodable {
        let drawingData: Drawing?
        let caption: String?
    }
    let original: Original?
    let submissions: [Submission]
}
struct Score: Decodable {
    let rank, points: Int
    let similarityScore: NumericValue?
}
struct Tag: Decodable, Identifiable {
    let id: Int
    let name: String
}
struct Identifier: Decodable { let id: Int }
struct Notice: Decodable, Identifiable {
    let id: Int
    let message: String?
    let isRead: Bool
    let actor: Person?
    let post: Identifier?
}
struct Report: Decodable, Identifiable {
    let id, postId: Int
    let reason, status: String
    let description: String?
    let reporter: Person
}
struct Stats: Decodable { let totalPosts, totalUsers, pendingReports, flaggedPosts: NumericValue }
struct Page<Item: Decodable>: Decodable {
    let items: [Item]
    let hasMore: Bool
    private enum CodingKeys: String, CodingKey, CaseIterable {
        case posts, challenges, notifications, reports, hasMore
    }
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        hasMore = try fields.decode(Bool.self, forKey: .hasMore)
        guard let key = CodingKeys.allCases.first(where: { $0 != .hasMore && fields.contains($0) }) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Missing list"))
        }
        items = try fields.decode([Item].self, forKey: key)
    }
}

/// Public share links and the landing page’s explicit Open in Eidola action.
func sharedDiscoveryID(_ url: URL) -> Int? {
    let components = url.pathComponents.filter { $0 != "/" }
    let id: String
    switch (url.scheme?.lowercased(), url.host?.lowercased()) {
    case ("https", "eidola.io") where components.count == 2 && components.first == "post":
        id = components[1]
    case ("io.eidola.app", "post") where components.count == 1:
        id = components[0]
    default:
        return nil
    }
    guard id.allSatisfy({ $0.isASCII && $0.isNumber }), let value = Int(id), value > 0 else { return nil }
    return value
}
