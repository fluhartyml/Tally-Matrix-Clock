//
//  SettingsView.swift
//  Tally Matrix Clock
//

import SwiftUI
import MusicKit
import AVKit
import WeatherKit

struct SettingsView: View {
    var settings: CloudSettings
    @Bindable var playerManager: MusicPlaybackManager
    @AppStorage("sayTimeOnLongPress") private var sayTimeOnLongPress = false
    @AppStorage("sayTimeEvery") private var sayTimeEveryRaw = SayTimeEvery.off.rawValue
    @AppStorage("sayTimeWithMusic") private var sayTimeWithMusic = true
    @AppStorage("whisperDuringNight") private var whisperDuringNight = false

    private var colorScheme: ColorSchemeOption {
        ColorSchemeOption(rawValue: settings.colorSchemeRaw) ?? .randomRGB
    }

    private var musicStation: MusicStationOption {
        MusicStationOption(rawValue: settings.musicStationRaw) ?? .none
    }

    private var isFollower: Bool {
        !settings.leaderDeviceName.isEmpty && !settings.isLeader
    }

    // REM 2026 DEC 04 — his Apr 04 ruling: "all tvs can alter settings and music choices".
    // Every TV writes the setting itself, leader or follower; CloudSettings syncs it to the others.
    // (The names say "follower" only because every row already calls them.)
    private func followerBinding(for keyPath: ReferenceWritableKeyPath<CloudSettings, Bool>, key: String) -> Binding<Bool> {
        Binding(get: { settings[keyPath: keyPath] }, set: { settings[keyPath: keyPath] = $0 })
    }

    private func followerDoubleBinding(for keyPath: ReferenceWritableKeyPath<CloudSettings, Double>, key: String) -> Binding<Double> {
        Binding(get: { settings[keyPath: keyPath] }, set: { settings[keyPath: keyPath] = $0 })
    }

    /// Writes a setting on this TV; CloudSettings syncs it to every other TV.
    private func set<T>(_ keyPath: ReferenceWritableKeyPath<CloudSettings, T>, key: String, _ value: T) {
        settings[keyPath: keyPath] = value
    }

    private var nightTrigger: NightTrigger {
        NightTrigger(rawValue: settings.nightTriggerRaw) ?? .schedule
    }

