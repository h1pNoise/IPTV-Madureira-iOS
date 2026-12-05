import SwiftUI
import MobileVLCKit
import MediaPlayer
import AVFoundation

enum ImageMode: String, CaseIterable {
    case fit = "Best Fit"
    case wide = "16:9"
    case tall = "16:10"
    case standard = "4:3"
    case center = "Center"
    case fill = "Preencher"
    case stretch = "Ajustar ao ecrã"
}

final class VideoSurface: UIView {
    var changed: ((CGSize) -> Void)?
    override func layoutSubviews() {
        super.layoutSubviews()
        changed?(bounds.size)
    }
}

@MainActor
final class PlaybackEngine: NSObject, ObservableObject, VLCMediaPlayerDelegate {
    @Published var status = "A carregar…"
    @Published var isPlaying = false
    @Published var failed = false
    @Published var volume = UserDefaults.standard.integer(forKey: "hasVolume") == 1 ? UserDefaults.standard.double(forKey: "playerVolume") : 100
    @Published var software = UserDefaults.standard.bool(forKey: "softwareDecoder")
    var onPlaying: (() -> Void)?
    let surface = VideoSurface()
    private var player: VLCMediaPlayer?
    private var startup: Task<Void, Never>?
    private var streamToken = UUID()
    private var mode: ImageMode = .fit

    override init() {
        super.init()
        surface.backgroundColor = .black
        surface.changed = { [weak self] _ in self?.fit() }
    }

    func play(_ url: URL) {
        stop()
        let token = UUID()
        streamToken = token
        failed = false
        status = "A carregar a transmissão…"
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        UIApplication.shared.isIdleTimerDisabled = true
        let options = ["--network-caching=1500", "--no-video-title-show", "--deinterlace=-1"]
        let next = VLCMediaPlayer(options: options)
        next.delegate = self
        next.drawable = surface
        let media = VLCMedia(url: url)
        media.addOptions(["network-caching": 1500, "http-reconnect": true,
                          "http-user-agent": "IPTVMadureira/1.0 iOS"])
        if software { media.addOption(":avcodec-hw=none") }
        next.media = media
        player = next
        setVolume(volume)
        fit()
        next.play()
        startup = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 25_000_000_000)
            guard !Task.isCancelled, let self, self.streamToken == token, !self.isPlaying else { return }
            self.status = "A transmissão está a demorar. Experimenta outra fonte ou o modo de compatibilidade."
            self.failed = true
        }
    }

    func stop() {
        startup?.cancel()
        startup = nil
        streamToken = UUID()
        let old = player
        player = nil
        old?.delegate = nil
        old?.audio?.volume = 0
        old?.stop()
        old?.drawable = nil
        old?.media = nil
        isPlaying = false
        UIApplication.shared.isIdleTimerDisabled = false
    }

    func togglePause() {
        guard let player else { return }
        if player.isPlaying { player.pause() } else { player.play() }
    }

    func pause() { player?.pause() }

    func setVolume(_ value: Double) {
        let bounded = max(0, min(100, value))
        volume = bounded
        player?.audio?.volume = Int32(bounded)
        UserDefaults.standard.set(1, forKey: "hasVolume")
        UserDefaults.standard.set(bounded, forKey: "playerVolume")
    }

    func setMode(_ mode: ImageMode) {
        self.mode = mode
        fit()
    }

    private func fit() {
        guard let player else { return }
        player.videoAspectRatio = nil
        player.videoCropGeometry = nil
        player.scaleFactor = mode == .center ? 1 : 0
        let size = surface.bounds.size
        switch mode {
        case .wide, .tall, .standard:
            mode.rawValue.withCString { player.videoAspectRatio = UnsafeMutablePointer(mutating: $0) }
        case .stretch:
            if size.width > 0 && size.height > 0 {
                "\(Int(size.width)):\(Int(size.height))".withCString {
                    player.videoAspectRatio = UnsafeMutablePointer(mutating: $0)
                }
            }
        case .fill:
            if size.width > 0 && size.height > 0 {
                "\(Int(size.width)):\(Int(size.height))".withCString {
                    player.videoCropGeometry = UnsafeMutablePointer(mutating: $0)
                }
            }
        case .fit, .center: break
        }
    }

    nonisolated func mediaPlayerStateChanged(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self, let current = self.player,
                  let sender = notification.object as? VLCMediaPlayer, sender === current else { return }
            switch current.state {
            case .playing:
                self.startup?.cancel()
                self.isPlaying = true
                self.failed = false
                self.status = "Em direto"
                self.setVolume(self.volume)
                self.fit()
                self.onPlaying?()
            case .paused:
                self.isPlaying = false
                self.status = "Em pausa"
            case .buffering:
                self.status = "A carregar…"
            case .error, .ended:
                self.isPlaying = false
                self.failed = true
                self.status = "Transmissão indisponível. Experimenta outra fonte."
            default: break
            }
        }
    }
}

struct NativeVideo: UIViewRepresentable {
    let engine: PlaybackEngine
    func makeUIView(context: Context) -> UIView { engine.surface }
    func updateUIView(_ uiView: UIView, context: Context) {}
}

