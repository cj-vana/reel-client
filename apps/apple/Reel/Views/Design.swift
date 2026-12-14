import SwiftUI

extension Color {
    static let reelBackground = Color(red: 0.047, green: 0.047, blue: 0.055)
    static let reelSurface = Color(red: 0.090, green: 0.090, blue: 0.102)
    static let reelSurfaceRaised = Color(red: 0.133, green: 0.133, blue: 0.149)
    static let reelBlue = Color(red: 0.61, green: 0.86, blue: 0.76)
    static let reelText = Color(red: 0.957, green: 0.957, blue: 0.965)
    static let reelMuted = Color(red: 0.957, green: 0.957, blue: 0.965).opacity(0.64)
    static let reelTertiary = Color(red: 0.957, green: 0.957, blue: 0.965).opacity(0.46)
    static let reelHairline = Color.white.opacity(0.08)
    static let reelHairlineStrong = Color.white.opacity(0.16)
    static let reelFill = Color.white.opacity(0.09)
    static let reelStar = Color(red: 0.95, green: 0.80, blue: 0.49)
}

/// Lightweight tactile haptics on iOS so playback controls, filters, and quick actions feel responsive.
@MainActor enum ReelHaptics {
    static func light() {
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        #endif
    }

    static func soft() {
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        #endif
    }

    static func medium() {
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        #endif
    }

    static func selection() {
        #if os(iOS)
        UISelectionFeedbackGenerator().selectionChanged()
        #endif
    }

    static func success() {
        #if os(iOS)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        #endif
    }
}

/// Tactile press-down spring for media posters, episode tiles, and cards.
struct ReelCardButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.965
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? scale : 1)
            .brightness(configuration.isPressed ? -0.04 : 0)
            .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.72), value: configuration.isPressed)
    }
}

/// Native long-press context menu for movies, series, episodes, and collections across Home, Library, and Details.
struct MediaCardQuickActions: ViewModifier {
    let item: MediaItem
    @Environment(Session.self) private var session
    @Environment(PlaybackController.self) private var playback

    func body(content: Content) -> some View {
        if item.isContainer {
            content.contextMenu {
                if let account = session.account {
                    let shelf = PinnedSmartShelf(
                        title: item.Name,
                        parentID: item.id,
                        parentType: item.Type ?? "BoxSet"
                    )
                    let pinned = HomePreferencesStore.shared.isPinned(signature: shelf.signature, for: account.id)
                    Button {
                        if pinned {
                            ReelHaptics.light()
                            HomePreferencesStore.shared.unpin(signature: shelf.signature, for: account.id)
                        } else {
                            ReelHaptics.success()
                            HomePreferencesStore.shared.pin(shelf, for: account.id)
                        }
                    } label: {
                        Label(
                            pinned ? "Unpin from Home and Sidebar" : "Pin to Home and Sidebar",
                            systemImage: pinned ? "pin.slash" : "pin"
                        )
                    }
                }
            }
        } else {
            content.contextMenu {
                if !item.isSeries {
                    Button {
                        ReelHaptics.light()
                        playback.present(item)
                    } label: {
                        Label(item.resumeTicks > 0 ? "Resume" : "Play", systemImage: "play.fill")
                    }
                    if item.resumeTicks > 0 {
                        Button {
                            ReelHaptics.light()
                            var beginning = item
                            beginning.UserData?.PlaybackPositionTicks = 0
                            playback.present(beginning, fromBeginning: true)
                        } label: {
                            Label("Play from beginning", systemImage: "arrow.counterclockwise")
                        }
                    }
                }
                if let api = session.api, let account = session.account, !api.isSimulatorPreview {
                    let revision = session.revision
                    Button {
                        let next = !item.isFavorite
                        Task { @MainActor in
                            do {
                                try await api.favorite(item.id, value: next)
                                ReelHaptics.success()
                                _ = session.invalidateCatalogue(accountID: account.id, revision: revision)
                            } catch { }
                        }
                    } label: {
                        Label(item.isFavorite ? "Remove from Favorites" : "Add to Favorites",
                              systemImage: item.isFavorite ? "heart.slash" : "heart")
                    }
                    if api.recordsHistory, !item.isSeries, item.supportsWatchedMutation,
                       let currentPlayed = item.itemWatched {
                        let nextPlayed = !currentPlayed
                        let plan = WatchedMutationPlan(item: item, played: nextPlayed, account: account, revision: revision)
                        if !plan.requiresConfirmation, let path = plan.path {
                            Button {
                                Task { @MainActor in
                                    do {
                                        try await api.post(path, query: ["userId": api.userID ?? ""], method: plan.method)
                                        ReelHaptics.success()
                                        _ = session.invalidateCatalogue(accountID: account.id, revision: revision)
                                    } catch { }
                                }
                            } label: {
                                Label(nextPlayed ? "Mark as watched" : "Mark as unwatched",
                                      systemImage: nextPlayed ? "checkmark.circle" : "circle")
                            }
                        }
                    }
                }
            }
        }
    }
}

