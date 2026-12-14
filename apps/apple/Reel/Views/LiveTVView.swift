import SwiftUI

struct LiveTVView: View {
    private struct Cancellation {
        let timer: LiveTVTimer
        let series: Bool
    }

    @Environment(Session.self) private var session
    @Environment(PlaybackController.self) private var playback
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.foldCrease) private var foldCrease
    @State private var store = LiveTVStore()
    @State private var iptv = IPTVStore.shared
    @State private var section: LiveTVSection = .channels
    @State private var date = Date.now
    @State private var channelID = ""
    @State private var iptvGroup = ""
    @State private var selectedProgram: LiveTVProgram?
    @State private var pendingWatch: String?
    @State private var pendingWatchTask: Task<Void, Never>?
    @State private var cancelling: Cancellation?
    @State private var actionError: String?
    @State private var showingIPTVManager = false
    @State private var showingPlayURL = false
    @State private var directSource: DirectPlaybackSource?
    private var loadKey: String {
        session.revision.uuidString + "|" + section.rawValue + "|" + LiveTVDate.string(LiveTVDate.interval(for: date).start) + "|" + channelID
    }
    private var canManage: Bool { session.api.map { store.canManage(api: $0) } ?? false }

    private var filteredIPTVChannels: [IPTVChannel] {
        guard !iptvGroup.isEmpty else { return iptv.channels }
        return iptv.channels.filter { $0.groupTitle == iptvGroup }
    }

    private var iptvGuideEntries: [(channel: IPTVChannel, program: IPTVProgram)] {
        guard !iptv.channels.isEmpty else { return [] }
        let matchingChannels: [IPTVChannel]
        if channelID.isEmpty {
            matchingChannels = iptv.channels
        } else {
            matchingChannels = iptv.channels.filter { $0.id == channelID }
        }
        return IPTVGuideMatcher.programs(for: date, channels: matchingChannels, in: iptv.guide)
    }

    private var hasDirectIPTVContent: Bool {
        switch section {
        case .channels: !iptv.channels.isEmpty
        case .guide: !iptvGuideEntries.isEmpty
        case .recordings, .scheduled, .series: false
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let rawSpread = FoldSpread(crease: foldCrease, in: geometry.frame(in: .global))
            let spread = dynamicTypeSize.isAccessibilitySize ? nil : rawSpread
            let pageLimit = rawSpread.map { max(0, $0.leadingWidth - FoldSpread.gutter) }

            if let spread {
                spreadLayout(width: geometry.size.width, spread: spread)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        sectionRail
                        if section == .guide { guideControls }
                        statusNotice
                    }
                    .frame(maxWidth: pageLimit ?? .infinity, alignment: .leading)
                    .clipped()
                    content(inSplitPane: false, pageLimit: pageLimit)
                }
            }
        }
        .reelCanvas().navigationTitle("Live TV")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    Button { showingIPTVManager = true } label: {
                        Label("IPTV playlists (M3U / XMLTV)", systemImage: "antenna.radiowaves.left.and.right")
                    }
                    Button { showingPlayURL = true } label: {
                        Label("Play stream URL", systemImage: "link.circle")
                    }
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Direct IPTV and stream options")
                .accessibilityIdentifier("manageIPTV")

                Button { Task { await refresh(permissions: true) } } label: { Image(systemName: "arrow.clockwise") }
                    .accessibilityLabel("Refresh Live TV").accessibilityIdentifier("refreshLiveTV")
            }
        }
        .task(id: loadKey) { await refresh() }
        .task(id: session.revision) {
            channelID = ""
            if let api = session.api { await store.loadPermissions(api: api) }
            if !iptv.playlists.isEmpty && iptv.channels.isEmpty { await iptv.refreshAll() }
        }
        .onDisappear {
            pendingWatchTask?.cancel()
            pendingWatchTask = nil
        }
        .sheet(item: $selectedProgram, onDismiss: playPendingChannel) { program in
            NavigationStack {
                LiveTVProgramDetailView(program: program, allowManagement: canManage, onRecorded: { await refresh() }, onWatch: { id in pendingWatch = id; selectedProgram = nil })
            }.clearOfCrease()
        }
        .sheet(isPresented: $showingIPTVManager) {
            NavigationStack { IPTVPlaylistsSheet() }.clearOfCrease()
        }
        .sheet(isPresented: $showingPlayURL) {
            NavigationStack { PlayURLSheet { source in directSource = source } }.clearOfCrease()
        }
        .fullScreenCover(item: $directSource) { source in
            DirectStreamPlayerSheet(source: source)
        }
        .confirmationDialog(cancelling?.series == true ? "Cancel this series rule?" : "Cancel this recording?", isPresented: Binding(get: { cancelling != nil }, set: { if !$0 { cancelling = nil } }), titleVisibility: .visible, presenting: cancelling) { target in
            Button(target.series ? "Cancel series rule" : "Cancel recording", role: .destructive) {
                guard let api = session.api else { return }
                cancelling = nil
                Task { do { try await store.cancel(api: api, timer: target.timer, series: target.series) } catch { actionError = LiveTVStore.message(error) } }
            }
            Button("Keep recording", role: .cancel) { cancelling = nil }
        } message: { target in
            Text(target.series ? "Future recordings from this rule will be cancelled. Existing recorded files stay on your server." : "This stops the scheduled or active recording. Other recordings and your watch history stay unchanged.")
        }
        .alert("Live TV", isPresented: Binding(get: { actionError != nil }, set: { if !$0 { actionError = nil } })) { Button("OK") { actionError = nil } } message: { Text(actionError ?? "") }
    }

    private var sectionRail: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                // The same pills as the Library rail: white when selected, a quiet fill otherwise.
                ForEach(LiveTVSection.allCases) { value in
                    let selected = section == value
                    Button { section = value } label: {
                        Text(value.rawValue).font(.subheadline.weight(.semibold))
                            .fixedSize(horizontal: true, vertical: false).padding(.horizontal, 16).frame(minWidth: 44, minHeight: 44)
                            .foregroundStyle(selected ? Color.reelBackground : Color.reelText)
                            .background(selected ? Color.reelText : Color.reelFill, in: Capsule())
                            .contentShape(Capsule())
                    }.buttonStyle(.plain).accessibilityIdentifier("tv-\(value.rawValue)")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }.padding(.vertical, 8)
        }.contentMargins(.horizontal, Self.margin, for: .scrollContent).scrollIndicators(.hidden)
    }

    @ViewBuilder private var statusNotice: some View {
        if let api = session.api, api.isSimulatorPreview {
            Label("Preview: recording changes are disabled on your real server.", systemImage: "eye")
                .font(.caption).foregroundStyle(Color.reelMuted).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Self.margin).padding(.bottom, 10)
        } else if store.policy?.EnableLiveTvManagement == false {
            Label("Recording changes need permission.", systemImage: "lock")
                .font(.caption).foregroundStyle(Color.reelMuted).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Self.margin).padding(.bottom, 10)
        }
    }

    private func spreadLayout(width: CGFloat, spread: FoldSpread) -> some View {
        let leftWidth = max(0, spread.leadingWidth - FoldSpread.gutter)
        let hingeWidth = spread.crease.width + 2 * FoldSpread.gutter
        let rightWidth = max(0, width - spread.trailingStart - FoldSpread.gutter)
        let outerPadding: CGFloat = min(leftWidth, rightWidth) < 360 ? 16 : 24

        return HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                sectionRail
                statusNotice
                content(inSplitPane: true, pageLimit: leftWidth)
            }
            .frame(width: leftWidth)
            .clipped()

            Color.clear.frame(width: hingeWidth)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if section == .guide {
                        Eyebrow(text: "Guide filters").padding(.horizontal, 4)
                        VStack(alignment: .leading, spacing: 12) {
                            guideControlsBody
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.reelSurface, in: RoundedRectangle(cornerRadius: 16))
                        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.reelHairline, lineWidth: 1))
                    }

                    Eyebrow(text: "Live TV overview").padding(.horizontal, 4)
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(spacing: 12) {
                            summaryStat(title: "Channels", value: "\(store.channels.count + iptv.channels.count)")
                            summaryStat(title: "Playlists", value: "\(iptv.playlists.count)")
                            summaryStat(title: "Scheduled", value: "\(store.timers.count)")
                        }

                        if section == .channels, !store.channels.isEmpty {
                            let airing = store.channels.filter { $0.CurrentProgram?.Name != nil }.prefix(3)
                            if !airing.isEmpty {
                                Rectangle().fill(Color.reelHairline).frame(height: 1)
                                VStack(alignment: .leading, spacing: 10) {
                                    Text("On now").font(.caption.weight(.semibold)).foregroundStyle(Color.reelMuted)
                                    ForEach(Array(airing)) { channel in
                                        NavigationLink { DetailView(item: channel) } label: {
                                            HStack(spacing: 10) {
                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text(channel.Name).font(.subheadline.weight(.semibold)).foregroundStyle(Color.reelText).lineLimit(1)
                                                    if let program = channel.CurrentProgram?.Name {
                                                        Text(program).font(.caption).foregroundStyle(Color.reelMuted).lineLimit(1)
                                                    }
                                                }
                                                Spacer(minLength: 8)
                                                Image(systemName: "play.fill").font(.caption).foregroundStyle(Color.reelBlue)
                                            }
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.reelSurface, in: RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.reelHairline, lineWidth: 1))

                    Eyebrow(text: "Direct streams").padding(.horizontal, 4)
                    VStack(spacing: 10) {
                        Button { showingIPTVManager = true } label: {
                            Label("IPTV playlists (M3U / XMLTV)", systemImage: "antenna.radiowaves.left.and.right")
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(QuietButton())

                        Button { showingPlayURL = true } label: {
                            Label("Play stream URL", systemImage: "link.circle")
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(QuietButton())
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.reelSurface, in: RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.reelHairline, lineWidth: 1))
                }
                .padding(.leading, 0)
                .padding(.trailing, outerPadding)
                .padding(.vertical, 12)
            }
            .frame(width: rightWidth)
        }
    }

    private func summaryStat(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).font(.title3.weight(.bold)).monospacedDigit().foregroundStyle(Color.reelText)
            Text(title).font(.caption).foregroundStyle(Color.reelMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.reelFill, in: RoundedRectangle(cornerRadius: 12))
    }

    private var guideControls: some View {
        guideControlsBody
            .padding(.horizontal, Self.margin).padding(.bottom, 10)
    }

    private var guideControlsBody: some View {
        VStack(spacing: 10) {
            let dateLayout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(spacing: 10))
            dateLayout {
                HStack(spacing: 8) {
                    Button { shiftDate(-1) } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }.accessibilityLabel("Previous guide day")
                    DatePicker("Guide date", selection: $date, displayedComponents: .date).labelsHidden().accessibilityIdentifier("guideDate")
                    Button { shiftDate(1) } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }.accessibilityLabel("Next guide day")
                }
                if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
                Button("Today") { date = .now }
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
            }
            Picker("Channel", selection: $channelID) {
                Text("All channels").tag("")
                ForEach(store.channels) { Text($0.Name).tag($0.id) }
                ForEach(iptv.channels) { Text($0.name).tag($0.id) }
            }.pickerStyle(.menu).frame(maxWidth: .infinity, alignment: .leading).accessibilityIdentifier("guideChannel")
        }
    }
    /// One edge for the rail, the guide controls and the notices, matching Library and Home.
    private static let margin: CGFloat = 20

    @ViewBuilder private func content(inSplitPane: Bool, pageLimit: CGFloat?) -> some View {
        if store.loading && isEmpty && !hasDirectIPTVContent {
            ProgressView(section == .guide ? "Loading the guide…" : "Loading Live TV…")
                .frame(width: inSplitPane ? nil : pageLimit)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: (!inSplitPane && pageLimit != nil) ? .leading : .center)
        }
        else if let error = store.error, isEmpty, !hasDirectIPTVContent {
            FailureView(message: error) { Task { await refresh(permissions: true) } }
                .frame(width: inSplitPane ? nil : pageLimit)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: (!inSplitPane && pageLimit != nil) ? .leading : .center)
        }
        else {
            liveTVList(inSplitPane: inSplitPane)
        }
    }

    @ViewBuilder private func liveTVList(inSplitPane: Bool) -> some View {
        let baseList = List {
            if let message = store.policyError {
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        Label(message, systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(Color.reelMuted)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Check permissions again") { Task { if let api = session.api { await store.loadPermissions(api: api) } } }
                            .buttonStyle(QuietButton())
                    }.padding(.vertical, 8)
                }.listRowBackground(Color.reelSurface).listRowSeparator(.hidden)
            }
            if isEmpty && !hasDirectIPTVContent { emptyState.listRowBackground(Color.clear) }
            switch section {
            case .channels:
                ForEach(store.channels) { channel in
                    NavigationLink { DetailView(item: channel) } label: { channelRow(channel) }
                        .accessibilityIdentifier("channel-\(channel.id)").listRowBackground(Color.reelSurface)
                }
                if !iptv.channels.isEmpty {
                    Section {
                        if iptv.groups.count > 1 {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    iptvGroupChip(title: "All groups", value: "")
                                    ForEach(iptv.groups, id: \.self) { group in
                                        iptvGroupChip(title: group, value: group)
                                    }
                                }.padding(.vertical, 4)
                            }.listRowBackground(Color.clear)
                        }
                        ForEach(filteredIPTVChannels) { channel in
                            Button {
                                directSource = iptv.playbackSource(for: channel)
                            } label: {
                                iptvChannelRow(channel)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("iptvChannel-\(channel.id)")
                            .listRowBackground(Color.reelSurface)
                        }
                    } header: {
                        Text("Direct IPTV")
                    }
                }
            case .guide:
                ForEach(store.programs) { program in
                    Button { selectedProgram = program } label: { LiveTVProgramRow(program: program, channelName: channelName(program)) }
                        .buttonStyle(.plain).accessibilityIdentifier("program-\(program.id)").listRowBackground(Color.reelSurface)
                }
                if !iptvGuideEntries.isEmpty {
                    Section {
                        ForEach(iptvGuideEntries, id: \.program.id) { entry in
                            Button {
                                directSource = iptv.playbackSource(for: entry.channel)
                            } label: {
                                IPTVProgramRow(program: entry.program, channelName: entry.channel.name)
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(Color.reelSurface)
                        }
                    } header: {
                        Text("Direct IPTV guide")
                    }
                }
            case .recordings:
                ForEach(store.recordings) { recording in
                    let layout = dynamicTypeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
                        : AnyLayout(HStackLayout(spacing: 14))
                    HStack(alignment: dynamicTypeSize.isAccessibilitySize ? .top : .center, spacing: 14) {
                        Button { playback.present(recording) } label: {
                            layout {
                                Artwork(item: recording, backdrop: true, width: 350).frame(width: 105, height: 66).clipShape(RoundedRectangle(cornerRadius: 10))
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(recording.title).font(.headline).foregroundStyle(Color.reelText)
                                    Text(recording.subtitle).font(.caption).foregroundStyle(Color.reelMuted)
                                    if recording.progress > 0 { ProgressView(value: recording.progress).tint(Color.reelBlue) }
                                }
                                if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
                                Image(systemName: "play.fill").foregroundStyle(Color.reelBlue)
                            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityIdentifier("recording-\(recording.id)")
                        NavigationLink { DetailView(item: recording) } label: {
                            Image(systemName: "info.circle").frame(width: 44, height: 44)
                        }.buttonStyle(.plain).frame(width: 44).accessibilityLabel("Recording details")
                    }.padding(.vertical, 8).listRowBackground(Color.reelSurface)
                }
            case .scheduled:
                ForEach(store.timers) { timer in timerRow(timer, series: false) }
            case .series:
                ForEach(store.seriesRules) { timer in timerRow(timer, series: true) }
            }
            if let iptvError = iptv.error, !iptv.playlists.isEmpty {
                Section { Text("IPTV: " + iptvError).font(.footnote).foregroundStyle(.orange) }.listRowBackground(Color.reelSurface)
            }
            if let error = store.error { Section { Text(error).font(.footnote).foregroundStyle(.orange); Button("Try again") { Task { await refresh() } } }.listRowBackground(Color.reelSurface) }
            if store.hasMore {
                Button { Task { await refresh(append: true) } } label: { HStack { Spacer(); if store.loading { ProgressView() } else { Text("Load more") }; Spacer() } }
                    .disabled(store.loading).accessibilityIdentifier("tvLoadMore").listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .refreshable { await refresh(permissions: true) }
        .accessibilityIdentifier("liveTVList")

        if inSplitPane {
            baseList
        } else {
            baseList.modifier(ReadableColumn())
        }
    }

    private func iptvGroupChip(title: String, value: String) -> some View {
        let selected = iptvGroup == value
        return Button { iptvGroup = value } label: {
            Text(title).font(.caption.weight(.semibold))
                .padding(.horizontal, 12).padding(.vertical, 7)
                .foregroundStyle(selected ? Color.reelBackground : Color.reelText)
                .background(selected ? Color.reelText : Color.reelFill, in: Capsule())
        }.buttonStyle(.plain)
    }

    private func iptvChannelRow(_ channel: IPTVChannel) -> some View {
        let current = IPTVGuideMatcher.currentProgram(for: channel, in: iptv.guide)
        return HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(Color.reelFill)
                if let logo = channel.logoURL {
                    AsyncImage(url: logo) { phase in
                        if case .success(let image) = phase {
                            image.resizable().scaledToFit().padding(6)
                        } else {
                            Image(systemName: "tv").foregroundStyle(Color.reelMuted)
                        }
                    }
                } else {
                    Image(systemName: "tv").foregroundStyle(Color.reelMuted)
                }
            }
            .frame(width: 72, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: 10))

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    if let number = channel.channelNumber {
                        Text(number).font(.caption.weight(.semibold)).foregroundStyle(Color.reelMuted).monospacedDigit()
                    }
                    Text(channel.name).font(.headline).foregroundStyle(Color.reelText).lineLimit(1)
                }
                if let current {
                    Text(current.title).font(.subheadline).foregroundStyle(Color.reelMuted).lineLimit(1)
                    ProgressView(value: current.progress()).tint(Color.reelBlue)
                } else if let group = channel.groupTitle {
                    Text(group).font(.caption).foregroundStyle(Color.reelMuted).lineLimit(1)
                }
                HStack(spacing: 6) {
                    Image(systemName: "play.fill").font(.caption2).accessibilityHidden(true)
                    Text("Watch live")
                }.font(.caption.weight(.semibold)).foregroundStyle(Color.reelBlue)
            }
            Spacer(minLength: 0)
        }.padding(.vertical, 6).contentShape(Rectangle())
    }

    private var isEmpty: Bool {
        switch section {
        case .channels: store.channels.isEmpty
        case .guide: store.programs.isEmpty
        case .recordings: store.recordings.isEmpty
        case .scheduled: store.timers.isEmpty
        case .series: store.seriesRules.isEmpty
        }
    }
    private var emptyState: some View {
        let title: String
        let description: String
        switch section {
        case .channels: title = "No channels yet"; description = "Channels appear when Live TV is configured on your Jellyfin server and enabled for your account."
        case .guide: title = "No programs in this guide"; description = "Try another date or channel. Your server needs program guide data to schedule recordings."
        case .recordings: title = "No recordings yet"; description = "Completed and ongoing recordings from your server appear here."
        case .scheduled: title = "Nothing scheduled"; description = "Open a program in Guide to schedule a recording."
        case .series: title = "No series rules"; description = "Choose a series in Guide to record future episodes automatically."
        }
        return ContentUnavailableView(title, systemImage: section == .channels ? "tv" : "calendar", description: Text(description))
    }
    private func channelRow(_ channel: MediaItem) -> some View {
        HStack(spacing: 16) {
            Artwork(item: channel, width: 250).frame(width: 96, height: 60).clipShape(RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 5) {
                Text(channel.Name).font(.headline)
                if let program = channel.CurrentProgram?.Name { Text(program).font(.subheadline).foregroundStyle(Color.reelMuted) }
                // An HStack, not a Label: inside a List a Label puts its icon in a wide column.
                HStack(spacing: 6) {
                    Image(systemName: "play.fill").font(.caption2).accessibilityHidden(true)
                    Text("Watch live")
                }.font(.caption.weight(.semibold)).foregroundStyle(Color.reelBlue)
            }
        }.padding(.vertical, 8)
    }
    private func timerRow(_ timer: LiveTVTimer, series: Bool) -> some View {
        HStack(spacing: 16) {
            Image(systemName: series ? "rectangle.stack.badge.play" : timer.Status == "InProgress" ? "record.circle.fill" : "calendar.badge.clock")
                .font(.title2).foregroundStyle(timer.Status == "InProgress" ? .red : Color.reelBlue).frame(width: 36)
            VStack(alignment: .leading, spacing: 6) {
                Text(timer.Name ?? "Scheduled recording").font(.headline)
                if let channel = timer.ChannelName { Text(channel).font(.caption).foregroundStyle(Color.reelMuted) }
                if series { Text(timer.RecordNewOnly == true ? "New episodes" : "All episodes").font(.caption).foregroundStyle(Color.reelBlue) }
                else if let start = timer.start { Text(start.formatted(date: .abbreviated, time: .shortened)).font(.subheadline).foregroundStyle(Color.reelMuted) }
                if let status = timer.Status { Text(status).font(.caption).foregroundStyle(Color.reelMuted) }
            }
            Spacer(minLength: 0)
            Button { cancelling = Cancellation(timer: timer, series: series) } label: { Image(systemName: "xmark.circle").frame(width: 44, height: 44) }
                .buttonStyle(.borderless).disabled(!canManage || store.mutating).accessibilityLabel((series ? "Cancel series rule " : "Cancel recording ") + (timer.Name ?? "")).accessibilityIdentifier((series ? "cancelSeries-" : "cancelTimer-") + timer.id)
        }.padding(.vertical, 10).listRowBackground(Color.reelSurface)
    }
    private func channelName(_ program: LiveTVProgram) -> String { program.ChannelName ?? store.channels.first(where: { $0.id == program.ChannelId })?.Name ?? "Live TV" }
    private func shiftDate(_ days: Int) { if let result = Calendar.current.date(byAdding: .day, value: days, to: date) { date = result } }
    private func refresh(append: Bool = false, permissions: Bool = false) async {
        if let api = session.api {
            let jellyfinChannelID = iptv.channels.contains(where: { $0.id == channelID }) ? "" : channelID
            await store.load(api: api, section: section, date: date, channelID: jellyfinChannelID, append: append)
            if permissions { await store.loadPermissions(api: api) }
        }
        if permissions && !iptv.playlists.isEmpty {
            await iptv.refreshAll()
        }
    }
    private func playPendingChannel() {
        guard let id = pendingWatch, let api = session.api else { return }
        let expectedRevision = session.revision
        pendingWatch = nil
        pendingWatchTask?.cancel()
        pendingWatchTask = Task {
            do {
                let channel = try await api.item(id)
                try Task.checkCancellation()
                guard session.revision == expectedRevision else { return }
                playback.present(channel)
            } catch is CancellationError { }
            catch { actionError = LiveTVStore.message(error) }
        }
    }
}