struct DeviceVolume: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView { MPVolumeView(frame: .zero) }
    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}

struct PlayerScreen: View {
    @ObservedObject var library: LibraryModel
    let selection: PlaybackSelection
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var engine = PlaybackEngine()
    @State private var position: Int
    @State private var variant = 0
    @State private var controls = true
    @State private var guide = false
    @State private var audio = false
    @State private var hideTask: Task<Void, Never>?
    @State private var autoTried = Set<Int>()
    @AppStorage("imageMode") private var imageMode = ImageMode.fit.rawValue

    init(library: LibraryModel, selection: PlaybackSelection) {
        self.library = library
        self.selection = selection
        _position = State(initialValue: selection.index)
    }

    private var choice: ChannelChoice { selection.queue[position] }
    private var channel: Channel { choice.variants[variant] }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            NativeVideo(engine: engine).ignoresSafeArea().contentShape(Rectangle()).onTapGesture {
                controls.toggle()
                scheduleHide()
            }
            if controls || engine.failed {
                VStack {
                    HStack {
                        Button { engine.stop(); dismiss() } label: { Label("Canais", systemImage: "chevron.left") }
                        VStack(alignment: .leading) {
                            Text(channel.name).font(.headline).lineLimit(2)
                            Text(engine.status).font(.caption).foregroundColor(.secondary)
                        }
                        Spacer()
                        Button { library.toggleFavorite(choice.id) } label: {
                            Image(systemName: library.favorites.contains(choice.id) ? "star.fill" : "star")
                        }.accessibilityLabel("Favorito")
                    }.padding().background(.ultraThinMaterial)
                    Spacer()
                    controlPanel
                }
            }
        }
        .foregroundColor(.white)
        .statusBarHidden()
        .onAppear {
            engine.onPlaying = { library.remember(choice.id) }
            tune()
        }
        .onDisappear { hideTask?.cancel(); engine.stop() }
        .onChange(of: imageMode) { value in engine.setMode(ImageMode(rawValue: value) ?? .fit) }
        .onChange(of: scenePhase) { phase in if phase != .active { engine.pause(); controls = true } }
        .onChange(of: engine.failed) { failed in
            if failed, let next = choice.variants.indices.first(where: { !autoTried.contains($0) }) {
                variant = next
                startVariant()
            }
        }
        .sheet(isPresented: $guide, onDismiss: scheduleHide) {
            ProgrammeScreen(channel: channel, access: library.access)
        }
        .sheet(isPresented: $audio, onDismiss: scheduleHide) {
            NavigationStack {
                Form {
                    Section("Volume do iPhone") { DeviceVolume().frame(height: 44) }
                    Section("Volume da app · \(Int(engine.volume))%") {
                        Slider(value: Binding(get: { engine.volume }, set: engine.setVolume), in: 0...100)
                    }
                }.navigationTitle("Áudio").toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Fechar") { audio = false } }
                }
            }.presentationDetents([.medium])
        }
    }

    private var controlPanel: some View {
        VStack(spacing: 14) {
            HStack(spacing: 30) {
                Button { step(-1) } label: { Image(systemName: "backward.end.fill") }.accessibilityLabel("Canal anterior")
                Button { engine.togglePause(); scheduleHide() } label: {
                    Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill")
                }.accessibilityLabel("Reproduzir ou pausar")
                Button { step(1) } label: { Image(systemName: "forward.end.fill") }.accessibilityLabel("Canal seguinte")
                Button { hideTask?.cancel(); audio = true } label: { Image(systemName: "speaker.wave.2.fill") }.accessibilityLabel("Volume")
            }.font(.title2)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 16) {
                    Button("Guia") { hideTask?.cancel(); guide = true }
                    if choice.variants.count > 1 {
                        Button("Fonte anterior") { cycle(-1) }.tint(.red)
                        Button("Próxima fonte") { cycle(1) }.tint(.blue)
                    }
                    Menu("Imagem") {
                        ForEach(ImageMode.allCases, id: \.rawValue) { mode in
                            Button((imageMode == mode.rawValue ? "✓ " : "") + mode.rawValue) { imageMode = mode.rawValue; scheduleHide() }
                        }
                    }
                    Menu("Vídeo") {
                        Button(engine.software ? "Usar descodificação automática" : "Usar compatibilidade por software") {
                            engine.software.toggle()
                            UserDefaults.standard.set(engine.software, forKey: "softwareDecoder")
                            startVariant()
                        }
                        Button("Tentar outro formato TS / HLS") {
                            var parts = URLComponents(url: channel.url, resolvingAgainstBaseURL: false)
                            let path = parts?.path ?? ""
                            if path.hasSuffix(".ts") {
                                parts?.path = String(path.dropLast(3)) + ".m3u8"
                            } else if path.hasSuffix(".m3u8") {
                                parts?.path = String(path.dropLast(5)) + ".ts"
                            }
                            if let url = parts?.url { engine.play(url) }
                        }
                        Button("Repetir transmissão") { startVariant() }
                    }
                }.buttonStyle(.bordered)
            }
        }.padding().background(.ultraThinMaterial)
    }

    private func tune() {
        autoTried = []
        variant = 0
        startVariant()
    }
    private func startVariant() {
        autoTried.insert(variant)
        engine.play(channel.url)
        engine.setMode(ImageMode(rawValue: imageMode) ?? .fit)
        controls = true
        scheduleHide()
    }
    private func step(_ delta: Int) {
        position = (position + delta + selection.queue.count) % selection.queue.count
        tune()
    }
    private func cycle(_ delta: Int) {
        variant = (variant + delta + choice.variants.count) % choice.variants.count
        startVariant()
    }
    private func scheduleHide() {
        hideTask?.cancel()
        guard controls && !audio && !guide else { return }
        hideTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 7_000_000_000)
            if !Task.isCancelled && engine.isPlaying { controls = false }
        }
    }
}

