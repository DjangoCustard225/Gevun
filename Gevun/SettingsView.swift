import SwiftUI
import GevunCore

struct SettingsView: View {
    @Environment(\.appTheme) private var theme
    @Environment(AppStore.self) private var store
    @AppStorage(PreferenceKey.scrobbleEnabled) private var scrobble = true
    @AppStorage(PreferenceKey.appearance) private var appearance = AppearanceMode.dark
    @AppStorage(PreferenceKey.enrichArtistPage) private var enrichArtistPage = true
    @AppStorage(PreferenceKey.streamQualityWiFi) private var wifiQuality = PlaybackSettings.defaultQuality
    @AppStorage(PreferenceKey.streamQualityCellular) private var cellularQuality = PlaybackSettings.defaultQuality
    @State private var editing: Instance?
    @State private var deleting: Instance?
    @State private var testing = false

    var body: some View {
        List {
            Section("Servers") {
                ForEach(store.instances) { instance in
                    HStack(spacing: 8) {
                        Button {
                            if instance.id != store.activeID { store.activate(instance.id) }
                        } label: {
                            HStack(spacing: 8) {
                                Image(
                                    systemName: instance.id == store.activeID ? "checkmark.circle.fill" : "server.rack"
                                )
                                .foregroundStyle(instance.id == store.activeID ? theme.accent : theme.secondary)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(instance.name).font(.headline).foregroundStyle(.primary)
                                    Text(instance.url.host ?? "").font(.caption).foregroundStyle(theme.secondary)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }.buttonStyle(.plain).accessibilityHint(
                            instance.id == store.activeID ? "Active server" : "Switch to this server")
                        Menu {
                            Button("Edit", systemImage: "pencil") { editing = instance }
                            if instance.id == store.activeID {
                                Button("Test connection", systemImage: "network") { testConnection() }.disabled(testing)
                            }
                            Button("Remove", systemImage: "trash", role: .destructive) { deleting = instance }
                        } label: {
                            if testing && instance.id == store.activeID {
                                ProgressView().frame(width: 40, height: 44)
                            } else {
                                Image(systemName: "ellipsis").frame(width: 40, height: 44)
                            }
                        }.accessibilityLabel("Manage \(instance.name)")
                    }.padding(.vertical, 2)
                }
                Button("Add server", systemImage: "plus") { store.showConnection = true }
            }.listRowBackground(theme.surface)

            Section {
                qualityPicker("Wi-Fi", symbol: "wifi", selection: $wifiQuality)
                qualityPicker("Mobile data", symbol: "antenna.radiowaves.left.and.right", selection: $cellularQuality)
            } header: {
                Text("Streaming quality")
            } footer: {
                Text("Lower qualities are converted by your server. Downloads always play from the device.")
            }
            .listRowBackground(theme.surface)

            Section("Playback") {
                NavigationLink {
                    CrossfadeSettings()
                } label: {
                    Label("Crossfade", systemImage: "play.circle")
                }
                ReplayGainPicker()
            }.listRowBackground(theme.surface)

            Section("Appearance") {
                Picker(selection: $appearance) {
                    ForEach(AppearanceMode.allCases) { Text($0.title).tag($0) }
                } label: {
                    Label("Theme", systemImage: "circle.lefthalf.filled")
                }
                .pickerStyle(.menu)
                Toggle("Enrich Artist Page", systemImage: "sparkles", isOn: $enrichArtistPage).tint(theme.switchTint)
                    .onChange(of: enrichArtistPage) { store.player.refreshMotionArtwork() }
            }
            .listRowBackground(theme.surface)

            Section {
                NavigationLink {
                    LibrarySectionsView()
                } label: {
                    Label("Library", systemImage: "music.note.square.stack")
                }
                NavigationLink {
                    DownloadsSettingsView()
                } label: {
                    Label("Downloads", systemImage: "arrow.down.circle")
                }
                NavigationLink {
                    QueueSyncView()
                } label: {
                    Label("Listening queue", systemImage: "list.bullet")
                }
                Toggle(isOn: $scrobble) { Label("Listening history", systemImage: "clock.arrow.circlepath") }
                    .tint(theme.switchTint)
            } footer: {
                Text("Listening history reports plays to Navidrome and its scrobbling services.")
            }
            .listRowBackground(theme.surface)

            Section {
                NavigationLink {
                    AboutGevunView()
                } label: {
                    Label("About Gevun", systemImage: "info.circle")
                }
            }.listRowBackground(theme.surface)
        }
        .listSectionSpacing(.compact)
        .steadyBottom()
        .navigationTitle("Settings").pageBackground()
        .sheet(item: $editing) { instance in ConnectionView(editing: instance).environment(store) }
        .confirmationDialog(
            "Remove \(deleting?.name ?? "server")?",
            isPresented: $deleting.isPresent(),
            titleVisibility: .visible
        ) {
            Button("Remove server", role: .destructive) {
                guard let deleting else { return }
                do { try store.remove(deleting.id) } catch { store.notice = error.localizedDescription }
                self.deleting = nil
            }
            Button("Cancel", role: .cancel) { deleting = nil }
        } message: {
            Text("Its saved credentials and downloaded music will be removed from this device.")
        }
    }

    private func qualityPicker(_ title: String, symbol: String, selection: Binding<String>) -> some View {
        Picker(title, systemImage: symbol, selection: selection) {
            ForEach(DownloadQuality.streamingChoices, id: \.storageValue) { quality in
                Text(quality.title).tag(quality.storageValue)
            }
        }
    }

    private func testConnection() {
        guard !testing, let api = store.api else { return }
        testing = true
        Task {
            defer { testing = false }
            do {
                let version = try await api.ping()
                guard store.api === api else { return }
                store.serverVersion = version
                store.notice = "Connected to \(api.instance.name) · \(version)"
            } catch { if store.api === api { store.notice = friendlyError(error) } }
        }
    }
}

/// Evens out the volume between songs that have ReplayGain tags.
private struct ReplayGainPicker: View {
    @Environment(AppStore.self) private var store
    @AppStorage(PreferenceKey.replayGain) private var mode = ReplayGainMode.off

