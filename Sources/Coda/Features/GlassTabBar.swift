import SwiftUI

#if os(iOS)
import UIKit
#endif

enum IOSTab: Hashable {
    case home, search, library
}

extension IOSTab {
    /// Bottom navigation order shared by iPhone and compact windows.
    static let barItems: [GlassTabBar.Item] = [
        .init(tab: .home, title: "推荐", icon: "house"),
        .init(tab: .search, title: "探索", icon: "safari"),
        .init(tab: .library, title: "音乐库", icon: NavigationSymbol.library),
    ]
}

private struct CompactWindowLayoutKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var compactWindowLayout: Bool {
        get { self[CompactWindowLayoutKey.self] }
        set { self[CompactWindowLayoutKey.self] = newValue }
    }
}

/// The phone presentation is shared by iPhone and every compact app window.
struct PhonePageLayout: DynamicProperty {
    var contentInset: CGFloat { isEnabled ? Theme.Spacing.phonePage : Theme.Layout.contentInset }
    @Environment(\.compactWindowLayout) private var compactWindowLayout
    var isEnabled: Bool {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .phone || compactWindowLayout
        #else
        compactWindowLayout
        #endif
    }
}

enum WindowLayout {
    static let compactWidth: CGFloat = 760
    #if os(macOS)
    // Playback needs more room for two columns than browsing with a sidebar.
    static let singleColumnPlayerWidth: CGFloat = 1180
    #endif
    static let minimumWidth: CGFloat = 360
}


/// The navigation capsule stays fully expanded; every tab, search included,
/// is a regular item in it.
struct GlassTabBar: View {
    struct Item: Identifiable {
        let tab: IOSTab
        let title: LocalizedStringKey
        let icon: String
        var id: IOSTab { tab }
    }

    let items: [Item]
    @Binding var selection: IOSTab
    var onReselect: (IOSTab) -> Void = { _ in }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Finger x (in content space) while actively dragging the pill; nil at rest.
    @State private var dragX: CGFloat?
    @State private var isDragging = false

    private let innerInset: CGFloat = 4
    private let contentHeight: CGFloat = 56
    private var settle: Animation {
        reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.35, dampingFraction: 0.82)
    }

    var body: some View {
        GeometryReader { geo in
            let count = max(items.count, 1)
            let cellW = max(geo.size.width, 1) / CGFloat(count)
            let selectedIndex = items.firstIndex { $0.tab == selection } ?? 0
            let restX = cellW * (CGFloat(selectedIndex) + 0.5)
            let pillX = isDragging
                ? min(max(dragX ?? restX, cellW / 2), geo.size.width - cellW / 2)
                : restX

            ZStack(alignment: .leading) {
                selectionPill
                    .frame(width: cellW - 8, height: contentHeight)
                    .position(x: pillX, y: geo.size.height / 2)

                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    Button {
                        if selection == item.tab { onReselect(item.tab) }
                        else { withAnimation(settle) { selection = item.tab } }
                    } label: {
                        itemLabel(item)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selection == item.tab ? .isSelected : [])
                    .frame(width: cellW, height: contentHeight)
                    .position(x: cellW * (CGFloat(index) + 0.5), y: contentHeight / 2)
                }
            }
            .contentShape(Rectangle())
            .simultaneousGesture(dragGesture(cellW: cellW, count: count))
        }
        .frame(height: contentHeight)
        .padding(innerInset)
        .blocksTouchPassThrough(in: Capsule())
        .modifier(LegacyTabSurface())
    }

    private func itemLabel(_ item: GlassTabBar.Item) -> some View {
        let isSelected = selection == item.tab
        return VStack(spacing: 3) {
            Group {
                if item.icon == NavigationSymbol.library {
                    LibraryStackIcon().frame(width: 26, height: 26)
                } else {
                    Image(systemName: item.icon)
                        .font(.system(size: 23, weight: .semibold))
                        .symbolVariant(.fill)
                }
            }
            Text(item.title)
                .font(.system(size: 10, weight: .semibold))
        }
        .foregroundStyle(isSelected
                         ? AnyShapeStyle(Theme.accent)
                         : AnyShapeStyle(Color.primary.opacity(0.8)))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
    }

    /// The sliding indicator — a bar-height capsule with Telegram's faint tint.
    private var selectionPill: some View {
        Capsule(style: .continuous)
            .fill(colorScheme == .dark
                  ? Color.white.opacity(0.10)
                  : Color.black.opacity(0.075))
    }

    private func index(for x: CGFloat, cellW: CGFloat, count: Int) -> Int {
        min(max(Int(x / cellW), 0), count - 1)
    }

    private func dragGesture(cellW: CGFloat, count: Int) -> some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                // Wait for a clear horizontal intent before "lifting" the pill,
                // so a plain tap slides rather than teleporting to the finger.
                guard abs(value.translation.width) > abs(value.translation.height), !items.isEmpty else { return }
                if !isDragging && abs(value.translation.width) < 8 { return }
                isDragging = true
                dragX = value.location.x
                let tab = items[index(for: value.location.x, cellW: cellW, count: count)].tab
                if tab != selection { selection = tab }   // live switch, pill tracks finger
            }
            .onEnded { value in
                guard isDragging, !items.isEmpty else { return }
                let tab = items[index(for: value.location.x, cellW: cellW, count: count)].tab
                withAnimation(settle) { selection = tab; dragX = nil; isDragging = false }
            }
    }
}