struct Programme: Identifiable {
    let id: String
    let title: String
    let description: String
    let start: Date
    let end: Date
    let cover: URL?

    static func decoded(_ value: Any?) -> String {
        let original = Provider.string(value)
        if let data = Data(base64Encoded: original), let decoded = String(data: data, encoding: .utf8),
           !decoded.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) && $0.value != 10 && $0.value != 13 }) {
            return decoded
        }
        return original
    }

    static func load(channel: Channel, access: Access) async throws -> [Programme] {
        var credentials = access
        var stream = channel.streamID
        if credentials.mode != "xtream" || stream == nil {
            let path = channel.url.pathComponents
            guard let live = path.lastIndex(of: "live"), path.count > live + 3 else {
                throw AppError.message("Este canal não fornece um guia Xtream.")
            }
            credentials.mode = "xtream"
            credentials.user = path[live + 1]
            credentials.password = path[live + 2]
            stream = (path[live + 3] as NSString).deletingPathExtension
            var parts = URLComponents(url: channel.url, resolvingAgainstBaseURL: false)!
            parts.path = path.prefix(live).joined(separator: "/")
            parts.query = nil
            credentials.server = parts.url!.absoluteString
        }
        let endpoint = try credentials.api(action: "get_simple_data_table", stream: stream)
        var rows: [[String: Any]] = []
        if let result = try? await Provider.json(endpoint) as? [String: Any] {
            rows = result["epg_listings"] as? [[String: Any]] ?? []
        }
        if rows.isEmpty {
            let fallback = try credentials.api(action: "get_short_epg", stream: stream)
            let result = try await Provider.json(fallback) as? [String: Any]
            rows = result?["epg_listings"] as? [[String: Any]] ?? []
        }
        return rows.compactMap { row in
            guard let start = Double(Provider.string(row["start_timestamp"])),
                  let end = Double(Provider.string(row["stop_timestamp"] ?? row["end_timestamp"])), end > start else { return nil }
            let cover = ["image", "image_url", "cover", "poster", "thumbnail", "icon"].compactMap { key -> URL? in
                let raw = Provider.string(row[key])
                guard !raw.isEmpty, let url = URL(string: raw, relativeTo: endpoint)?.absoluteURL else { return nil }
                return try? Provider.validURL(url.absoluteString)
            }.first
            return Programme(id: "\(start)-\(Provider.string(row["id"]))", title: decoded(row["title"]),
                             description: decoded(row["description"]), start: Date(timeIntervalSince1970: start),
                             end: Date(timeIntervalSince1970: end), cover: cover)
        }.sorted { $0.start < $1.start }
    }
}

struct ProgrammeScreen: View {
    let channel: Channel
    let access: Access
    @Environment(\.dismiss) private var dismiss
    @State private var programmes: [Programme] = []
    @State private var loading = true
    @State private var message = ""

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    if loading { ProgressView("A carregar o guia…") }
                    if !message.isEmpty { Text(message).foregroundColor(.secondary) }
                    ForEach(programmes) { programme in
                        HStack(alignment: .top, spacing: 12) {
                            AsyncImage(url: programme.cover) { image in
                                image.resizable().scaledToFit()
                            } placeholder: { Image(systemName: "photo").foregroundColor(.secondary) }.frame(width: 110, height: 75)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(programme.start, style: .time).font(.caption)
                                if programme.start <= Date() && programme.end > Date() { Text("A dar agora").foregroundColor(.green).font(.caption.bold()) }
                                Text(programme.title).font(.headline)
                                Text(programme.description).font(.caption).foregroundColor(.secondary)
                            }
                        }.id(programme.id)
                    }
                }.onChange(of: loading) { value in
                    if !value, let current = programmes.first(where: { $0.start <= Date() && $0.end > Date() }) {
                        proxy.scrollTo(current.id, anchor: .top)
                    }
                }
            }
            .navigationTitle("Guia · " + channel.name).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fechar") { dismiss() } } }
            .task {
                do {
                    programmes = try await Programme.load(channel: channel, access: access)
                    if programmes.isEmpty { message = "O fornecedor não disponibilizou programação para este canal." }
                } catch { message = error.localizedDescription }
                loading = false
            }
        }
    }
}
