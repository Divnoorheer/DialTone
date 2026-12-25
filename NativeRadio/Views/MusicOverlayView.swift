import SwiftUI

struct MusicOverlayView: View {
    @ObservedObject var controller: MusicOverlayController
    @FocusState private var searchFieldFocused: Bool
    @StateObject private var rail = RailAnimationState()
    @FocusState private var playlistNameFocused: Bool

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .bottom) {
                frostedBackdrop
                    .opacity(controller.isPresented ? 1 : 0)
                    .animation(.easeInOut(duration: 0.24), value: controller.isPresented)
                    .onTapGesture {
                        // A stray click must never close the search panel or the overlay while searching.
                        if !controller.isSearchPresented && controller.playlistEditor == nil { controller.dismiss() }
                    }

                hudContent(in: geometry.size)
            }
        }
        .preferredColorScheme(.dark)
        .environmentObject(controller.artwork)
        .onChange(of: controller.isSearchPresented) { _, isSearchPresented in
            focusSearchField(isSearchPresented)
        }
        .onChange(of: controller.playlistEditor != nil) { _, isOpen in
            DispatchQueue.main.async { playlistNameFocused = isOpen }
        }
        .onChange(of: controller.categoryTransition) { _, transition in
            animateCategoryChange(direction: transition.direction)
        }
    }

    // Focus is applied on the next run loop pass: setting it during the same update that inserts
    // the field is ignored by SwiftUI, which left the field unfocused after clicking SEARCH.
    private func focusSearchField(_ focused: Bool) {
        DispatchQueue.main.async { searchFieldFocused = focused }
    }

    // New tiles slide in from the direction of travel (down arrow -> from below) while fading in.
    private func animateCategoryChange(direction: Int) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            rail.shift = CGFloat(direction) * 38
            rail.opacity = 0
        }
        DispatchQueue.main.async {
            withAnimation(.spring(response: 0.38, dampingFraction: 0.8)) {
                rail.shift = 0
                rail.opacity = 1
            }
        }
    }

    private var frostedBackdrop: some View {
        Rectangle()
            .fill(.ultraThinMaterial)
            .ignoresSafeArea()
    }

    @ViewBuilder
    private func hudContent(in size: CGSize) -> some View {
        let inset = max(24, min(56, size.width * 0.045))

        VStack(spacing: 0) {
            if controller.isSearchPresented {
                backBar(label: "BACK", accessibility: "Close search") {
                    controller.goBack(closesOverlayWhenEmpty: false)
                }
                    .entrance(isPresented: controller.isPresented, offset: -18, scale: 0.98, delay: 0)
                searchPanel
                    .padding(.top, 28)
                    .entrance(isPresented: controller.isPresented, offset: 16, scale: 0.98, delay: 0.05)
            } else if controller.navigationState.destination == .playlistDetail {
                backBar(label: "BACK", accessibility: "Go back") {
                    controller.goBack(closesOverlayWhenEmpty: false)
                }
                    .entrance(isPresented: controller.isPresented, offset: -18, scale: 0.98, delay: 0)
                playlistDetail
                    .padding(.top, 28)
                    .entrance(isPresented: controller.isPresented, offset: 16, scale: 0.98, delay: 0.05)
            } else {
                browseComposition(in: size)
                    .entrance(isPresented: controller.isPresented, offset: -18, scale: 0.98, delay: 0)
            }

            Spacer(minLength: 12)
            queueToast
                .entrance(isPresented: controller.isPresented, offset: 10, scale: 0.98, delay: 0.12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.horizontal, inset)
        .padding(.top, max(36, size.height * 0.07))
        .padding(.bottom, controller.isPresented ? 112 : 28)
        .overlay(alignment: .bottom) {
            if controller.isPresented {
                HStack {
                    if controller.isQueuePresented {
                        queuePanel
                            .frame(maxWidth: 360)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    } else if controller.isHistoryPresented {
                        historyPanel
                            .frame(maxWidth: 360)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .padding(.horizontal, inset)
                .padding(.bottom, 90)
                .animation(.easeInOut(duration: 0.2), value: controller.isQueuePresented)
                .animation(.easeInOut(duration: 0.2), value: controller.isHistoryPresented)
            }
        }
        // Center panels (picker, editor, equalizer, lyrics) are centered in the area ABOVE the player bar, so they
        // never sit on top of it. `centerPanelArea` is the height left once the player bar and its margins are removed.
        .overlay(alignment: .top) {
            if controller.isPresented, controller.playlistPicker != nil {
                centeredPanel(in: size) { playlistPickerPanel }
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
            }
        }
        .animation(.easeOut(duration: 0.14), value: controller.playlistPicker != nil)
        .overlay(alignment: .top) {
            if controller.isPresented, controller.playlistEditor != nil {
                centeredPanel(in: size) { playlistEditorPanel }
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
            }
        }
        .animation(.easeInOut(duration: 0.22), value: controller.playlistEditor != nil)
        .overlay(alignment: .top) {
            if showsEqualizer {
                centeredPanel(in: size) {
                    EqualizerPanel(settings: controller.equalizer, affectsCurrentTrack: controller.equalizerAffectsCurrentTrack)
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(maxWidth: size.width - inset * 2)
                }
                .transition(.opacity.combined(with: .scale(scale: 0.98)))
            }
        }
        .animation(.easeOut(duration: 0.16), value: showsEqualizer)
        .overlay(alignment: .top) {
            if showsLyrics {
                // Lyrics scroll and auto-center themselves, so they must NOT go through centeredPanel (that adds a
                // second scroll view, which breaks both). Place them in the band below the carousel with padding.
                lyricsPanel
                    .padding(.horizontal, inset)
                    .padding(.top, min(max(size.height * 0.38, 150), 420))
                    .padding(.bottom, controller.playerState.currentTrack != nil ? min(max(size.height * 0.14, 104), 180) : 44)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
            }
        }
        .animation(.easeOut(duration: 0.16), value: showsLyrics)
        .overlay(alignment: .bottom) {
            if controller.isPresented {
                playerBar
                    .padding(.horizontal, inset)
                    .padding(.bottom, 24)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }

    /// Centers a panel in the band below the carousel and above the player bar, so it never overlaps the title row
    /// or the player. The reserved space scales with the window height, so it sits correctly at any size (on 1080p
    /// the carousel takes roughly the top third). The panel scrolls if it is still taller than the band.
    private func centeredPanel<Content: View>(in size: CGSize, @ViewBuilder content: () -> Content) -> some View {
        // The carousel, its title and metadata occupy the top ~38% of the height; the player bar needs ~14% at the
        // bottom (less when nothing is playing). Clamp so very tall or very short windows still leave a usable band.
        let topReserved = min(max(size.height * 0.38, 150), 420)
        let bottomReserved = controller.playerState.currentTrack != nil ? min(max(size.height * 0.14, 104), 180) : 44
        let bandHeight = max(160, size.height - topReserved - bottomReserved)
        return ScrollView(.vertical, showsIndicators: false) {
            content()
                .frame(maxWidth: .infinity)
                .frame(minHeight: bandHeight)
        }
        .frame(height: bandHeight)
        .padding(.top, topReserved)
        .padding(.bottom, bottomReserved)
    }

    private func backBar(label: String, accessibility: String, action: @escaping () -> Void) -> some View {
        HStack {
            Spacer()
            actionButton(icon: "chevron.left", label: label, accessibility: accessibility, action: action)
        }
    }

    private func actionButton(icon: String, label: String, accessibility: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .black))
                    .foregroundStyle(.black.opacity(0.85))
                    .frame(width: 32, height: 32)
                    .background(.white, in: Circle())
                Text(label)
                    .font(RadioTypography.pricedown(size: 21))
                    .tracking(0.8)
                    .foregroundStyle(.white)
                    .fixedSize()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(OverlayButtonStyle())
        .accessibilityLabel(accessibility)
    }

    private func browseComposition(in size: CGSize) -> some View {
        let tile = min(124, max(76, size.width * 0.064))
        let sideWidth = max(150, size.width * 0.17)

        return VStack(spacing: 18) {
            HStack(alignment: .center, spacing: 0) {
                categorySelector
                    .frame(width: sideWidth, alignment: .trailing)

                carouselRail(tile: tile)
                    .offset(y: rail.shift)
                    .opacity(rail.opacity)
                    .padding(.horizontal, 16)

                actionButton(icon: "magnifyingglass", label: "SEARCH", accessibility: "Search music") {
                    controller.openSearch()
                }
                .frame(width: sideWidth, alignment: .leading)
            }

            positionStrip(tile: tile)
            selectedMetadata(tile: tile)
                .offset(y: rail.shift)
                .opacity(rail.opacity)
            browseActions
        }
        .frame(maxWidth: .infinity, alignment: .top)
    }

    private var categorySelector: some View {
        let rowHeight: CGFloat = 26
        let rowSpacing: CGFloat = 12
        let categories = Array(BrowseCategory.allCases)
        let selectedIndex = categories.firstIndex(of: controller.activeCategory) ?? 0

        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .trailing, spacing: rowSpacing) {
                ForEach(categories, id: \.self) { category in
                    Button { controller.selectCategory(category) } label: {
                        Text(category.title.uppercased())
                            .font(RadioTypography.pricedown(size: 17))
                            .tracking(0.8)
                            .foregroundStyle(.white.opacity(isCategorySelected(category) ? 1 : 0.72))
                            .frame(height: rowHeight, alignment: .center)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(OverlayButtonStyle())
                    .accessibilityLabel(category.title)
                }
            }
            .animation(.easeInOut(duration: 0.22), value: selectedIndex)

            VStack(spacing: rowSpacing) {
                ForEach(categories, id: \.self) { _ in
                    Circle()
                        .fill(.white)
                        .frame(width: 9, height: 9)
                        .frame(width: 26, height: rowHeight)
                }
            }
            .background(alignment: .top) {
                Rectangle()
                    .fill(.white.opacity(0.72))
                    .frame(width: 1.5, height: CGFloat(categories.count - 1) * (rowHeight + rowSpacing))
                    .padding(.top, rowHeight / 2)
            }
            .overlay(alignment: .top) {
                ZStack {
                    Circle()
                        .fill(.white)
                        .frame(width: 26, height: 26)
                    Image(systemName: "arrow.up.and.down")
                        .font(.system(size: 11, weight: .black))
                        .foregroundStyle(.black.opacity(0.85))
                }
                .frame(width: 26, height: rowHeight)
                .offset(y: CGFloat(selectedIndex) * (rowHeight + rowSpacing))
                .animation(.spring(response: 0.32, dampingFraction: 0.72), value: selectedIndex)
            }
        }
    }

    private func carouselRail(tile: CGFloat) -> some View {
        let results = visibleCarouselResults
        let slot = tile * 1.12

        return HStack(alignment: .center, spacing: 10) {
            railArrow("chevron.left", label: "Previous") { controller.selectPrevious() }

            HStack(spacing: tile * 0.14) {
                ForEach(results, id: \.result.id) { item in
                    carouselCard(item.result, isSelected: item.isSelected, tile: tile, slot: slot)
                }
            }
            .animation(.easeInOut(duration: 0.18), value: controller.selectionIndex)

            railArrow("chevron.right", label: "Next") { controller.selectNext() }
        }
    }

    private func railArrow(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 20, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(OverlayButtonStyle())
        .accessibilityLabel(label)
    }

    private struct CarouselItem {
        let result: MusicSearchResult
        let isSelected: Bool
    }

    private var visibleCarouselResults: [CarouselItem] {
        let results = controller.currentBrowseResults
        let count = results.count
        guard count > 0 else { return [] }
        let selected = min(max(controller.selectionIndex, 0), count - 1)
        if count >= 5 {
            return (-2...2).map { offset in
                let index = ((selected + offset) % count + count) % count
                return CarouselItem(result: results[index], isSelected: offset == 0)
            }
        }
        return results.enumerated().map { index, result in
            CarouselItem(result: result, isSelected: index == selected)
        }
    }

    private func isGenreResult(_ result: MusicSearchResult) -> Bool {
        if case .playlist(let playlist) = result { return playlist.id.hasPrefix("genre:") }
        return false
    }

    private func carouselCard(_ result: MusicSearchResult, isSelected: Bool, tile: CGFloat, slot: CGFloat) -> some View {
        Button {
            if isSelected {
                controller.confirmSelection()
            } else if let index = controller.currentBrowseResults.firstIndex(of: result) {
                controller.select(index: index)
            }
        } label: {
            ZStack {
                MusicArtworkView(result: result, size: tile)
                // Genres draw their own name inside the tile, so the card does not add a second title over them.
                if !isGenreResult(result) {
                    // A dark scrim at the bottom plus a text shadow keep the title readable over any cover.
                    LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .center, endPoint: .bottom)
                        .frame(width: tile, height: tile)
                    Text(result.title.uppercased())
                        .font(RadioTypography.pricedown(size: tile * 0.19))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.75), radius: max(1, tile * 0.012), y: max(1, tile * 0.006))
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                        .minimumScaleFactor(0.5)
                        .padding(tile * 0.08)
                        .frame(width: tile, height: tile)
                }
                if isSelected {
                    Rectangle()
                        .stroke(.white, lineWidth: 2.5)
                        .frame(width: tile + 10, height: tile + 10)
                }
            }
            .frame(width: slot, height: slot)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Not keyboard-focusable: otherwise a focused card eats the arrow keys before the overlay's key monitor,
        // which is why arrows only seemed to work in the track list. The monitor drives carousel navigation.
        .focusable(false)
        .accessibilityLabel("Select \(result.title)")
    }

    private func positionStrip(tile: CGFloat) -> some View {
        let count = controller.currentBrowseResults.count
        let fraction: CGFloat = count > 1 ? CGFloat(controller.selectionIndex) / CGFloat(count - 1) : 0.5
        let barWidth = max(150, tile * 1.9)

        return HStack(spacing: 12) {
            keyBadge("←") { controller.selectPrevious() }
            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(.white.opacity(0.42))
                    .frame(width: barWidth, height: 2)
                Rectangle()
                    .fill(.white)
                    .frame(width: 18, height: 3)
                    .offset(x: (barWidth - 18) * min(max(fraction, 0), 1))
            }
            .frame(width: barWidth, height: 6)
            .animation(.easeInOut(duration: 0.18), value: controller.selectionIndex)
            keyBadge("→") { controller.selectNext() }
        }
    }

    private func keyBadge(_ text: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text)
                .font(.system(size: 12, weight: .heavy))
                .foregroundStyle(.white)
                .frame(width: 30, height: 20)
                .overlay { RoundedRectangle(cornerRadius: 5).stroke(.white.opacity(0.9), lineWidth: 1.5) }
        }
        .buttonStyle(OverlayButtonStyle())
        .accessibilityHidden(true)
    }

    private func selectedMetadata(tile: CGFloat) -> some View {
        VStack(spacing: 5) {
            if let result = controller.selectedBrowseResult {
                Text(result.title.uppercased())
                    .font(RadioTypography.pricedown(size: max(20, tile * 0.24)))
                    .tracking(0.8)
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.6), radius: 4, y: 1)
                    .lineLimit(1)
                ForEach(subtitleLines(for: result), id: \.self) { line in
                    Text(line.uppercased())
                        .font(.system(size: max(13, tile * 0.15), weight: .semibold).width(.condensed))
                        .tracking(0.8)
                        .foregroundStyle(.white.opacity(0.88))
                        .shadow(color: .black.opacity(0.55), radius: 3, y: 1)
                        .lineLimit(1)
                }
            } else {
                emptyState(controller.emptyCatalogMessage)
            }
        }
        .frame(maxWidth: 520)
        .multilineTextAlignment(.center)
    }

    /// "Add to playlist" for the selected item, and "New playlist" while browsing playlists.
    private var browseActions: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                if let result = controller.selectedBrowseResult {
                    addToPlaylistMenu(controller.tracks(for: result), title: "ADD TO PLAYLIST")
                    // The X button reveals quick actions (play / queue / like) for the highlighted song.
                    if case .track = result {
                        Button { controller.toggleCarouselActions() } label: {
                            SharpButtonLabel(
                                title: controller.carouselActionsShown ? "CLOSE" : "OPTIONS",
                                icon: controller.carouselActionsShown ? "xmark" : "ellipsis",
                                isActive: controller.carouselActionsShown
                            )
                        }
                        .buttonStyle(OverlayButtonStyle(isActive: controller.carouselActionsShown))
                        .accessibilityLabel("Song options")
                    }
                }
                if controller.activeCategory == .playlists {
                    Button { controller.beginCreatePlaylist() } label: {
                        SharpButtonLabel(title: "NEW PLAYLIST", icon: "plus")
                    }
                    .buttonStyle(OverlayButtonStyle())
                    .accessibilityLabel("Create a new playlist")
                }
            }

            if controller.carouselActionsShown, case .track(let track)? = controller.selectedBrowseResult {
                carouselQuickActions(track)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .padding(.top, 2)
        .animation(.easeOut(duration: 0.16), value: controller.carouselActionsShown)
    }

    /// The three round symbols under the selected song: play, add/remove queue, like.
    private func carouselQuickActions(_ track: MusicTrack) -> some View {
        let queued = controller.isInQueue(track)
        let favorite = controller.playerState.favoriteTrackIDs.contains(track.id)
        return HStack(spacing: 16) {
            quickActionCircle("play.fill", "Play") { controller.selectTrack(track) }
            quickActionCircle(queued ? "text.badge.minus" : "text.badge.plus", queued ? "Remove from queue" : "Add to queue", isActive: queued) {
                controller.toggleInQueue(track)
            }
            quickActionCircle(favorite ? "heart.fill" : "heart", favorite ? "Unlike" : "Like", isActive: favorite, tint: favorite ? .pink : nil) {
                controller.toggleFavorite(for: track)
            }
        }
    }

    private func quickActionCircle(_ icon: String, _ label: String, isActive: Bool = false, tint: Color? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tint ?? (isActive ? Color.black.opacity(0.88) : .white.opacity(0.9)))
                .frame(width: 40, height: 40)
                .background(isActive && tint == nil ? Color.white : Color.white.opacity(0.12), in: Circle())
                .overlay { Circle().stroke(.white.opacity(0.25), lineWidth: 1) }
                .contentShape(Circle())
        }
        .buttonStyle(OverlayButtonStyle())
        .help(label)
        .accessibilityLabel(label)
    }

    /// Opens the add-to-playlist menu for these songs. `title` nil gives a compact icon-only button.
    private func addToPlaylistMenu(_ tracks: [MusicTrack], title: String? = nil) -> some View {
        Button { controller.beginAddToPlaylist(tracks) } label: {
            if let title {
                SharpButtonLabel(title: title, icon: "music.note.list")
            } else {
                Image(systemName: "music.note.list")
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
        }
        .buttonStyle(OverlayButtonStyle())
        .disabled(tracks.isEmpty)
        .help("Add to playlist")
        .accessibilityLabel("Add to playlist")
    }

    // MARK: Add-to-playlist menu (GTA-style)

    private var playlistPickerPanel: some View {
        let playlists = controller.userPlaylists
        let summary = controller.playlistPicker?.summary ?? ""

        return ZStack {
            // An invisible layer behind the menu: clicking outside it closes it.
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { controller.cancelPlaylistPicker() }

            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("ADD TO PLAYLIST")
                        .font(RadioTypography.pricedown(size: 24))
                        .tracking(1.6)
                    Text(summary.uppercased())
                        .font(.system(size: 12, weight: .heavy).width(.condensed))
                        .tracking(1)
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 18)

                Rectangle().fill(.white.opacity(0.22)).frame(height: 1)

                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 0) {
                            pickerRow(0, title: "NEW PLAYLIST", subtitle: "Name it and add these songs", playlist: nil).id(0)
                            ForEach(Array(playlists.enumerated()), id: \.element.id) { offset, playlist in
                                pickerRow(
                                    offset + 1, title: playlist.name.uppercased(),
                                    subtitle: "\(playlist.trackIDs.count) \(playlist.trackIDs.count == 1 ? "SONG" : "SONGS")", playlist: playlist
                                ).id(offset + 1)
                            }
                        }
                    }
                    .frame(maxHeight: 300)
                    .onChange(of: controller.pickerIndex) { _, index in
                        withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(index) }
                    }
                }

                Rectangle().fill(.white.opacity(0.22)).frame(height: 1)

                HStack(spacing: 18) {
                    pickerHint("↑ ↓", "SELECT")
                    pickerHint("↩", "CONFIRM")
                    pickerHint("ESC", "BACK")
                    Spacer()
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 12)
            }
            .frame(width: 420)
            .background(.thinMaterial, in: Rectangle())
            .overlay { Rectangle().stroke(.white.opacity(0.3), lineWidth: 1) }
            .foregroundStyle(.white)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// One row of the menu. The highlighted row is solid white with dark text, like a GTA menu.
    private func pickerRow(_ index: Int, title: String, subtitle: String, playlist: MusicPlaylist?) -> some View {
        let selected = controller.pickerIndex == index
        return Button { controller.confirmPicker(at: index) } label: {
            HStack(spacing: 14) {
                if let playlist {
                    MusicArtworkView(result: .playlist(playlist), size: 40)
                } else {
                    Image(systemName: "plus")
                        .font(.system(size: 16, weight: .black))
                        .frame(width: 40, height: 40)
                        .background(selected ? Color.black.opacity(0.12) : Color.white.opacity(0.12), in: Rectangle())
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(RadioTypography.pricedown(size: 17))
                        .tracking(0.8)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 11, weight: .heavy).width(.condensed))
                        .tracking(0.8)
                        .opacity(0.6)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if selected { Image(systemName: "chevron.right").font(.system(size: 12, weight: .black)) }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 9)
            .foregroundStyle(selected ? Color.black.opacity(0.92) : Color.white.opacity(0.88))
            .background(selected ? Color.white : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in if inside { controller.setPickerIndex(index) } }
        .accessibilityLabel(index == 0 ? "New playlist" : title)
    }

    private func pickerHint(_ keys: String, _ label: String) -> some View {
        HStack(spacing: 7) {
            Text(keys)
                .font(.system(size: 10, weight: .heavy))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .overlay { Rectangle().stroke(.white.opacity(0.7), lineWidth: 1) }
            Text(label)
                .font(.system(size: 10, weight: .heavy).width(.condensed))
                .tracking(0.9)
                .foregroundStyle(.white.opacity(0.62))
        }
    }

    private var playlistEditorPanel: some View {
        let editor = controller.playlistEditor
        let isRename: Bool = { if case .rename = editor?.mode { return true } else { return false } }()
        let pending = editor?.pendingTrackIDs.count ?? 0

        return VStack(alignment: .leading, spacing: 14) {
            Text(isRename ? "RENAME PLAYLIST" : "NEW PLAYLIST")
                .font(RadioTypography.pricedown(size: 20))
                .tracking(1.4)
            if pending > 0 && !isRename {
                Text("\(pending) \(pending == 1 ? "SONG" : "SONGS") WILL BE ADDED")
                    .font(.system(size: 11, weight: .semibold).width(.condensed))
                    .tracking(1)
                    .foregroundStyle(.white.opacity(0.6))
            }

            TextField("Playlist name", text: Binding(
                get: { controller.playlistDraftName },
                set: { controller.updatePlaylistDraft($0) }
            ))
            .textFieldStyle(.plain)
            .font(.system(size: 16, weight: .medium, design: .rounded))
            .focused($playlistNameFocused)
            .onSubmit { controller.submitPlaylistEditor() }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(.thinMaterial, in: Rectangle())
            .overlay { Rectangle().stroke(.white.opacity(0.28), lineWidth: 1) }

            if let error = controller.playlistEditorError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12, weight: .semibold).width(.condensed))
                    .foregroundStyle(Color(red: 1, green: 0.78, blue: 0.4))
            }

            HStack(spacing: 10) {
                Spacer()
                Button { controller.cancelPlaylistEditor() } label: { SharpButtonLabel(title: "CANCEL") }
                    .buttonStyle(OverlayButtonStyle())
                Button { controller.submitPlaylistEditor() } label: {
                    SharpButtonLabel(title: isRename ? "SAVE" : "CREATE", isActive: true)
                }
                .buttonStyle(OverlayButtonStyle())
            }
        }
        .padding(22)
        .frame(width: 440)
        .background(.thinMaterial, in: Rectangle())
        .overlay { Rectangle().stroke(.white.opacity(0.22), lineWidth: 1) }
        .foregroundStyle(.white)
    }

    private func subtitleLines(for result: MusicSearchResult) -> [String] {
        result.subtitle
            .components(separatedBy: " · ")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    private var searchPanel: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("SEARCH")
                        .font(RadioTypography.pricedown(size: 20))
                        .tracking(1.8)
                    Text("LOCAL MUSIC CATALOG")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.4))
                }
                Spacer()
                Button { controller.goBack(closesOverlayWhenEmpty: false) } label: {
                    Label("RETURN TO CAROUSEL", systemImage: "chevron.left")
                        .font(RadioTypography.pricedown(size: 11))
                        .tracking(1.2)
                }
                .buttonStyle(OverlayButtonStyle())
                .foregroundStyle(.white.opacity(0.72))
            }

            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.white.opacity(0.5))
                TextField("Search songs, albums, or playlists", text: Binding(
                    get: { controller.searchQuery },
                    set: { controller.updateSearchQuery($0) }
                ))
                .textFieldStyle(.plain)
                .font(.system(size: 16, weight: .medium, design: .rounded))
                .focused($searchFieldFocused)
                .onAppear { focusSearchField(true) }
                .onSubmit { controller.commitSearch() }
                if !controller.searchQuery.isEmpty {
                    Button { controller.clearSearch() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.white.opacity(0.5))
                    }
                    .buttonStyle(OverlayButtonStyle())
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 13)
            .background(.thinMaterial, in: Rectangle())
            .overlay { Rectangle().stroke(.white.opacity(0.18), lineWidth: 1) }

            if controller.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                searchSuggestions
            } else {
                searchResultsList
            }
        }
        .frame(maxWidth: 720)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var searchSuggestions: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !controller.recentSearches.isEmpty {
                Text("RECENT SEARCHES")
                    .font(RadioTypography.pricedown(size: 11))
                    .tracking(1.4)
                    .foregroundStyle(.white.opacity(0.48))
                ForEach(controller.recentSearches, id: \.self) { query in
                    searchSuggestion(query, icon: "clock")
                }
            }

            Text("SUGGESTIONS")
                .font(RadioTypography.pricedown(size: 11))
                .tracking(1.4)
                .foregroundStyle(.white.opacity(0.48))
                .padding(.top, controller.recentSearches.isEmpty ? 0 : 8)
            ForEach(controller.suggestedSearches, id: \.self) { query in
                searchSuggestion(query, icon: "sparkles")
            }
        }
        .foregroundStyle(.white.opacity(0.78))
    }

    private func searchSuggestion(_ query: String, icon: String) -> some View {
        Button {
            controller.updateSearchQuery(query)
            controller.commitSearch()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .frame(width: 16)
                    .foregroundStyle(.white.opacity(0.45))
                Text(query)
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                Spacer()
                Image(systemName: "arrow.up.left")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.35))
            }
            .padding(.vertical, 5)
        }
        .buttonStyle(OverlayButtonStyle())
    }

    private var searchResultsList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(controller.searchResults.count) LOCAL RESULTS")
                .font(RadioTypography.pricedown(size: 11))
                .tracking(1.4)
                .foregroundStyle(.white.opacity(0.48))

            if controller.searchResults.isEmpty {
                emptyState("No mock music matches \"\(controller.searchQuery)\".")
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(controller.searchResults.enumerated()), id: \.element.id) { index, result in
                                HStack(spacing: 8) {
                                    Button { controller.select(result: result) } label: {
                                        HStack(spacing: 12) {
                                            MusicArtworkView(result: result, size: 46)
                                            VStack(alignment: .leading, spacing: 3) {
                                                Text(result.title)
                                                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                                                    .lineLimit(1)
                                                Text(result.subtitle)
                                                    .font(.system(size: 10, weight: .medium, design: .rounded))
                                                    .foregroundStyle(.white.opacity(0.48))
                                                    .lineLimit(1)
                                            }
                                            Spacer()
                                            Text(resultType(result))
                                                .font(.system(size: 9, weight: .medium, design: .monospaced))
                                                .foregroundStyle(.white.opacity(0.36))
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(OverlayButtonStyle())
                                    addToPlaylistMenu(controller.tracks(for: result))
                                        .foregroundStyle(.white.opacity(0.5))
                                }
                                .padding(.vertical, 7)
                                .id(index)
                            }
                        }
                    }
                    .frame(maxHeight: 260)
                    .onChange(of: controller.selectionIndex) { _, index in
                        withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(index, anchor: .center) }
                    }
                }
            }
        }
    }

    private var playlistDetail: some View {
        let playlist = controller.currentPlaylist
        let tracks = controller.selectedPlaylistTracks
        return VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 18) {
                if let playlist {
                    MusicArtworkView(result: .playlist(playlist), size: 142)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(detailKind(of: playlist))
                            .font(RadioTypography.pricedown(size: 10))
                            .tracking(1.6)
                            .foregroundStyle(.white.opacity(0.56))
                        Text(playlist.name)
                            .font(.system(size: 29, weight: .semibold, design: .rounded))
                            .lineLimit(2)
                        Text(playlist.isUserCreated ? "Songs you added from your music" : playlist.description)
                            .font(.system(size: 13, weight: .medium, design: .rounded))
                            .foregroundStyle(.white.opacity(0.56))
                        Text("\(tracks.count) \(tracks.count == 1 ? "TRACK" : "TRACKS")")
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.38))
                        playlistActions(playlist, hasTracks: !tracks.isEmpty)
                    }
                }
            }
            if tracks.isEmpty {
                emptyState(playlist?.isUserCreated == true
                           ? "This playlist is empty. Use ADD TO PLAYLIST on any song."
                           : "Nothing here is available from the current music source.")
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        trackRows(tracks, isEditable: playlist?.isUserCreated == true)
                    }
                    .onChange(of: controller.selectionIndex) { _, index in
                        guard !controller.detailPlayAllFocused else { return }
                        withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(index, anchor: .center) }
                    }
                    .onChange(of: controller.detailPlayAllFocused) { _, focused in
                        guard !focused else { return }
                        withAnimation(.easeOut(duration: 0.12)) {
                            proxy.scrollTo(controller.selectionIndex, anchor: .center)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func detailKind(of playlist: MusicPlaylist) -> String {
        if playlist.id.hasPrefix("album:") { return "ALBUM" }
        if playlist.id.hasPrefix("artist:") { return "ARTIST" }
        if playlist.id.hasPrefix("genre:") { return "GENRE" }
        return playlist.isUserCreated ? "YOUR PLAYLIST" : "PLAYLIST"
    }

    private func playlistActions(_ playlist: MusicPlaylist, hasTracks: Bool) -> some View {
        HStack(spacing: 10) {
            if hasTracks {
                Button { controller.playPlaylist(playlist) } label: {
                    SharpButtonLabel(title: "PLAY ALL", icon: "play.fill", isActive: true)
                }
                .buttonStyle(OverlayButtonStyle())
                // Keyboard highlight: a white ring when the arrows have the PLAY ALL button selected.
                .overlay {
                    if controller.detailPlayAllFocused {
                        Rectangle().stroke(.white, lineWidth: 2).padding(-3)
                    }
                }
            }
            if playlist.isUserCreated {
                if controller.isConfirmingPlaylistDelete {
                    Button { controller.confirmDeleteCurrentPlaylist() } label: {
                        SharpButtonLabel(title: "CONFIRM DELETE", icon: "trash.fill", isActive: true)
                    }
                    .buttonStyle(OverlayButtonStyle())
                    Button { controller.cancelDeletePlaylist() } label: { SharpButtonLabel(title: "KEEP") }
                        .buttonStyle(OverlayButtonStyle())
                } else {
                    Button { controller.beginRename(playlist) } label: {
                        SharpButtonLabel(title: "RENAME", icon: "pencil")
                    }
                    .buttonStyle(OverlayButtonStyle())
                    Button { chooseCover() } label: {
                        SharpButtonLabel(title: playlist.coverImagePath == nil ? "SET COVER" : "CHANGE COVER", icon: "photo")
                    }
                    .buttonStyle(OverlayButtonStyle())
                    if playlist.coverImagePath != nil {
                        Button { controller.setPlaylistCover(nil) } label: {
                            SharpButtonLabel(title: "REMOVE COVER", icon: "photo.badge.arrow.down")
                        }
                        .buttonStyle(OverlayButtonStyle())
                    }
                    Button { controller.requestDeleteCurrentPlaylist() } label: {
                        SharpButtonLabel(title: "DELETE", icon: "trash")
                    }
                    .buttonStyle(OverlayButtonStyle())
                }
            }
        }
        .padding(.top, 4)
    }

    /// Opens a file picker for an image to use as the playlist's cover.
    private func chooseCover() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image]
        panel.prompt = "Use Image"
        panel.message = "Choose a cover image for this playlist."
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        controller.setPlaylistCover(url.path)
    }

    private func trackRows(_ tracks: [MusicTrack], isEditable: Bool) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                let highlighted = !controller.detailPlayAllFocused && controller.selectionIndex == index
                HStack(spacing: 12) {
                    // The artwork, title and duration are the play target. The trailing ... button is a separate
                    // button, so tapping it opens the menu instead of being swallowed by a row-wide play gesture.
                    Button { controller.playFromCurrentList(startingAt: track) } label: {
                        HStack(spacing: 12) {
                            MusicArtworkView(track: track, size: 42)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(track.title)
                                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                                    .lineLimit(1)
                                Text("\(track.artistName) · \(track.albumTitle)")
                                    .font(.system(size: 10, weight: .medium, design: .rounded))
                                    .foregroundStyle(.white.opacity(0.46))
                                    .lineLimit(1)
                            }
                            Spacer()
                            Text(formatDuration(track.duration))
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.38))
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(OverlayButtonStyle())

                    if isEditable {
                        rowIconButton("chevron.up", label: "Move up", disabled: index == 0) {
                            controller.moveInCurrentPlaylist(track, by: -1)
                        }
                        rowIconButton("chevron.down", label: "Move down", disabled: index == tracks.count - 1) {
                            controller.moveInCurrentPlaylist(track, by: 1)
                        }
                    }
                    // This button opens a small options menu (play, like, queue, add to playlist) under the row.
                    Button { controller.openRowMenu(for: track) } label: {
                        Image(systemName: controller.rowMenuTrackID == track.id ? "xmark" : "ellipsis")
                            .font(.system(size: 13, weight: .bold))
                            .frame(width: 30, height: 30)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(OverlayButtonStyle(isActive: controller.rowMenuTrackID == track.id))
                    .foregroundStyle(.white.opacity(0.7))
                    .help("Options")
                    .accessibilityLabel("Track options")
                }
                .padding(.vertical, 8)
                .padding(.horizontal, 6)
                .background(highlighted ? Color.white.opacity(0.14) : Color.clear)
                .overlay(alignment: .leading) {
                    // A white bar marks the row the arrow keys have selected.
                    if highlighted { Rectangle().fill(.white).frame(width: 3) }
                }
                .id(index)

                if controller.rowMenuTrackID == track.id {
                    trackOptionsMenu(track, isEditable: isEditable)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
                Divider().overlay(.white.opacity(0.09))
                    .animation(.easeOut(duration: 0.14), value: controller.rowMenuTrackID)
            }
        }
    }

    /// The small options row that drops down under a song when its ✕ button is pressed.
    /// The options menu shared by the song-list rows and the Songs carousel. `inCarousel` chooses the right
    /// "play" and "close" behavior: in a list, play keeps the list as the queue; in the carousel it just plays the song.
    private func trackOptionsMenu(_ track: MusicTrack, isEditable: Bool, inCarousel: Bool = false) -> some View {
        let queued = controller.isInQueue(track)
        let favorite = controller.playerState.favoriteTrackIDs.contains(track.id)
        func close() { if inCarousel { controller.closeCarouselActions() } else { controller.closeRowMenu() } }
        return HStack(spacing: 8) {
            optionButton("play.fill", "PLAY") {
                if inCarousel { controller.selectTrack(track) } else { controller.playFromCurrentList(startingAt: track) }
                close()
            }
            optionButton(favorite ? "heart.fill" : "heart", favorite ? "LIKED" : "LIKE", isActive: favorite) {
                controller.toggleFavorite(for: track)
            }
            optionButton(queued ? "text.badge.minus" : "text.badge.plus", queued ? "IN QUEUE" : "QUEUE", isActive: queued) {
                controller.toggleInQueue(track)
            }
            optionButton("music.note.list", "PLAYLIST") {
                close(); controller.beginAddToPlaylist([track])
            }
            if isEditable {
                optionButton("minus.circle", "REMOVE") {
                    controller.removeFromCurrentPlaylist(track); close()
                }
            }
            Spacer()
        }
        .padding(.vertical, 8)
        .padding(.leading, inCarousel ? 14 : 54)
        .padding(.trailing, inCarousel ? 14 : 0)
    }

    private func optionButton(_ icon: String, _ title: String, isActive: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 11, weight: .bold))
                Text(title).font(.system(size: 10, weight: .heavy).width(.condensed)).tracking(0.8)
            }
            .foregroundStyle(isActive ? Color.black.opacity(0.9) : .white.opacity(0.88))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(isActive ? Color.white : Color.white.opacity(0.1), in: Rectangle())
            .overlay { Rectangle().stroke(.white.opacity(0.25), lineWidth: 1) }
            .contentShape(Rectangle())
        }
        .buttonStyle(OverlayButtonStyle(isActive: isActive))
        .accessibilityLabel(title)
    }

    private func rowIconButton(_ symbol: String, label: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(OverlayButtonStyle())
        .foregroundStyle(.white.opacity(disabled ? 0.18 : 0.55))
        .disabled(disabled)
        .accessibilityLabel(label)
    }

    // Lyrics and the equalizer open over the carousel. Opening an album, playlist, search or another category closes
    // them (see closeCenterPanels), so they never sit on top of a song list. The buttons always respond: they toggle
    // the panel and bring the carousel's view forward.
    private var showsEqualizer: Bool {
        controller.isPresented && controller.isEqualizerPresented
    }

    private var showsLyrics: Bool {
        controller.isPresented && controller.isLyricsPresented
    }

    @ViewBuilder
    private var lyricsPanel: some View {
        switch controller.lyricsState {
        case .loaded(let content):
            VStack(spacing: 10) {
                LyricsView(
                    lines: content.lines,
                    isSynced: content.isSynced,
                    currentIndex: controller.currentLyricIndex,
                    trackID: controller.playerState.currentTrack?.id ?? "",
                    onSelect: { controller.seekToLyric(at: $0) }
                )
                Text(lyricsCaption(for: content))
                    .font(.system(size: 10, weight: .semibold).width(.condensed))
                    .tracking(1)
                    .foregroundStyle(.white.opacity(0.5))
            }
            .frame(maxWidth: 780)
        case .loading:
            lyricsMessage("LOOKING UP LYRICS…")
        case .unavailable(let reason):
            lyricsMessage(reason.uppercased())
        case .idle:
            lyricsMessage("PLAY A SONG TO SEE ITS LYRICS")
        }
    }

    private func lyricsMessage(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 14, weight: .semibold).width(.condensed))
            .tracking(1.2)
            .foregroundStyle(.white.opacity(0.6))
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func lyricsCaption(for content: LyricsContent) -> String {
        var caption = "LYRICS · \(content.source.uppercased())"
        if !content.isSynced { caption += " · NOT TIME-SYNCED" }
        return caption
    }

    @ViewBuilder
    private var queueToast: some View {
        if let queueMessage = controller.queueMessage {
            Label(queueMessage, systemImage: "text.badge.plus")
                .font(.system(size: 10, weight: .bold).width(.condensed))
                .tracking(0.8)
                .foregroundStyle(.white.opacity(0.88))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.thinMaterial, in: Rectangle())
                .accessibilityLabel(queueMessage)
        }
    }

    private var playerBar: some View {
        HStack(spacing: 14) {
            if let track = controller.playerState.currentTrack {
                MusicArtworkView(track: track, size: 48)
                VStack(alignment: .leading, spacing: 3) {
                    Text("NOW PLAYING")
                        .font(.system(size: 8, weight: .bold, design: .monospaced))
                        .tracking(1.2)
                        .foregroundStyle(.white.opacity(0.42))
                    Text(track.title)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .lineLimit(1)
                    Text(track.artistName)
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.5))
                }
                .frame(width: 170, alignment: .leading)

                barButton("shuffle", label: "Shuffle", help: controller.isShuffled ? "Shuffle on" : "Shuffle off", isActive: controller.isShuffled) {
                    controller.toggleShuffle()
                }
                barButton("backward.fill", label: "Previous song", help: "Previous") { controller.playPrevious() }
                Button { controller.togglePlayPause() } label: {
                    Image(systemName: controller.playerState.isPlaying ? "pause.fill" : "play.fill")
                        .frame(width: 40, height: 40)
                        .background(.thinMaterial, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(OverlayButtonStyle())
                .help(controller.playerState.isPlaying ? "Pause" : "Play")
                .accessibilityLabel(controller.playerState.isPlaying ? "Pause" : "Play")
                barButton("forward.fill", label: "Next song", help: "Next") { controller.playNext() }
                barButton(repeatSymbol, label: "Repeat", help: repeatHelp, isActive: controller.repeatMode != .off) {
                    controller.cycleRepeatMode()
                }

                VStack(spacing: 2) {
                    Slider(value: Binding(get: { controller.playerState.progress }, set: { controller.setProgress($0) }))
                        .tint(.white.opacity(0.82))
                    HStack {
                        Text(formatDuration(track.duration * controller.playerState.progress))
                        Spacer()
                        Text(formatDuration(track.duration))
                    }
                    .font(.system(size: 8, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.38))
                }
                .frame(maxWidth: .infinity)

                volumeControl
                barButton(
                    controller.playerState.isCurrentTrackFavorite ? "heart.fill" : "heart", label: "Favorite", help: "Favorite",
                    tint: controller.playerState.isCurrentTrackFavorite ? .pink : nil
                ) { controller.toggleFavorite() }
                addToPlaylistMenu([track])
                barButton("slider.vertical.3", label: "Toggle equalizer", help: "Equalizer (E)", isActive: controller.isEqualizerPresented) {
                    controller.toggleEqualizer()
                }
                barButton("quote.bubble", label: "Toggle lyrics", help: "Lyrics (L)", isActive: controller.isLyricsPresented) {
                    controller.toggleLyrics()
                }
                barButton("list.bullet", label: "Toggle queue", help: "Queue", isActive: controller.isQueuePresented) {
                    controller.toggleQueue()
                }
            }
            barButton("clock.arrow.circlepath", label: "Playback history", help: "History", isActive: controller.isHistoryPresented) {
                controller.toggleHistory()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.thinMaterial, in: Rectangle())
        .overlay { Rectangle().stroke(.white.opacity(0.16), lineWidth: 1) }
        .foregroundStyle(.white.opacity(0.8))
    }

    private var repeatSymbol: String {
        controller.repeatMode == .one ? "repeat.1" : "repeat"
    }

    private var repeatHelp: String {
        switch controller.repeatMode {
        case .off: return "Repeat off"
        case .all: return "Repeat all"
        case .one: return "Repeat one"
        }
    }

    /// An icon button for the player bar: a 36 pt square that reacts to hover and press, and lights up while its panel is open.
    private func barButton(
        _ symbol: String, label: String, help: String, isActive: Bool = false, tint: Color? = nil, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .frame(width: 36, height: 36)
                .foregroundStyle(tint ?? .white.opacity(isActive ? 1 : 0.72))
                .contentShape(Rectangle())
        }
        .buttonStyle(OverlayButtonStyle(isActive: isActive))
        .help(help)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    /// Speaker button (mute) and a slider. The M, - and + keys do the same.
    private var volumeControl: some View {
        let volume = controller.volume
        let symbol: String = {
            if volume.isSilent { return "speaker.slash.fill" }
            if volume.level < 0.34 { return "speaker.wave.1.fill" }
            if volume.level < 0.67 { return "speaker.wave.2.fill" }
            return "speaker.wave.3.fill"
        }()
        return HStack(spacing: 6) {
            Button { volume.toggleMute() } label: {
                Image(systemName: symbol)
                    .frame(width: 30, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(OverlayButtonStyle())
            .accessibilityLabel(volume.isSilent ? "Unmute" : "Mute")
            Slider(
                value: Binding(get: { Double(volume.isMuted ? 0 : volume.level) }, set: { volume.setLevel(Float($0)) }),
                in: 0...1
            )
            .tint(.white.opacity(0.82))
            .frame(width: 84)
            .accessibilityLabel("Volume")
            .accessibilityValue("\(Int(((volume.isMuted ? 0 : volume.level) * 100).rounded())) percent")
        }
        .foregroundStyle(.white.opacity(0.7))
    }

    private var queuePanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("QUEUE · \(controller.playerState.queue.count)")
                    .font(RadioTypography.pricedown(size: 11))
                    .tracking(1.4)
                Spacer()
                Button("CLEAR") { controller.clearQueue() }
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .buttonStyle(OverlayButtonStyle())
                    .disabled(!controller.playerState.canClearQueue)
            }
            ForEach(controller.playerState.queue) { track in
                let isPlaying = controller.playerState.currentTrack?.id == track.id
                HStack(spacing: 8) {
                    Button { controller.selectTrack(track) } label: {
                        HStack {
                            Text(track.title).lineLimit(1)
                            Spacer()
                            Text(track.artistName).foregroundStyle(.white.opacity(0.42)).lineLimit(1)
                        }
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(OverlayButtonStyle())
                    // The playing track cannot be removed from the queue.
                    Button { controller.removeFromQueue(track) } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(OverlayButtonStyle())
                    .foregroundStyle(.white.opacity(isPlaying ? 0.2 : 0.55))
                    .disabled(isPlaying)
                    .help("Remove from queue")
                    .accessibilityLabel("Remove from queue")
                }
            }
        }
        .padding(14)
        .background(.thinMaterial, in: Rectangle())
        .overlay { Rectangle().stroke(.white.opacity(0.16), lineWidth: 1) }
        .foregroundStyle(.white.opacity(0.8))
    }

    private var historyPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("HISTORY · \(controller.recentlyPlayedTracks.count)")
                    .font(RadioTypography.pricedown(size: 11))
                    .tracking(1.4)
                Spacer()
                Button("CLEAR") { controller.clearPlaybackHistory() }
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .buttonStyle(OverlayButtonStyle())
                    .disabled(controller.recentlyPlayedTracks.isEmpty)
            }
            if controller.recentlyPlayedTracks.isEmpty {
                Text("NO PLAYBACK HISTORY YET")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.48))
                    .padding(.vertical, 12)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 8) {
                        ForEach(controller.recentlyPlayedTracks) { track in
                            Button { controller.selectHistoryTrack(track) } label: {
                                HStack {
                                    Text(track.title).lineLimit(1)
                                    Spacer()
                                    Text(track.artistName).foregroundStyle(.white.opacity(0.42)).lineLimit(1)
                                }
                                .font(.system(size: 10, weight: .medium, design: .rounded))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(OverlayButtonStyle())
                        }
                    }
                }
                .frame(maxHeight: 320)
            }
        }
        .padding(14)
        .background(.thinMaterial, in: Rectangle())
        .overlay { Rectangle().stroke(.white.opacity(0.16), lineWidth: 1) }
        .foregroundStyle(.white.opacity(0.8))
    }

    private func isCategorySelected(_ category: BrowseCategory) -> Bool {
        controller.navigationState.destination.category == category
            || (controller.navigationState.destination == .home && category == .songs)
    }

    private func resultType(_ result: MusicSearchResult) -> String {
        switch result {
        case .playlist: return "PLAYLIST"
        case .album: return "ALBUM"
        case .artist: return "ARTIST"
        case .track: return "SONG"
        }
    }

    private func emptyState(_ message: String) -> some View {
        Text(message)
            .font(.system(size: 13, weight: .medium, design: .rounded))
            .foregroundStyle(.white.opacity(0.48))
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.vertical, 36)
    }

    private func formatDuration(_ duration: TimeInterval) -> String {
        let totalSeconds = max(0, Int(duration.rounded()))
        return String(format: "%d:%02d", totalSeconds / 60, totalSeconds % 60)
    }

    private func entrance<Content: View>(_ content: Content, offset: CGFloat, scale: CGFloat, delay: Double) -> some View {
        content.entrance(isPresented: controller.isPresented, offset: offset, scale: scale, delay: delay)
    }
}