    var body: some View {
        Picker(selection: $mode) {
            ForEach(ReplayGainMode.allCases) { Text($0.title).tag($0) }
        } label: {
            Label("ReplayGain", systemImage: "speaker.wave.2")
        }
        .pickerStyle(.menu)
        .onChange(of: mode) { store.player.refreshReplayGain() }
    }
}

private struct CrossfadeSettings: View {
    @Environment(AppStore.self) private var store
    @Environment(\.appTheme) private var theme
    @AppStorage(PreferenceKey.crossfadeEnabled) private var crossfade = false
    @AppStorage(PreferenceKey.crossfadeSeconds) private var seconds = PlaybackSettings.defaultCrossfadeSeconds

    var body: some View {
        List {
            Section {
                Toggle("Crossfade", isOn: $crossfade.animation()).tint(theme.switchTint)
                    .onChange(of: crossfade) { store.player.refreshCrossfade() }
                if crossfade {
                    VStack(alignment: .leading, spacing: 4) {
                        LabeledContent("Crossfade length") {
                            Text("\(Int(seconds)) s").monospacedDigit()
                        }
                        Slider(value: $seconds, in: PlaybackSettings.crossfadeRange, step: 1) {
                            Text("Crossfade length")
                        } minimumValueLabel: {
                            Text("1 s").font(.caption).foregroundStyle(.secondary)
                        } maximumValueLabel: {
                            Text("12 s").font(.caption).foregroundStyle(.secondary)
                        }
                        .onChange(of: seconds) { store.player.refreshCrossfade() }
                        .accessibilityValue("\(Int(seconds)) seconds")
                    }
                }
            }
            .listRowBackground(theme.surface)
        }
        .steadyBottom()
        .navigationTitle("Crossfade").navigationBarTitleDisplayMode(.inline)
        .pageBackground()
    }
}

private struct AboutGevunView: View {
    @Environment(\.appTheme) private var theme
    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Unknown"
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: 10) {
                    BrandMark(size: 48)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Gevun").font(.title2.weight(.bold))
                        Text("Version \(appVersion) · iOS 27").font(.caption).foregroundStyle(theme.secondary)
                    }
                }.padding(.vertical, 4)
                Link(destination: URL(string: "https://www.navidrome.org")!) {
                    Label("Navidrome", systemImage: "arrow.up.right.square")
                }
            }.listRowBackground(theme.surface)
            Section("Listening history") {
                Text(
                    "On by default; you can turn it off in Settings. Listens are reported after half a track or four minutes of playback. Your server may forward them to its configured scrobbling services."
                )
            }.listRowBackground(theme.surface)
            Section("Privacy") {
                Text(
                    "Credentials are saved in Keychain. Music streams directly from your server. Enrich Artist Page looks artists and albums up on Apple Music by name for photos and animated covers; you can turn it off in Settings. Gevun has no analytics or advertising."
                )
            }.listRowBackground(theme.surface)
        }.steadyBottom().listSectionSpacing(.compact).navigationTitle("About Gevun").navigationBarTitleDisplayMode(
            .inline
        )
        .pageBackground()
    }
}
