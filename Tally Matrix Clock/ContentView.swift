//
//  ContentView.swift
//  Tally Matrix Clock
//
//  tvOS Tally Matrix Clock with 12/24hr toggle and pattern animations
//

import SwiftUI
import Combine
import WeatherKit
import CoreLocation
import MusicKit
import AVKit
import StoreKit

struct ContentView: View {
    @State private var settings = CloudSettings.shared
    @State private var playerManager = MusicPlaybackManager()
    @State private var currentTime = Date()
    @State private var showSettings = false
    // REM 11-24: per-TV switch (stays on this Apple TV, not synced) — "say time with center button long press".
    @AppStorage("sayTimeOnLongPress") private var sayTimeOnLongPress = false
    @State private var lastLongPress = Date.distantPast
    // REM 11-24: "Say Time Automatically" (his "quarter, half or hour"), per TV like the long-press switch.
    @AppStorage("sayTimeEvery") private var sayTimeEveryRaw = SayTimeEvery.off.rawValue
    @State private var lastAnnouncedMinute = -1   // minute of the day last spoken, so a minute speaks once
    // REM 11-24 — his "if the music is playing should be a toggle" and "whisper during sleep mode toggle". Per TV.
    @AppStorage("sayTimeWithMusic") private var sayTimeWithMusic = true
    @AppStorage("whisperDuringNight") private var whisperDuringNight = false

    private var whisperNow: Bool { whisperDuringNight && isNight }
    @State private var textTargets: [TextTarget] = []
    @State private var musicAuthorized = false
    @State private var nowPlayingTitle: String = ""
    @State private var sleepTimerEnd: Date? = nil
    @State private var currentSongTitle: String = ""
    @State private var currentArtistName: String = ""
    @State private var currentArtworkURL: URL? = nil
    @State private var currentArtwork: Artwork? = nil
    @State private var patterns: [Int: Set<Int>] = [:]
    @State private var colors: [Int: [Color]] = [:]
    @State private var lastPatternChange = Date()
    @State private var lastDigits: [Int] = [-1, -1, -1, -1, -1]

    @State private var weatherCondition: String = ""
    @State private var weatherTemp: String = ""
    @State private var weatherSymbol: String = ""
    @State private var lastWeatherFetch = Date.distantPast

    // Night Mode (NightMode.swift). REM 019: sun times are fetched at launch, then once a day.
    @State private var isNight = false
    @State private var sunFetchedThisLaunch = false
    @State private var lastSunAttempt = Date.distantPast

    // REM (roadmap 023, locked 11-23): OLED burn-in guard — the time/date/weather text and the
    // Leader badge drift a few points every few minutes so no pixel holds the same text all night.
    @State private var burnInOffset: CGSize = .zero
    @State private var lastBurnInShift = Date()
    static let burnInEvery: TimeInterval = 180
    static let burnInReach: CGFloat = 6

    @State private var locationManager = LocationManager()

    // REM 2026 DEC 05 (his word): build number on the clock face during testing only. False until
    // AppTransaction answers, so an App Store copy never flashes it.
    @State private var showBuildOnFace = false