/// Remembers whether the pointer is over a button. A class, so the state needs no property wrapper macro.
@MainActor
private final class HoverState: ObservableObject {
    @Published var isHovering = false
}

/// The overlay's button look: a highlight under the pointer, a darker one while pressed, a lit state for toggles that
/// are on, and a small shrink on press. Every click visibly lands, and the whole label is clickable, not only its glyph.
private struct OverlayButtonStyle: ButtonStyle {
    var isActive = false

    func makeBody(configuration: Configuration) -> some View {
        OverlayButtonBody(isPressed: configuration.isPressed, isActive: isActive) { configuration.label }
    }
}

private struct OverlayButtonBody<Label: View>: View {
    let isPressed: Bool
    let isActive: Bool
    @ViewBuilder let label: () -> Label
    @StateObject private var hover = HoverState()
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        label()
            .contentShape(Rectangle())
            .background(Rectangle().fill(.white.opacity(highlight)))
            .scaleEffect(isPressed && isEnabled ? 0.95 : 1)
            .opacity(isEnabled ? 1 : 0.4)
            .animation(.easeOut(duration: 0.08), value: isPressed)
            .animation(.easeOut(duration: 0.1), value: hover.isHovering)
            .onHover { hover.isHovering = $0 }
    }

    private var highlight: Double {
        guard isEnabled else { return 0 }
        if isPressed { return 0.26 }
        if isActive { return hover.isHovering ? 0.26 : 0.18 }
        return hover.isHovering ? 0.12 : 0
    }
}