/// Shared floating glass material for the tab capsule.
struct LegacyTabSurface: ViewModifier {
    func body(content: Content) -> some View {
        content.modifier(FloatingGlassSurface(shape: Capsule()))
    }
}

/// Renders mini-player content inside either a system-owned tab accessory or
/// the material-backed compatibility overlay used before iOS 26.
///
/// Do not add a background for `bottomAccessory` or `inlineAccessory`: the
/// tab view owns their Liquid Glass surface and adding another material creates
/// a visibly nested card.
struct IOSMiniPlayerBar: View {
    enum Presentation {
        case bottomAccessory
        case inlineAccessory
        case legacyOverlay
        case compactOverlay

        var isInline: Bool { self == .inlineAccessory || self == .compactOverlay }
        var drawsBackground: Bool { self == .legacyOverlay || self == .compactOverlay }
    }

    @EnvironmentObject private var player: PlayerService
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let presentation: Presentation

    /// When set, a swipe up on the bar invokes this instead of opening Now
    /// Playing. Used by the Safari-style bottom bar to open 探索.
    var onSwipeUp: (() -> Void)? = nil
    /// When set, a horizontal swipe invokes this with `true` for a left swipe
    /// (next track, matching NowPlayingArtworkSwipe) and `false` for a right
    /// swipe (previous track). When nil, horizontal swipes do nothing.
    var onSwipeHorizontal: ((Bool) -> Void)? = nil
    /// When true, the compact bar shows a small artist/album line under the
    /// title. The Safari-style bar and the native tab-bar accessory
    /// (scroll-collapse / original, inline when minimized) both opt in.
    var showsSubtitle: Bool = false
    /// Called with the pill's upward lift while a Safari swipe-up drag is in
    /// progress (0 at rest). The Safari-style bar moves the whole pill with
    /// it; other usages ignore it.
    var onDragLiftChanged: ((CGFloat) -> Void)? = nil

    /// True once the current touch has moved far enough to count as a swipe
    /// rather than a tap; a swipe must not also open Now Playing.
    @State private var swipeRecognized = false
    /// True once the medium haptic has fired for the current swipe-up drag.
    @State private var swipeUpHapticFired = false
    /// Slide direction for the next track change: true = swiped left (next),
    /// false = swiped right (previous), nil = not a swipe (neutral fade).
    @State private var slideDirection: Bool? = nil
    /// Width the title/subtitle column actually gets (measured from its
    /// VStack); the marquee texts scroll only when wider than this.
    @State private var textAreaWidth: CGFloat = 0

