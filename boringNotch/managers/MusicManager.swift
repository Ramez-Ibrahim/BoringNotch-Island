//
//  MusicManager.swift
//  boringNotch
//
//  Created by Harsh Vardhan  Goswami  on 03/08/24.
//
import AppKit
import Combine
import Defaults
import SwiftUI

let defaultImage: NSImage = .init(
    systemSymbolName: "heart.fill",
    accessibilityDescription: "Album Art"
)!

enum BackgroundPlayback {
    static func choose(preferred: MediaControllerType, sources: [MediaControllerType: PlaybackState],
                       foreground: String?, current: MediaControllerType?) -> MediaControllerType? {
        let order: [MediaControllerType] = preferred == .nowPlaying ? [.nowPlaying, .spotify, .appleMusic] : [preferred]
        let eligible = order.filter { type in
            guard let state = sources[type] else { return false }
            return !state.bundleIdentifier.isEmpty && state.bundleIdentifier != foreground
        }
        // Let the existing idle timer handle pause, without promoting unrelated paused apps.
        return eligible.first { sources[$0]?.isPlaying == true }
            ?? eligible.first { $0 == current }
    }
}

class MusicManager: ObservableObject {
    // MARK: - Properties
    static let shared = MusicManager()
    private var cancellables = Set<AnyCancellable>()
    private var controllerCancellables = [MediaControllerType: AnyCancellable]()
    private var controllers = [MediaControllerType: any MediaControllerProtocol]()
    private var sources = [MediaControllerType: PlaybackState]()
    private var preferredSource: MediaControllerType = .nowPlaying
    private var foreground = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    @Published private(set) var sourceHidden = true
    var showBackgroundPlayback: Bool { !sourceHidden && (isPlaying || !isPlayerIdle) }

    private var debounceIdleTask: Task<Void, Never>?

    // Helper to check if macOS has removed support for NowPlayingController
    public private(set) var isNowPlayingDeprecated: Bool = false
    private let mediaChecker = MediaChecker()

    // Active controller
    private var activeController: (any MediaControllerProtocol)?

    // Published properties for UI
    @Published var songTitle: String = "I'm Handsome"
    @Published var artistName: String = "Me"
    // Playback and lyrics update immediately. The displayed labels and bitmap
    // publish together once the matching cover (or its fallback) is ready.
    struct CoverPresentation {
        var previous: NSImage? = nil
        var started: Date = .distantPast
        var backwards = false
        let title: String
        let artist: String
        let image: NSImage
        var isExplicit = false
    }
    @Published private(set) var isPodcast = false
    private var ratingTask: Task<Void, Never>?
    private var ratingID: String?
    private var explicitRating = false
    private var ratings: [String: Bool] = [:]

    @MainActor
    private func updateRating(_ state: PlaybackState) {
        ratingTask?.cancel()
        ratingID = state.spotifyID
        // System Now Playing can omit the Spotify URI and supply only the show album.
        let missingArtist = state.artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || state.artist == "Unknown"
        isPodcast = state.bundleIdentifier == "com.apple.podcasts" ||
            (state.bundleIdentifier == "com.spotify.client" &&
                (state.spotifyEpisode ?? (state.spotifyID == nil && missingArtist && !state.album.isEmpty)))
        explicitRating = false
        guard state.bundleIdentifier == "com.spotify.client", !state.title.isEmpty,
              state.spotifyEpisode != true else { return }
        ratingTask = Task { @MainActor [weak self] in
            var trackID = state.spotifyID
            if trackID == nil {
                // System Now Playing does not always provide Spotify's URI.
                let script = """
                if application "Spotify" is running then
                    tell application "Spotify" to return {id of current track, name of current track, artist of current track}
                end if
                """
                guard let info = try? await AppleScriptHelper.execute(script),
                      info.atIndex(2)?.stringValue == state.title,
                      !Task.isCancelled, let uri = info.atIndex(1)?.stringValue else { return }
                if uri.hasPrefix("spotify:episode:") {
                    self?.isPodcast = true
                    return
                }
                guard info.atIndex(3)?.stringValue == state.artist else { return }
                trackID = SpotifyRating.trackID(uri)
                if trackID != nil { self?.isPodcast = false }
            }
            guard !Task.isCancelled, let id = trackID else { return }
            var flag = self?.ratings[id]
            if flag == nil { flag = await SpotifyRating.lookup(id) }
            guard !Task.isCancelled, let self else { return }
            guard let flag else { return }
            if self.ratings.count >= 256 { self.ratings.removeAll() }
            self.ratings[id] = flag
            self.explicitRating = flag
            if !self.waitingForCover && self.cover.isExplicit != flag {
                self.cover.isExplicit = flag
            }
        }
    }
    @Published private(set) var cover = CoverPresentation(title: "", artist: "", image: defaultImage)
    var albumArt: NSImage { cover.image }
    private var decodingCover = false