    static var faceBuildNumber: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
    }
    static var faceBuildLabel: String { "b\(faceBuildNumber)" }

    /// True for Xcode runs and TestFlight (sandbox) builds; false for the App Store release.
    /// If the App Store can't be asked (offline), a Debug build still shows it; a Release build doesn't.
    static func isTestingBuild() async -> Bool {
        #if DEBUG
        return true
        #else
        guard let result = try? await AppTransaction.shared else { return false }
        let environment: AppStore.Environment
        switch result {
        case .verified(let t): environment = t.environment
        case .unverified(let t, _): environment = t.environment
        }
        return environment == .sandbox || environment == .xcode
        #endif
    }

    /// The look on screen right now: the night theme while Night Mode is on, else the day theme.
    /// REM 021: this only READS the two settings; Night Mode never writes the day theme.
    private var colorScheme: ColorSchemeOption {
        if isNight, let night = ColorSchemeOption(rawValue: settings.nightColorSchemeRaw) { return night }
        return ColorSchemeOption(rawValue: settings.colorSchemeRaw) ?? .randomRGB
    }

    /// REM 017: dims the clock face and glyph rain only — never the opening animation.
    private var nightDim: Double {
        isNight ? Double(min(max(settings.nightBrightness, 25), 100)) / 100.0 : 1.0
    }

    private var nightTrigger: NightTrigger {
        NightTrigger(rawValue: settings.nightTriggerRaw) ?? .schedule
    }

    private func evaluateNight() {
        let result = NightMode.evaluate(enabled: settings.nightModeEnabled, trigger: nightTrigger, now: currentTime,
                                        startMinutes: settings.nightStartMinutes, endMinutes: settings.nightEndMinutes,
                                        sun: SunTimes.load())
        if result.isNight != isNight {
            isNight = result.isNight
            withAnimation(.easeInOut(duration: 2.0)) { updatePatterns() }   // recolor at once, not at the next shuffle
        }
    }

    private var schemeColor: Color {
        switch colorScheme {
        case .phosphorGreen: return Color(red: 0.0, green: 1.0, blue: 0.0)
        case .phosphorAmber: return Color(red: 1.0, green: 0.75, blue: 0.0)
        case .phosphorBlue: return Color(red: 0.2, green: 0.4, blue: 1.0)
        case .cgaPhosphor: return Color(red: 0.33, green: 1.0, blue: 0.33)
        case .crimson: return Color(red: 0.6, green: 0.0, blue: 0.05)
        default: return .white
        }
    }

    private var musicStation: MusicStationOption {
        MusicStationOption(rawValue: settings.musicStationRaw) ?? .none
    }

    private var glowEnabled: Bool {
        [.phosphorGreen, .phosphorAmber, .phosphorBlue, .cgaPhosphor, .crimson].contains(colorScheme)
    }

    private var textColor: Color {
        colorScheme == .crimson ? schemeColor : .white
    }

    @Environment(\.scenePhase) private var scenePhase
    @FocusState private var isFocused: Bool

    
    var body: some View {
        // Roadmap 044: TimelineView updates the clock face once a second.
        TimelineView(.periodic(from: .now, by: 1.0)) { timeline in
        ZStack {
            Color.black.ignoresSafeArea()

            if settings.showGlyphRain {
                GlyphRainView(colorScheme: colorScheme, textTargets: textTargets, rainSize: GlyphRainSize(rawValue: settings.glyphRainSizeRaw) ?? .medium)
                    .ignoresSafeArea()
                    .opacity(nightDim)
            }

            VStack(spacing: 60) {
                Spacer()

                HStack(spacing: 0) {
                    TallyMatrix1x3(value: hoursTens, pattern: patterns[0] ?? [], colors: colors[0] ?? [], isPMIndicator: !settings.use24Hour, showPM: isPM, glow: glowEnabled)
                    Spacer().frame(width: 40)
                    TallyMatrix3x3(value: hoursOnes, pattern: patterns[1] ?? [], colors: colors[1] ?? [], glow: glowEnabled)
                    Spacer().frame(width: 120)
                    TallyMatrix3x3(value: minutesTens, pattern: patterns[2] ?? [], colors: colors[2] ?? [], glow: glowEnabled)
                    Spacer().frame(width: 40)
                    TallyMatrix3x3(value: minutesOnes, pattern: patterns[3] ?? [], colors: colors[3] ?? [], glow: glowEnabled)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Time")
                .accessibilityValue(tallyTime.spokenTime)
                .accessibilityIdentifier("tallyFace")
                
                Spacer()
                
                HStack(alignment: .top, spacing: 24) {

                    // Right-aligned text info
                    VStack(alignment: .trailing, spacing: 12) {
                        if settings.showBase10 {
                            Text(baseTimeString)
                                .font(.title2.monospaced().weight(.thin))
                                .foregroundColor(textColor)
                                .background(
                                    GeometryReader { geo in
                                        Color.clear.preference(key: TextTargetKey.self, value: [
                                            TextTarget(text: baseTimeString, frame: geo.frame(in: .global), fontSize: 60, isMonospaced: true)
                                        ])
                                    }
                                )
                        }

                        if settings.showDate {
                            Text(dateString)
                                .font(.title3)
                                .foregroundColor(textColor)
                                .background(
                                    GeometryReader { geo in
                                        Color.clear.preference(key: TextTargetKey.self, value: [
                                            TextTarget(text: dateString, frame: geo.frame(in: .global), fontSize: 40, isMonospaced: false)
                                        ])
                                    }
                                )
                        }

                        if settings.showWeather {
                            if !weatherTemp.isEmpty {
                                HStack(spacing: 12) {
                                    if !weatherSymbol.isEmpty {
                                        Image(systemName: weatherSymbol)
                                            .font(.headline)
                                            .foregroundColor(textColor)
                                    }
                                    Text(weatherTemp)
                                        .font(.title3.monospaced())
                                        .foregroundColor(textColor)
                                        .background(
                                            GeometryReader { geo in
                                                Color.clear.preference(key: TextTargetKey.self, value: [
                                                    TextTarget(text: weatherTemp, frame: geo.frame(in: .global), fontSize: 40, isMonospaced: true)
                                                ])
                                            }
                                        )
                                    Text(weatherCondition)
                                        .font(.headline)
                                        .foregroundColor(textColor)
                                        .background(
                                            GeometryReader { geo in
                                                Color.clear.preference(key: TextTargetKey.self, value: [
                                                    TextTarget(text: weatherCondition, frame: geo.frame(in: .global), fontSize: 36, isMonospaced: false)
                                                ])
                                            }
                                        )
                                }
                            } else {
                                HStack(spacing: 12) {
                                    Image(systemName: "cloud.slash")
                                        .font(.headline)
                                        .foregroundColor(textColor)
                                    Text("Weather Unavailable")
                                        .font(.headline)
                                        .foregroundColor(textColor)
                                }
                            }
                            // Roadmap 043: Apple Weather's own mark on the clock. The legal page address stays in Settings only.
                            WeatherAttributionLabel(showsLegalPageURL: false)
                        }

                        if settings.backgroundMusic && (isFollower ? settings.leaderIsPlaying : !nowPlayingTitle.isEmpty) {   // REM 12-04: follower line only while the leader plays
                            HStack(spacing: 8) {
                                Image(systemName: isFollower ? "airplayaudio" : "music.note")
                                    .font(.body)
                                    .foregroundColor(textColor)
                                Text(isFollower ? "\(MusicStationOption(rawValue: settings.musicStationRaw)?.rawValue ?? "Music") via AirPlay" : (playerManager.nowPlayingTitle.isEmpty ? nowPlayingTitle : playerManager.nowPlayingTitle))
                                    .font(.callout)
                                    .foregroundColor(textColor)
                                    .fixedSize(horizontal: false, vertical: true)
                                if let end = sleepTimerEnd, end > Date.now {
                                    HStack(spacing: 6) {
                                        Text("·")
                                        Text(timerInterval: Date.now...end, countsDown: true)
                                    }
                                    .font(.body.weight(.light))
                                    .foregroundColor(textColor.opacity(0.6))
                                }
                            }
                        }
                    }

                    // Album art + song info
                    if settings.backgroundMusic, let artwork = currentArtwork {
                        VStack(alignment: .leading, spacing: 6) {
                            // ArtworkImage is Apple's supported render path; artwork.url()
                            // returns a musickit:// URL AsyncImage can't load on the OS 27 beta.
                            ArtworkImage(artwork, width: 140, height: 140)
                                .cornerRadius(10)
                                .colorMultiply(colorScheme == .crimson ? Color(red: 0.6, green: 0.0, blue: 0.05) : .white)

                            if !currentSongTitle.isEmpty {
                                Text(currentSongTitle)
                                    .font(.headline)
                                    .foregroundColor(textColor)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: 300, alignment: .leading)
                            }

                            if !currentArtistName.isEmpty {
                                Text(currentArtistName)
                                    .font(.callout)
                                    .foregroundColor(textColor.opacity(0.7))
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: 300, alignment: .leading)
                            }
                        }
                    }
                }

                .offset(burnInOffset)   // 023

                Spacer().frame(height: 60)
            }
            .opacity(nightDim)

            // REM 2026 DEC 04 — his word: "can you add the leader follower badge back to the main clock
            // display?" (it was taken off on DEC 03, roadmap 046). Bottom right, as before, drifting with
            // the burn-in guard (023). Shown only when a leader is set: a TV running on its own shows none
            // (the old badge said "Follower" even then).
            // REM (his "yes fix the badge", DEC 04): hidden until iCloud confirms this TV's role.
            // REM 2026 DEC 05 — his word: "the build number during testing should be on the main clock face
            // and disappear for distribution". Shown on Xcode and TestFlight builds only (AppTransaction
            // environment), never in the App Store release. It sits beside the Leader/Follower badge and
            // drifts with it (023). The Settings line (v… b…) is unchanged.
            let showRole = settings.roleConfirmed && !settings.leaderDeviceName.isEmpty
            if showRole || showBuildOnFace {
                VStack {
                    Spacer()
                    HStack(spacing: 16) {
                        Spacer()
                        if showBuildOnFace {
                            Text(Self.faceBuildLabel)
                                .font(.body.monospaced().weight(.medium))
                                .foregroundColor(schemeColor.opacity(0.8))
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(schemeColor.opacity(0.1))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 8)
                                                .stroke(schemeColor.opacity(0.25), lineWidth: 1)
                                        )
                                )
                                .accessibilityLabel("Build \(Self.faceBuildNumber)")
                        }
                        if showRole {
                            Text(settings.isLeader ? "Leader" : "Follower")
                                .font(.body.monospaced().weight(.medium))
                                .foregroundColor(schemeColor.opacity(0.8))
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(schemeColor.opacity(0.1))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 8)
                                                .stroke(schemeColor.opacity(0.25), lineWidth: 1)
                                        )
                                )
                                .accessibilityLabel(settings.isLeader ? "Leader TV" : "Follower TV")
                        }
                    }
                    .padding(.trailing, 40)
                    .padding(.bottom, 30)
                    .offset(burnInOffset)   // 023
                }
                .opacity(nightDim)
            }

            }
        }

        .onPreferenceChange(TextTargetKey.self) { targets in
            textTargets = targets
        }
        .task { showBuildOnFace = await Self.isTestingBuild() }
        .focusable()
        .focused($isFocused)
        .onAppear {
            isFocused = true
            UIApplication.shared.isIdleTimerDisabled = true
            evaluateNight()
            updatePatterns()
            lastPatternChange = Date()
            fetchWeather()
            startBackgroundMusic()
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                runClockChores()
            }
        }
        .onTapGesture {
            // REM 11-24: the release of a long press must not also skip a song or open Settings.
            if Date().timeIntervalSince(lastLongPress) < 1.0 { return }
            if isFollower && settings.backgroundMusic {
                // Follower: assume leader is playing, send skip
                settings.skipRequested = true
            } else if settings.backgroundMusic && ApplicationMusicPlayer.shared.state.playbackStatus == .playing {
                Task { try? await ApplicationMusicPlayer.shared.skipToNextEntry() }
            } else {
                showSettings = true
            }
        }
        // REM (roadmap 024, locked 11-23): left/right steps through the color themes; up/down opens
        // Settings (before this, every direction opened Settings). Click = skip and Play/Pause = pause
        // are unchanged; the glyph switch stays in Settings. While Night Mode is showing, left/right
        // changes the NIGHT theme — the one on screen — and never the day theme (021).
        .onMoveCommand { direction in
            switch direction {
            case .left: stepTheme(by: -1)
            case .right: stepTheme(by: 1)
            default: showSettings = true
            }
        }
        // REM 11-24 — his report on build 82: "long press isnt talking". The tap handler above won the
        // press, so a plain onLongPressGesture never fired. simultaneousGesture lets both see it; the
        // lastLongPress guard in the tap handler stops the release from also skipping or opening Settings.
        // A hold is a deliberate ask, so it speaks even while music plays (that switch is for the automatic one).
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.6).onEnded { _ in
                guard sayTimeOnLongPress else { return }
                lastLongPress = Date()
                TimeSpeaker.shared.say(tallyTime, whisper: whisperNow)
            }
        )
        .onPlayPauseCommand {
            if isFollower {
                // Follower sends pause request to leader via CloudKit
                settings.pauseRequested = true
            } else {
                let player = ApplicationMusicPlayer.shared
                if player.state.playbackStatus == .playing {
                    player.pause()
                } else if playerManager.listenerStartedMusic {
                    Task { try? await player.play() }
                } else {
                    startBackgroundMusic(intentional: true)   // first press since launch starts the saved station
                }
            }
        }
        .onChange(of: settings.pauseRequested) { _, requested in
            // Leader handles pause requests from any device
            if requested && settings.isLeader {
                let player = ApplicationMusicPlayer.shared
                if player.state.playbackStatus == .playing {
                    player.pause()
                } else if playerManager.listenerStartedMusic {
                    Task { try? await player.play() }
                } else {
                    startBackgroundMusic(intentional: true)   // first press since launch starts the saved station
                }
                settings.pauseRequested = false
            }
        }
        .onChange(of: settings.skipRequested) { _, requested in
            // Leader handles skip requests from any device
            if requested && settings.isLeader {
                Task { try? await ApplicationMusicPlayer.shared.skipToNextEntry() }
                settings.skipRequested = false
            }
        }
        .onChange(of: settings.requestedStation) { _, station in
            // Leader handles station change requests from followers
            if !station.isEmpty && settings.isLeader {
                settings.requestedStation = ""
                // REM 2026 DEC 04: a follower's My Music pick arrives on this same channel (prefix
                // "mymusic:"); the leader plays it and AirPlay 2 carries it to the followers.
                if let pick = CloudSettings.decodeMyMusicRequest(station) {
                    settings.musicStationRaw = MusicStationOption.none.rawValue
                    Task { await playerManager.playLibraryItem(kind: pick.kind.rawValue, id: pick.id, title: pick.title) }
                } else {
                    settings.musicStationRaw = station
                    startBackgroundMusic(intentional: true)
                }
            }
        }
        .onChange(of: settings.requestedSettings) { _, json in
            // Leader handles any setting change requests from followers
            if !json.isEmpty && settings.isLeader {
                settings.applyRequestedSettings()
                // Restart music if station changed via generic request
                startBackgroundMusic()
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .background && !settings.playInBackground {
                stopBackgroundMusic()
            }
        }
        .onChange(of: settings.leaderDeviceName) { _, _ in
            // If we just became a follower, stop music
            if isFollower {
                stopBackgroundMusic()
            }
        }
        .onChange(of: settings.isLeader) { _, newValue in
            // If we just became the leader, delay music start to let MusicKit connect
            if newValue {
                DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) {
                    startBackgroundMusic()
                }
            }
        }
        .onChange(of: settings.cloudReady) { _, ready in
            // CloudKit responded — start music if we're the leader (or independent)
            if ready {
                DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) {
                    startBackgroundMusic()
                }
            }
        }
        // Night Mode settings changed (here or on another TV): re-decide now, and fetch sun times if needed.
        .onChange(of: [settings.nightModeEnabled ? 1 : 0, settings.nightStartMinutes, settings.nightEndMinutes,
                       settings.nightBrightness, settings.nightTriggerRaw.hashValue, settings.nightColorSchemeRaw.hashValue]) { _, _ in
            evaluateNight()
            if isNight { updatePatterns() }
            fetchWeather()
        }
        .onChange(of: settings.sleepTimerMinutes) { _, minutes in
            startSleepTimer(minutes: minutes)
        }
        .fullScreenCover(isPresented: $showSettings) {
            SettingsView(settings: settings, playerManager: playerManager)
                .presentationBackground(.background)
                .onDisappear {
                    currentTime = Date()
                    updatePatterns()
                    lastPatternChange = Date()
                    isFocused = true
                    startBackgroundMusic()
                }
        }
    }
    
    private func runClockChores() {
            currentTime = Date()
            evaluateNight()

            let t = tallyTime
            let minuteOfDay = t.hour24 * 60 + t.minute
            if minuteOfDay != lastAnnouncedMinute {
                // REM: the first tick after launch only records the minute, so opening the app at 9:45 is silent.
                let isFirstTick = lastAnnouncedMinute == -1
                lastAnnouncedMinute = minuteOfDay
                let musicPlaying = ApplicationMusicPlayer.shared.state.playbackStatus == .playing
                if !isFirstTick, (SayTimeEvery(rawValue: sayTimeEveryRaw) ?? .off).announces(minute: t.minute),
                   sayTimeWithMusic || !musicPlaying {
                    TimeSpeaker.shared.say(t, whisper: whisperNow)
                }
            }

            if Date().timeIntervalSince(lastBurnInShift) >= Self.burnInEvery {
                lastBurnInShift = Date()
                let r = Self.burnInReach
                withAnimation(.easeInOut(duration: 3.0)) {   // slow enough that nobody sees it move
                    burnInOffset = CGSize(width: .random(in: -r...r), height: .random(in: -r...r))
                }
            }

            // Check if any digit changed — if so, update patterns immediately
            // REM: the 12/24-hour setting rides along so switching it reshuffles at once —
            // otherwise a 24-hour pattern could keep the PM-dot square after switching.
            let currentDigits = [hoursTens, hoursOnes, minutesTens, minutesOnes, settings.use24Hour ? 1 : 0]
            let digitsChanged = currentDigits != lastDigits

            if digitsChanged {
                lastDigits = currentDigits
                withAnimation(.easeInOut(duration: 0.5)) {
                    updatePatterns()
                }
                lastPatternChange = Date()
            } else {
                // Still shuffle patterns on the interval for visual variety
                let elapsed = Date().timeIntervalSince(lastPatternChange)
                if elapsed >= settings.patternInterval {
                    withAnimation(.easeInOut(duration: 0.5)) {
                        updatePatterns()
                    }
                    lastPatternChange = Date()
                }
            }

            // Refresh weather periodically
            fetchWeather()

            // REM 12-04: the leader reports playing / not playing in its check-in (follower AirPlay label).
            if settings.isLeader {
                settings.musicPlayingHere = ApplicationMusicPlayer.shared.state.playbackStatus == .playing
            }

            // Follower mute enforcement — stop music if this device is a follower
            if isFollower && ApplicationMusicPlayer.shared.state.playbackStatus == .playing {
                stopBackgroundMusic()
            }


            // Check sleep timer countdown
            checkSleepTimer()

            // Update now playing metadata for album art display
            updateNowPlayingInfo()
        }

    // REM: digit math lives in TallyTime.swift so it can be tested (roadmap 014).
    var tallyTime: TallyTime { TallyTime(date: currentTime, use24Hour: settings.use24Hour) }
    var displayHour: Int { tallyTime.displayHour }
    var isPM: Bool { tallyTime.isPM }
    var hoursTens: Int { tallyTime.hoursTens }
    var hoursOnes: Int { tallyTime.hoursOnes }
    var minutesTens: Int { tallyTime.minutesTens }
    var minutesOnes: Int { tallyTime.minutesOnes }

    // Roadmap 041: Apple's date format styles, so the time and date follow the TV's language.
    // The 12/24-hour switch feeds the hour cycle.
    var baseTimeString: String {
        currentTime.formatted(Self.timeFormat(use24Hour: settings.use24Hour))
    }

    var dateString: String {
        currentTime.formatted(.dateTime.weekday(.wide).month(.wide).day().year())
    }

    static func timeFormat(use24Hour: Bool) -> Date.FormatStyle {
        var components = Locale.Components(locale: .autoupdatingCurrent)
        components.hourCycle = use24Hour ? .zeroToTwentyThree : .oneToTwelve
        return Date.FormatStyle(date: .omitted, time: .shortened, locale: Locale(components: components))
    }

    var isFollower: Bool {
        !settings.leaderDeviceName.isEmpty && !settings.isLeader
    }

    /// REM 2026 DEC 04 — his word: "wait until i press play or something intentional". Automatic calls
    /// (launch, iCloud ready, becoming leader, closing Settings) only keep music going that a person
    /// already started this session; `intentional` is for Play/Pause and a follower's station request.
    func startBackgroundMusic(intentional: Bool = false) {
        // Wait for CloudKit to confirm our role before touching the music player
        guard settings.cloudReady else { return }

        guard settings.backgroundMusic, musicStation != .none else {
            // Don't stop if already playing from My Music
            if playerManager.isPlaying { return }
            stopBackgroundMusic()
            return
        }

        // Followers don't play music — only the leader does
        guard !isFollower else {
            stopBackgroundMusic()
            return
        }

        guard intentional || playerManager.listenerStartedMusic else { return }

        Task {
            // Retry up to 3 times — MusicKit connection may not be ready ("ping did not pong")
            for attempt in 1...3 {
                await playerManager.play(station: musicStation)

                if playerManager.isPlaying {
                    await MainActor.run {
                        nowPlayingTitle = playerManager.nowPlayingTitle
                        musicAuthorized = playerManager.isAuthorized
                    }
                    return // Success — exit retry loop
                }

                if !playerManager.errorMessage.isEmpty {
                    if attempt < 3 {
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                    } else {
                        // Roadmap 046: raw error words stay off the clock face.
                        await MainActor.run { nowPlayingTitle = "" }
                    }
                } else {
                    // Roadmap 046: "No results found" stays off the clock face.
                    await MainActor.run { nowPlayingTitle = "" }
                    return
                }
            }
        }
    }

    /// The next or previous theme, wrapping at either end. Pure, so it can be tested.
    static func theme(after current: ColorSchemeOption, by step: Int) -> ColorSchemeOption {
        let all = ColorSchemeOption.allCases
        let i = all.firstIndex(of: current) ?? 0
        return all[((i + step) % all.count + all.count) % all.count]
    }

    func stepTheme(by step: Int) {
        let next = Self.theme(after: colorScheme, by: step).rawValue
        // REM 2026 DEC 04 — his Apr 04 ruling: every TV writes settings itself, followers too.
        if isNight {
            settings.nightColorSchemeRaw = next
        } else {
            settings.colorSchemeRaw = next
        }
        withAnimation(.easeInOut(duration: 0.5)) { updatePatterns() }
    }

    func startSleepTimer(minutes: Int) {
        if minutes == 0 {
            sleepTimerEnd = nil
            settings.sleepTimerMinutes = 0
            return
        }
        sleepTimerEnd = Date().addingTimeInterval(Double(minutes) * 60)
        settings.sleepTimerMinutes = minutes
    }

    func checkSleepTimer() {
        guard let end = sleepTimerEnd else {
            return
        }
        let remaining = end.timeIntervalSinceNow
        if remaining <= 0 {
            stopBackgroundMusic()
            sleepTimerEnd = nil
            settings.sleepTimerMinutes = 0
        }
    }

    func stopBackgroundMusic() {
        let player = ApplicationMusicPlayer.shared
        if player.state.playbackStatus == .playing || player.state.playbackStatus == .paused {
            player.stop()
        }
        nowPlayingTitle = ""
        currentSongTitle = ""
        currentArtistName = ""
        currentArtworkURL = nil
        currentArtwork = nil
    }

    func updateNowPlayingInfo() {
        let player = ApplicationMusicPlayer.shared
        guard player.state.playbackStatus == .playing else {
            if player.state.playbackStatus != .paused {
                currentSongTitle = ""
                currentArtistName = ""
                currentArtworkURL = nil
                currentArtwork = nil
            }
            return
        }
        if let entry = player.queue.currentEntry {
            let title = entry.title ?? ""
            let artist = entry.subtitle ?? ""
            if title != currentSongTitle || artist != currentArtistName {
                currentSongTitle = title
                currentArtistName = artist
                if let artwork = entry.artwork {
                    currentArtworkURL = artwork.url(width: 240, height: 240)
                    currentArtwork = artwork
                } else {
                    currentArtworkURL = nil
                    currentArtwork = nil
                }
            }
        }
    }

    // REM (roadmap 013, 2026 NOV 23): the ONE weather path — LocationManager + this
    // function, every 15 minutes. The unused CryoKit CryoWeatherManager (its own location
    // lookup and fetch) was removed; it is in git history. Night Mode's sunrise/sunset
    // (roadmap 018–020) come through here too — never a second fetch path.
    // REM (019): sun times are asked for only when Night Mode follows the sun: at launch and once a
    // day, riding along with the weather call when weather is on. A failed sun fetch waits 15 minutes.
    func fetchWeather() {
        let needsSun = settings.nightModeEnabled && nightTrigger == .sun
        let sunDue = needsSun
            && (!sunFetchedThisLaunch || !(SunTimes.load()?.isFrom(Date()) ?? false))
            && Date().timeIntervalSince(lastSunAttempt) > 900
        guard settings.showWeather || sunDue else { return }
        guard let location = locationManager.location else {
            // Roadmap 048: ask for location only when weather or sun-based Night Mode needs it.
            locationManager.requestAccessIfNeeded()
            return
        }
        // Skip throttle if we haven't successfully fetched yet
        let hasWeather = !weatherTemp.isEmpty
        // Only fetch every 15 minutes after first successful fetch
        // Never throttle if weather hasn't loaded yet — keep retrying
        let weatherDue = settings.showWeather && (!hasWeather || Date().timeIntervalSince(lastWeatherFetch) > 900)
        guard weatherDue || sunDue else { return }
        if weatherDue && hasWeather {
            lastWeatherFetch = Date()
        }
        if sunDue {
            lastSunAttempt = Date()
        }

        Task {
            do {
                var current: CurrentWeather? = nil
                var days: Forecast<DayWeather>? = nil
                if weatherDue && sunDue {
                    (current, days) = try await WeatherService.shared.weather(for: location, including: .current, .daily)
                } else if weatherDue {
                    current = try await WeatherService.shared.weather(for: location, including: .current)
                } else {
                    days = try await WeatherService.shared.weather(for: location, including: .daily)
                }

                await MainActor.run {
                    if let current {
                        weatherTemp = String(format: "%.0f°%@", current.temperature.converted(to: .fahrenheit).value, "F")
                        weatherCondition = current.condition.description
                        weatherSymbol = current.symbolName
                        lastWeatherFetch = Date()
                    }
                    if let days {
                        let now = Date()
                        if let today = days.first(where: { Calendar.current.isDate($0.date, inSameDayAs: now) }),
                           let rise = today.sun.sunrise, let set = today.sun.sunset {
                            SunTimes(sunriseMinutes: NightMode.minuteOfDay(rise), sunsetMinutes: NightMode.minuteOfDay(set),
                                     day: Calendar.current.startOfDay(for: now)).save()
                            sunFetchedThisLaunch = true
                            evaluateNight()
                        }
                        // No sun times today (polar day/night): keep the saved ones — fallback 020.
                    }
                }
            } catch {
                // Failed — weather retries next tick; sun waits 15 minutes and the saved times stand in (020).
            }
        }
    }
    
    func updatePatterns() {
        // REM: 12-hour mode keeps the bottom square for the PM dot (TallyTime.hoursTensSquares).
        patterns[0] = TallyTime.randomPattern(for: hoursTens, totalSquares: tallyTime.hoursTensSquares)
        patterns[1] = TallyTime.randomPattern(for: hoursOnes, totalSquares: 9)
        patterns[2] = TallyTime.randomPattern(for: minutesTens, totalSquares: 9)
        patterns[3] = TallyTime.randomPattern(for: minutesOnes, totalSquares: 9)

        // For singleColor, pick one color and share across all matrices
        let sharedColor: Color? = colorScheme == .singleColor
            ? [Color.red, .green, .blue].randomElement()!
            : nil

        colors[0] = generateColors(for: 0, count: 3, shared: sharedColor)
        colors[1] = generateColors(for: 1, count: 9, shared: sharedColor)
        colors[2] = generateColors(for: 2, count: 9, shared: sharedColor)
        colors[3] = generateColors(for: 3, count: 9, shared: sharedColor)
    }
    
    
    func generateColors(for matrixIndex: Int, count: Int, shared: Color? = nil) -> [Color] {
        let primaryColors: [Color] = [.red, .green, .blue]
        switch colorScheme {
        case .randomRGB:
            return (0..<count).map { _ in primaryColors.randomElement()! }
        case .matrixColors:
            let c = primaryColors.randomElement()!
            return Array(repeating: c, count: count)
        case .singleColor:
            return Array(repeating: shared ?? primaryColors.randomElement()!, count: count)
        case .phosphorGreen:
            return Array(repeating: Color(red: 0.0, green: 1.0, blue: 0.0), count: count)
        case .phosphorAmber:
            return Array(repeating: Color(red: 1.0, green: 0.75, blue: 0.0), count: count)
        case .phosphorBlue:
            return Array(repeating: Color(red: 0.2, green: 0.4, blue: 1.0), count: count)
        case .crimson:
            return Array(repeating: Color(red: 0.6, green: 0.0, blue: 0.05), count: count)
        case .cgaPhosphor:
            let cgaPalette: [Color] = [
                Color(red: 0.0, green: 0.0, blue: 0.67),   // Blue
                Color(red: 0.0, green: 0.67, blue: 0.0),   // Green
                Color(red: 0.0, green: 0.67, blue: 0.67),  // Cyan
                Color(red: 0.67, green: 0.0, blue: 0.0),   // Red
                Color(red: 0.67, green: 0.0, blue: 0.67),  // Magenta
                Color(red: 0.67, green: 0.33, blue: 0.0),  // Brown
                Color(red: 0.33, green: 0.33, blue: 1.0),  // Light Blue
                Color(red: 0.33, green: 1.0, blue: 0.33),  // Light Green
                Color(red: 0.33, green: 1.0, blue: 1.0),   // Light Cyan
                Color(red: 1.0, green: 0.33, blue: 0.33),  // Light Red
                Color(red: 1.0, green: 0.33, blue: 1.0),   // Light Magenta
                Color(red: 1.0, green: 1.0, blue: 0.33),   // Yellow
                Color(red: 1.0, green: 1.0, blue: 1.0),    // White
            ]
            return (0..<count).map { _ in cgaPalette.randomElement()! }
        }
    }
}

#Preview {
    ContentView()
}