/// Rectangular button label used for text actions, in the same sharp style as the rest of the overlay.
private struct SharpButtonLabel: View {
    let title: String
    var icon: String?
    var isActive = false

    var body: some View {
        HStack(spacing: 7) {
            if let icon { Image(systemName: icon).font(.system(size: 10, weight: .bold)) }
            Text(title)
                .font(.system(size: 11, weight: .heavy).width(.condensed))
                .tracking(1)
        }
        .foregroundStyle(isActive ? Color.black.opacity(0.88) : Color.white.opacity(0.88))
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(isActive ? Color.white : Color.white.opacity(0.1), in: Rectangle())
        .overlay { Rectangle().stroke(.white.opacity(0.28), lineWidth: 1) }
        .contentShape(Rectangle())
    }
}

/// Lays its children left to right, wrapping to a new row when the current one is full. Used for the preset
/// buttons so every preset is visible instead of scrolling in a narrow strip.
private struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var rowWidth: CGFloat = 0, rowHeight: CGFloat = 0, totalHeight: CGFloat = 0, widestRow: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if rowWidth > 0, rowWidth + spacing + size.width > maxWidth {
                totalHeight += rowHeight + spacing
                widestRow = max(widestRow, rowWidth)
                rowWidth = 0; rowHeight = 0
            }
            rowWidth += (rowWidth > 0 ? spacing : 0) + size.width
            rowHeight = max(rowHeight, size.height)
        }
        widestRow = max(widestRow, rowWidth)
        return CGSize(width: min(widestRow, maxWidth), height: totalHeight + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX; y += rowHeight + spacing; rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

/// Ten-band equalizer with presets and a preamp, drawn in the same sharp, frosted style as the rest of the overlay.
private struct EqualizerPanel: View {
    @ObservedObject var settings: EqualizerSettings
    let affectsCurrentTrack: Bool

    var body: some View {
        let state = settings.state
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Text("EQUALIZER")
                    .font(RadioTypography.pricedown(size: 20))
                    .tracking(1.4)
                Spacer()
                panelButton(state.isEnabled ? "ON" : "OFF", isActive: state.isEnabled) {
                    settings.setEnabled(!state.isEnabled)
                }
                .accessibilityLabel(state.isEnabled ? "Turn equalizer off" : "Turn equalizer on")
                panelButton("RESET", isActive: false) { settings.reset() }
            }

            // Presets wrap onto as many rows as they need, so none are hidden behind a scroll.
            FlowLayout(spacing: 8) {
                ForEach(EqualizerPreset.all) { preset in
                    panelButton(preset.name.uppercased(), isActive: state.presetName == preset.name) {
                        settings.apply(preset)
                    }
                }
            }

            // Preamp, a divider, then the ten bands, all side by side. fixedSize on the panel keeps this from shrinking.
            HStack(alignment: .bottom, spacing: 0) {
                BandSlider(
                    value: state.preamp, label: "PRE", isEnabled: state.isEnabled,
                    onChange: { settings.setPreamp($0) }
                )
                Rectangle().fill(.white.opacity(0.2)).frame(width: 1, height: 150).padding(.horizontal, 10)
                ForEach(0..<EqualizerState.bandFrequencies.count, id: \.self) { band in
                    BandSlider(
                        value: state.gains[band], label: EqualizerState.bandLabels[band], isEnabled: state.isEnabled,
                        onChange: { settings.setGain($0, forBand: band) }
                    )
                }
            }
            .fixedSize()

            Text(affectsCurrentTrack
                 ? "Applies to local files played through Dialtone."
                 : "The equalizer applies to local files. Choose Local Music Folder in Settings to hear it.")
                .font(.system(size: 11, weight: .semibold).width(.condensed))
                .tracking(0.8)
                .foregroundStyle(.white.opacity(0.55))
        }
        .padding(20)
        .background(.thinMaterial, in: Rectangle())
        .overlay { Rectangle().stroke(.white.opacity(0.18), lineWidth: 1) }
        .foregroundStyle(.white)
    }

    private func panelButton(_ title: String, isActive: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .heavy).width(.condensed))
                .tracking(1)
                .foregroundStyle(isActive ? Color.black.opacity(0.88) : Color.white.opacity(0.85))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(isActive ? Color.white : Color.white.opacity(0.1), in: Rectangle())
                .overlay { Rectangle().stroke(.white.opacity(0.28), lineWidth: 1) }
        }
        .buttonStyle(OverlayButtonStyle())
    }

    /// One vertical slider. Dragging anywhere on the track sets the value, snapped to half a decibel.
    private struct BandSlider: View {
        let value: Float
        let label: String
        let isEnabled: Bool
        let onChange: (Float) -> Void

        private let height: CGFloat = 150
        private let range = EqualizerState.gainRange

        var body: some View {
            let span = range.upperBound - range.lowerBound
            let fraction = CGFloat((value - range.lowerBound) / span)
            let thumbY = height * (1 - fraction)

            VStack(spacing: 8) {
                Text(String(format: "%+.1f", value))
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.7))
                ZStack(alignment: .top) {
                    Rectangle().fill(.white.opacity(0.25)).frame(width: 2, height: height)
                    Rectangle().fill(.white.opacity(0.55)).frame(width: 14, height: 1).offset(y: height / 2)
                    Rectangle().fill(.white).frame(width: 2, height: abs(height / 2 - thumbY))
                        .offset(y: min(height / 2, thumbY))
                    Rectangle().fill(.white).frame(width: 20, height: 8).offset(y: thumbY - 4)
                }
                .frame(width: 44, height: height)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0).onChanged { drag in
                        let position = 1 - min(max(drag.location.y / height, 0), 1)
                        let raw = range.lowerBound + Float(position) * span
                        onChange((raw * 2).rounded() / 2)
                    }
                )
                Text(label)
                    .font(.system(size: 10, weight: .bold).width(.condensed))
                    .tracking(0.6)
                    .foregroundStyle(.white.opacity(0.75))
            }
            .frame(maxWidth: .infinity)
            .opacity(isEnabled ? 1 : 0.45)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(label) hertz band")
            .accessibilityValue(String(format: "%+.1f decibels", value))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: onChange(min(value + 1, range.upperBound))
                case .decrement: onChange(max(value - 1, range.lowerBound))
                @unknown default: break
                }
            }
        }
    }
}