extension View {
    func mediaCardQuickActions(for item: MediaItem) -> some View {
        modifier(MediaCardQuickActions(item: item))
    }
}

/// Subtle breathing shimmer for loading placeholders; stays still when Reduce Motion is enabled.
struct ReelShimmer: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var glowing = false

    func body(content: Content) -> some View {
        content
            .opacity(reduceMotion ? 0.82 : (glowing ? 0.96 : 0.56))
            .onAppear {
                guard !reduceMotion else { glowing = false; return }
                withAnimation(.easeInOut(duration: 1.15).repeatForever(autoreverses: true)) {
                    glowing = true
                }
            }
            .onChange(of: reduceMotion) { _, reduced in
                if reduced { glowing = false }
            }
    }
}

extension View {
    /// The canvas behind a page, and behind the navigation container that holds it. After an iPad
    /// turns to landscape the container can show below a page's own background, and in dark mode
    /// the container's system background is pure black.
    func reelCanvas() -> some View {
        background(Color.reelBackground).containerBackground(Color.reelBackground, for: .navigation)
    }
}

/// One radius scale for the whole app: artwork, controls, and fully round chips.
enum ReelRadius {
    static let artwork: CGFloat = 10
    static let control: CGFloat = 12
}

/// Picks two-column layouts from the size class and the width a screen is given, never from the
/// device idiom or the screen size. A book-style foldable iPhone reports the phone idiom while its
/// open inner screen is regular width and only about 626 to 669 points across, so each test below
/// is the sum of the narrowest columns that layout can show.
enum AdaptiveLayout {
    /// Below this width a regular-width layout uses the tighter margins and type.
    static let roomyWidth: CGFloat = 760

    static func margin(regular: Bool, width: CGFloat) -> CGFloat {
        !regular ? 20 : width < roomyWidth ? 28 : 40
    }

    /// Details: poster beside an information column that holds Play over five action tiles.
    enum Details {
        static let posterMinimum: CGFloat = 140
        static let spacing: CGFloat = 24
        /// Five action tiles at their 64 point minimum, 8 points apart.
        static let informationMinimum: CGFloat = 5 * 64 + 4 * 8
    }

    static func detailsSideBySide(_ sizeClass: UserInterfaceSizeClass?, accessibility: Bool, width: CGFloat) -> Bool {
        sizeClass == .regular && !accessibility
            && width >= 2 * margin(regular: true, width: 0) + Details.posterMinimum + Details.spacing + Details.informationMinimum
    }

    /// Home: the wide featured band, whose text column needs room for a two-line title and two buttons.
    enum Home {
        static let bandTextMinimum: CGFloat = 360
        static let bandPadding: CGFloat = 28
    }

