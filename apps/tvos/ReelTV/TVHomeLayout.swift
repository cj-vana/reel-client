import Foundation
import Observation
import SwiftUI

/// Home rows in display order. Each row remembers the card that last had focus.
enum TVHomeRow: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case resume, next, movies, series, episodes, seerrTrending

    var id: String { rawValue }

    var title: String {
        switch self {
        case .resume: "Continue watching"
        case .next: "Up next"
        case .movies: "Recently added movies"
        case .series: "Recently added series"
        case .episodes: "New episodes"
        case .seerrTrending: "Trending on Seerr"
        }
    }

    var symbol: String {
        switch self {
        case .resume: "play.circle"
        case .next: "arrow.right.circle"
        case .movies: "film"
        case .series: "tv"
        case .episodes: "sparkles.tv"
        case .seerrTrending: "flame"
        }
    }

    static let defaultOrder: [TVHomeRow] = [.resume, .next, .movies, .series, .episodes, .seerrTrending]
}

struct TVHomeLayoutPreferences: Codable, Equatable, Sendable {
    var order: [TVHomeRow]
    var hidden: Set<TVHomeRow>

    init(order: [TVHomeRow] = TVHomeRow.defaultOrder, hidden: Set<TVHomeRow> = []) {
        self.order = order
        self.hidden = hidden
    }

    var validated: TVHomeLayoutPreferences {
        var seen: Set<TVHomeRow> = []
        var cleanOrder = order.filter { seen.insert($0).inserted }
        for row in TVHomeRow.defaultOrder where seen.insert(row).inserted {
            cleanOrder.append(row)
        }
        var cleanHidden = hidden.intersection(Set(TVHomeRow.defaultOrder))
        // Never leave the user with zero rows on Home.
        if cleanHidden.count >= cleanOrder.count {
            cleanHidden.remove(cleanOrder[0])
        }
        return TVHomeLayoutPreferences(order: cleanOrder, hidden: cleanHidden)
    }

    var visibleRows: [TVHomeRow] {
        let valid = validated
        return valid.order.filter { !valid.hidden.contains($0) }
    }
}

@MainActor @Observable final class TVHomeLayoutStore {
    private(set) var preferences = TVHomeLayoutPreferences()
    @ObservationIgnored private var accountID: String?
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var orderedRows: [TVHomeRow] { preferences.validated.order }
    var visibleRows: [TVHomeRow] { preferences.visibleRows }
    var isDefault: Bool { preferences.validated == TVHomeLayoutPreferences() }

    func isHidden(_ row: TVHomeRow) -> Bool {
        preferences.validated.hidden.contains(row)
    }

    func canHide(_ row: TVHomeRow) -> Bool {
        let valid = preferences.validated
        return valid.hidden.contains(row) || valid.visibleRows.count > 1
    }

    func activate(accountID: String?) {
        self.accountID = accountID
        guard let accountID,
              let data = defaults.data(forKey: storageKey(accountID)),
              let decoded = try? JSONDecoder().decode(TVHomeLayoutPreferences.self, from: data) else {
            preferences = TVHomeLayoutPreferences()
            return
        }
        preferences = decoded.validated
    }

    func moveUp(_ row: TVHomeRow) {
        var updated = preferences.validated
        guard let index = updated.order.firstIndex(of: row), index > 0 else { return }
        updated.order.swapAt(index, index - 1)
        apply(updated)
    }

    func moveDown(_ row: TVHomeRow) {
        var updated = preferences.validated
        guard let index = updated.order.firstIndex(of: row), index + 1 < updated.order.count else { return }
        updated.order.swapAt(index, index + 1)
        apply(updated)
    }

    func setOrder(_ rows: [TVHomeRow]) {
        var updated = preferences.validated
        updated.order = rows
        apply(updated.validated)
    }

    func setHidden(_ row: TVHomeRow, hidden: Bool) {
        var updated = preferences.validated
        if hidden {
            guard updated.visibleRows.count > 1 else { return }
            updated.hidden.insert(row)
        } else {
            updated.hidden.remove(row)
        }
        apply(updated.validated)
    }

