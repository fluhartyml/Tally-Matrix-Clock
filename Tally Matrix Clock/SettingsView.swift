//
//  SettingsView.swift
//  Tally Matrix Clock
//

import SwiftUI
import MusicKit
import AVKit
import WeatherKit

struct SettingsView: View {
    @ObservedObject var settings: CloudSettings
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

    /// Creates a binding that routes through requestSettingChange for followers
    private func followerBinding(for keyPath: ReferenceWritableKeyPath<CloudSettings, Bool>, key: String) -> Binding<Bool> {
        Binding(
            get: { settings[keyPath: keyPath] },
            set: { newValue in
                if isFollower {
                    settings.requestSettingChange(key: key, value: newValue)
                } else {
                    settings[keyPath: keyPath] = newValue
                }
            }
        )
    }

    private func followerDoubleBinding(for keyPath: ReferenceWritableKeyPath<CloudSettings, Double>, key: String) -> Binding<Double> {
        Binding(
            get: { settings[keyPath: keyPath] },
            set: { newValue in
                if isFollower {
                    settings.requestSettingChange(key: key, value: newValue)
                } else {
                    settings[keyPath: keyPath] = newValue
                }
            }
        )
    }

    /// Writes a setting directly, or asks the leader for it when this TV follows (022).
    private func set<T>(_ keyPath: ReferenceWritableKeyPath<CloudSettings, T>, key: String, _ value: T) {
        if isFollower {
            settings.requestSettingChange(key: key, value: value)
        } else {
            settings[keyPath: keyPath] = value
        }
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
                    Text(label(v))
                        .font(.system(size: 32))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 20)
                        .background(selected == v ? accentTint : Color.gray.opacity(0.3))
                        .cornerRadius(8)
                }
                .accessibilityAddTraits(selected == v ? .isSelected : [])
            }
        }
    }

    /// REM: any time of day (his 11-24 "doesnt allow you to put your own time in"). Left/Right on the
    /// remote steps 15 minutes; a click jumps forward a whole hour (his 11-24 "yes do the hour click").
    /// One focusable row, so Left/Right never move focus away. VoiceOver gets the 15-minute steps
    /// as an adjustable control.
    private func timeStepper(_ minutes: Int, name: String, action: @escaping (Int) -> Void) -> some View {
        Button { action(NightMode.stepped(minutes, by: 60 / NightMode.timeStep)) } label: {
            HStack {
                Image(systemName: "chevron.left")
                Spacer()
                Text(NightMode.timeLabel(minutes, use24Hour: settings.use24Hour))
                    .lineLimit(1)
                Spacer()
                Image(systemName: "chevron.right")
            }
            .font(.system(size: 32))
            .padding(.vertical, 20)
            .padding(.horizontal, 24)
            .background(Color.gray.opacity(0.3))
            .cornerRadius(8)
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

    @ViewBuilder private var nightModeSection: some View {
        // Roadmap 034: plain Toggle row, its own label showing, no focusSection workaround.
        Toggle("Night Mode", isOn: followerBinding(for: \.nightModeEnabled, key: "nightModeEnabled"))
            .font(.system(size: 36))
            .foregroundStyle(.white)

        if settings.nightModeEnabled {
            VStack(alignment: .leading, spacing: 20) {
                Text("Turns On")
                    .font(.system(size: 36))
                    .foregroundColor(tint)
                // Roadmap 035: Apple's Picker, segmented so the choices stay side by side.
                Picker("Turns On", selection: Binding(
                    get: { nightTrigger },
                    set: { set(\.nightTriggerRaw, key: "nightTriggerRaw", $0.rawValue) }
                )) {
                    ForEach(NightTrigger.allCases, id: \.self) { trigger in
                        Text(trigger.rawValue).tag(trigger)
                    }
                }
                .pickerStyle(.segmented)

                if nightTrigger == .schedule {
                    Text("Starts")
                        .font(.system(size: 36))
                        .foregroundColor(tint)
                    timeStepper(settings.nightStartMinutes, name: "Starts") {
                        set(\.nightStartMinutes, key: "nightStartMinutes", $0)
                    }
                    Text("Ends")
                        .font(.system(size: 36))
                        .foregroundColor(tint)
                    timeStepper(settings.nightEndMinutes, name: "Ends") {
                        set(\.nightEndMinutes, key: "nightEndMinutes", $0)
                    }
                } else {
                    Text(sunCaption)
                        .font(.system(size: 29))
                        .foregroundColor(tint.opacity(0.6))
                }

                // Roadmap 036: Apple's Picker in a Form row draws the checkmark.
                Picker("Night Color", selection: Binding(
                    get: { ColorSchemeOption(rawValue: settings.nightColorSchemeRaw) ?? .crimson },
                    set: { set(\.nightColorSchemeRaw, key: "nightColorSchemeRaw", $0.rawValue) }
                )) {
                    ForEach(ColorSchemeOption.allCases, id: \.self) { opt in
                        Text(opt.rawValue).tag(opt)
                    }
                }
                .pickerStyle(.inline)

                Text("Night Brightness")
                    .font(.system(size: 36))
                    .foregroundColor(tint)
                // Roadmap 035: Apple's Picker, segmented so the choices stay side by side.
                Picker("Night Brightness", selection: Binding(
                    get: { settings.nightBrightness },
                    set: { set(\.nightBrightness, key: "nightBrightness", $0) }
                )) {
                    ForEach(NightMode.brightnessChoices, id: \.self) { value in
                        Text("\(value)%").tag(value)
                    }
                }
                .pickerStyle(.segmented)
            }
        }
    }

    private var isCrimson: Bool {
        colorScheme == .crimson
    }

    private var tint: Color {
        isCrimson ? Color(red: 0.6, green: 0.0, blue: 0.05) : .white
    }

    private var accentTint: Color {
        isCrimson ? Color(red: 0.6, green: 0.0, blue: 0.05) : .blue
    }

    private var subtleTint: Color {
        isCrimson ? Color(red: 0.6, green: 0.0, blue: 0.05).opacity(0.3) : Color.white.opacity(0.3)
    }

    var body: some View {
        NavigationStack {
            Form {
                        // Roadmap 034: plain Toggle row, its own label showing, no focusSection workaround.
                        Toggle("Show Base-10 Time", isOn: followerBinding(for: \.showBase10, key: "showBase10"))
                            .font(.system(size: 36))
                            .foregroundStyle(.white)

                        // Roadmap 034: plain Toggle row, its own label showing, no focusSection workaround.
                        Toggle("24-Hour Clock", isOn: followerBinding(for: \.use24Hour, key: "use24Hour"))
                            .font(.system(size: 36))
                            .foregroundStyle(.white)

                        // REM 11-24 — his wording: "say time with center button long press". Per TV, not synced.
                        // Roadmap 034: plain Toggle row, its own label showing, no focusSection workaround.
                        Toggle("Say Time with Center Button Long Press", isOn: $sayTimeOnLongPress)
                            .font(.system(size: 36))
                            .foregroundStyle(.white)

                        // REM 11-24 — his "announce on the quarter, half or hour". Per TV, not synced.
                        VStack(alignment: .leading, spacing: 15) {
                            Text("Say Time Automatically")
                                .font(.system(size: 36))
                                .foregroundColor(tint)
                            // Roadmap 035: Apple's Picker, segmented so the choices stay side by side.
                            Picker("Say Time Automatically", selection: Binding(
                                get: { SayTimeEvery(rawValue: sayTimeEveryRaw) ?? .off },
                                set: { sayTimeEveryRaw = $0.rawValue }
                            )) {
                                ForEach(SayTimeEvery.allCases, id: \.self) { choice in
                                    Text(choice.label).tag(choice)
                                }
                            }
                            .pickerStyle(.segmented)
                        }
                        .focusSection()

                        // REM 11-24 — his "if the music is playing should be a toggle". Off = the automatic
                        // announcement stays quiet while music plays. Per TV.
                        // Roadmap 034: plain Toggle row, its own label showing, no focusSection workaround.
                        Toggle("Say Time While Music Plays", isOn: $sayTimeWithMusic)
                            .font(.system(size: 36))
                            .foregroundStyle(.white)

                        // REM 11-24 — his "whisper during sleep mode toggle": quieter while Night Mode shows. Per TV.
                        // Roadmap 034: plain Toggle row, its own label showing, no focusSection workaround.
                        Toggle("Whisper During Night Mode", isOn: $whisperDuringNight)
                            .font(.system(size: 36))
                            .foregroundStyle(.white)

                        // Roadmap 034: plain Toggle row, its own label showing, no focusSection workaround.
                        Toggle("Show Date", isOn: followerBinding(for: \.showDate, key: "showDate"))
                            .font(.system(size: 36))
                            .foregroundStyle(.white)

                        // Roadmap 034: plain Toggle row, its own label showing, no focusSection workaround.
                        Toggle("Show Weather", isOn: followerBinding(for: \.showWeather, key: "showWeather"))
                            .font(.system(size: 36))
                            .foregroundStyle(.white)

                        if settings.showWeather {
                            WeatherAttributionLabel(tint: tint)
                                .padding(.vertical, 4)
                        }

                        // Roadmap 034: plain Toggle row, its own label showing, no focusSection workaround.
                        Toggle("Glyph Rain", isOn: followerBinding(for: \.showGlyphRain, key: "showGlyphRain"))
                            .font(.system(size: 36))
                            .foregroundStyle(.white)

                        if settings.showGlyphRain {
                            VStack(alignment: .leading, spacing: 20) {
                                Text("Rain Size")
                                    .font(.system(size: 36))
                                    .foregroundColor(tint)

                                // Roadmap 035: Apple's Picker, segmented so the choices stay side by side.
                                Picker("Rain Size", selection: Binding(
                                    get: { GlyphRainSize(rawValue: settings.glyphRainSizeRaw) ?? .medium },
                                    set: { set(\.glyphRainSizeRaw, key: "glyphRainSizeRaw", $0.rawValue) }
                                )) {
                                    ForEach(GlyphRainSize.allCases, id: \.self) { size in
                                        Text(size.rawValue).tag(size)
                                    }
                                }
                                .pickerStyle(.segmented)
                            }
                        }

                        Divider().background(subtleTint)

                        // Roadmap 034: plain Toggle row, its own label showing, no focusSection workaround.
                        Toggle("Background Music", isOn: followerBinding(for: \.backgroundMusic, key: "backgroundMusic"))
                            .font(.system(size: 36))
                            .foregroundStyle(.white)

                        if settings.backgroundMusic {
                            // Shuffle / Repeat
                            VStack(alignment: .leading, spacing: 20) {
                                Text("Playback")
                                    .font(.system(size: 36))
                                    .foregroundColor(tint)

                                HStack(spacing: 20) {
                                    Button {
                                        playerManager.isShuffleEnabled.toggle()
                                    } label: {
                                        HStack {
                                            Image(systemName: "shuffle")
                                                .font(.system(size: 29))
                                            Text("Shuffle")
                                                .font(.system(size: 30))
                                        }
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 20)
                                        .background(playerManager.isShuffleEnabled ? accentTint : Color.gray.opacity(0.3))
                                        .cornerRadius(8)
                                    }
                                    .accessibilityAddTraits(playerManager.isShuffleEnabled ? .isSelected : [])

                                    Button {
                                        playerManager.cycleRepeatMode()
                                    } label: {
                                        HStack {
                                            Image(systemName: playerManager.repeatMode == .one ? "repeat.1" : "repeat")
                                                .font(.system(size: 29))
                                            Text(playerManager.repeatMode.displayName)
                                                .font(.system(size: 30))
                                        }
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 20)
                                        .background(playerManager.repeatMode != .none ? accentTint : Color.gray.opacity(0.3))
                                        .cornerRadius(8)
                                    }
                                }
                            }

                            // Sleep / Session Timer
                            VStack(alignment: .leading, spacing: 20) {
                                Text("Timer")
                                    .font(.system(size: 36))
                                    .foregroundColor(tint)

                                // Roadmap 035: Apple's Picker, segmented so the choices stay side by side.
                                Picker("Timer", selection: Binding(
                                    get: { SleepTimerOption(rawValue: settings.sleepTimerMinutes) ?? .off },
                                    set: { set(\.sleepTimerMinutes, key: "sleepTimerMinutes", $0.rawValue) }
                                )) {
                                    ForEach(SleepTimerOption.allCases, id: \.self) { option in
                                        Text(option.displayName).tag(option)
                                    }
                                }
                                .pickerStyle(.segmented)
                            }

                            // Roadmap 034: plain Toggle row, its own label showing, no focusSection workaround.
                            Toggle("Play in Background", isOn: followerBinding(for: \.playInBackground, key: "playInBackground"))
                                .font(.system(size: 36))
                                .foregroundStyle(.white)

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
                                Text("Off").tag(Optional(true))
                            }
                            .pickerStyle(.inline)

                            // Station picker — app controls presentation
                            CryoStationPicker(
                                player: playerManager,
                                settings: settings
                            )
                            .font(.system(size: 29, design: .monospaced))
                            .foregroundColor(.white)
                        }

                        Divider().background(subtleTint)

                        VStack(alignment: .leading, spacing: 20) {
                            // Roadmap 036: Apple's Picker in a Form row draws the checkmark.
                            Picker("Color Scheme", selection: Binding(
                                get: { colorScheme },
                                set: { set(\.colorSchemeRaw, key: "colorSchemeRaw", $0.rawValue) }
                            )) {
                                ForEach(ColorSchemeOption.allCases, id: \.self) { opt in
                                    Text(opt.rawValue).tag(opt)
                                }
                            }
                            .pickerStyle(.inline)
                        }

                        Divider().background(subtleTint)

                        // REM 022: Night Mode sits right after Color Scheme.
                        nightModeSection

                        Divider().background(subtleTint)

                        VStack(alignment: .leading, spacing: 20) {
                            Text("Pattern Change Interval")
                                .font(.system(size: 36))
                                .foregroundColor(tint)

                            // Roadmap 035: Apple's Picker, segmented so the choices stay side by side.
                            Picker("Pattern Change Interval", selection: followerDoubleBinding(for: \.patternInterval, key: "patternInterval")) {
                                Text("5s").tag(5.0)
                                Text("15s").tag(15.0)
                                Text("30s").tag(30.0)
                                Text("60s").tag(60.0)
                            }
                            .pickerStyle(.segmented)
                        }

                        Divider().background(subtleTint)

                        VStack(alignment: .leading, spacing: 20) {
                            Text("Multi-TV Sync")
                                .font(.system(size: 36))
                                .foregroundColor(tint)

                            Button {
                                if settings.isLeader {
                                    settings.resignLeader()
                                } else {
                                    settings.setAsLeader()
                                }
                            } label: {
                                HStack {
                                    Text("Set as Leader")
                                        .font(.system(size: 36))
                                    Spacer()
                                    Text(settings.isLeader ? "On" : "Off")
                                        .font(.system(size: 30))
                                        .foregroundColor(settings.isLeader ? (isCrimson ? tint : .green) : .gray)
                                }
                                .padding(.vertical, 8)
                            }

                            Text(settings.isLeader ? "This TV controls settings for all TVs" : settings.leaderDeviceName.isEmpty ? "No leader set — all TVs independent" : "Following: \(settings.leaderDeviceName)")
                                .font(.system(size: 29))
                                .foregroundColor(tint.opacity(0.6))

                            if settings.isLeader {
                                Divider().background(subtleTint)

                                Text("AirPlay Speakers")
                                    .font(.system(size: 36))
                                    .foregroundColor(tint)

                                Text("Select other TVs to stream audio from this leader")
                                    .font(.system(size: 29))
                                    .foregroundColor(tint.opacity(0.6))

                                AirPlayPickerView()
                                    .frame(width: 80, height: 80)
                            }
                        }
            }
            .padding(.horizontal, 80)
            .padding(.bottom, 30)
            .navigationTitle("Settings")
            .background(Color.black.ignoresSafeArea())
        }
        .preferredColorScheme(.dark)
        .background(Color.black.ignoresSafeArea())
    }
}

struct AirPlayPickerView: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.activeTintColor = .systemBlue
        picker.tintColor = .white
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
            Text("\(Int(interval))s")
                .font(.system(size: 32))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 20)
                .background(currentInterval == interval ? tint : Color.gray.opacity(0.3))
                .cornerRadius(8)
        }
        .accessibilityLabel("\(Int(interval)) seconds")
        .accessibilityAddTraits(currentInterval == interval ? .isSelected : [])
    }
}

struct WeatherAttributionLabel: View {
    let tint: Color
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
                        .font(.system(size: 29))
                        .foregroundColor(tint.opacity(0.6))
                }
                Text(attribution.legalPageURL.absoluteString)
                    .font(.system(size: 22))
                    .foregroundColor(tint.opacity(0.4))
            } else {
                Text(" Weather")
                    .font(.system(size: 29))
                    .foregroundColor(tint.opacity(0.6))
            }
        }
        .task {
            do {
                attribution = try await WeatherService.shared.attribution
            } catch {}
        }
    }
}