    static func homeBand(_ sizeClass: UserInterfaceSizeClass?, accessibility: Bool, width: CGFloat) -> Bool {
        sizeClass == .regular && !accessibility
            && width >= 2 * margin(regular: true, width: 0) + 2 * Home.bandPadding + Home.bandTextMinimum
    }

    /// Sign-in: the introduction beside the form.
    enum Connect {
        static let introductionMinimum: CGFloat = 240
        static let spacing: CGFloat = 48
        static let formMinimum: CGFloat = 340
        static let margin: CGFloat = 40
        /// A stacked layout in a regular-width window stays a readable column.
        static let stackedColumn: CGFloat = 520
    }

    static func connectSideBySide(_ sizeClass: UserInterfaceSizeClass?, accessibility: Bool, width: CGFloat) -> Bool {
        sizeClass == .regular && !accessibility
            && width >= 2 * Connect.margin + Connect.introductionMinimum + Connect.spacing + Connect.formMinimum
    }
}

extension EnvironmentValues {
    /// The fold of a book-style foldable in global coordinates, published by MainView while the
    /// phone is held part way open. Nil when it is opened flat, folded, or has no fold.
    @Entry var foldCrease: CGRect?
    /// True on the inner screen of a foldable, whatever its posture. Published by MainView.
    @Entry var onFoldable = false
    /// The screen's safe-area insets at the root, published by MainView. A foldable's side strip,
    /// which holds the status bar and the tab bar, shows up here even where a pushed screen reports
    /// a narrower inset. Art runs under the strip; words and controls keep clear of it.
    @Entry var screenInsets = EdgeInsets()
}

/// The two pages either side of an open foldable's crease, in a view's own coordinates. Text and
/// controls stay on one page; only artwork may run across the crease.
struct FoldSpread: Equatable {
    /// Each page has to hold a readable column, so a crease near an edge makes no spread. This
    /// also leaves the folded outer screen, 466 points wide, with a single page.
    static let pageMinimum: CGFloat = 300
    /// The clear space kept on each side of the crease by anything that scrolls sideways in a page.
    static let gutter: CGFloat = 16

    /// The crease band, in the view's coordinates.
    let crease: CGRect

    /// `frame` is the view's own frame in global coordinates.
    init?(crease global: CGRect?, in frame: CGRect) {
        guard let global, global.height > global.width else { return nil }
        let local = global.offsetBy(dx: -frame.minX, dy: -frame.minY)
        guard local.minX >= Self.pageMinimum, frame.width - local.maxX >= Self.pageMinimum else { return nil }
        crease = local
    }

    /// Width of the left page, from the view's leading edge to the crease.
    var leadingWidth: CGFloat { crease.minX }
    /// Where the right page begins.
    var trailingStart: CGFloat { crease.maxX }
}

/// Follows a foldable's hinge and records whether it is part way open.
struct FollowHinge: ViewModifier {
    @Binding var partlyOpen: Bool
    func body(content: Content) -> some View {
        if #available(iOS 27.1, *) {
            content.onHingeChange { _, context in
                let now = context.hinge?.status == .partiallyOpen
                if now != partlyOpen { partlyOpen = now }
            }
        } else {
            content
        }
    }
}

/// Columns for a grid of posters or rows. On a half-open foldable each page holds its own columns
/// and the gap between the two pages sits on the crease, the same distance either side of it, so
/// no poster or title is on the fold.
struct PosterGrid: Equatable {
    /// Columns in a row, across both pages when there are two.
    let count: Int
    /// Width of one column.
    let width: CGFloat
    /// On a spread: the columns on the left page, and the gap that carries the row over the crease.
    let pageColumns: Int?
    let pageGap: CGFloat?
    /// On a spread: how far past the margin the first column starts, so the left page's columns
    /// end beside the crease.
    var leadingInset: CGFloat = 0
    /// The narrowest poster on a page of an open foldable.
    static let spreadMinimum: CGFloat = 132