    var body: some View {
        playerBarSurface
            // High priority so a recognised drag wins over the track-summary
            // button: a horizontal swipe that changes track must not also
            // open Now Playing. A plain tap (no drag) still reaches the button.
            .highPriorityGesture(expandGesture)
            // The marquee's available width is measured from the text
            // column's layout, which differs between the expanded and
            // minimized presentations. Re-measure on every presentation
            // change instead of trusting the previous layout's width: a
            // stale width makes the marquee frame wider than the column
            // and squeezes the transport buttons out of the capsule.
            // (perform: form: the bare trailing closure resolves to the
            // iOS 17-only onChange(of:initial:_:) on the new SDK.)
            .onChange(of: presentation, perform: { _ in textAreaWidth = 0 })
    }

    @ViewBuilder
    private var playerBarSurface: some View {
        if presentation.drawsBackground {
            content
                .blocksTouchPassThrough(in: Capsule())
                .modifier(FloatingGlassSurface(shape: Capsule()))
        } else {
            content
        }
    }

    // Cover, type, control sizes and spacing follow MeloX's iOS mini player.
    private var content: some View {
        HStack(spacing: presentation.isInline ? 8 : 10) {
            Button(action: trackSummaryTapped) {
                trackSummary
            }
            .buttonStyle(.plain)
            .accessibilityLabel(nowPlayingAccessibilityLabel)
            .accessibilityHint("打开正在播放")

            if !presentation.isInline {
                PlayerTransportButton(icon: "backward.fill", label: "上一首", size: controlIconSize,
                                      width: controlSize, tint: PlayerControlAppearance.barTint, height: controlSize, disabled: player.isFMMode,
                                      action: player.previous)
                    .transition(presentation.drawsBackground ? .identity : .opacity)
                    // The transport buttons must never be squeezed out by
                    // the text column: give them layout priority so the
                    // HStack compresses the (flexible) track summary first.
                    // Without this, a stale marquee width measured in the
                    // other presentation can push the next button past the
                    // capsule's right edge after a collapse/expand cycle.
                    .layoutPriority(1)
            }

            PlayerPlayPauseButton(isPlaying: player.isPlaying, isLoading: player.showsPlaybackLoading,
                                  size: controlIconSize, width: controlSize, tint: PlayerControlAppearance.barTint,
                                  height: controlSize, action: player.togglePlayPause)
                .layoutPriority(1)

            if !presentation.isInline {
                PlayerTransportButton(icon: "forward.fill", label: "下一首", size: controlIconSize,
                                      width: controlSize, tint: PlayerControlAppearance.barTint, height: controlSize, action: player.next)
                    .transition(presentation.drawsBackground ? .identity : .opacity)
                    .layoutPriority(1)
            }
        }
        .padding(.horizontal, presentation.isInline ? 8 : 12)
        .padding(.vertical, presentation.isInline ? 3 : 6)
        .frame(maxWidth: .infinity)
    }

    private var trackSummary: some View {
        HStack(spacing: presentation.isInline ? 8 : 10) {
            trackInfo
                .id(player.currentTrack?.id ?? 0)
                .transition(trackTransition)
        }
        .contentShape(Rectangle())
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
        .animation(.easeInOut(duration: 0.3), value: player.currentTrack?.id ?? 0)
    }

    private var trackInfo: some View {
        HStack(spacing: presentation.isInline ? 8 : 10) {
            CachedAsyncImage(url: player.currentTrack?.album.picUrl?.resizedImageURL(128))
                .frame(
                    width: artworkSize,
                    height: artworkSize
                )
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))
                .shadow(color: .black.opacity(0.15), radius: 4, y: 1)