    func reset() {
        apply(TVHomeLayoutPreferences())
    }

    func clear(accountID: String) {
        defaults.removeObject(forKey: storageKey(accountID))
        if self.accountID == accountID {
            preferences = TVHomeLayoutPreferences()
        }
    }

    private func apply(_ value: TVHomeLayoutPreferences) {
        preferences = value.validated
        guard let accountID, let data = try? JSONEncoder().encode(preferences) else { return }
        defaults.set(data, forKey: storageKey(accountID))
    }

    private func storageKey(_ accountID: String) -> String {
        "tvHomeLayout.v1|" + accountID
    }
}

struct TVHomeLayoutEditorView: View {
    @Environment(TVCoordinator.self) private var coordinator
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 36) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Customize Home")
                            .font(.system(size: 52, weight: .bold))
                            .tracking(-0.6)
                            .accessibilityIdentifier("homeLayoutEditorTitle")
                        Text("Choose the order of your Home shelves or hide rows you don’t use.")
                            .font(.system(size: 26))
                            .foregroundStyle(Color.tvMuted)
                    }
                    Spacer(minLength: 40)
                    HStack(spacing: 20) {
                        Button("Reset to default") { coordinator.homeLayout.reset() }
                            .disabled(coordinator.homeLayout.isDefault)
                            .accessibilityIdentifier("resetHomeLayout")
                        Button("Done") { dismiss() }
                            .accessibilityIdentifier("closeHomeLayout")
                    }
                    .font(.system(size: 24, weight: .semibold))
                }
                .focusSection()

                VStack(alignment: .leading, spacing: 20) {
                    let rows = coordinator.homeLayout.orderedRows
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        let hidden = coordinator.homeLayout.isHidden(row)
                        HStack(spacing: 28) {
                            Image(systemName: row.symbol)
                                .font(.system(size: 30, weight: .medium))
                                .foregroundStyle(hidden ? Color.tvTertiary : Color.reelBlue)
                                .frame(width: 44)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(row.title)
                                    .font(.system(size: 28, weight: .semibold))
                                    .foregroundStyle(hidden ? Color.tvMuted : Color.reelText)
                                Text(rowSubtitle(row: row, index: index, hidden: hidden))
                                    .font(.system(size: 22))
                                    .foregroundStyle(Color.tvTertiary)
                            }
                            Spacer()
                            Button {
                                coordinator.homeLayout.moveUp(row)
                            } label: {
                                Label("Move up", systemImage: "arrow.up")
                            }
                            .disabled(index == 0)
                            .accessibilityIdentifier("homeRowUp-" + row.rawValue)

                            Button {
                                coordinator.homeLayout.moveDown(row)
                            } label: {
                                Label("Move down", systemImage: "arrow.down")
                            }
                            .disabled(index + 1 >= rows.count)
                            .accessibilityIdentifier("homeRowDown-" + row.rawValue)

                            Button(hidden ? "Show" : "Hide") {
                                coordinator.homeLayout.setHidden(row, hidden: !hidden)
                            }
                            .disabled(!hidden && !coordinator.homeLayout.canHide(row))
                            .accessibilityIdentifier("homeRowToggle-" + row.rawValue)
                        }
                        .font(.system(size: 23, weight: .semibold))
                        .padding(.horizontal, 32)
                        .padding(.vertical, 22)
                        .background(Color.reelSurface, in: RoundedRectangle(cornerRadius: TVLayout.artworkRadius, style: .continuous))
                        .focusSection()
                    }
                }
            }
            .frame(maxWidth: 1440, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, TVLayout.margin)
            .padding(.vertical, 60)
        }
        .scrollClipDisabled()
        .ignoresSafeArea(edges: .horizontal)
        .background(Color.reelBackground.ignoresSafeArea())
        .onExitCommand { dismiss() }
    }

    private func rowSubtitle(row: TVHomeRow, index: Int, hidden: Bool) -> String {
        if hidden { return "Hidden on Home" }
        if row == .seerrTrending && !coordinator.seerr.isConnected {
            return "Position \(index + 1) · Shown when Seerr is connected"
        }
        return "Position \(index + 1)"
    }
}