    /// One row of equal buttons; the chosen one is filled.
    private func choiceRow<V: Hashable>(_ values: [V], selected: V, label: @escaping (V) -> String,
                                        action: @escaping (V) -> Void) -> some View {
        HStack(spacing: 20) {
            ForEach(values, id: \.self) { v in
                Button { action(v) } label: {
                    SettingsFocusLabel(label(v))
                        .font(.callout)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 20)
                }
                .accessibilityAddTraits(selected == v ? .isSelected : [])
            }
        }
    }

    /// REM: any time of day (his 11-24 "doesnt allow you to put your own time in"). Left/Right on the
    /// remote steps the time; a click jumps forward a whole hour (his 11-24 "yes do the hour click").
    /// One focusable row, so Left/Right never move focus away. VoiceOver gets the 15-minute steps
    /// as an adjustable control.
    /// REM 2026 DEC 04 — his word: "fix the night mode section in acordance with AHIG". The row's
    /// name sits on the left and its value on the right, like every other Settings row (HIG: a list
    /// row shows its title and its current value), so the row says what it sets while focused.
    private func timeStepper(_ minutes: Int, name: String, action: @escaping (Int) -> Void) -> some View {
        Button { action(NightMode.stepped(minutes, by: 60 / NightMode.timeStep)) } label: {
            HStack {
                SettingsFocusLabel(name)
                    .font(.headline)
                Spacer()
                Image(systemName: "chevron.left")
                SettingsFocusLabel(NightMode.timeLabel(minutes, use24Hour: settings.use24Hour))
                    .lineLimit(1)
                    .monospacedDigit()
                Image(systemName: "chevron.right")
            }
            .font(.callout)
        }
        // REM 2026 NOV 24 — his word: "when i press right it was supposed to jump by hour and
        // predd left it was supposed to reverse in 15 minute intervals". Right = +1 hour,
        // Left = back 15 minutes (fine-tune). Click still jumps an hour.
        .onMoveCommand { direction in
            switch direction {
            case .left: action(NightMode.stepped(minutes, by: -1))
            case .right: action(NightMode.stepped(minutes, by: 60 / NightMode.timeStep))
            default: break
            }
        }
        .accessibilityLabel(name)
        .accessibilityValue(NightMode.timeLabel(minutes, use24Hour: settings.use24Hour))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: action(NightMode.stepped(minutes, by: 60 / NightMode.timeStep))
            case .decrement: action(NightMode.stepped(minutes, by: -1))
            @unknown default: break
            }
        }
    }

    /// Tells the user which rule is in charge, including a fallback (020).
    private var sunCaption: String {
        guard let sun = SunTimes.load(), sun.isUsable else {
            return "Sun times not available yet. Using the bedtime schedule until they arrive."
        }
        let times = "Sunset \(NightMode.timeLabel(sun.sunsetMinutes, use24Hour: settings.use24Hour)) · Sunrise \(NightMode.timeLabel(sun.sunriseMinutes, use24Hour: settings.use24Hour))"
        return sun.isFrom(Date()) ? times : "\(times) (last saved)"
    }

    // REM 2026 DEC 04 — his word: "fix the night mode section in acordance with AHIG". Before this,
    // everything under Night Mode sat in ONE VStack, so the Form made it ONE row: tvOS lit the whole
    // block white, no single control showed focus, and the Night Color list lost its checkmarks
    // (seen on the Office TV, build 105). Now every control is its own Form row, the same pattern
    // as Glyph Rain / Rain Size and Color Scheme, which work. Never wrap these rows in a VStack again.
    @ViewBuilder private var nightModeSection: some View {
        // Roadmap 034: plain Toggle row, its own label showing, no focusSection workaround.
        Toggle(isOn: followerBinding(for: \.nightModeEnabled, key: "nightModeEnabled")) { SettingsFocusLabel("Night Mode") }
            .font(.headline)

        if settings.nightModeEnabled {
            // Its own row: a title over Apple's segmented Picker, like Rain Size.
            VStack(alignment: .leading, spacing: 20) {
                SettingsFocusLabel("Turns On")
                    .font(.headline)
                // Roadmap 035: Apple's Picker, segmented so the choices stay side by side.
                Picker("Turns On", selection: Binding(
                    get: { nightTrigger },
                    set: { set(\.nightTriggerRaw, key: "nightTriggerRaw", $0.rawValue) }
                )) {
                    ForEach(NightTrigger.allCases, id: \.self) { trigger in
                        SettingsFocusLabel(trigger.rawValue).tag(trigger)
                    }
                }
                .pickerStyle(.segmented)
            }
            .focusSection()

            if nightTrigger == .schedule {
                timeStepper(settings.nightStartMinutes, name: "Starts") {
                    set(\.nightStartMinutes, key: "nightStartMinutes", $0)
                }
                timeStepper(settings.nightEndMinutes, name: "Ends") {
                    set(\.nightEndMinutes, key: "nightEndMinutes", $0)
                }
            } else {
                Text(sunCaption)
                    .font(.body)
                    .foregroundStyle(.secondary)
            }

            // Roadmap 036: Apple's Picker in a Form row draws the checkmark — top level, like Color Scheme.
            Picker("Night Color", selection: Binding(
                get: { ColorSchemeOption(rawValue: settings.nightColorSchemeRaw) ?? .crimson },
                set: { set(\.nightColorSchemeRaw, key: "nightColorSchemeRaw", $0.rawValue) }
            )) {
                ForEach(ColorSchemeOption.allCases, id: \.self) { opt in
                    HStack {
                        SettingsFocusLabel(opt.rawValue)
                        Spacer()
                        if (ColorSchemeOption(rawValue: settings.nightColorSchemeRaw) ?? .crimson) == opt {
                            SettingsFocusCheckmark()
                        }
                    }
                    .tag(opt)
                }
            }
            .pickerStyle(.inline)

            // Its own row: a title over Apple's segmented Picker, like Rain Size.
            VStack(alignment: .leading, spacing: 20) {
                SettingsFocusLabel("Night Brightness")
                    .font(.headline)
                // Roadmap 035: Apple's Picker, segmented so the choices stay side by side.
                Picker("Night Brightness", selection: Binding(
                    get: { settings.nightBrightness },
                    set: { set(\.nightBrightness, key: "nightBrightness", $0) }
                )) {
                    ForEach(NightMode.brightnessChoices, id: \.self) { value in
                        SettingsFocusLabel("\(value)%").tag(value)
                    }
                }
                .pickerStyle(.segmented)
            }
            .focusSection()
        }
    }

    private var isCrimson: Bool {
        colorScheme == .crimson
    }

    /// Roadmap 040: one accent via .tint. Crimson uses the theme color; otherwise Apple's accent.
    private var settingsAccent: Color {
        isCrimson ? Color(red: 0.6, green: 0.0, blue: 0.05) : Color.accentColor
    }

    var body: some View {
        NavigationStack {
            Form {
                        // Roadmap 034: plain Toggle row, its own label showing, no focusSection workaround.
                        Toggle(isOn: followerBinding(for: \.showBase10, key: "showBase10")) { SettingsFocusLabel("Show Base-10 Time") }
                            .font(.headline)
                
                        // Roadmap 034: plain Toggle row, its own label showing, no focusSection workaround.
                        Toggle(isOn: followerBinding(for: \.use24Hour, key: "use24Hour")) { SettingsFocusLabel("24-Hour Clock") }
                            .font(.headline)
                
                        // REM 11-24 — his wording: "say time with center button long press". Per TV, not synced.
                        // Roadmap 034: plain Toggle row, its own label showing, no focusSection workaround.
                        Toggle(isOn: $sayTimeOnLongPress) { SettingsFocusLabel("Say Time with Center Button Long Press") }
                            .font(.headline)
                
                        // REM 11-24 — his "announce on the quarter, half or hour". Per TV, not synced.
                        VStack(alignment: .leading, spacing: 15) {
                            SettingsFocusLabel("Say Time Automatically")
                                .font(.headline)
                            // Roadmap 035: Apple's Picker, segmented so the choices stay side by side.
                            Picker("Say Time Automatically", selection: Binding(
                                get: { SayTimeEvery(rawValue: sayTimeEveryRaw) ?? .off },
                                set: { sayTimeEveryRaw = $0.rawValue }
                            )) {
                                ForEach(SayTimeEvery.allCases, id: \.self) { choice in
                                    SettingsFocusLabel(choice.label).tag(choice)
                                }
                            }
                            .pickerStyle(.segmented)
                        }
                        .focusSection()

                        // REM 11-24 — his "if the music is playing should be a toggle". Off = the automatic
                        // announcement stays quiet while music plays. Per TV.
                        // Roadmap 034: plain Toggle row, its own label showing, no focusSection workaround.
                        Toggle(isOn: $sayTimeWithMusic) { SettingsFocusLabel("Say Time While Music Plays") }
                            .font(.headline)
                
                        // REM 11-24 — his "whisper during sleep mode toggle": quieter while Night Mode shows. Per TV.
                        // Roadmap 034: plain Toggle row, its own label showing, no focusSection workaround.
                        Toggle(isOn: $whisperDuringNight) { SettingsFocusLabel("Whisper During Night Mode") }
                            .font(.headline)
                
                        // Roadmap 034: plain Toggle row, its own label showing, no focusSection workaround.
                        Toggle(isOn: followerBinding(for: \.showDate, key: "showDate")) { SettingsFocusLabel("Show Date") }
                            .font(.headline)
                
                        // Roadmap 034: plain Toggle row, its own label showing, no focusSection workaround.
                        Toggle(isOn: followerBinding(for: \.showWeather, key: "showWeather")) { SettingsFocusLabel("Show Weather") }
                            .font(.headline)
                
                        if settings.showWeather {
                            WeatherAttributionLabel()
                                .padding(.vertical, 4)
                        }

                        // Roadmap 034: plain Toggle row, its own label showing, no focusSection workaround.
                        Toggle(isOn: followerBinding(for: \.showGlyphRain, key: "showGlyphRain")) { SettingsFocusLabel("Glyph Rain") }
                            .font(.headline)
                
                        if settings.showGlyphRain {
                            VStack(alignment: .leading, spacing: 20) {
                                SettingsFocusLabel("Rain Size")
                                    .font(.headline)

                                // Roadmap 035: Apple's Picker, segmented so the choices stay side by side.
                                Picker("Rain Size", selection: Binding(
                                    get: { GlyphRainSize(rawValue: settings.glyphRainSizeRaw) ?? .medium },
                                    set: { set(\.glyphRainSizeRaw, key: "glyphRainSizeRaw", $0.rawValue) }
                                )) {
                                    ForEach(GlyphRainSize.allCases, id: \.self) { size in
                                        SettingsFocusLabel(size.rawValue).tag(size)
                                    }
                                }
                                .pickerStyle(.segmented)
                            }
                        }


                        // Roadmap 034: plain Toggle row, its own label showing, no focusSection workaround.
                        Toggle(isOn: followerBinding(for: \.backgroundMusic, key: "backgroundMusic")) { SettingsFocusLabel("Background Music") }
                            .font(.headline)
                
                        // Roadmap 046: music trouble shows here in plain words, not on the clock face.
                        if !playerManager.errorMessage.isEmpty {
                            Text(playerManager.errorMessage)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }

                        if settings.backgroundMusic {
                            // Shuffle / Repeat
                            VStack(alignment: .leading, spacing: 20) {
                                SettingsFocusLabel("Playback")
                                    .font(.headline)

                                HStack(spacing: 20) {
                                    Button {
                                        playerManager.isShuffleEnabled.toggle()
                                    } label: {
                                        HStack {
                                            Image(systemName: "shuffle")
                                                .font(.body)
                                            SettingsFocusLabel("Shuffle")
                                                .font(.callout)
                                            if playerManager.isShuffleEnabled {
                                                Image(systemName: "checkmark")
                                            }
                                        }
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 20)
                                    }
                                    .accessibilityAddTraits(playerManager.isShuffleEnabled ? .isSelected : [])

                                    Button {
                                        playerManager.cycleRepeatMode()
                                    } label: {
                                        HStack {
                                            Image(systemName: playerManager.repeatMode == .one ? "repeat.1" : "repeat")
                                                .font(.body)
                                            SettingsFocusLabel(playerManager.repeatMode.displayName)
                                                .font(.callout)
                                        }
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 20)
                                    }
                                }
                            }

                            // Sleep / Session Timer
                            VStack(alignment: .leading, spacing: 20) {
                                SettingsFocusLabel("Timer")
                                    .font(.headline)

                                // Roadmap 035: Apple's Picker, segmented so the choices stay side by side.
                                Picker("Timer", selection: Binding(
                                    get: { SleepTimerOption(rawValue: settings.sleepTimerMinutes) ?? .off },
                                    set: { set(\.sleepTimerMinutes, key: "sleepTimerMinutes", $0.rawValue) }
                                )) {
                                    ForEach(SleepTimerOption.allCases, id: \.self) { option in
                                        SettingsFocusLabel(option.displayName).tag(option)
                                    }
                                }
                                .pickerStyle(.segmented)
                            }

                            // Roadmap 034: plain Toggle row, its own label showing, no focusSection workaround.
                            Toggle(isOn: followerBinding(for: \.playInBackground, key: "playInBackground")) { SettingsFocusLabel("Play in Background") }
                                .font(.headline)
                    
                            // Roadmap 036: Apple's Picker in a Form row draws the checkmark.
                            Picker("Music", selection: Binding<Bool?>(
                                get: { musicStation == .none ? true : nil },
                                set: { isOff in
                                    guard isOff == true else { return }
                                    if isFollower {
                                        settings.requestedStation = MusicStationOption.none.rawValue
                                    } else {
                                        settings.musicStationRaw = MusicStationOption.none.rawValue
                                    }
                                }
                            )) {
                                SettingsFocusLabel("Off").tag(Optional(true))
                            }
                            .pickerStyle(.inline)

                            // Station picker — app controls presentation
                            CryoStationPicker(
                                player: playerManager,
                                settings: settings
                            )
                            .font(.body.monospaced())
                        }


                        // Roadmap 036: Apple's Picker in a Form row draws the checkmark.
                        Picker("Color Scheme", selection: Binding(
                            get: { colorScheme },
                            set: { set(\.colorSchemeRaw, key: "colorSchemeRaw", $0.rawValue) }
                        )) {
                            ForEach(ColorSchemeOption.allCases, id: \.self) { opt in
                                HStack {
                                    SettingsFocusLabel(opt.rawValue)
                                    Spacer()
                                    if colorScheme == opt {
                                        SettingsFocusCheckmark()
                                    }
                                }
                                .tag(opt)
                            }
                        }
                        .pickerStyle(.inline)


                        // REM 022: Night Mode sits right after Color Scheme.
                        nightModeSection


                        VStack(alignment: .leading, spacing: 20) {
                            SettingsFocusLabel("Pattern Change Interval")
                                .font(.headline)

                            // Roadmap 035: Apple's Picker, segmented so the choices stay side by side.
                            Picker("Pattern Change Interval", selection: followerDoubleBinding(for: \.patternInterval, key: "patternInterval")) {
                                SettingsFocusLabel("5s").tag(5.0)
                                SettingsFocusLabel("15s").tag(15.0)
                                SettingsFocusLabel("30s").tag(30.0)
                                SettingsFocusLabel("60s").tag(60.0)
                            }
                            .pickerStyle(.segmented)
                        }


                        // REM 2026 DEC 04 — Office TV b109: this whole section was ONE VStack = ONE Form row,
                        // so it lit up white as a block, the heading and captions vanished, and the AirPlay
                        // button could not be selected on its own (same bug as Night Mode, fixed in 107).
                        // Each control is its own row now. His word: "i am supposed to be able to choose
                        // airplay speakers and or gropus here" — the AirPlay row opens Apple's own picker.
                        // His Apr 04 ruling: the leader only provides the AirPlay 2 audio.
                        // HIG: a titled group of rows is a Section with a header — the heading is never a row.
                        Section {
                            Button {
                                if settings.isLeader {
                                    settings.resignLeader()
                                } else {
                                    settings.setAsLeader()
                                }
                            } label: {
                                HStack {
                                    SettingsFocusLabel("Set as Leader")
                                        .font(.headline)
                                    Spacer()
                                    Text(settings.isLeader ? "On" : "Off")
                                        .font(.callout)
                                        .foregroundStyle(settings.isLeader ? Color.accentColor : .secondary)
                                }
                            }
                            .accessibilityValue(settings.isLeader ? "On" : "Off")

                            if settings.isLeader {
                                HStack(spacing: 30) {
                                    VStack(alignment: .leading, spacing: 8) {
                                        Text("AirPlay Speakers")
                                            .font(.headline)
                                            .foregroundStyle(.primary)
                                        Text("Choose speakers or TVs to play this TV's music. Pick more than one to play them together.")
                                            .font(.body)
                                            .foregroundStyle(.secondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    Spacer()
                                    // Apple's AirPlay picker (AVRoutePickerView) — the system list of speakers and TVs.
                                    AirPlayPickerView()
                                        .frame(width: 100, height: 100)
                                        .accessibilityLabel("AirPlay Speakers")
                                }
                                .focusSection()
                            }
                        } header: {
                            Text("Multi-TV Sync")
                        } footer: {
                            // REM (his "yes make the footer change", 2026 DEC 04): the explanation is a
                            // Section footer, per HIG — gray text under the group that focus never lands on.
                            // It used to be a plain Text row, which tvOS drew as its own gray bar.
                            // Wording he approved: the leader plays AirPlay 2 audio; any TV controls it.
                            Text(Self.multiTVSyncFooter(isLeader: settings.isLeader, leaderName: settings.leaderDeviceName))
                        }

                        Text(Self.buildLabel)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollClipDisabled()
            .contentMargins(.horizontal, 40, for: .scrollContent)
            .padding(.horizontal, 80)
            .padding(.bottom, 30)
            .navigationTitle("Settings")
        }
        .preferredColorScheme(.dark)
        .tint(settingsAccent)
    }
    /// Footer under Multi-TV Sync. First line says where this TV stands; the approved
    /// sentence says who plays the audio and that any Apple TV can control it.
    static func multiTVSyncFooter(isLeader: Bool, leaderName: String) -> String {
        let howItWorks = "The leader plays music over AirPlay 2 to the speakers you choose. Any of your Apple TVs can change the station, pause, or skip."
        if isLeader { return howItWorks }
        if leaderName.isEmpty { return "No leader set — each TV plays on its own." }
        return "Following: \(leaderName). " + howItWorks
    }

    private static var buildLabel: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
        return "v\(version) b\(build)"
    }


}