private struct IPTVProgramRow: View {
    let program: IPTVProgram
    let channelName: String
    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text(program.start.formatted(date: .omitted, time: .shortened)).font(.subheadline.weight(.semibold)).monospacedDigit()
                Text(program.end.formatted(date: .omitted, time: .shortened)).font(.caption).foregroundStyle(Color.reelMuted).monospacedDigit()
                if program.isAiring() { Text("LIVE").font(.caption2.bold()).foregroundStyle(Color.reelBlue) }
            }.frame(width: 80, alignment: .leading)
            VStack(alignment: .leading, spacing: 6) {
                Text(program.title).font(.headline).foregroundStyle(Color.reelText)
                if let subtitle = program.subtitle { Text(subtitle).font(.subheadline).foregroundStyle(Color.reelMuted).lineLimit(1) }
                Text(channelName).font(.caption).foregroundStyle(Color.reelMuted)
            }
            Spacer(minLength: 0)
            Image(systemName: "play.fill").font(.caption).foregroundStyle(Color.reelBlue)
        }.padding(.vertical, 10).contentShape(Rectangle()).accessibilityElement(children: .combine)
    }
}

private struct IPTVPlaylistsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var iptv = IPTVStore.shared
    @State private var name = ""
    @State private var m3uURL = ""
    @State private var xmltvURL = ""
    @State private var inlineM3U = ""
    @State private var pasteMode = false
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        Form {
            if !iptv.playlists.isEmpty {
                Section {
                    ForEach(iptv.playlists) { playlist in
                        let count = iptv.channels.filter { $0.playlistID == playlist.id }.count
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(playlist.name).font(.headline)
                                Spacer()
                                Text("\(count) channels").font(.caption).foregroundStyle(Color.reelMuted)
                            }
                            if let url = playlist.m3uURL {
                                Text(DirectStreamValidator.sanitizedDisplayURL(url)).font(.caption).foregroundStyle(Color.reelMuted).lineLimit(1)
                            } else {
                                Text("Inline M3U playlist").font(.caption).foregroundStyle(Color.reelMuted)
                            }
                            if let epg = playlist.xmltvURL {
                                Text("Guide: " + DirectStreamValidator.sanitizedDisplayURL(epg)).font(.caption2).foregroundStyle(Color.reelTertiary).lineLimit(1)
                            }
                        }
                        .swipeActions(edge: .trailing) {
                            Button("Remove", role: .destructive) {
                                Task { await iptv.removePlaylist(id: playlist.id) }
                            }
                        }
                    }
                    Button {
                        Task { await iptv.refreshAll() }
                    } label: {
                        HStack {
                            Label("Refresh playlists & guide", systemImage: "arrow.clockwise")
                            Spacer()
                            if iptv.loading { ProgressView() }
                        }
                    }.disabled(iptv.loading)
                } header: {
                    Text("Saved IPTV playlists")
                }.listRowBackground(Color.reelSurface)
            }

            Section {
                Picker("Source", selection: $pasteMode) {
                    Text("Playlist URL").tag(false)
                    Text("Paste M3U").tag(true)
                }
                .pickerStyle(.segmented)

                TextField("Playlist name (optional)", text: $name)
                if pasteMode {
                    TextEditor(text: $inlineM3U)
                        .frame(minHeight: 110)
                        .font(.caption.monospaced())
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                } else {
                    TextField("https://example.com/playlist.m3u8", text: $m3uURL)
                        .keyboardType(.URL).textContentType(.URL)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                TextField("XMLTV guide URL (optional)", text: $xmltvURL)
                    .keyboardType(.URL).textContentType(.URL)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()

                Button {
                    Task { await addPlaylist() }
                } label: {
                    HStack {
                        Label(saving ? "Loading playlist…" : "Add IPTV playlist", systemImage: "plus.circle.fill")
                        Spacer()
                        if saving { ProgressView() }
                    }
                }
                .disabled(saving || (pasteMode ? inlineM3U.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty : m3uURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
                .accessibilityIdentifier("addIPTVPlaylist")

                if let error { Text(error).font(.footnote).foregroundStyle(.orange) }
            } header: {
                Text("Add M3U + XMLTV playlist")
            } footer: {
                Text("Direct IPTV channels appear right inside Live TV alongside your Jellyfin channels, with optional XMLTV program guide data.")
            }.listRowBackground(Color.reelSurface)
        }
        .scrollContentBackground(.hidden).background(Color.reelBackground)
        .navigationTitle("IPTV playlists").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        .toolbarMinimizationBehavior(.never, for: .navigationBar)
    }

    private func addPlaylist() async {
        error = nil
        saving = true
        defer { saving = false }
        do {
            try await iptv.addPlaylist(
                name: name,
                m3uURLRaw: pasteMode ? "" : m3uURL,
                xmltvURLRaw: xmltvURL,
                inlineM3U: pasteMode ? inlineM3U : ""
            )
            name = ""
            m3uURL = ""
            xmltvURL = ""
            inlineM3U = ""
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private struct LiveTVProgramRow: View {
    let program: LiveTVProgram
    let channelName: String
    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                if let start = program.start { Text(start.formatted(date: .omitted, time: .shortened)).font(.subheadline.weight(.semibold)).monospacedDigit() }
                if let end = program.end { Text(end.formatted(date: .omitted, time: .shortened)).font(.caption).foregroundStyle(Color.reelMuted).monospacedDigit() }
                if program.isAiring() { Text("LIVE").font(.caption2.bold()).foregroundStyle(Color.reelBlue) }
            }.frame(width: 80, alignment: .leading)
            VStack(alignment: .leading, spacing: 6) {
                Text(program.Name).font(.headline).foregroundStyle(Color.reelText)
                if let episode = program.EpisodeTitle { Text(episode).font(.subheadline).foregroundStyle(Color.reelMuted).lineLimit(1) }
                Text(channelName).font(.caption).foregroundStyle(Color.reelMuted)
                if program.TimerId != nil || program.SeriesTimerId != nil { Label("Recording scheduled", systemImage: "record.circle").font(.caption).foregroundStyle(Color.reelBlue) }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(Color.reelMuted)
        }.padding(.vertical, 12).contentShape(Rectangle()).accessibilityElement(children: .combine)
    }
}

private struct LiveTVProgramDetailView: View {
    let program: LiveTVProgram
    let allowManagement: Bool
    let onRecorded: @MainActor () async -> Void
    let onWatch: (String) -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var detail: LiveTVProgram?
    @State private var draft: LiveTVRecordingDraft?
    @State private var loading = true
    @State private var saving = false
    @State private var error: String?
    @State private var message: String?
    @State private var confirmRecording = false
    @State private var recordSeries = false
    private var current: LiveTVProgram { detail ?? program }

    var body: some View {
        Form {
            Section {
                Artwork(item: current.artworkItem, backdrop: true, width: 900).frame(maxWidth: .infinity).frame(height: 180).clipShape(RoundedRectangle(cornerRadius: 14))
                Text(current.Name).font(.title2.bold()).accessibilityIdentifier("programTitle")
                if let episode = current.EpisodeTitle { Text(episode).font(.headline).foregroundStyle(Color.reelMuted) }
                if let channel = current.ChannelName { Label(channel, systemImage: "tv") }
                if let start = current.start { LabeledContent("Starts", value: start.formatted(date: .abbreviated, time: .shortened)) }
                if let end = current.end { LabeledContent("Ends", value: end.formatted(date: .abbreviated, time: .shortened)) }
                if let overview = current.Overview, !overview.isEmpty { Text(overview).font(.body).foregroundStyle(Color.reelMuted) }
                if current.isAiring(), let id = current.ChannelId { Button { onWatch(id) } label: { Label("Watch live", systemImage: "play.fill") }.accessibilityIdentifier("watchProgramLive") }
            }.listRowBackground(Color.reelSurface)
            if current.TimerId != nil || current.SeriesTimerId != nil {
                Section { Label("Recording scheduled", systemImage: "record.circle").foregroundStyle(Color.reelBlue); Text("Manage or cancel it in Scheduled or Series rules.").font(.footnote).foregroundStyle(Color.reelMuted) }.listRowBackground(Color.reelSurface)
            } else if allowManagement, current.canRecord() {
                Section("Recording options") {
                    if let options = draft {
                        Stepper("Start early: \(options.prePaddingMinutes) min", value: Binding(
                            get: { draft?.prePaddingMinutes ?? 0 },
                            set: { value in var updated = draft ?? LiveTVRecordingDraft(); updated.prePaddingMinutes = value; draft = updated }
                        ), in: 0...60).accessibilityIdentifier("recordingPrePadding")
                        Stepper("Finish late: \(options.postPaddingMinutes) min", value: Binding(
                            get: { draft?.postPaddingMinutes ?? 0 },
                            set: { value in var updated = draft ?? LiveTVRecordingDraft(); updated.postPaddingMinutes = value; draft = updated }
                        ), in: 0...120).accessibilityIdentifier("recordingPostPadding")
                        Button("Record this airing") { recordSeries = false; confirmRecording = true }.disabled(loading || saving || message != nil).accessibilityIdentifier("recordProgram")
                        if current.IsSeries == true {
                            Toggle("New episodes only", isOn: Binding(
                                get: { draft?.newEpisodesOnly ?? true },
                                set: { value in var updated = draft ?? LiveTVRecordingDraft(); updated.newEpisodesOnly = value; draft = updated }
                            ))
                            Toggle("Any channel", isOn: Binding(
                                get: { draft?.anyChannel ?? false },
                                set: { value in var updated = draft ?? LiveTVRecordingDraft(); updated.anyChannel = value; draft = updated }
                            ))
                            Toggle("Any time", isOn: Binding(
                                get: { draft?.anyTime ?? true },
                                set: { value in var updated = draft ?? LiveTVRecordingDraft(); updated.anyTime = value; draft = updated }
                            ))
                            Toggle("Skip episodes already in library", isOn: Binding(
                                get: { draft?.skipExisting ?? true },
                                set: { value in var updated = draft ?? LiveTVRecordingDraft(); updated.skipExisting = value; draft = updated }
                            ))
                            Button("Record series") { recordSeries = true; confirmRecording = true }.disabled(loading || saving || message != nil).accessibilityIdentifier("recordSeries")
                        }
                    } else if loading { ProgressView("Loading recording defaults…") }
                }.listRowBackground(Color.reelSurface)
            } else if !allowManagement {
                Section { Text(session.api?.isSimulatorPreview == true ? "Recording changes are disabled in the simulator preview of your real server." : "Recording management needs permission from your Jellyfin administrator.").font(.footnote).foregroundStyle(Color.reelMuted) }.listRowBackground(Color.reelSurface)
            }
            if let message { Section { Label(message, systemImage: "checkmark.circle.fill").foregroundStyle(Color.reelBlue) } }
            if let error { Section { Text(error).foregroundStyle(.orange); Button("Refresh program") { Task { await load() } }.disabled(saving) } }
            if saving { ProgressView("Saving recording…") }
        }
        .scrollContentBackground(.hidden).background(Color.reelBackground).navigationTitle("Program").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.disabled(saving) } }
        .toolbarMinimizationBehavior(.never, for: .navigationBar)
        .interactiveDismissDisabled(saving)
        .task(id: allowManagement) { await load() }
        .confirmationDialog(recordSeries ? "Record this series?" : "Record this airing?", isPresented: $confirmRecording, titleVisibility: .visible) {
            Button(recordSeries ? "Schedule series" : "Schedule recording") { Task { await schedule() } }
            Button("Cancel", role: .cancel) { }
        } message: { Text(recordSeries ? "Jellyfin will create a rule for future episodes using these recording options." : "Jellyfin will record this program on your server using these padding settings.") }
    }
    private func load() async {
        guard let api = session.api else { return }
        loading = true; error = nil
        defer { loading = false }
        do {
            let service = LiveTVAPI(api: api)
            let result = try await service.program(program.id)
            try Task.checkCancellation()
            detail = result
            if allowManagement && result.canRecord() { draft = try await service.defaults(program: result) }
        } catch is CancellationError { }
        catch { self.error = LiveTVStore.message(error) }
    }
    private func schedule() async {
        guard !saving, allowManagement, let api = session.api, let draft else { return }
        saving = true; error = nil; message = nil
        defer { saving = false }
        do {
            let service = LiveTVAPI(api: api)
            try await service.schedule(program: current, draft: draft, series: recordSeries)
            message = recordSeries ? "Series rule created" : "Recording scheduled"
            detail = try await service.program(program.id)
            await onRecorded()
        } catch {
            self.error = "The server couldn’t confirm the recording change. Refresh this program and Scheduled before trying again. " + LiveTVStore.message(error)
        }
    }
}
