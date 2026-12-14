import SwiftUI

struct DownloadsView: View {
    let openLibrary: () -> Void
    @Environment(Session.self) private var session
    @Environment(Downloads.self) private var downloads
    @Environment(PlaybackController.self) private var playback
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.foldCrease) private var foldCrease
    @AppStorage(Downloads.autoDeleteWatchedKey) private var autoDeleteWatched = false
    @State private var removing: DownloadedItem?
    @State private var error: String?

    private var items: [DownloadedItem] {
        guard let account = session.account else { return [] }
        return downloads.items.filter { $0.accountID == account.id }
    }
    private var requestedKeys: [String] {
        guard let account = session.account else { return [] }
        return downloads.requested.keys.filter { $0.hasPrefix(account.id + "|") }.sorted()
    }

    /// Nothing saved, nothing transferring and nothing to report: the screen is one centered invitation.
    private var showsInvitation: Bool {
        downloads.storageReady && items.isEmpty && requestedKeys.isEmpty && downloads.errors["storage"] == nil && error == nil
    }

    private var totalBytes: Int64 {
        items.reduce(Int64(0)) { $0 + $1.bytes }
    }

    var body: some View {
        GeometryReader { geometry in
            let rawSpread = FoldSpread(crease: foldCrease, in: geometry.frame(in: .global))
            let spread = dynamicTypeSize.isAccessibilitySize ? nil : rawSpread
            if showsInvitation {
                if let spread {
                    spreadEmptyLibrary(size: geometry.size, spread: spread)
                } else {
                    emptyLibrary(size: geometry.size, pageLimit: rawSpread.map { max(0, $0.leadingWidth - FoldSpread.gutter) })
                }
            } else {
                if let spread {
                    spreadList(width: geometry.size.width, spread: spread)
                } else {
                    list
                }
            }
        }
        .reelCanvas().navigationTitle("Downloads").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Toggle("Auto-delete watched downloads", isOn: $autoDeleteWatched)
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("downloadsOptions")
                .accessibilityLabel("Download options")
            }
        }
        .confirmationDialog("Remove this download?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible, presenting: removing) { item in
            Button("Remove download", role: .destructive) {
                guard session.account?.id == item.accountID else { removing = nil; return }
                do { try downloads.remove(item); error = nil }
                catch { self.error = error.localizedDescription }
                removing = nil
            }.accessibilityIdentifier("confirmRemoveDownload")
            Button("Cancel", role: .cancel) { removing = nil }.accessibilityIdentifier("cancelRemoveDownload")
        } message: { _ in Text("Only the downloaded file is removed. The original stays on Jellyfin.") }
        .onChange(of: session.account?.id) { _, _ in removing = nil; error = nil }
    }

    private func spreadList(width: CGFloat, spread: FoldSpread) -> some View {
        let leftWidth = max(0, spread.leadingWidth - FoldSpread.gutter)
        let hingeWidth = spread.crease.width + 2 * FoldSpread.gutter
        let rightWidth = max(0, width - spread.trailingStart - FoldSpread.gutter)
        let outerPadding: CGFloat = min(leftWidth, rightWidth) < 360 ? 16 : 24
        let optimizedCount = items.filter(\.isOptimized).count
        let originalCount = items.count - optimizedCount

        return HStack(alignment: .top, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let message = downloads.errors["storage"] {
                        VStack(alignment: .leading, spacing: 14) {
                            Label("Storage needs attention", systemImage: "externaldrive.badge.exclamationmark")
                                .font(.headline).foregroundStyle(Color.reelText)
                            Text(message).font(.subheadline).foregroundStyle(Color.reelMuted)
                                .accessibilityIdentifier("downloadsStorageError")
                            Button("Retry storage cleanup") { downloads.recoverStorage() }
                                .buttonStyle(QuietButton()).accessibilityIdentifier("retryDownloadStorage")
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.reelSurface, in: RoundedRectangle(cornerRadius: 16))
                        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.reelHairline, lineWidth: 1))
                    }

                    if !requestedKeys.isEmpty {
                        Eyebrow(text: "Transfers").padding(.horizontal, 4)
                        VStack(spacing: 10) {
                            ForEach(requestedKeys, id: \.self) { key in
                                transfer(key)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 6)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color.reelSurface, in: RoundedRectangle(cornerRadius: 16))
                                    .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.reelHairline, lineWidth: 1))
                            }
                        }
                    }

                    if !items.isEmpty {
                        HStack {
                            Eyebrow(text: "On this device")
                            Spacer()
                            Text("\(items.count) saved")
                                .font(.caption.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(Color.reelMuted)
                        }
                        .padding(.horizontal, 4)

                        VStack(spacing: 10) {
                            ForEach(items) { item in
                                saved(item)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 6)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color.reelSurface, in: RoundedRectangle(cornerRadius: 16))
                                    .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.reelHairline, lineWidth: 1))
                            }
                        }
                    }

                    if let error {
                        VStack(alignment: .leading, spacing: 12) {
                            Label("Couldn’t remove the download", systemImage: "exclamationmark.circle")
                                .font(.headline).foregroundStyle(Color.reelText)
                            Text(error).font(.subheadline).foregroundStyle(Color.reelMuted)
                                .accessibilityIdentifier("downloadRemovalError")
                            Button("Dismiss") { self.error = nil }
                                .buttonStyle(QuietButton()).accessibilityIdentifier("dismissDownloadError")
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.reelSurface, in: RoundedRectangle(cornerRadius: 16))
                        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.reelHairline, lineWidth: 1))
                    }
                }
                .padding(.leading, outerPadding)
                .padding(.trailing, 0)
                .padding(.vertical, 16)
            }
            .frame(width: leftWidth)

            Color.clear.frame(width: hingeWidth)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Eyebrow(text: "Storage").padding(.horizontal, 4)

                    VStack(alignment: .leading, spacing: 14) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file))
                                .font(.title2.weight(.bold))
                                .monospacedDigit()
                                .foregroundStyle(Color.reelText)
                            Spacer()
                            Text(items.count == 1 ? "1 saved" : "\(items.count) saved")
                                .font(.caption.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(Color.reelBlue)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(Color.reelFill, in: Capsule())
                        }

                        if !items.isEmpty {
                            let details = [
                                originalCount > 0 ? "\(originalCount) original" : nil,
                                optimizedCount > 0 ? "\(optimizedCount) optimized" : nil,
                                !requestedKeys.isEmpty ? "\(requestedKeys.count) transferring" : nil,
                            ].compactMap { $0 }.joined(separator: " · ")
                            if !details.isEmpty {
                                Text(details)
                                    .font(.subheadline)
                                    .foregroundStyle(Color.reelMuted)
                            }
                        } else if !requestedKeys.isEmpty {
                            Text(requestedKeys.count == 1 ? "1 download in progress" : "\(requestedKeys.count) downloads in progress")
                                .font(.subheadline)
                                .foregroundStyle(Color.reelMuted)
                        }

                        Button(action: openLibrary) {
                            Label("Browse library", systemImage: "square.grid.2x2").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(QuietButton())
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.reelSurface, in: RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.reelHairline, lineWidth: 1))

                    Eyebrow(text: "Offline options").padding(.horizontal, 4)

                    VStack(alignment: .leading, spacing: 10) {
                        Toggle("Auto-delete watched downloads", isOn: $autoDeleteWatched)
                            .tint(Color.reelBlue)
                            .accessibilityIdentifier("autoDeleteWatchedDownloads")
                        Text("Remove finished offline downloads from this device after you finish watching them.")
                            .font(.footnote).foregroundStyle(Color.reelMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.reelSurface, in: RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.reelHairline, lineWidth: 1))

                    Label {
                        Text("Saved on this device. Offline progress stays local and never changes your server’s history.")
                            .font(.footnote).fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "internaldrive").accessibilityHidden(true)
                    }
                    .foregroundStyle(Color.reelMuted)
                    .padding(.horizontal, 4)
                }
                .padding(.leading, 0)
                .padding(.trailing, outerPadding)
                .padding(.vertical, 16)
            }
            .frame(width: rightWidth)
        }
    }

    private var list: some View {
        List {
            if let message = downloads.errors["storage"] {
                Section {
                    VStack(alignment: .leading, spacing: 14) {
                        Label("Storage needs attention", systemImage: "externaldrive.badge.exclamationmark")
                            .font(.headline).foregroundStyle(Color.reelText)
                        Text(message).font(.subheadline).foregroundStyle(Color.reelMuted)
                            .accessibilityIdentifier("downloadsStorageError")
                        Button("Retry storage cleanup") { downloads.recoverStorage() }
                            .buttonStyle(QuietButton()).accessibilityIdentifier("retryDownloadStorage")
                    }.padding(.vertical, 8)
                }.listRowBackground(Color.reelSurface)
            }

            if !requestedKeys.isEmpty {
                Section("Transfers") {
                    ForEach(requestedKeys, id: \.self) { key in transfer(key) }
                }.listRowBackground(Color.reelSurface)
            }

            if !items.isEmpty {
                Section {
                    ForEach(items) { item in saved(item) }
                } header: {
                    HStack {
                        Text("On this device")
                        Spacer()
                        Text("\(items.count) saved").monospacedDigit()
                    }
                }.listRowBackground(Color.reelSurface)
            }

            if let error {
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        Label("Couldn’t remove the download", systemImage: "exclamationmark.circle")
                            .font(.headline).foregroundStyle(Color.reelText)
                        Text(error).font(.subheadline).foregroundStyle(Color.reelMuted)
                            .accessibilityIdentifier("downloadRemovalError")
                        Button("Dismiss") { self.error = nil }.accessibilityIdentifier("dismissDownloadError")
                    }.padding(.vertical, 6)
                }.listRowBackground(Color.reelSurface)
            }

            Section {
                Toggle("Auto-delete watched downloads", isOn: $autoDeleteWatched)
                    .tint(Color.reelBlue)
                    .accessibilityIdentifier("autoDeleteWatchedDownloads")
            } header: {
                Text("Offline options")
            } footer: {
                Text("Remove finished offline downloads from this device after you finish watching them.")
            }
            .listRowBackground(Color.reelSurface)

            Section {
                Label {
                    Text("Saved on this device. Offline progress stays local and never changes your server’s history.")
                        .font(.footnote).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "internaldrive").accessibilityHidden(true)
                }.foregroundStyle(Color.reelMuted).padding(.vertical, 4)
            }.listRowBackground(Color.clear)
        }
        .listStyle(.insetGrouped).scrollContentBackground(.hidden)
        .modifier(ReadableColumn())
    }

    private func emptyLibrary(size: CGSize, pageLimit: CGFloat? = nil) -> some View {
        ScrollView {
            emptyInvitation
                .frame(maxWidth: 400).padding(.horizontal, 24).padding(.vertical, 32)
                .frame(width: pageLimit)
                .frame(minHeight: size.height)
                .frame(maxWidth: .infinity, alignment: pageLimit == nil ? .center : .leading)
        }
    }

    private func spreadEmptyLibrary(size: CGSize, spread: FoldSpread) -> some View {
        let leftWidth = max(0, spread.leadingWidth - FoldSpread.gutter)
        let hingeWidth = spread.crease.width + 2 * FoldSpread.gutter
        let rightWidth = max(0, size.width - spread.trailingStart - FoldSpread.gutter)
        let outerPadding: CGFloat = min(leftWidth, rightWidth) < 360 ? 16 : 24

        return HStack(alignment: .top, spacing: 0) {
            ScrollView {
                emptyInvitation
                    .frame(maxWidth: 360)
                    .padding(.leading, outerPadding)
                    .padding(.trailing, 8)
                    .padding(.vertical, 32)
                    .frame(minHeight: size.height)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
            .frame(width: leftWidth)

            Color.clear.frame(width: hingeWidth)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Eyebrow(text: "Offline playback").padding(.horizontal, 4)

                    VStack(alignment: .leading, spacing: 16) {
                        offlineFeatureRow(
                            icon: "airplane",
                            title: "Play without a connection",
                            detail: "Saved movies and episodes stay ready on this device whenever you travel or lose signal."
                        )
                        Rectangle().fill(Color.reelHairline).frame(height: 1)
                        offlineFeatureRow(
                            icon: "internaldrive",
                            title: "Private by default",
                            detail: "Offline progress stays local and never changes your server’s history."
                        )
                        Rectangle().fill(Color.reelHairline).frame(height: 1)
                        VStack(alignment: .leading, spacing: 8) {
                            Toggle("Auto-delete watched downloads", isOn: $autoDeleteWatched)
                                .tint(Color.reelBlue)
                                .accessibilityIdentifier("autoDeleteWatchedDownloads")
                            Text("Remove finished downloads from this device after you finish watching them.")
                                .font(.footnote).foregroundStyle(Color.reelMuted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.reelSurface, in: RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.reelHairline, lineWidth: 1))
                }
                .padding(.leading, 0)
                .padding(.trailing, outerPadding)
                .padding(.vertical, 32)
                .frame(minHeight: size.height, alignment: .center)
            }
            .frame(width: rightWidth)
        }
    }

    private var emptyInvitation: some View {
        VStack(spacing: 24) {
            Image(systemName: "arrow.down.circle")
                .font(.system(size: 30, weight: .regular)).foregroundStyle(Color.reelText)
                .frame(width: 72, height: 72).background(Color.reelSurface, in: Circle())
                .overlay(Circle().strokeBorder(Color.reelHairline))
                .accessibilityHidden(true)
            VStack(spacing: 8) {
                Text("Watch anywhere").font(.title2.weight(.bold))
                    .foregroundStyle(Color.reelText).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("downloadsEmpty")
                Text("Download a movie or an episode and it will wait here, ready to play offline.")
                    .font(.body).foregroundStyle(Color.reelMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }.multilineTextAlignment(.center)
            Button(action: openLibrary) {
                Text("Browse library").frame(maxWidth: .infinity)
            }.buttonStyle(PrimaryButton()).frame(maxWidth: 280).accessibilityIdentifier("downloadsBrowseLibrary")
        }
    }

    private func offlineFeatureRow(icon: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Color.reelBlue)
                .frame(width: 34, height: 34)
                .background(Color.reelFill, in: RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.reelText)
                Text(detail).font(.footnote).foregroundStyle(Color.reelMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func saved(_ item: DownloadedItem) -> some View {
        HStack(spacing: 14) {
            if !dynamicTypeSize.isAccessibilitySize {
                Artwork(item: item.item, width: 240)
                    .frame(width: 60, height: 90)
                    .clipShape(RoundedRectangle(cornerRadius: ReelRadius.artwork))
                    .accessibilityHidden(true)
            }
            Button {
                guard session.account?.id == item.accountID else { return }
                playback.presentDownload(item.item, url: downloads.url(item))
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.item.title).font(.headline).foregroundStyle(Color.reelText)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    if !item.item.subtitle.isEmpty {
                        Text(item.item.subtitle).font(.caption).foregroundStyle(Color.reelMuted)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    }
                    Text(ByteCountFormatter.string(fromByteCount: item.bytes, countStyle: .file) + " · " + (item.isOptimized ? "Optimized copy" : "Original"))
                        .font(.caption).foregroundStyle(Color.reelTertiary)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("offline-\(item.item.id)")
            Button { removing = item } label: {
                Image(systemName: "trash").frame(width: 44, height: 44)
            }.buttonStyle(.borderless).accessibilityLabel("Remove download")
                .accessibilityIdentifier("removeDownload-\(item.item.id)")
        }.padding(.vertical, 8)
    }

    private func transfer(_ key: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(downloads.requested[key]?.title ?? "Download").font(.headline).foregroundStyle(Color.reelText)
            if let message = downloads.errors[key] {
                Label("Download interrupted", systemImage: "exclamationmark.circle").font(.caption.weight(.medium)).foregroundStyle(.orange)
                Text(message).font(.footnote).foregroundStyle(Color.reelMuted)
                HStack(spacing: 10) {
                    Button("Retry download") {
                        guard let account = session.account, let api = session.api,
                              key.hasPrefix(account.id + "|"), let item = downloads.requested[key] else { return }
                        downloads.download(
                            item,
                            account: account,
                            api: api,
                            optimized: downloads.optimized.contains(key),
                            size: downloads.sizes[key] ?? .standard
                        )
                    }.buttonStyle(QuietButton()).accessibilityIdentifier("retryDownload")
                        .disabled(session.api == nil)
                    Button("Dismiss") {
                        guard let account = session.account, key.hasPrefix(account.id + "|") else { return }
                        downloads.cancel(key)
                    }.buttonStyle(QuietButton()).accessibilityIdentifier("dismissFailedDownload")
                }
            } else {
                HStack(spacing: 12) {
                    if let progress = downloads.progress[key] {
                        ProgressView(value: progress).tint(Color.reelBlue)
                            .accessibilityLabel("Download progress")
                        Text(progress, format: .percent.precision(.fractionLength(0)))
                            .font(.caption.monospacedDigit()).foregroundStyle(Color.reelMuted)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                    Text("Downloading…").font(.caption).foregroundStyle(Color.reelMuted)
                }
                Button("Cancel") {
                    guard let account = session.account, key.hasPrefix(account.id + "|") else { return }
                    downloads.cancel(key)
                }.buttonStyle(QuietButton()).accessibilityIdentifier("cancelDownload")
            }
        }.padding(.vertical, 10)
    }
}