struct AirPlayPickerView: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.prioritizesVideoDevices = false   // speakers first: this picker is for the music
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

struct IntervalButton: View {
    let interval: Double
    @Binding var currentInterval: Double
    var tint: Color = .blue

    var body: some View {
        Button {
            currentInterval = interval
        } label: {
            SettingsFocusLabel("\(Int(interval))s")
                .font(.callout)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 20)
        }
        .accessibilityLabel("\(Int(interval)) seconds")
        .accessibilityAddTraits(currentInterval == interval ? .isSelected : [])
    }
}

struct WeatherAttributionLabel: View {
    var showsLegalPageURL: Bool = true
    @State private var attribution: WeatherAttribution?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let attribution {
                AsyncImage(url: attribution.combinedMarkDarkURL) { image in
                    image
                        .resizable()
                        .scaledToFit()
                        .frame(height: 30)
                } placeholder: {
                    Text(" Weather")
                        .font(.body)
                        .foregroundStyle(.secondary)
                }
                if showsLegalPageURL {
                    Text(attribution.legalPageURL.absoluteString)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text(" Weather")
                    .font(.body)
                    .foregroundStyle(.secondary)
            }
        }
        .task {
            do {
                attribution = try await WeatherService.shared.attribution
            } catch {}
        }
    }
}

struct SettingsFocusCheckmark: View {
    @Environment(\.isFocused) private var isFocused

    var body: some View {
        Image(systemName: "checkmark")
            .foregroundStyle(isFocused ? Color.secondary : Color.primary)
    }
}

/// The focused Settings row turns white, and a white name disappears on it.
/// While that element is focused, its name uses the same grey as On.
struct SettingsFocusLabel: View {
    let title: String
    @Environment(\.isFocused) private var isFocused

    init(_ title: String) {
        self.title = title
    }

    var body: some View {
        Text(title)
            .foregroundStyle(isFocused ? Color.secondary : Color.primary)
    }
}
