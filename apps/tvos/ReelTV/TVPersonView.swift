import Foundation
import Observation
import SwiftUI

@MainActor @Observable final class TVPersonStore {
    private(set) var items: [MediaItem] = []
    private(set) var personDetail: MediaItem?
    private(set) var loading = false
    private(set) var error: String?
    @ObservationIgnored private var generation = UUID()

    func load(person: Person, api: JellyfinAPI) async {
        let current = UUID()
        generation = current
        loading = true
        error = nil
        items = []
        personDetail = nil
        defer { if generation == current { loading = false } }

        async let creditsRequest: ItemPage = api.page("Items", query: [
            "personIds": person.Id,
            "recursive": "true",
            "includeItemTypes": "Movie,Series",
            "sortBy": "ProductionYear,SortName",
            "sortOrder": "Descending,Ascending",
            "limit": "120"
        ])
        async let detailRequest: MediaItem? = try? api.item(person.Id)

        do {
            let page = try await creditsRequest
            let detail = await detailRequest
            try Task.checkCancellation()
            guard generation == current else { return }
            var seen: Set<String> = []
            items = page.Items.filter { seen.insert($0.id).inserted }
            personDetail = detail
        } catch is CancellationError {
        } catch {
            if generation == current {
                self.error = error.localizedDescription
            }
        }
    }

    func cancel() {
        generation = UUID()
        loading = false
    }
}

struct TVPersonView: View {
    let person: Person
    @Environment(TVCoordinator.self) private var coordinator
    @State private var store = TVPersonStore()
    @State private var refresh = 0

    private var summaryLine: String {
        let movies = store.items.filter { $0.Type == "Movie" }.count
        let series = store.items.filter { $0.Type == "Series" }.count
        var parts: [String] = []
        if let role = person.Role?.trimmingCharacters(in: .whitespacesAndNewlines), !role.isEmpty {
            parts.append(role)
        }
        if movies > 0 { parts.append(movies == 1 ? "1 movie" : "\(movies) movies") }
        if series > 0 { parts.append(series == 1 ? "1 series" : "\(series) series") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 44) {
                header
                content
            }
            .padding(.horizontal, TVLayout.margin)
            .padding(.top, 48)
            .padding(.bottom, 90)
        }
        .scrollClipDisabled()
        .ignoresSafeArea(edges: .horizontal)
        .background(Color.reelBackground.ignoresSafeArea())
        .onDisappear { store.cancel() }
        .task(id: "\(person.Id)|\(coordinator.session.revision)|\(coordinator.localServers.endpointRevision)|\(refresh)") {
            guard let api = coordinator.activeAPI else { return }
            await store.load(person: person, api: api)
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 44) {
            TVPersonArtwork(person: person, pixels: 480)
                .frame(width: 220, height: 300)
                .clipShape(RoundedRectangle(cornerRadius: TVLayout.artworkRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: TVLayout.artworkRadius, style: .continuous).strokeBorder(Color.tvHairline, lineWidth: 1))

            VStack(alignment: .leading, spacing: 14) {
                Text(person.Name)
                    .font(.system(size: 56, weight: .bold))
                    .tracking(-0.8)
                    .lineLimit(2)
                    .foregroundStyle(Color.reelText)
                    .accessibilityIdentifier("personTitle")
                if !summaryLine.isEmpty {
                    Text(summaryLine)
                        .font(.system(size: 26, weight: .medium))
                        .foregroundStyle(Color.tvMuted)
                }
                if let overview = store.personDetail?.Overview?.trimmingCharacters(in: .whitespacesAndNewlines), !overview.isEmpty {
                    Text(overview)
                        .font(.system(size: 24))
                        .foregroundStyle(Color.reelText.opacity(0.8))
                        .lineLimit(4)
                        .frame(maxWidth: 1080, alignment: .leading)
                }
            }
            .padding(.top, 12)
        }
    }

    @ViewBuilder private var content: some View {
        if store.loading && store.items.isEmpty {
            TVSkeletonGrid(wide: false)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Loading filmography.")
                .accessibilityIdentifier("personLoading")
        } else if let error = store.error, store.items.isEmpty {
            TVFailure(title: "Filmography couldn’t load.", message: error) { refresh += 1 }
                .accessibilityIdentifier("personFailure")
        } else if store.items.isEmpty {
            TVEmpty(
                title: "No titles in your library.",
                message: "Nothing in this Jellyfin library currently lists \(person.Name).",
                symbol: "person.crop.rectangle"
            )
            .accessibilityIdentifier("personEmpty")
        } else {
            VStack(alignment: .leading, spacing: 24) {
                Text("In your library")
                    .font(.system(size: 32, weight: .bold))
                    .tracking(-0.3)
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 230, maximum: 310), spacing: 35, alignment: .top)],
                    alignment: .leading,
                    spacing: 40
                ) {
                    ForEach(store.items) { item in
                        TVCard(item: item, wide: false, action: { coordinator.detail(item) })
                    }
                }
                .focusSection()
                .accessibilityIdentifier("personGrid")
            }
        }
    }
}