    /// - Parameters:
    ///   - availableWidth: the grid's full width, margins included.
    ///   - minimum: the narrowest a column may be before one fewer is used.
    ///   - single: one column a page (a list), instead of as many as fit.
    ///   - spread: the two pages, in the grid's own coordinates, when the screen is an open foldable.
    ///   - rowMinimum: with `single`, the narrowest a row may be for two columns of rows to be used
    ///     on one wide page. Nil keeps rows to one column.
    static func resolve(availableWidth: CGFloat, margin: CGFloat, minimum: CGFloat, spacing: CGFloat,
                        single: Bool, spread: FoldSpread?, rowMinimum: CGFloat? = nil) -> PosterGrid {
        if let spread {
            // The same clear space is kept on each side of the crease as everywhere else.
            let left = spread.leadingWidth - margin - FoldSpread.gutter
            let right = availableWidth - spread.trailingStart - margin - FoldSpread.gutter
            // A page is narrower than a phone screen, so posters may be a little smaller here: two
            // to a page read better than one poster filling it.
            let pageMinimum = single ? minimum : min(minimum, Self.spreadMinimum)
            if min(left, right) >= pageMinimum {
                // The pages can differ in width (a side strip takes part of one). Both hold the same
                // number of columns at the narrower page's width and sit against the crease, so the
                // gap between them is centred on it; the wider page keeps its spare room at its
                // outer edge.
                let page = min(left, right)
                let columns = single ? 1 : max(1, Int((page + spacing) / (pageMinimum + spacing)))
                let width = (page - CGFloat(columns - 1) * spacing) / CGFloat(columns)
                return PosterGrid(count: columns * 2, width: width, pageColumns: columns,
                                  pageGap: spread.crease.width + 2 * FoldSpread.gutter, leadingInset: left - page)
            }
        }
        let content = availableWidth - 2 * margin
        // Rows go two across once each column can be `rowMinimum` wide, so a wide screen is not left
        // half empty beside one column of rows.
        let rows = rowMinimum.map { content + spacing >= 2 * ($0 + spacing) ? 2 : 1 } ?? 1
        let count = single ? rows : max(2, Int((content + spacing) / (minimum + spacing)))
        return PosterGrid(count: count, width: max(80, (content - CGFloat(count - 1) * spacing) / CGFloat(count)),
                          pageColumns: nil, pageGap: nil)
    }

    /// Flexible columns on one page; fixed columns with the crease gap on a spread.
    func columns(spacing: CGFloat) -> [GridItem] {
        guard let pageColumns, let pageGap else {
            return Array(repeating: GridItem(.flexible(), spacing: spacing, alignment: .top), count: count)
        }
        return (0..<count).map { GridItem(.fixed(width), spacing: $0 == pageColumns - 1 ? pageGap : spacing, alignment: .top) }
    }
}

/// Keeps a list or form to a readable column on a wide screen, and to the left page of an open
/// foldable, so its rows neither stretch across an iPad nor run over the crease.
struct ReadableColumn: ViewModifier {
    static let maxWidth: CGFloat = 680
    static let margin: CGFloat = 20
    @Environment(\.foldCrease) private var foldCrease
    @State private var frame = CGRect.zero

    enum Layout: Equatable {
        /// A centered list this wide, its own margins included.
        case column(CGFloat)
        /// Rows end this far from the trailing edge, short of the crease.
        case leftPage(trailing: CGFloat)
    }

    func body(content: Content) -> some View {
        Group {
            // A list honors a trailing content margin but not a leading one, so a centered column
            // narrows the list itself; the background around it stays the caller's.
            switch Self.layout(width: frame.width, spread: FoldSpread(crease: foldCrease, in: frame)) {
            case .column(let width): content.frame(maxWidth: width)
            case .leftPage(let trailing): content.contentMargins(.trailing, trailing, for: .scrollContent)
            case nil: content
            }
        }
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
    }

