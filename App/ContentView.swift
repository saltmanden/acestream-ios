import SwiftUI
import UIKit
import AVKit

private let night = Color(red: 0.045, green: 0.066, blue: 0.105)
private let panel = Color(red: 0.095, green: 0.126, blue: 0.181)
private let line = Color.white.opacity(0.09)
private let mint = Color(red: 0.26, green: 0.93, blue: 0.76)
private let muted = Color(red: 0.64, green: 0.71, blue: 0.79)

@MainActor
struct ContentView: View {
    @StateObject private var model = PlayerModel()
    @StateObject private var cast = CastController()
    @State private var showSettings = false
    @State private var savedSection: SavedSection = .recent
    @FocusState private var editing: Bool

    enum SavedSection: String, CaseIterable, Hashable {
        case recent = "Recent"
        case favorites = "Favorites"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    playerSection
                    openSection
                    destinations
                    savedSectionView
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 16)
                .frame(maxWidth: 650)
                .frame(maxWidth: .infinity)
            }
            .background(night.ignoresSafeArea())
            .navigationTitle("RelayWave")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 7) {
                        Image(systemName: "waveform.path").foregroundStyle(mint)
                        Text("RelayWave").font(.headline.weight(.bold))
                    }
                    .accessibilityLabel("RelayWave")
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { editing = false; showSettings = true } label: {
                        Image(systemName: "gearshape").font(.system(size: 19, weight: .medium))
                            .foregroundStyle(.white)
                    }.accessibilityLabel("Settings")
                }
            }
            .toolbarBackground(night, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .sheet(isPresented: $showSettings) {
                EngineSettingsView(model: model)
                    .presentationDetents([.medium, .large])
                    .preferredColorScheme(.dark)
            }
            .onAppear { cast.begin() }
            .onDisappear { cast.end() }
            .onOpenURL { url in
                guard url.scheme?.lowercased() == "acestream" else { return }
                model.input = url.absoluteString
                model.title = ""
                model.format = .automatic
                model.directIsLive = true
                model.playInput()
            }
        }
        .tint(mint)
    }

    private var playerSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 19).fill(Color.black)
                if model.active != nil {
                    NativeVideoPlayer(player: model.player)
                        .clipShape(RoundedRectangle(cornerRadius: 19))
                } else {
                    LinearGradient(colors: [Color(red: 0.105, green: 0.177, blue: 0.23),
                                             Color(red: 0.038, green: 0.056, blue: 0.085)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    VStack(spacing: 13) {
                        ZStack {
                            Circle().strokeBorder(mint.opacity(0.12), lineWidth: 1).frame(width: 106, height: 106)
                            Circle().strokeBorder(mint.opacity(0.20), lineWidth: 1).frame(width: 80, height: 80)
                            Circle().fill(mint.opacity(0.12)).frame(width: 55, height: 55)
                            Image(systemName: "play.fill")
                                .font(.system(size: 20, weight: .bold)).foregroundStyle(mint)
                                .offset(x: 2)
                        }.accessibilityHidden(true)
                        Text("Ready to stream").font(.headline)
                        Text("Paste a video link or Ace Stream ID below.")
                            .font(.caption).foregroundStyle(muted)
                            .multilineTextAlignment(.center).padding(.horizontal, 12)
                    }.padding(14)
                }
            }
            .aspectRatio(16/9, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 19))
            .overlay(RoundedRectangle(cornerRadius: 19).strokeBorder(line, lineWidth: 1))
            if let active = model.active {
                HStack(alignment: .top, spacing: 9) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(active.title).font(.headline).lineLimit(2)
                        HStack(spacing: 6) {
                            Circle().fill(model.state == .playing ? mint : muted).frame(width: 7, height: 7)
                            Text(model.state.label)
                            Text("•")
                            Text(active.isLive ? "LIVE" : active.format.rawValue)
                        }.font(.caption.weight(.medium)).foregroundStyle(muted)
                    }
                    Spacer()
                    Button { model.toggleFavorite(active) } label: {
                        Image(systemName: model.isFavorite(active) ? "star.fill" : "star")
                            .foregroundStyle(mint).font(.title3).frame(width: 40, height: 40)
                    }.accessibilityLabel(model.isFavorite(active) ? "Remove favorite" : "Add favorite")
                    Button { model.stopLocal(); model.message = nil } label: {
                        Image(systemName: "stop.circle").font(.title2).foregroundStyle(.white)
                            .frame(width: 40, height: 40)
                    }.accessibilityLabel("Stop phone playback")
                }
            }
            if let message = model.message {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "info.circle").foregroundStyle(.orange).padding(.top, 1)
                    Text(message).font(.caption).foregroundStyle(.white)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if model.active != nil {
                        Button("Retry") { model.retry() }.font(.caption.bold())
                    } else if model.currentInputIsAce && model.engineAddress.isEmpty {
                        Button("Settings") { showSettings = true }.font(.caption.bold())
                    }
                    Button { model.message = nil } label: {
                        Image(systemName: "xmark").font(.caption).foregroundStyle(muted)
                    }.accessibilityLabel("Dismiss message")
                }.padding(12)
                    .background(Color.orange.opacity(0.09), in: RoundedRectangle(cornerRadius: 13))
            }
        }
    }

    private var openSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Open a stream").font(.title3.weight(.semibold))
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "link").foregroundStyle(muted)
                    TextField("Ace ID or https://…", text: $model.input, axis: .vertical)
                        .lineLimit(1...4).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .keyboardType(.URL).focused($editing)
                        .accessibilityLabel("Stream ID or video URL")
                    Button {
                        if let value = UIPasteboard.general.string {
                            model.input = value
                            model.title = ""
                        }
                    } label: {
                        Label("Paste", systemImage: "doc.on.clipboard")
                            .labelStyle(.iconOnly).font(.system(size: 17, weight: .medium))
                            .foregroundStyle(mint).frame(width: 34, height: 36)
                    }.accessibilityLabel("Paste stream link")
                }
                .padding(12)
                .background(night, in: RoundedRectangle(cornerRadius: 13))
                .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(line, lineWidth: 1))

                TextField("Name (optional)", text: $model.title)
                    .focused($editing)
                    .padding(12).background(night, in: RoundedRectangle(cornerRadius: 13))
                    .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(line, lineWidth: 1))
                    .font(.subheadline)
            }
            if model.currentInputIsAce {
                HStack(spacing: 8) {
                    Image(systemName: "server.rack").foregroundStyle(mint)
                    Text(model.engineAddress.isEmpty ? "Engine required for Ace Stream IDs" : "Ace engine configured")
                        .font(.caption).foregroundStyle(muted)
                    Spacer()
                    Button("Change") { editing = false; showSettings = true }.font(.caption.weight(.semibold))
                }
            } else {
                HStack {
                    Text("Video format").font(.subheadline).foregroundStyle(muted)
                    Spacer()
                    Picker("Video format", selection: $model.format) {
                        ForEach(MediaFormat.allCases) { type in Text(type.rawValue).tag(type) }
                    }.pickerStyle(.segmented).frame(maxWidth: 190)
                }
                if model.format != .mp4 {
                    Toggle("Live stream", isOn: $model.directIsLive)
                        .font(.subheadline).tint(mint)
                }
            }
            Button {
                editing = false
                model.playInput()
            } label: {
                Label("Play on iPhone", systemImage: "play.fill")
                    .font(.headline).foregroundStyle(night)
                    .frame(maxWidth: .infinity).padding(.vertical, 15)
                    .background(mint, in: RoundedRectangle(cornerRadius: 14))
            }.buttonStyle(.plain)
        }
        .padding(15)
        .background(panel, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(line, lineWidth: 1))
    }

    private var destinations: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Watch on TV").font(.title3.weight(.semibold))
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    AirPlayPicker().frame(width: 40, height: 42)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("AirPlay").font(.subheadline.weight(.semibold))
                        Text("Choose output").font(.caption).foregroundStyle(muted)
                    }
                    Spacer(minLength: 0)
                }
                .padding(9).frame(maxWidth: .infinity)
                .background(panel, in: RoundedRectangle(cornerRadius: 15))
                HStack(spacing: 8) {
                    CastPicker().frame(width: 40, height: 42)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Chromecast").font(.subheadline.weight(.semibold))
                        Text(cast.connected ? "Connected" : "Choose TV").font(.caption)
                            .foregroundStyle(cast.connected ? mint : muted)
                    }
                    Spacer(minLength: 0)
                }
                .padding(9).frame(maxWidth: .infinity)
                .background(panel, in: RoundedRectangle(cornerRadius: 15))
            }
            Button {
                editing = false
                do {
                    let stream = try model.resolvedInput()
                    model.message = nil
                    cast.send(stream) {
                        model.addToHistory(stream)
                        model.stopLocal()
                    }
                } catch { model.message = error.localizedDescription }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "tv")
                    Text("Send to Chromecast").fontWeight(.semibold)
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                }
                .font(.subheadline).foregroundStyle(.white)
                .padding(14).background(mint.opacity(0.10), in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(mint.opacity(0.30), lineWidth: 1))
            }.buttonStyle(.plain)
            HStack(alignment: .top) {
                Text(cast.status).font(.caption).foregroundStyle(muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if cast.hasStream {
                    Button("Stop TV") { cast.stop() }.font(.caption.weight(.semibold))
                }
            }
        }
    }

    private var savedSectionView: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Your streams").font(.title3.weight(.semibold))
            Picker("Saved streams", selection: $savedSection) {
                ForEach(SavedSection.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)

            let entries = savedSection == .recent ? model.history : model.favorites
            if entries.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: savedSection == .recent ? "clock" : "star")
                        .font(.title3).foregroundStyle(muted)
                    Text(savedSection == .recent ? "Streams you open will appear here." : "Star a playing stream to save it.")
                        .font(.subheadline).foregroundStyle(muted)
                    Spacer(minLength: 0)
                }.padding(15).background(panel, in: RoundedRectangle(cornerRadius: 14))
            } else {
                VStack(spacing: 0) {
                    ForEach(entries) { entry in
                        HStack(spacing: 10) {
                            Button {
                                model.select(entry)
                                model.playInput()
                                editing = false
                            } label: {
                                HStack(spacing: 11) {
                                    Image(systemName: "play.rectangle.fill")
                                        .foregroundStyle(mint).font(.title3)
                                        .frame(width: 40, height: 38)
                                        .background(mint.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(entry.title).font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                                        Text(entry.detail).font(.caption).foregroundStyle(muted).lineLimit(1)
                                    }
                                    Spacer(minLength: 2)
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            if savedSection == .favorites {
                                Button { model.removeFavorite(entry.id) } label: {
                                    Image(systemName: "star.slash").foregroundStyle(muted).frame(width: 34, height: 36)
                                }.buttonStyle(.plain).accessibilityLabel("Remove \(entry.title)")
                            }
                        }.padding(.horizontal, 12).padding(.vertical, 10)
                        if entry.id != entries.last?.id { Divider().overlay(line).padding(.leading, 60) }
                    }
                }.background(panel, in: RoundedRectangle(cornerRadius: 15))
            }
        }
        .padding(.bottom, 16)
    }
}

