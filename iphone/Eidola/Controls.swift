import SwiftUI

struct TaskButton: View {
    let title: String
    var icon: String?
    var role: ButtonRole?
    let action: () async throws -> Void
    @State private var busy = false
    @State private var failure: String?

    var body: some View {
        Button(role: role) {
            guard !busy else { return }
            busy = true
            Task {
                defer { busy = false }
                do { try await action() } catch { failure = error.localizedDescription }
            }
        } label: {
            if busy { ProgressView() } else if let icon { Label(title, systemImage: icon) } else { Text(title) }
        }
        .disabled(busy)
        .errorAlert($failure)
    }
}

extension View {
    func errorAlert(_ message: Binding<String?>) -> some View {
        alert(
            "Eidola",
            isPresented: Binding(
                get: { message.wrappedValue != nil },
                set: {
                    if !$0 { message.wrappedValue = nil }
                })
        ) {
            Button("OK") { message.wrappedValue = nil }
        } message: {
            Text(message.wrappedValue ?? "")
        }
    }
}

struct Resource<Value, Content: View>: View {
    var key = ""
    let load: () async throws -> Value
    @ViewBuilder let content: (Value) -> Content
    @State private var value: Value?
    @State private var error: String?
    @State private var retry = 0

    var body: some View {
        Group {
            if let value {
                content(value)
            } else if let error {
                ContentUnavailableView {
                    Label("Couldn’t load", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(error)
                } actions: {
                    Button("Try again") { retry += 1 }
                }
            } else {
                ProgressView()
            }
        }.task(id: "\(key)-\(retry)") {
            error = nil
            do {
                let response = try await load()
                try Task.checkCancellation()
                value = response
            } catch  where !Task.isCancelled {
                self.error = error.localizedDescription
                value = nil
            } catch {}
        }
    }
}

struct PagedRows<Item: Decodable & Identifiable, Row: View>: View where Item.ID == Int {
    let path: String
    var query: [String: String] = [:]
    var refreshID = 0
    var gridColumns: Int?
    var accepts: (Item) -> Bool = { _ in true }
    @ViewBuilder let row: (Item) -> Row
    @State private var items: [Item] = []
    @State private var page = 0
    @State private var more = false
    @State private var busy = false
    @State private var error: String?
    @State private var requestID = UUID()

    func fetch(reset: Bool) async {
        if !reset && busy { return }
        let id = UUID()
        requestID = id
        busy = true
        error = nil
        defer { if requestID == id { busy = false } }
        let next = reset ? 1 : page + 1
        do {
            var params = query
            params["page"] = String(next)
            let result: Page<Item> = try await API.fetch(path, params)
            guard requestID == id, !Task.isCancelled else { return }
            let previous = reset ? [] : items
            var ids = Set(previous.map(\.id))
            items = previous + result.items.filter { ids.insert($0.id).inserted }
            page = next
            more = result.hasMore
        } catch  where requestID == id && !Task.isCancelled { self.error = error.localizedDescription } catch {}
    }

    var body: some View {
        Section {
            if let gridColumns {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(),spacing: 2), count:gridColumns),spacing:2) {
                    ForEach(items.filter(accepts)) { item in row(item) }
                }
            } else { ForEach(items.filter(accepts)) { item in row(item) } }
            if busy {
                ProgressView()
            } else if let error {
                Text(error)
                Button("Try again") { Task { await fetch(reset: page == 0) } }
            } else {
                if items.filter(accepts).isEmpty { Text("Nothing here yet.").foregroundStyle(.secondary) }
                if more { Button("Load more") { Task { await fetch(reset: false) } } }
            }
        }
        .task(id: "\(path)-\(query.sorted { $0.key < $1.key })-\(refreshID)") {
            await fetch(reset: true)
        }
    }
}

struct Photo: View {
    let url: URL
    var drawing: Drawing?
    var sensitive = false
    @State private var reveal = false

    var body: some View {
        if sensitive && !reveal {
            Button {
                reveal = true
            } label: {
                Label("Show sensitive photo", systemImage: "eye.slash")
                    .frame(maxWidth: .infinity, minHeight: 130)
            }
        } else if let bytes = drawing?.imageBytes, let image = UIImage(data: bytes) {
            Image(uiImage: image).resizable().scaledToFit()
        } else {
            AsyncImage(url: drawing?.dataUrl.flatMap { $0.hasPrefix("https://") ? URL(string: $0) : nil } ?? url) { phase in
                switch phase {
                case .success(let image): image.resizable().scaledToFit()
                case .failure: Label("Photo unavailable", systemImage: "photo")
                default: ProgressView().frame(maxWidth: .infinity, minHeight: 100)
                }
            }
        }
    }
}


struct DiscoveryThumbnail: View {
    let post: Post
    var ratio: CGFloat = 1
    var body: some View {
        Color.clear.aspectRatio(ratio,contentMode:.fit).overlay {
            GeometryReader { frame in
                AsyncImage(url:post.thumbnailUrl ?? post.imageUrl) { image in image.resizable().scaledToFill() }
                    placeholder: { Color(.secondarySystemBackground) }
                    .frame(width:frame.size.width,height:frame.size.height)
                    .blur(radius:post.isNsfw == true ? 12 : 0).clipped()
            }
        }.clipped()
    }
}