/// Holds the slide-in offset and opacity used when the up/down arrows change category.
@MainActor
private final class RailAnimationState: ObservableObject {
    @Published var shift: CGFloat = 0
    @Published var opacity: Double = 1
}

/// Apple Music-style synced lyrics: the active line is bright and centered, others recede and blur by distance.
private struct LyricsView: View {
    let lines: [LyricLine]
    let isSynced: Bool
    let currentIndex: Int?
    let trackID: String
    let onSelect: (Int) -> Void

    var body: some View {
        GeometryReader { geometry in
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 22) {
                        ForEach(lines.indices, id: \.self) { index in
                            line(at: index).id(index)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, geometry.size.height / 2)
                }
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .black, location: 0.22),
                            .init(color: .black, location: 0.78),
                            .init(color: .clear, location: 1)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .onAppear { if isSynced { proxy.scrollTo(currentIndex ?? 0, anchor: .center) } }
                .onChange(of: trackID) { _, _ in proxy.scrollTo(isSynced ? (currentIndex ?? 0) : 0, anchor: .center) }
                .onChange(of: currentIndex) { _, newIndex in
                    guard isSynced else { return }
                    withAnimation(.easeInOut(duration: 0.6)) {
                        proxy.scrollTo(newIndex ?? 0, anchor: .center)
                    }
                }
            }
        }
    }

    private func line(at index: Int) -> AnyView {
        guard isSynced else {
            // Plain lyrics have no timing, so every line is shown evenly and nothing can be sought.
            return AnyView(
                Text(lines[index].text)
                    .font(.system(size: 26, weight: .semibold, design: .rounded))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white.opacity(0.92))
                    .accessibilityLabel(lines[index].text)
            )
        }
        // Before the first line starts, every line sits ahead of the "current" position.
        let distance = currentIndex.map { abs($0 - index) } ?? index + 1
        let isCurrent = distance == 0
        return AnyView(Text(lines[index].text)
            .font(.system(size: 34, weight: .bold, design: .rounded))
            .multilineTextAlignment(.center)
            .foregroundStyle(.white.opacity(isCurrent ? 1 : 0.4))
            .blur(radius: isCurrent ? 0 : min(CGFloat(distance), 4) * 0.8)
            .scaleEffect(isCurrent ? 1 : 0.9)
            .animation(.easeInOut(duration: 0.4), value: currentIndex)
            .contentShape(Rectangle())
            .onTapGesture { onSelect(index) }
            .accessibilityLabel(lines[index].text))
    }
}

private extension View {
    func entrance(isPresented: Bool, offset: CGFloat, scale: CGFloat, delay: Double) -> some View {
        opacity(isPresented ? 1 : 0)
            .offset(y: isPresented ? 0 : offset)
            .scaleEffect(isPresented ? 1 : scale)
            .animation(
                isPresented ? .easeOut(duration: 0.26).delay(delay) : .easeIn(duration: 0.14),
                value: isPresented
            )
    }
}

private extension Color {
    init(hex: String) {
        let value = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var number: UInt64 = 0
        Scanner(string: value).scanHexInt64(&number)
        self.init(red: Double((number >> 16) & 0xFF) / 255, green: Double((number >> 8) & 0xFF) / 255, blue: Double(number & 0xFF) / 255)
    }
}