    /// Nil where the system's own margins already give a readable column.
    static func layout(width: CGFloat, spread: FoldSpread?) -> Layout? {
        if let spread { return .leftPage(trailing: width - spread.leadingWidth + margin) }
        guard width > maxWidth + 4 * margin else { return nil }
        return .column(maxWidth + 2 * margin)
    }
}

/// For the root of a sheet. On a phone held like a book a sheet's panel can lie on the crease;
/// its content, bar and buttons included, then stops short of it.
struct ClearOfCrease: ViewModifier {
    /// Narrower than this and the left part of a sheet cannot hold a readable column.
    static let minimumColumn: CGFloat = 260
    @Environment(\.foldCrease) private var foldCrease
    @State private var frame = CGRect.zero

    func body(content: Content) -> some View {
        content
            .padding(.trailing, Self.trailingInset(frame: frame, crease: foldCrease))
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
    }

    /// How far the content stops short of the sheet's trailing edge. `frame` is the sheet's own
    /// frame and `crease` the fold, both in global coordinates.
    static func trailingInset(frame: CGRect, crease: CGRect?) -> CGFloat {
        // The system already keeps a sheet to the left page of a half-open foldable, but its panel
        // can reach a little way onto the crease; a sheet that spans both pages is cut back the same way.
        guard let crease, crease.height > crease.width, crease.minX > frame.minX,
              frame.maxX > crease.minX - FoldSpread.gutter,
              crease.minX - frame.minX - FoldSpread.gutter >= minimumColumn else { return 0 }
        return frame.maxX - crease.minX + FoldSpread.gutter
    }
}

extension View {
    /// See `ClearOfCrease`.
    func clearOfCrease() -> some View { modifier(ClearOfCrease()) }
}

/// Keeps a whole navigation stack, its bar included, on the left page of a phone held like a
/// book. For the screens with no two-page layout of their own: everything they show and push
/// stays clear of the crease, laid out as on a phone.
struct LeadingPage: ViewModifier {
    @Environment(\.foldCrease) private var foldCrease
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var frame = CGRect.zero

    func body(content: Content) -> some View {
        let page = FoldSpread(crease: foldCrease, in: frame).map { $0.leadingWidth - FoldSpread.gutter }
        content
            .environment(\.horizontalSizeClass, page == nil ? horizontalSizeClass : .compact)
            // The stack still insets its content (not its bar) by the strip beside a foldable's
            // screen, so rows end short of the page's edge by the strip's width.
            .frame(maxWidth: page ?? .infinity)
            // Measured outside the page's own frame, so the measurement never follows the layout it decides.
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { Color.reelBackground.ignoresSafeArea() }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
    }
}

struct ReelMark: View {
    /// The mark alone, for a narrow bar such as the vertical bar beside a foldable's outer screen.
    var markOnly = false
    var body: some View {
        HStack(spacing: 9) {
            Image("BrandMark").renderingMode(.template).resizable().scaledToFit().frame(width: 27, height: 27).foregroundStyle(Color.reelBlue)
            if !markOnly { Text("Reel").font(.system(size: 25, weight: .bold)).tracking(-0.8) }
        }
        .foregroundStyle(Color.reelText)
        .accessibilityElement(children: .ignore).accessibilityLabel("Reel")
    }
}

struct Eyebrow: View {
    let text: String
    var body: some View { Text(text).font(.subheadline.weight(.semibold)).foregroundStyle(Color.reelMuted) }
}