            VStack(alignment: .leading, spacing: 1) {
                MarqueeText(
                    text: player.currentTrack?.name ?? String(localized: "未在播放"),
                    font: .subheadline.weight(.semibold),
                    color: .primary,
                    availableWidth: textAreaWidth
                )

                // The compact inline accessory has room for the title only,
                // unless the bar opts into the subtitle (Safari-style bar).
                if !presentation.isInline || showsSubtitle {
                    MarqueeText(
                        text: trackSubtitle,
                        font: .caption,
                        color: .secondary,
                        availableWidth: textAreaWidth
                    )
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                GeometryReader { geo in
                    Color.clear
                        .onAppear { textAreaWidth = geo.size.width }
                        .onChange(of: geo.size.width) { textAreaWidth = $0 }
                }
            )
        }
    }

    /// Small artist/album line under the title: "歌手 · 专辑" when both are
    /// known, whichever is known otherwise, "Coda" as the fallback.
    private var trackSubtitle: String {
        guard let track = player.currentTrack else { return "Coda" }
        let artist = track.artistNames
        let album = track.album.name
        if !artist.isEmpty && !album.isEmpty { return "\(artist) · \(album)" }
        if !artist.isEmpty { return artist }
        if !album.isEmpty { return album }
        return "Coda"
    }

    /// How the track info enters/leaves when the track changes. A horizontal
    /// swipe slides it in from the swipe direction, like Apple Music; any
    /// other track change (auto-advance, tapping a song) just fades.
    private var trackTransition: AnyTransition {
        if reduceMotion { return .opacity }
        switch slideDirection {
        case true:
            // Next track: new content slides in from the right, old out to the left.
            return .asymmetric(
                insertion: .move(edge: .trailing).combined(with: .opacity),
                removal: .move(edge: .leading).combined(with: .opacity))
        case false:
            // Previous track: new content slides in from the left, old out to the right.
            return .asymmetric(
                insertion: .move(edge: .leading).combined(with: .opacity),
                removal: .move(edge: .trailing).combined(with: .opacity))
        case nil:
            return .opacity
        }
    }

    private var artworkSize: CGFloat {
        presentation.isInline ? 30 : 40
    }

    /// 36pt hit area with a `.title3`-sized (20pt) symbol.
    private let controlSize: CGFloat = 36
    private let controlIconSize: CGFloat = 20

    private var nowPlayingAccessibilityLabel: String {
        let title = player.currentTrack?.name ?? String(localized: "正在播放")
        guard let artist = player.currentTrack?.artistNames, !artist.isEmpty else {
            return title
        }
        return "\(title)，\(artist)"
    }

    /// A tap on the track summary opens Now Playing — unless the touch just
    /// turned out to be a swipe (the drag gesture marks it first), in which
    /// case the swipe already did its job and the tap is swallowed.
    private func trackSummaryTapped() {
        if swipeRecognized {
            swipeRecognized = false
            return
        }
        showNowPlaying()
    }

    private var expandGesture: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                let horizontal = value.translation.width
                let vertical = value.translation.height
                let isHorizontal = abs(horizontal) > abs(vertical)
                // Once the finger has clearly moved, this touch is a swipe,
                // not a tap: the track-summary button must not open Now
                // Playing when the touch ends.
                if max(abs(horizontal), abs(vertical)) > 10 {
                    swipeRecognized = true
                }
                // Safari swipe-up is a continuous drag: the haptic fires the
                // moment the drag crosses the commit threshold (while the
                // finger is still down), and the pill lifts slightly to
                // follow the finger. Dragging back below the threshold
                // re-arms the haptic, so the entry can still be cancelled.
                if onSwipeUp != nil, !isHorizontal, vertical < 0 {
                    if vertical < -NowPlayingPresentationMetrics.miniPlayerExpandDistance,
                       !swipeUpHapticFired {
                        #if os(iOS)
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        #endif
                        swipeUpHapticFired = true
                    } else if vertical > -NowPlayingPresentationMetrics.miniPlayerExpandDistance {
                        swipeUpHapticFired = false
                    }
                    // Damped follow, capped so the pill only lifts a little.
                    onDragLiftChanged?(max(vertical * 0.35, -20))
                } else if isHorizontal {
                    // A drag that turns horizontal is not a swipe-up: drop
                    // any lift immediately.
                    onDragLiftChanged?(0)
                }
            }
            .onEnded { value in
                let horizontal = value.translation.width
                let vertical = value.translation.height
                // The pill springs back to rest (also on commit; the tab
                // change makes the offset invisible there).
                withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) {
                    onDragLiftChanged?(0)
                }
                swipeUpHapticFired = false
                // Safety net: clear the swipe flag shortly after the touch
                // ends, so a later genuine tap is never swallowed (the
                // button action consumes the flag first when it fires).
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    swipeRecognized = false
                }
                // A mostly-horizontal swipe changes track, when the bar opts
                // in (the Safari-style bar). Left is next, right is previous,
                // matching NowPlayingArtworkSwipe. Thresholds mirror the
                // expand gesture's so a deliberate flick always commits.
                if let onSwipeHorizontal, abs(horizontal) > abs(vertical) {
                    if horizontal < -NowPlayingPresentationMetrics.miniPlayerExpandDistance
                        || value.predictedEndTranslation.width < -NowPlayingPresentationMetrics.miniPlayerExpandPrediction {
                        slideDirection = true
                        onSwipeHorizontal(true)
                    } else if horizontal > NowPlayingPresentationMetrics.miniPlayerExpandDistance
                        || value.predictedEndTranslation.width > NowPlayingPresentationMetrics.miniPlayerExpandPrediction {
                        slideDirection = false
                        onSwipeHorizontal(false)
                    }
                    // The slide direction is only for this track change;
                    // later changes (auto-advance, tapping a song) fade.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        slideDirection = nil
                    }
                    return
                }
                // Safari swipe-up: commit only if the finger is still past
                // the threshold when it lifts. If it dragged back towards
                // the capsule before lifting, the entry is cancelled.
                if onSwipeUp != nil {
                    #if os(iOS)
                    guard NowPlayingPresentationMetrics.shouldExpandFromMiniPlayer(
                        translation: vertical,
                        predictedTranslation: value.predictedEndTranslation.height
                    ) else { return }
                    #else
                    guard vertical < -24 || value.predictedEndTranslation.height < -60 else { return }
                    #endif
                    onSwipeUp?()
                    return
                }
                #if os(iOS)
                guard NowPlayingPresentationMetrics.shouldExpandFromMiniPlayer(
                    translation: vertical,
                    predictedTranslation: value.predictedEndTranslation.height
                ) else { return }
                #else
                guard vertical < -24 || value.predictedEndTranslation.height < -60 else { return }
                #endif
                showNowPlaying()
            }
    }

    private func showNowPlaying() {
        // The bar stays visible while idle; there is no player page to open yet.
        guard player.hasCurrentTrack else { return }
        #if os(iOS)
        if #available(iOS 18.0, *) {
            player.showNowPlaying = true
        } else {
            withAnimation(NowPlayingPresentationMetrics.presentationAnimation) {
                player.showNowPlaying = true
            }
        }
        #else
        withAnimation(AppAnimation.smooth) { player.showNowPlaying = true }
        #endif
    }
}