    // Hold the outgoing clock across metadata-only updates and rapid skips.
    // Playback itself continues to use the latest controller state.
    struct DisplayTime {
        let position: Double
        let duration: Double
    }
    // Only the displayed clock is held. Never change the player's actual seek position.
    struct PauseClock {
        var position: Double
        var pendingUntil: Date?
        var resumedAt: Date?

        func display(_ raw: Double, at date: Date) -> Double {
            if let pendingUntil { return date < pendingUntil ? position : raw }
            if let resumedAt {
                return date.timeIntervalSince(resumedAt) < 2 ? max(position, raw) : raw
            }
            return position
        }
    }
    @Published private var pauseClock: PauseClock?
    private var heldTime: DisplayTime?
    var waitingForCover: Bool { heldTime != nil }

    func displayTime(at date: Date) -> DisplayTime {
        if let heldTime { return heldTime }
        let duration = songDuration.isFinite ? max(0, songDuration) : 0
        let raw = estimatedPlaybackPosition(at: date)
        let value = pauseClock?.display(raw, at: date) ?? raw
        return DisplayTime(position: value.isFinite ? min(duration, max(0, value)) : 0,
                           duration: duration)
    }
    @Published var isPlaying = false
    @Published var album: String = "Self Love"
    @Published var isPlayerIdle: Bool = true
    @Published var animations: BoringAnimations = .init()
    @Published private(set) var waveColors = Array(repeating: Color.gray, count: 3)
    @Published var avgColor: NSColor = .white
    @Published var bundleIdentifier: String? = nil
    @Published var songDuration: TimeInterval = 0
    @Published var elapsedTime: TimeInterval = 0
    @Published var timestampDate: Date = .init()
    @Published var playbackRate: Double = 1
    @Published var isShuffled: Bool = false
    @Published var repeatMode: RepeatMode = .off
    @Published var volume: Double = 0.5
    @Published var volumeControlSupported: Bool = true
    @ObservedObject var coordinator = BoringViewCoordinator.shared
    @Published var usingAppIconForArtwork: Bool = false
    @Published var currentLyrics: String = ""
    @Published var isFetchingLyrics: Bool = false
    @Published var syncedLyrics: [(time: Double, text: String)] = []
    @Published var canFavoriteTrack: Bool = false
    @Published var isFavoriteTrack: Bool = false

    private var artworkData: Data? = nil
    private var pendingCover: Task<Void, Never>?

    // Store last values at the time artwork was changed
    private var lastArtworkTitle: String = "I'm Handsome"
    private var lastArtworkArtist: String = "Me"
    private var lastArtworkAlbum: String = "Self Love"
    private var lastArtworkBundleIdentifier: String? = nil

    private var previousRequestedAt: Date = .distantPast

    @Published var isTransitioning: Bool = false
    private var transitionWorkItem: DispatchWorkItem?