struct PrimaryButton: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline)
            .padding(.horizontal, 22).padding(.vertical, 13)
            .frame(minHeight: 50).background(Color.reelText, in: RoundedRectangle(cornerRadius: ReelRadius.control))
            .foregroundStyle(Color.reelBackground)
            .shadow(color: .black.opacity(0.3), radius: 14, y: 6)
            .opacity(!isEnabled ? 0.4 : configuration.isPressed ? 0.8 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

struct QuietButton: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.subheadline.weight(.semibold)).padding(14).frame(minHeight: 48)
            .background(.white.opacity(configuration.isPressed ? 0.18 : 0.1), in: RoundedRectangle(cornerRadius: ReelRadius.control))
            .overlay(RoundedRectangle(cornerRadius: ReelRadius.control).strokeBorder(Color.reelHairline, lineWidth: 1))
            .foregroundStyle(Color.reelText).opacity(isEnabled ? 1 : 0.4)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

/// Icon over a short label, used for the secondary actions on Details. At
/// accessibility sizes the icon moves beside the label so the text can wrap.
struct ActionTile: View {
    let title: String
    let systemImage: String
    var highlighted = false
    var progress: Double?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                HStack(spacing: 14) {
                    icon
                    Text(title).font(.body.weight(.medium)).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, minHeight: 56, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 10)
            } else {
                VStack(spacing: 6) {
                    icon
                    Text(title).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
                }.frame(maxWidth: .infinity, minHeight: 64).padding(.horizontal, 4)
            }
        }
        .foregroundStyle(Color.reelText)
        .background(Color.reelFill, in: RoundedRectangle(cornerRadius: ReelRadius.control))
        .overlay(RoundedRectangle(cornerRadius: ReelRadius.control).strokeBorder(highlighted ? Color.reelBlue.opacity(0.3) : Color.reelHairline, lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: ReelRadius.control))
        .opacity(isEnabled ? 1 : 0.45)
    }

    @ViewBuilder private var icon: some View {
        if let progress {
            ZStack {
                Circle().stroke(Color.white.opacity(0.2), lineWidth: 2.5)
                Circle().trim(from: 0, to: max(0.04, progress)).stroke(Color.reelBlue, style: StrokeStyle(lineWidth: 2.5, lineCap: .round)).rotationEffect(.degrees(-90))
                Image(systemName: "stop.fill").font(.system(size: 8, weight: .bold))
            }.frame(width: 22, height: 22).frame(height: 26)
        } else {
            Image(systemName: systemImage).font(.title3).frame(height: 26)
                .foregroundStyle(highlighted ? Color.reelBlue : Color.reelText)
        }
    }
}

/// Compact menu trigger: a category and its current value in a round chip.
struct OptionChip: View {
    let title: String
    let systemImage: String
    var value: String?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            // Full width, value under the title, so neither has to be cut.
            HStack(spacing: 12) {
                Image(systemName: systemImage).font(.body.weight(.semibold)).foregroundStyle(Color.reelMuted)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.semibold)).foregroundStyle(Color.reelText)
                    if let value, !value.isEmpty { Text(value).font(.subheadline).foregroundStyle(Color.reelMuted) }
                }.fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16).padding(.vertical, 10).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(Color.reelFill, in: RoundedRectangle(cornerRadius: ReelRadius.control))
            .overlay(RoundedRectangle(cornerRadius: ReelRadius.control).strokeBorder(Color.reelHairline, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: ReelRadius.control))
        } else {
            HStack(spacing: 7) {
                Image(systemName: systemImage).font(.footnote.weight(.semibold)).foregroundStyle(Color.reelMuted)
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.reelText)
                if let value, !value.isEmpty {
                    Text(value).font(.subheadline).foregroundStyle(Color.reelMuted).lineLimit(1)
                }
                Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.bold)).foregroundStyle(Color.reelTertiary)
            }
            .padding(.horizontal, 14).frame(minHeight: 44)
            .background(Color.reelFill, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.reelHairline, lineWidth: 1))
            .contentShape(Capsule())
        }
    }
}

