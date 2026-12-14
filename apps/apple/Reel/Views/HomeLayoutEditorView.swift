import SwiftUI

/// Sheet for reordering and toggling Home shelves and managing pinned Library filters or collections.
struct HomeLayoutEditorView: View {
    @Environment(Session.self) private var session
    @Environment(SeerrStore.self) private var seerr: SeerrStore?
    @Environment(\.dismiss) private var dismiss
    @State private var editMode: EditMode = .inactive
    private let store = HomePreferencesStore.shared

    private var accountID: String? { session.account?.id }
    private var config: HomeLayoutConfig { store.config(for: accountID) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(config.effectiveShelfOrder) { shelf in
                        HStack(spacing: 12) {
                            Image(systemName: shelf.symbol)
                                .font(.body.weight(.medium))
                                .foregroundStyle(Color.reelBlue)
                                .frame(width: 24)
                            Toggle(isOn: Binding(
                                get: { !config.isHidden(shelf) },
                                set: { visible in
                                    guard let accountID else { return }
                                    ReelHaptics.selection()
                                    store.setShelfIDVisible(shelf, visible: visible, for: accountID)
                                }
                            )) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(shelf.title)
                                        .font(.body)
                                        .foregroundStyle(Color.reelText)
                                    if shelf.isSeerrShelf && seerr?.isConnected != true {
                                        Text("Shown when Seerr is connected")
                                            .font(.caption)
                                            .foregroundStyle(Color.reelMuted)
                                    }
                                }
                            }
                            .tint(Color.reelBlue)
                            .accessibilityIdentifier("homeShelfToggle-\(shelf.rawValue)")
                        }
                        .accessibilityAction(named: "Move up") {
                            moveShelf(shelf, offset: -1)
                        }
                        .accessibilityAction(named: "Move down") {
                            moveShelf(shelf, offset: 1)
                        }
                    }
                    .onMove { offsets, destination in
                        guard let accountID else { return }
                        ReelHaptics.selection()
                        store.moveShelfIDs(from: offsets, to: destination, for: accountID)
                    }
                } header: {
                    HStack {
                        Text("Home shelves")
                        Spacer()
                        Button(editMode == .active ? "Done reordering" : "Reorder") {
                            withAnimation { editMode = editMode == .active ? .inactive : .active }
                        }
                        .font(.caption.weight(.semibold))
                        .textCase(nil)
                        .accessibilityIdentifier("homeLayoutReorder")
                    }
                } footer: {
                    Text("Turn shelves on or off, or tap Reorder to drag them into the order you prefer.")
                }
                .listRowBackground(Color.reelSurface)

                Section {
                    if config.pinnedShelves.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("No pinned shelves yet")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color.reelText)
                            Text("Pin any filtered view, library, or collection from Library to add a live shelf to Home and a shortcut in the sidebar.")
                                .font(.footnote)
                                .foregroundStyle(Color.reelMuted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.vertical, 6)
                        .accessibilityIdentifier("pinnedShelvesEmpty")
                    } else {
                        ForEach(config.pinnedShelves) { pin in
                            VStack(alignment: .leading, spacing: 10) {
                                HStack(spacing: 12) {
                                    Image(systemName: pin.symbol)
                                        .font(.body.weight(.medium))
                                        .foregroundStyle(Color.reelBlue)
                                        .frame(width: 24)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(pin.title)
                                            .font(.body.weight(.semibold))
                                            .foregroundStyle(Color.reelText)
                                        if !pin.subtitle.isEmpty {
                                            Text(pin.subtitle)
                                                .font(.caption)
                                                .foregroundStyle(Color.reelMuted)
                                        }
                                    }
                                    Spacer(minLength: 0)
                                    Button(role: .destructive) {
                                        guard let accountID else { return }
                                        ReelHaptics.light()
                                        store.unpin(id: pin.id, for: accountID)
                                    } label: {
                                        Image(systemName: "pin.slash")
                                            .font(.subheadline)
                                            .frame(width: 36, height: 36)
                                    }
                                    .buttonStyle(.borderless)
                                    .accessibilityLabel("Unpin \(pin.title)")
                                    .accessibilityIdentifier("unpinShelf-\(pin.id)")
                                }
                                HStack(spacing: 12) {
                                    pinPlacementChip(
                                        title: "Home",
                                        systemImage: pin.pinToHome ? "house.fill" : "house",
                                        active: pin.pinToHome
                                    ) {
                                        guard let accountID else { return }
                                        ReelHaptics.selection()
                                        store.setPinDestinations(id: pin.id, home: !pin.pinToHome, sidebar: pin.pinToSidebar, for: accountID)
                                    }
                                    pinPlacementChip(
                                        title: "Sidebar",
                                        systemImage: "sidebar.left",
                                        active: pin.pinToSidebar
                                    ) {
                                        guard let accountID else { return }
                                        ReelHaptics.selection()
                                        store.setPinDestinations(id: pin.id, home: pin.pinToHome, sidebar: !pin.pinToSidebar, for: accountID)
                                    }
                                }
                            }
                            .padding(.vertical, 4)
                        }
                        .onMove { offsets, destination in
                            guard let accountID else { return }
                            ReelHaptics.selection()
                            store.movePinnedShelves(from: offsets, to: destination, for: accountID)
                        }
                        .onDelete { offsets in
                            guard let accountID else { return }
                            let pins = config.pinnedShelves
                            for index in offsets where pins.indices.contains(index) {
                                store.unpin(id: pins[index].id, for: accountID)
                            }
                        }
                    }
                } header: {
                    Text("Pinned filters and collections")
                }
                .listRowBackground(Color.reelSurface)

                Section {
                    Button("Reset Home shelves to default") {
                        guard let accountID else { return }
                        ReelHaptics.light()
                        store.resetBuiltInShelves(for: accountID)
                    }
                    .disabled(config.effectiveShelfOrder == HomeShelfID.allCases && config.hiddenShelves.isEmpty && config.hiddenExtraShelves.isEmpty)
                    .accessibilityIdentifier("resetHomeShelves")
                }
                .listRowBackground(Color.reelSurface)
            }
            .environment(\.editMode, $editMode)
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .modifier(ReadableColumn())
            .reelCanvas()
            .navigationTitle("Customize Home")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("homeLayoutDone")
                }
            }
            .toolbarMinimizationBehavior(.never, for: .navigationBar)
        }
        .clearOfCrease()
    }

    private func pinPlacementChip(title: String, systemImage: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                Text(title)
                if active {
                    Image(systemName: "checkmark")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Color.reelBlue)
                }
            }
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .foregroundStyle(active ? Color.reelText : Color.reelMuted)
            .background(active ? Color.reelBlue.opacity(0.2) : Color.reelFill, in: Capsule())
            .overlay(Capsule().strokeBorder(active ? Color.reelBlue.opacity(0.45) : Color.reelHairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func moveShelf(_ shelf: HomeShelfID, offset: Int) {
        guard let accountID else { return }
        var order = config.effectiveShelfOrder
        guard let current = order.firstIndex(of: shelf) else { return }
        let target = current + offset
        guard order.indices.contains(target) else { return }
        order.swapAt(current, target)
        store.setShelfIDOrder(order, for: accountID)
    }
}