/// A single-line text that scrolls horizontally (marquee) when it is too
/// long to fit its available width, and stays still when it fits. The scroll
/// pauses briefly at each end before reversing, and restarts from the start
/// when the text changes. With Reduce Motion on, it never scrolls.
///
/// The offset animation is driven by this view's own task, independent of
/// the track-change slide transition on the enclosing mini player, so the
/// two do not interfere: a track change replaces this view (fresh offset 0)
/// while the slide transition moves the whole track info.
struct MarqueeText: View {
    let text: String
    let font: Font
    let color: Color
    /// Width the text may occupy; measured by the parent.
    let availableWidth: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var textWidth: CGFloat = 0
    @State private var offset: CGFloat = 0
    @State private var scrollTask: Task<Void, Never>? = nil

    private var needsScroll: Bool {
        !reduceMotion && availableWidth > 0 && textWidth > availableWidth + 1
    }

    var body: some View {
        Text(text)
            .font(font)
            .foregroundStyle(color)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .offset(x: offset)
            .background(
                GeometryReader { textGeo in
                    Color.clear
                        .onAppear { textWidth = textGeo.size.width }
                        .onChange(of: textGeo.size.width) { textWidth = $0 }
                }
            )
            // Constrain to the available width and clip the overflow; the
            // offset then slides the text inside this window.
            .frame(width: max(availableWidth, 0), alignment: .leading)
            .clipped()
            .onAppear { restart() }
            .onChange(of: textWidth, perform: { _ in restart() })
            .onChange(of: availableWidth, perform: { _ in restart() })
            .onChange(of: text, perform: { _ in restart() })
            .onChange(of: reduceMotion, perform: { _ in restart() })
            .onDisappear { stop() }
    }