/// Lays children out left to right and wraps them onto new rows.
struct WrapLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + lineSpacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: min(width, proposal.width ?? width), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: ProposedViewSize(width: min(size.width, bounds.width), height: size.height))
                x += min(size.width, bounds.width) + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [(indices: [Int], width: CGFloat, height: CGFloat)] {
        var rows: [(indices: [Int], width: CGFloat, height: CGFloat)] = []
        var current: (indices: [Int], width: CGFloat, height: CGFloat) = ([], 0, 0)
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil))
            let itemWidth = min(size.width, width)
            let needed = current.indices.isEmpty ? itemWidth : current.width + spacing + itemWidth
            if needed > width, !current.indices.isEmpty {
                rows.append(current)
                current = ([index], itemWidth, size.height)
            } else {
                current = (current.indices + [index], needed, max(current.height, size.height))
            }
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}

/// Year, rating, runtime and media badges, spaced rather than dot separated.
struct MetadataLine: View {
    let item: MediaItem
    var source: MediaSource?
    var foreground = Color.reelMuted

    var body: some View {
        WrapLayout(spacing: 10, lineSpacing: 6) {
            if let year = item.ProductionYear { Text(String(year)) }
            if let rating = item.OfficialRating, !rating.isEmpty { MediaBadge(text: rating) }
            if item.isSeries { Text("Series") } else if let duration = item.duration { Text(duration) }
            if let score = item.CommunityRating {
                HStack(spacing: 4) {
                    Image(systemName: "star.fill").font(.caption).foregroundStyle(Color.reelStar).accessibilityHidden(true)
                    Text(String(format: "%.1f", score)).foregroundStyle(Color.reelText)
                }
            }
            ForEach(source?.badges ?? [], id: \.self) { MediaBadge(text: $0) }
        }
        .font(.subheadline.weight(.medium)).foregroundStyle(foreground)
        .accessibilityElement(children: .combine)
    }
}

struct MediaBadge: View {
    let text: String
    var body: some View {
        Text(text).font(.caption.weight(.bold)).padding(.horizontal, 6).padding(.vertical, 2)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.white.opacity(0.32), lineWidth: 1))
    }
}

/// Thin progress line with a track, drawn along the bottom of a thumbnail.
struct WatchProgressBar: View {
    let value: Double
    private var clamped: Double { min(1, max(0, value.isFinite ? value : 0)) }
    var body: some View {
        GeometryReader { geometry in
            Capsule().fill(Color.white.opacity(0.22))
                .overlay(alignment: .leading) { Capsule().fill(Color.reelBlue).frame(width: max(4, geometry.size.width * clamped)) }
        }.frame(height: 4).accessibilityLabel("Watch progress").accessibilityValue("\(Int((clamped * 100).rounded())) percent")
    }
}

struct FailureView: View {
    let message: String
    let retry: () -> Void
    var body: some View {
        ContentUnavailableView {
            Label("Let’s try that again", systemImage: "wifi.exclamationmark")
        } description: { Text(message) } actions: {
            Button("Try again", action: retry).buttonStyle(PrimaryButton()).accessibilityIdentifier("retry")
        }
    }
}