@MainActor
struct EngineSettingsView: View {
    @ObservedObject var model: PlayerModel
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var validation: String?
    @State private var clearConfirm = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("http://192.168.1.50:6878", text: $address)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled().keyboardType(.URL)
                    if let validation { Text(validation).font(.caption).foregroundStyle(.orange) }
                    Button("Save engine address") {
                        do { try model.saveEngine(address); dismiss() }
                        catch { validation = error.localizedDescription }
                    }
                    Button("Use direct URLs only", role: .destructive) {
                        try? model.saveEngine("")
                        address = ""
                        dismiss()
                    }
                } header: {
                    Text("Ace Stream engine")
                } footer: {
                    Text("The official Ace Stream engine is not available on iOS. To open Ace Stream IDs, enter the HTTP address of a compatible engine you control on your private network. Direct HLS and MP4 links do not need an engine.")
                }
                Section("Privacy") {
                    Toggle("Keep recent streams", isOn: $model.rememberHistory)
                    Button("Clear recent streams", role: .destructive) { clearConfirm = true }
                        .disabled(model.history.isEmpty)
                }
                Section {
                    Text("RelayWave is an independent player. It does not contain an Ace Stream P2P engine, provide channels, bypass protected streams or upload your stream history.")
                        .font(.footnote).foregroundStyle(.secondary)
                } header: { Text("About") }
            }
            .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
            .confirmationDialog("Clear your recent streams?", isPresented: $clearConfirm, titleVisibility: .visible) {
                Button("Clear recents", role: .destructive) { model.clearHistory() }
            }
            .onAppear { address = model.engineAddress }
        }
        .tint(mint)
    }
}