    // MARK: - Initialization
    init() {
        let workspace = NSWorkspace.shared.notificationCenter
        for event in [NSWorkspace.didActivateApplicationNotification,
                      NSWorkspace.didLaunchApplicationNotification,
                      NSWorkspace.didTerminateApplicationNotification] {
            workspace.publisher(for: event)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] notice in
                    guard let self else { return }
                    let app = notice.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                    if event == NSWorkspace.didActivateApplicationNotification {
                        // Opening our own Sound popover must not change the source.
                        guard app?.bundleIdentifier != Bundle.main.bundleIdentifier else { return }
                        self.foreground = app?.bundleIdentifier
                    } else if event == NSWorkspace.didTerminateApplicationNotification,
                              let id = app?.bundleIdentifier {
                        self.sources = self.sources.filter { $0.value.bundleIdentifier != id }
                    }
                    self.selectBackgroundSource()
                }
                .store(in: &cancellables)
        }

        // Listen for changes to the default controller preference
        NotificationCenter.default.publisher(for: Notification.Name.mediaControllerChanged)
            .sink { [weak self] _ in
                self?.setActiveControllerBasedOnPreference()
            }
            .store(in: &cancellables)

        // Initialize deprecation check asynchronously
        Task { @MainActor in
            do {
                self.isNowPlayingDeprecated = try await self.mediaChecker.checkDeprecationStatus()
            } catch {
                print("Failed to check deprecation status: \(error). Defaulting to false.")
                self.isNowPlayingDeprecated = false
            }
            
            // Initialize the active controller after deprecation check
            self.setActiveControllerBasedOnPreference()
        }
    }

    deinit {
        destroy()
    }
    
    public func destroy() {
        ratingTask?.cancel()
        debounceIdleTask?.cancel()
        cancellables.removeAll()
        controllerCancellables.removeAll()
        controllers.removeAll()
        sources.removeAll()
        transitionWorkItem?.cancel()

        // Release active controller
        activeController = nil
    }

    // MARK: - Setup Methods
    private func observeSource(_ type: MediaControllerType) {
        guard controllers[type] == nil else { return }
        let controller: any MediaControllerProtocol
        switch type {
        case .nowPlaying:
            guard let system = NowPlayingController() else { return }
            controller = system
        case .appleMusic: controller = AppleMusicController()
        case .spotify: controller = SpotifyController()
        case .youtubeMusic: controller = YouTubeMusicController()
        }
        controllers[type] = controller
        controllerCancellables[type] = controller.playbackStatePublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak controller] state in
                guard let self, let controller, self.controllers[type] === controller,
                      state.lastUpdated != .distantPast else { return }
                self.sources[type] = state
                self.selectBackgroundSource(changed: type)
            }
    }

    private func setActiveControllerBasedOnPreference() {
        controllerCancellables.removeAll()
        controllers.removeAll()
        sources.removeAll()
        sourceHidden = true
        previousRequestedAt = .distantPast
        let preference = Defaults[.mediaController]
        preferredSource = isNowPlayingDeprecated && preference == .nowPlaying ? .appleMusic : preference
        observeSource(preferredSource)
        if controllers[preferredSource] == nil {
            preferredSource = .appleMusic
            observeSource(preferredSource)
        }
        activeController = controllers[preferredSource]
        forceUpdate()
    }

    // System Now Playing reports only one app. Use direct transport for a
    // background player when the frontmost app owns the system media keys.
    @MainActor
    private func selectBackgroundSource(changed: MediaControllerType? = nil) {
        let primary = sources[preferredSource]
        let players: [(MediaControllerType, String)] = [(.spotify, "com.spotify.client"), (.appleMusic, "com.apple.Music")]
        if preferredSource == .nowPlaying && changed != .spotify && changed != .appleMusic {
            for (type, id) in players {
                let needed = primary != nil && (primary?.bundleIdentifier == foreground || primary?.isPlaying != true)
                    && id != foreground && id != primary?.bundleIdentifier
                    && !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty
                if needed {
                    observeSource(type)
                } else {
                    controllerCancellables[type] = nil
                    controllers[type] = nil
                    sources[type] = nil
                }
            }
        }

        let selected = BackgroundPlayback.choose(preferred: preferredSource, sources: sources,
                                                 foreground: foreground,
                                                 current: controllers.first { $0.value === activeController }?.key)
        let hidden = selected.flatMap { sources[$0] }.map {
            !$0.isPlaying && (sourceHidden || $0.bundleIdentifier != bundleIdentifier)
        } ?? true
        if sourceHidden != hidden { sourceHidden = hidden }
        guard let type = selected ?? (primary == nil ? nil : preferredSource),
              let controller = controllers[type], let state = sources[type] else { return }
        let switched = activeController !== controller
        guard switched || type == changed else { return }
        activeController = controller
        canFavoriteTrack = controller.supportsFavorite
        volumeControlSupported = controller.supportsVolumeControl
        updateFromPlaybackState(state)
    }

    // MARK: - Update Methods
    @MainActor
    private func updateFromPlaybackState(_ incoming: PlaybackState) {
        var state = incoming
        // Podcast players can send the show as the album and omit the artist.
        let album = state.album.trimmingCharacters(in: .whitespacesAndNewlines)
        if !album.isEmpty && album != "Unknown" {
            if state.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || state.title == "Unknown" {
                state.title = album
            }
            if (state.artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || state.artist == "Unknown")
                && state.title != album {
                state.artist = album
            }
        }
        if heldTime == nil && (state.title != cover.title || state.artist != cover.artist
            || state.album != lastArtworkAlbum || state.bundleIdentifier != lastArtworkBundleIdentifier) {
            heldTime = displayTime(at: Date())
        }
        let now = Date()
        let sameTrack = state.title == songTitle && state.artist == artistName
            && state.album == album && state.bundleIdentifier == bundleIdentifier
        if !sameTrack || waitingForCover {
            pauseClock = nil
        } else if isPlaying && !state.isPlaying {
            // Pause acknowledgements can lag the live clock or round it down.
            pauseClock = PauseClock(position: max(displayTime(at: now).position, state.currentTime))
        } else if !isPlaying && state.isPlaying {
            pauseClock?.resumedAt = now
        } else if !isPlaying && abs(state.currentTime - elapsedTime) > 0.5 {
            // A position change while already paused can be a seek in another app.
            pauseClock = nil
        } else if let resumed = pauseClock?.resumedAt, now.timeIntervalSince(resumed) >= 2 {
            pauseClock = nil
        }
        // Check for playback state changes (playing/paused)
        if state.isPlaying != self.isPlaying {
            withAnimation(.smooth) {
                self.isPlaying = state.isPlaying
                self.updateIdleState(state: state.isPlaying)
            }

            if state.isPlaying && !state.title.isEmpty && !state.artist.isEmpty {
                self.updateSneakPeek()
            }
        }

        // Check for changes in track metadata using last artwork change values
        let titleChanged = state.title != self.lastArtworkTitle
        let artistChanged = state.artist != self.lastArtworkArtist
        let albumChanged = state.album != self.lastArtworkAlbum
        let bundleChanged = state.bundleIdentifier != self.lastArtworkBundleIdentifier

        if titleChanged || artistChanged || albumChanged || bundleChanged || ratingID != state.spotifyID {
            updateRating(incoming)
            if !waitingForCover && cover.isExplicit { cover.isExplicit = false }
        }

        // Check for artwork changes
        let artworkChanged = state.artwork != nil && state.artwork != self.artworkData
        let hasContentChange = titleChanged || artistChanged || albumChanged || artworkChanged || bundleChanged

        // Handle artwork and visual transitions for changed content
        if hasContentChange {
            pendingCover?.cancel()
            pendingCover = nil
            self.artworkData = state.artwork
            self.lastArtworkTitle = state.title
            self.lastArtworkArtist = state.artist
            self.lastArtworkAlbum = state.album
            self.lastArtworkBundleIdentifier = state.bundleIdentifier

            if state.artwork == nil { decodingCover = false }
            let spotify = state.bundleIdentifier == "com.spotify.client"
            if artworkChanged, let artwork = state.artwork {
                decodingCover = true
                self.updateArtwork(artwork)
            } else if state.artwork == nil && spotify {
                // Spotify sends metadata before the cover. Keep the current cover
                // briefly, then show a neutral note if there is no artwork.
                pendingCover = Task { @MainActor [weak self] in
                    if !bundleChanged {
                        do { try await Task.sleep(for: .milliseconds(1500)) }
                        catch { return }
                    }
                    guard !Task.isCancelled, let self, self.artworkData == nil else { return }
                    self.usingAppIconForArtwork = false
                    self.updateAlbumArt(newAlbumArt: NSImage(systemSymbolName: "music.note",
                                                              accessibilityDescription: "No artwork") ?? defaultImage)
                }
            } else if state.artwork == nil, let icon = AppIconAsNSImage(for: state.bundleIdentifier) {
                self.usingAppIconForArtwork = true
                self.updateAlbumArt(newAlbumArt: icon)
            } else if !decodingCover {
                // A different song on the same album may reuse identical bytes.
                publishCover(albumArt)
            }
            // Only update sneak peek if there's actual content and something changed
            if !state.title.isEmpty && !state.artist.isEmpty && state.isPlaying {
                self.updateSneakPeek()
            }

            // Fetch lyrics on content change
            self.fetchLyricsIfAvailable(bundleIdentifier: state.bundleIdentifier, title: state.title, artist: state.artist)
        }

        let timeChanged = state.currentTime != self.elapsedTime
        let durationChanged = state.duration != self.songDuration
        let playbackRateChanged = state.playbackRate != self.playbackRate
        let shuffleChanged = state.isShuffled != self.isShuffled
        let repeatModeChanged = state.repeatMode != self.repeatMode
        let volumeChanged = state.volume != self.volume
        
        if state.title != self.songTitle {
            self.songTitle = state.title
        }

        if state.artist != self.artistName {
            self.artistName = state.artist
        }

        if state.album != self.album {
            self.album = state.album
        }

        if timeChanged {
            self.elapsedTime = state.currentTime
        }

        if durationChanged {
            self.songDuration = state.duration
        }

        if playbackRateChanged {
            self.playbackRate = state.playbackRate
        }
        
        if shuffleChanged {
            self.isShuffled = state.isShuffled
        }

        if state.bundleIdentifier != self.bundleIdentifier {
            self.bundleIdentifier = state.bundleIdentifier
            // Update volume control support from active controller
            self.volumeControlSupported = activeController?.supportsVolumeControl ?? false
        }

        if repeatModeChanged {
            self.repeatMode = state.repeatMode
        }
        if state.isFavorite != self.isFavoriteTrack {
            self.isFavoriteTrack = state.isFavorite
        }
        
        if volumeChanged {
            self.volume = state.volume
        }
        
        self.timestampDate = state.lastUpdated
    }

    func toggleFavoriteTrack() {
        guard canFavoriteTrack else { return }
        // Toggle based on current state
        setFavorite(!isFavoriteTrack)
    }

    @MainActor
    private func toggleAppleMusicFavorite() async {
        let runningApps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music")
        guard !runningApps.isEmpty else { return }

        let script = """
        tell application \"Music\"
            if it is running then
                try
                    set loved of current track to (not loved of current track)
                    return loved of current track
                on error
                    return false
                end try
            else
                return false
            end if
        end tell
        """

        if let result = try? await AppleScriptHelper.execute(script) {
            let loved = result.booleanValue
            self.isFavoriteTrack = loved
            self.forceUpdate()
        }
    }

    func setFavorite(_ favorite: Bool) {
        guard canFavoriteTrack else { return }
        guard let controller = activeController else { return }

        Task { @MainActor in
            await controller.setFavorite(favorite)
            try? await Task.sleep(for: .milliseconds(150))
            await controller.updatePlaybackInfo()
        }
    }

    /// Placeholder dislike function
    func dislikeCurrentTrack() {
        setFavorite(false)
    }

    // MARK: - Lyrics
    private func fetchLyricsIfAvailable(bundleIdentifier: String?, title: String, artist: String) {
        guard Defaults[.enableLyrics], !title.isEmpty else {
            DispatchQueue.main.async {
                self.isFetchingLyrics = false
                self.currentLyrics = ""
            }
            return
        }

        // Prefer native Apple Music lyrics when available
        if let bundleIdentifier = bundleIdentifier, bundleIdentifier.contains("com.apple.Music") {
            Task { @MainActor in
                let runningApps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music")
                guard !runningApps.isEmpty else {
                    await self.fetchLyricsFromWeb(title: title, artist: artist)
                    return
                }

                self.isFetchingLyrics = true
                self.currentLyrics = ""
                do {
                    let script = """
                    tell application \"Music\"
                        if it is running then
                            if player state is playing or player state is paused then
                                try
                                    set l to lyrics of current track
                                    if l is missing value then
                                        return \"\"
                                    else
                                        return l
                                    end if
                                on error
                                    return \"\"
                                end try
                            else
                                return \"\"
                            end if
                        else
                            return \"\"
                        end if
                    end tell
                    """
                    if let result = try await AppleScriptHelper.execute(script), let lyricsString = result.stringValue, !lyricsString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        self.currentLyrics = lyricsString.trimmingCharacters(in: .whitespacesAndNewlines)
                        self.isFetchingLyrics = false
                        self.syncedLyrics = []
                        return
                    }
                } catch {
                    // fall through to web lookup
                }
                await self.fetchLyricsFromWeb(title: title, artist: artist)
            }
        } else {
            Task { @MainActor in
                self.isFetchingLyrics = true
                self.currentLyrics = ""
                await self.fetchLyricsFromWeb(title: title, artist: artist)
            }
        }
    }

    private func normalizedQuery(_ string: String) -> String {
        string
            .folding(options: .diacriticInsensitive, locale: .current)
            .replacingOccurrences(of: "\u{FFFD}", with: "")
    }

    @MainActor
    private func fetchLyricsFromWeb(title: String, artist: String) async {
        let cleanTitle = normalizedQuery(title)
        let cleanArtist = normalizedQuery(artist)
        guard let encodedTitle = cleanTitle.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let encodedArtist = cleanArtist.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else {
            self.currentLyrics = ""
            self.isFetchingLyrics = false
            return
        }

        // LRCLIB simple search (no auth): https://lrclib.net/api/search?track_name=...&artist_name=...
        let urlString = "https://lrclib.net/api/search?track_name=\(encodedTitle)&artist_name=\(encodedArtist)"
        guard let url = URL(string: urlString) else {
            self.currentLyrics = ""
            self.isFetchingLyrics = false
            return
        }
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                self.currentLyrics = ""
                self.isFetchingLyrics = false
                return
            }
            if let jsonArray = try JSONSerialization.jsonObject(with: data) as? [[String: Any]],
               let first = jsonArray.first {
                // Prefer plain lyrics (syncedLyrics may also be present)
                let plain = (first["plainLyrics"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let synced = (first["syncedLyrics"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let resolved = plain.isEmpty ? synced : plain
                self.currentLyrics = resolved
                self.isFetchingLyrics = false
                if !synced.isEmpty {
                    self.syncedLyrics = self.parseLRC(synced)
                } else {
                    self.syncedLyrics = []
                }
            } else {
                self.currentLyrics = ""
                self.isFetchingLyrics = false
                self.syncedLyrics = []
            }
        } catch {
            self.currentLyrics = ""
            self.isFetchingLyrics = false
            self.syncedLyrics = []
        }
    }

    // MARK: - Synced lyrics helpers
    private func parseLRC(_ lrc: String) -> [(time: Double, text: String)] {
        var result: [(Double, String)] = []
        lrc.split(separator: "\n").forEach { lineSub in
            let line = String(lineSub)
            // Match [mm:ss.xx] or [m:ss]
            let pattern = #"\[(\d{1,2}):(\d{2})(?:\.(\d{1,2}))?\]"#
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return }
            let nsLine = line as NSString
            if let match = regex.firstMatch(in: line, range: NSRange(location: 0, length: nsLine.length)) {
                let minStr = nsLine.substring(with: match.range(at: 1))
                let secStr = nsLine.substring(with: match.range(at: 2))
                let csRange = match.range(at: 3)
                let centiStr = csRange.location != NSNotFound ? nsLine.substring(with: csRange) : "0"
                let minutes = Double(minStr) ?? 0
                let seconds = Double(secStr) ?? 0
                let centis = Double(centiStr) ?? 0
                let time = minutes * 60 + seconds + centis / 100.0
                let textStart = match.range.location + match.range.length
                let text = nsLine.substring(from: textStart).trimmingCharacters(in: .whitespaces)
                if !text.isEmpty {
                    result.append((time, text))
                }
            }
        }
        return result.sorted { $0.0 < $1.0 }
    }

    func lyricLine(at elapsed: Double) -> String {
        guard !syncedLyrics.isEmpty else { return currentLyrics }
        // Binary search for last line with time <= elapsed
        var low = 0
        var high = syncedLyrics.count - 1
        var idx = 0
        while low <= high {
            let mid = (low + high) / 2
            if syncedLyrics[mid].time <= elapsed {
                idx = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return syncedLyrics[idx].text
    }

    // Key by the actual bytes so that corrected artwork for the same
    // track never inherits an older cover or palette.
    private final class CachedCover {
        let image: NSImage
        var palette: [NSColor]?
        var average: NSColor?
        init(_ image: NSImage) { self.image = image }
    }

    private let coverCache: NSCache<NSData, CachedCover> = {
        let cache = NSCache<NSData, CachedCover>()
        cache.countLimit = 6
        cache.totalCostLimit = 12 * 1024 * 1024
        return cache
    }()

    private func updateArtwork(_ artworkData: Data) {
        let cache = coverCache
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let key = artworkData as NSData
            let entry: CachedCover?
            if let hit = cache.object(forKey: key) {
                entry = hit
            } else if let image = NSImage(data: artworkData) {
                let item = CachedCover(image)
                let pixels = image.representations.reduce(0) { $0 + $1.pixelsWide * $1.pixelsHigh }
                if pixels > 0, pixels <= cache.totalCostLimit / 4 {
                    let cost = pixels * 4 + artworkData.count
                    if cost <= cache.totalCostLimit { cache.setObject(item, forKey: key, cost: cost) }
                }
                entry = item
            } else {
                entry = nil
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.artworkData == artworkData, self.decodingCover else { return }
                self.decodingCover = false
                self.usingAppIconForArtwork = false
                self.updateAlbumArt(newAlbumArt: entry?.image ?? defaultImage, cached: entry)
            }
        }
    }

    private func publishCover(_ image: NSImage) {
        heldTime = nil
        let now = Date()
        let changed = cover.title != lastArtworkTitle || cover.artist != lastArtworkArtist
        var next = CoverPresentation(title: lastArtworkTitle, artist: lastArtworkArtist, image: image, isExplicit: explicitRating)
        if changed && !cover.title.isEmpty && !next.title.isEmpty {
            // On rapid skips start with the face that was actually visible.
            let firstHalf = now.timeIntervalSince(cover.started) < CoverFlip.duration / 2
            next.previous = firstHalf ? (cover.previous ?? cover.image) : cover.image
            next.started = now
            next.backwards = now.timeIntervalSince(previousRequestedAt) < 3
        }
        if changed { previousRequestedAt = .distantPast }
        cover = next
    }

    private func updateIdleState(state: Bool) {
        if state {
            isPlayerIdle = false
            debounceIdleTask?.cancel()
        } else {
            debounceIdleTask?.cancel()
            debounceIdleTask = Task { [weak self] in
                guard let self = self else { return }
                do { try await Task.sleep(for: .seconds(Defaults[.waitInterval])) }
                catch { return }
                guard !Task.isCancelled else { return }
                withAnimation {
                    self.isPlayerIdle = !self.isPlaying
                }
            }
        }
    }

    private func updateAlbumArt(newAlbumArt: NSImage, cached: CachedCover? = nil) {
        withAnimation(.smooth) {
            self.publishCover(newAlbumArt)
            updateWaveColors(newAlbumArt, cached: cached)
            if Defaults[.coloredSpectrogram] {
                self.calculateAverageColor(cached: cached)
            }
        }
    }

    // MARK: - Playback Position Estimation
    public func estimatedPlaybackPosition(at date: Date = Date()) -> TimeInterval {
        guard isPlaying else { return min(elapsedTime, songDuration) }

        let timeDifference = max(0, date.timeIntervalSince(timestampDate))
        let estimated = elapsedTime + (timeDifference * playbackRate)
        return min(max(0, estimated), songDuration)
    }

    private func updateWaveColors(_ image: NSImage, cached: CachedCover?) {
        let apply: ([NSColor]) -> Void = { [weak self] palette in
            cached?.palette = palette
            guard let self, self.albumArt === image else { return }
            withAnimation(.easeInOut(duration: 0.28)) {
                self.waveColors = palette.map { Color(nsColor: $0) }
            }
        }
        if let palette = cached?.palette {
            DispatchQueue.main.async { apply(palette) }
            return
        }
        guard let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            waveColors = Array(repeating: .gray, count: 3)
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let palette = WavePalette.colors(source)
            DispatchQueue.main.async { apply(palette) }
        }
    }

    private func calculateAverageColor(cached: CachedCover?) {
        let cover = albumArt
        let apply: (NSColor?) -> Void = { [weak self] color in
            cached?.average = color
            guard let self, self.albumArt === cover else { return }
            withAnimation(.easeInOut(duration: 0.28)) {
                self.avgColor = color ?? .white
            }
        }
        if let color = cached?.average {
            DispatchQueue.main.async { apply(color) }
        } else {
            cover.averageColor(completion: apply)
        }
    }

    private func updateSneakPeek() {
        if !sourceHidden && isPlaying && Defaults[.enableSneakPeek] {
            if Defaults[.sneakPeekStyles] == .standard {
                coordinator.toggleSneakPeek(status: true, type: .music)
            } else {
                coordinator.toggleExpandingView(status: true, type: .music)
            }
        }
    }

    // MARK: - Public Methods for controlling playback
    private func freezeForPause() {
        guard isPlaying, !waitingForCover else { return }
        let now = Date()
        // A failed command must not leave the timeline frozen.
        pauseClock = PauseClock(position: displayTime(at: now).position,
                                pendingUntil: now.addingTimeInterval(1))
    }

    func playPause() {
        togglePlay()
    }

    func play() {
        Task {
            await activeController?.play()
        }
    }

    func pause() {
        freezeForPause()
        Task {
            await activeController?.pause()
        }
    }

    func toggleShuffle() {
        Task {
            await activeController?.toggleShuffle()
        }
    }

    func toggleRepeat() {
        Task {
            await activeController?.toggleRepeat()
        }
    }
    
    func togglePlay() {
        freezeForPause()
        Task {
            await activeController?.togglePlay()
        }
    }

    func nextTrack() {
        pauseClock = nil
        previousRequestedAt = .distantPast
        Task {
            await activeController?.nextTrack()
        }
    }

    func previousTrack() {
        pauseClock = nil
        previousRequestedAt = Date()
        Task {
            await activeController?.previousTrack()
        }
    }

    func seek(to position: TimeInterval) {
        pauseClock = nil
        Task {
            await activeController?.seek(to: position)
        }
    }
    func skip(seconds: TimeInterval) {
        let clock = displayTime(at: Date())
        guard !waitingForCover, clock.duration > 0 else { return }
        seek(to: min(max(0, clock.position + seconds), clock.duration))
    }
    
    func setVolume(to level: Double) {
        if let controller = activeController {
            Task {
                await controller.setVolume(level)
            }
        }
    }
    func openMusicApp() {
        guard let bundleID = bundleIdentifier else {
            print("Error: appBundleIdentifier is nil")
            return
        }

        let workspace = NSWorkspace.shared
        if let appURL = workspace.urlForApplication(withBundleIdentifier: bundleID) {
            let configuration = NSWorkspace.OpenConfiguration()
            workspace.openApplication(at: appURL, configuration: configuration) { (app, error) in
                if let error = error {
                    print("Failed to launch app with bundle ID: \(bundleID), error: \(error)")
                }
            }
        } else {
            print("Failed to find app with bundle ID: \(bundleID)")
        }
    }

    func forceUpdate() {
        // Request immediate update from the active controller
        Task { [weak self] in
            if self?.activeController?.isActive() == true {
                if let youtubeController = self?.activeController as? YouTubeMusicController {
                    await youtubeController.pollPlaybackState()
                } else {
                    await self?.activeController?.updatePlaybackInfo()
                }
            }
        }
    }
    
    
    func syncVolumeFromActiveApp() async {
        // Check if bundle identifier is valid and if the app is actually running
        guard let bundleID = bundleIdentifier, !bundleID.isEmpty,
              NSWorkspace.shared.runningApplications.contains(where: { $0.bundleIdentifier == bundleID }) else { return }
        
        var script: String?
        if bundleID == "com.apple.Music" {
            script = """
            tell application "Music"
                if it is running then
                    get sound volume
                else
                    return 50
                end if
            end tell
            """
        } else if bundleID == "com.spotify.client" {
            script = """
            tell application "Spotify"
                if it is running then
                    get sound volume
                else
                    return 50
                end if
            end tell
            """
        } else {
            // For unsupported apps, don't sync volume
            return
        }
        
        if let volumeScript = script,
           let result = try? await AppleScriptHelper.execute(volumeScript) {
            let volumeValue = result.int32Value
            let currentVolume = Double(volumeValue) / 100.0
            
            await MainActor.run {
                if abs(currentVolume - self.volume) > 0.01 {
                    self.volume = currentVolume
                }
            }
        }
    }
}