struct PosterCard: View {
    let item: MediaItem
    var width: CGFloat = 148
    var selected: Bool = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Artwork(item: item, width: 400).frame(width: width, height: width * 1.5)
                .overlay(alignment: .topLeading) {
                    if item.UserData?.Played == true {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Color.reelBlue, Color.reelBackground.opacity(0.82))
                            .padding(7).accessibilityLabel("Watched")
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if item.isFavorite { Image(systemName: "heart.fill").font(.system(size: 11)).padding(7).background(.black.opacity(0.6), in: Circle()).padding(7).foregroundStyle(Color.reelBlue) }
                }
                .overlay(alignment: .bottom) {
                    if item.progress > 0, item.UserData?.Played != true { WatchProgressBar(value: item.progress).padding(8) }
                }
                .clipShape(RoundedRectangle(cornerRadius: ReelRadius.artwork))
                .overlay(RoundedRectangle(cornerRadius: ReelRadius.artwork).strokeBorder(selected ? Color.reelBlue : Color.reelHairline, lineWidth: selected ? 2 : 1))
                .shadow(color: .black.opacity(0.3), radius: 10, y: 5)
            Text(item.title).font(.subheadline.weight(.semibold)).lineLimit(2).foregroundStyle(Color.reelText)
            Text(item.subtitle).font(.caption).lineLimit(1).foregroundStyle(Color.reelMuted)
        }
        .frame(width: width, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct ResumeCard: View {
    let item: MediaItem
    var width: CGFloat = 274
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Artwork(item: item.thumbnailItem, backdrop: true, width: 600).frame(width: width, height: width * 9 / 16)
                .overlay {
                    LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .center, endPoint: .bottom)
                }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 8) {
                        Image(systemName: "play.fill").font(.system(size: 13, weight: .bold)).frame(width: 30, height: 30)
                            .background(.ultraThinMaterial, in: Circle())
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
                        WatchProgressBar(value: item.progress)
                    }.padding(10)
                }.clipShape(RoundedRectangle(cornerRadius: ReelRadius.artwork))
                .overlay(RoundedRectangle(cornerRadius: ReelRadius.artwork).strokeBorder(Color.reelHairline, lineWidth: 1))
                .shadow(color: .black.opacity(0.3), radius: 10, y: 5)
            Text(item.title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.reelText).lineLimit(1)
            Text(caption).font(.caption).foregroundStyle(Color.reelMuted).lineLimit(1)
        }.frame(width: width, alignment: .leading).accessibilityElement(children: .combine)
    }

    /// "S1 E2 Manifest" for an episode, the time left for anything else.
    private var caption: String {
        item.Type == "Episode" ? item.subtitle : item.remainingText ?? item.duration ?? ""
    }
}

struct EpisodeCard: View {
    let item: MediaItem
    var width: CGFloat = 274
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Artwork(item: item.thumbnailItem, backdrop: true, width: 600)
                .frame(width: width, height: width * 9 / 16)
                .overlay(alignment: .topTrailing) {
                    if item.isFavorite { Image(systemName: "heart.fill").font(.system(size: 11)).padding(7).background(.black.opacity(0.6), in: Circle()).padding(7).foregroundStyle(Color.reelBlue) }
                }
                .overlay(alignment: .bottom) {
                    if item.progress > 0, item.UserData?.Played != true { WatchProgressBar(value: item.progress).padding(10) }
                }
                .clipShape(RoundedRectangle(cornerRadius: ReelRadius.artwork))
                .overlay(RoundedRectangle(cornerRadius: ReelRadius.artwork).strokeBorder(Color.reelHairline, lineWidth: 1))
                .shadow(color: .black.opacity(0.28), radius: 10, y: 5)
            Text(item.title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.reelText).lineLimit(1)
            Text(item.subtitle).font(.caption).foregroundStyle(Color.reelMuted).lineLimit(1)
        }.frame(width: width, alignment: .leading).contentShape(Rectangle())
            .accessibilityElement(children: .combine)
    }
}

/// Placeholder shaped like a row of cards, shown while a row loads.
struct SkeletonRow: View {
    var count = 4
    var width: CGFloat = 148
    var aspect: CGFloat = 1.5
    var body: some View {
        HStack(spacing: 14) {
            ForEach(0..<count, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 8) {
                    RoundedRectangle(cornerRadius: ReelRadius.artwork).fill(Color.reelSurface).frame(width: width, height: width * aspect)
                    RoundedRectangle(cornerRadius: 4).fill(Color.reelSurface).frame(width: width * 0.7, height: 12)
                    RoundedRectangle(cornerRadius: 4).fill(Color.reelSurface).frame(width: width * 0.4, height: 10)
                }
            }
        }.modifier(ReelShimmer()).accessibilityHidden(true)
    }
}