    private func stop() {
        scrollTask?.cancel()
        scrollTask = nil
    }

    private func restart() {
        stop()
        offset = 0
        guard needsScroll else { return }
        scrollTask = Task { await runLoop() }
    }

    /// Pause at the start, scroll to the end, pause, scroll back, repeat.
    /// Speed is about 30pt per second so long titles stay readable.
    private func runLoop() async {
        let overflow = textWidth - availableWidth
        guard overflow > 0 else { return }
        let duration = max(2.0, overflow / 30.0)
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(.linear(duration: duration)) { offset = -overflow }
            }
            try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
            guard !Task.isCancelled else { return }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(.linear(duration: duration)) { offset = 0 }
            }
            try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
        }
    }
}

/// The iPhone portrait bottom bar, styled after Safari's compact tab bar:
/// three separate floating elements — a round glass button for 推荐 on the
/// left, the mini player capsule in the middle, and a round glass button
/// for 音乐库 on the right. The 探索 tab has no button here; swipe up on
/// the mini player to open it (with a haptic), and swipe left/right on it
/// for next/previous track.
struct SafariStyleBottomBar: View {
    @Binding var selection: IOSTab
    var onReselect: (IOSTab) -> Void = { _ in }
    var transitionNamespace: Namespace.ID? = nil

    @EnvironmentObject private var player: PlayerService
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Total height: the mini player it carries.
    static let height: CGFloat = Theme.Layout.FloatingChrome.safariBarHeight

    /// Upward lift of the whole pill while a swipe-up drag is in progress.
    @State private var dragLift: CGFloat = 0

    private var settle: Animation {
        reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.35, dampingFraction: 0.82)
    }

    var body: some View {
        // Three separate glass elements, measured from Apple Music's
        // collapsed bar: two 49pt round buttons (推荐 / 音乐库) flanking
        // a 49pt-tall mini-player capsule, 13pt gaps between them, the
        // middle capsule taking the remaining width as the dominant
        // element. Each element carries its own glass material.
        HStack(spacing: 13) {
            sideButton(tab: .home, icon: "house", title: "推荐")
                .frame(width: Theme.Layout.FloatingChrome.safariSideButtonDiameter,
                       height: Theme.Layout.FloatingChrome.safariSideButtonDiameter)
                .modifier(LegacyTabSurface())
            IOSMiniPlayerBar(
                presentation: .inlineAccessory,
                onSwipeUp: swipeUpToExplore,
                onSwipeHorizontal: swipeTrack,
                showsSubtitle: true,
                onDragLiftChanged: { lift in
                    // Follow the finger directly (no animation); the spring
                    // back to 0 is animated by the gesture's onEnded.
                    dragLift = reduceMotion ? 0 : lift
                }
            )
            .nowPlayingTransitionSource(in: transitionNamespace)
            .frame(height: Self.height)
            .modifier(LegacyTabSurface())
            sideButton(tab: .library, icon: NavigationSymbol.library, title: "音乐库")
                .frame(width: Theme.Layout.FloatingChrome.safariSideButtonDiameter,
                       height: Theme.Layout.FloatingChrome.safariSideButtonDiameter)
                .modifier(LegacyTabSurface())
        }
        .offset(y: dragLift)
    }

    /// A round glass button (49pt, icon only, no label underneath), the
    /// same height as the middle capsule, like Apple Music's collapsed
    /// bar. The Capsule glass surface on a square frame renders as a circle.
    private func sideButton(tab: IOSTab, icon: String, title: LocalizedStringKey) -> some View {
        let isSelected = selection == tab
        return Button {
            if selection == tab { onReselect(tab) }
            else { withAnimation(settle) { selection = tab } }
        } label: {
            Group {
                if icon == NavigationSymbol.library {
                    LibraryStackIcon().frame(width: 20, height: 20)
                } else {
                    Image(systemName: icon)
                        .font(.system(size: 20, weight: .semibold))
                        .symbolVariant(.fill)
                }
            }
            .foregroundStyle(isSelected
                             ? AnyShapeStyle(Theme.accent)
                             : AnyShapeStyle(Color.primary.opacity(0.8)))
            .frame(width: Theme.Layout.FloatingChrome.safariSideButtonDiameter,
                   height: Theme.Layout.FloatingChrome.safariSideButtonDiameter)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// Swipe up on the mini player: open 探索. The haptic already fired in
    /// the gesture when the drag crossed the commit threshold, so it is not
    /// fired again here (that would vibrate twice).
    private func swipeUpToExplore() {
        guard selection != .search else { return }
        withAnimation(settle) { selection = .search }
    }

    /// Swipe left for next, right for previous (same as NowPlayingArtworkSwipe).
    private func swipeTrack(swipedLeft: Bool) {
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        #endif
        if swipedLeft { player.next() } else { player.previous() }
    }
}

/// Where the round buttons beside the mini player lead.
enum LandscapeShortcut: Hashable {
    case tab(IOSTab)
    case library(Destination)

    static let leading: [LandscapeShortcut] = [.tab(.home), .tab(.search), .tab(.library)]
    static let trailing: [LandscapeShortcut] = [.library(.cloud), .library(.recents), .library(.downloaded), .library(.collections)]

    var icon: String {
        switch self {
        case .tab(.home): return "house"
        case .tab(.search): return "safari"
        case .tab(.library): return NavigationSymbol.library
        case .library(.cloud): return "icloud"
        case .library(.recents): return "clock"
        case .library(.downloaded): return "arrow.down"
        default: return "star"
        }
    }

    var title: String {
        switch self {
        case .tab(.home): return String(localized: "推荐")
        case .tab(.search): return String(localized: "探索")
        case .tab(.library): return String(localized: "音乐库")
        case .library(.cloud): return String(localized: "云盘")
        case .library(.recents): return String(localized: "最近")
        case .library(.downloaded): return String(localized: "下载")
        default: return String(localized: "收藏")
        }
    }
}


/// The iPhone's landscape chrome: round shortcuts on both sides of the mini player,
/// in place of the tab bar. Laid out against the whole screen, so it sits the same
/// over Cover Flow and over ordinary pages.
struct LandscapeChromeBar: View {
    static let height: CGFloat = 52
    static let bottomInset: CGFloat = 12
    /// Clears the notch and the rounded corners on either side.
    static let sideInset: CGFloat = 52
    /// What pages keep clear above the screen's bottom edge.
    static let clearance: CGFloat = height + bottomInset

    var current: LandscapeShortcut?
    var transitionNamespace: Namespace.ID? = nil
    let onSelect: (LandscapeShortcut) -> Void

    private let side: CGFloat = 44

    var body: some View {
        HStack(spacing: 10) {
            shortcuts(LandscapeShortcut.leading)
            IOSMiniPlayerBar(presentation: .legacyOverlay)
                .frame(maxWidth: 440)
                .modifier(TransitionSource(namespace: transitionNamespace))
            shortcuts(LandscapeShortcut.trailing)
        }
        .frame(height: Self.height)
        .padding(.horizontal, Self.sideInset)
        .padding(.bottom, Self.bottomInset)
    }

    private func shortcuts(_ items: [LandscapeShortcut]) -> some View {
        HStack(spacing: 8) {
            ForEach(items, id: \.self) { item in
                let isCurrent = item == current
                Button { onSelect(item) } label: {
                    NavigationIcon(name: item.icon)
                        .frame(width: 19, height: 19)
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(isCurrent ? Theme.accent : .primary)
                        .frame(width: side, height: side)
                        .compatGlass(interactive: true, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(isCurrent ? .isSelected : [])
            }
        }
    }

    private struct TransitionSource: ViewModifier {
        let namespace: Namespace.ID?
        func body(content: Content) -> some View {
            #if os(iOS)
            if let namespace { content.nowPlayingTransitionSource(in: namespace) } else { content }
            #else
            content
            #endif
        }
    }
}
