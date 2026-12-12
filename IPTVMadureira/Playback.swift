import SwiftUI
import MobileVLCKit
import MediaPlayer
import AVFoundation
import Darwin

enum ImageMode: String, CaseIterable {
    case fit = "Best Fit"
    case wide = "16:9"
    case ultrawide = "21:9"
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
    @Published var elapsed = 0.0
    @Published var duration = 0.0
    @Published var canSeek = false
    @Published var cues: [SubtitleCue] = []
    @Published var captionText = ""
    @Published var subtitleDelay = 0.0
    @Published var captionsEnabled = true
    @Published var muted = false
    @Published var audioTrack = -1
    @Published var nativeSubtitle = -1
    @Published var audioChoices: [(Int,String)] = []
    @Published var subtitleChoices: [(Int,String)] = []
    @Published var loopA: Double?
    @Published var loopB: Double?
    @Published var sourceID = UUID()
    @Published var statistics = "A aguardar vídeo…"
    var repeatVideo = false, autoplay = true
    var requestedRate = 1.0
    private(set) var sourceURL: URL?
    var audioPlaybackTime: Double { Double(player?.time.intValue ?? 0)/1000 }
    func audioMeasurement() -> (time:Double,energy:Double,stamp:Int64)? {
        guard let player,let loudness = player.momentaryLoudness else { return nil }
        let value = loudness.loudnessValue
        guard value.isFinite,value<=10,value >= -120 else { return nil }
        var base = mach_timebase_info_data_t();mach_timebase_info(&base)
        guard let delta = SubtitleCore.measurementOffset(dateNanoseconds:Double(loudness.date),nowTicks:Double(mach_absolute_time()),numerator:Double(base.numer),denominator:Double(base.denom)) else { return nil }
        return (max(0,audioPlaybackTime+delta-0.2),pow(10,value/20),loudness.date)
    }
    private var clock: Task<Void,Never>?
    var loopDescription: String { guard let a = loopA else { return "Desativado" };return String(format:"A %.1f s",a) + (loopB.map { String(format:" · B %.1f s",$0) } ?? "") }
    func loadCaptions(_ text: String) throws {
        let parsed = SubtitleCore.parse(text)
        guard !parsed.isEmpty else { throw AppError.message("Escolhe uma legenda SRT ou WebVTT válida.") }
        cues = parsed;captionsEnabled = true;subtitleDelay = 0;player?.currentVideoSubTitleIndex = -1;nativeSubtitle = -1
    }
    func seek(_ seconds: Double) { guard canSeek else { return };player?.time = VLCTime(int:Int32(max(0,min(max(0,duration-0.1),seconds))*1000)) }
    func setRate(_ value: Double) { requestedRate = value;player?.rate = Float(value) }
    func setMuted(_ value: Bool) { muted = value;player?.audio?.volume = value ? 0 : Int32(volume) }
    func selectAudio(_ value: Int) { audioTrack = value;player?.currentAudioTrackIndex = Int32(value) }
    func selectSubtitle(_ value: Int) { nativeSubtitle = value;player?.currentVideoSubTitleIndex = Int32(value);if value >= 0 { captionsEnabled = false } }
    private func startClock() {
        clock?.cancel()
        clock = Task { [weak self] in
            while !Task.isCancelled {
                guard let self,let current = self.player else { return }
                self.elapsed = max(0,Double(current.time.intValue)/1000)
                self.duration = max(0,Double(current.media?.length.intValue ?? 0)/1000)
                self.canSeek = current.isSeekable && self.duration>0
                self.captionText = self.captionsEnabled ? SubtitleCore.text(self.cues,time:self.elapsed,delay:self.subtitleDelay) : ""
                let size = current.videoSize
                self.statistics = "Resolução: \(Int(size.width)) × \(Int(size.height))\nTempo: \(Int(self.elapsed)) / \(Int(self.duration)) s\nLeitor: VLC · \(self.software ? "software" : "automático")"
                let audioNames = current.audioTrackNames as? [String] ?? [],audioIDs = current.audioTrackIndexes as? [NSNumber] ?? []
                self.audioChoices = zip(audioIDs,audioNames).map { ($0.0.intValue,$0.1) };self.audioTrack = Int(current.currentAudioTrackIndex)
                let subNames = current.videoSubTitlesNames as? [String] ?? [],subIDs = current.videoSubTitlesIndexes as? [NSNumber] ?? []
                self.subtitleChoices = zip(subIDs,subNames).map { ($0.0.intValue,$0.1) };self.nativeSubtitle = Int(current.currentVideoSubTitleIndex)
                if let a = self.loopA,let b = self.loopB,self.elapsed>=b,self.canSeek { self.seek(a) }
                try? await Task.sleep(nanoseconds:200_000_000)
            }
        }
    }
    var onPlaying: (() -> Void)?
    let surface = VideoSurface()
    private var player: VLCMediaPlayer?
    private var startup: Task<Void, Never>?
    private var streamToken = UUID()
    private var pauseOnStart = false
    private var mode: ImageMode = .fit

    override init() {
        super.init()
        surface.backgroundColor = .black
        surface.changed = { [weak self] _ in self?.fit() }
    }

    func play(_ url: URL) {
        stop()
        sourceURL = url
        pauseOnStart = !autoplay
        sourceID = UUID()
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
        startClock()
        startup = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 25_000_000_000)
            guard !Task.isCancelled, let self, self.streamToken == token, !self.isPlaying else { return }
            self.status = "A transmissão está a demorar. Experimenta outra fonte ou o modo de compatibilidade."
            self.failed = true
        }
    }

    func stop() {
        clock?.cancel();clock = nil;cues = [];captionText = "";subtitleDelay = 0;loopA = nil;loopB = nil;sourceID = UUID();elapsed = 0;duration = 0;canSeek = false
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
        let bounded = max(0, min(200, value))
        volume = bounded
        player?.audio?.volume = muted ? 0 : Int32(bounded)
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
        case .wide, .tall, .standard, .ultrawide:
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
                self.status = "A reproduzir"
                current.rate = Float(self.requestedRate)
                if self.pauseOnStart { self.pauseOnStart = false;current.pause() }
                self.setVolume(self.volume)
                self.fit()
                self.onPlaying?()
            case .paused:
                self.isPlaying = false
                self.status = "Em pausa"
            case .buffering:
                self.status = "A carregar…"
            case .ended:
                if self.repeatVideo && self.canSeek { current.time = VLCTime(int:0);current.play() }
                else { self.isPlaying = false;self.failed = false;self.status = "Vídeo terminado" }
            case .error:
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
    @State private var settings = false
    @State private var hud = false
    @State private var opensubtitles = false
    @StateObject private var preferences = PlayerPreferences()
    @State private var orientationBeforeFullscreen: UIInterfaceOrientationMask?
    @State private var controlPanelHeight: CGFloat = 0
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
    private var playbackControlsVisible: Bool { !hud && (controls || engine.failed) }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            NativeVideo(engine: engine).ignoresSafeArea()
                .scaleEffect(preferences.zoom).rotationEffect(.degrees(Double(preferences.rotation)))
                .scaleEffect(x: preferences.mirror ? -1 : 1, y: 1)
            // Handle gestures above the VLC drawable: its native subviews must not swallow taps.
            Color.clear.ignoresSafeArea().contentShape(Rectangle()).allowsHitTesting(!hud)
                .gesture(TapGesture(count: 2).exclusively(before: TapGesture(count: 1)).onEnded { value in
                    switch value {
                    case .first: engine.stop(); dismiss()
                    case .second: controls.toggle(); scheduleHide()
                    }
                })
            // Keep captions visible, but let taps pass through unless the HUD is being edited.
            SubtitleHUDOverlay(engine: engine, editing: $hud,bottomInset:playbackControlsVisible ? controlPanelHeight : 0).allowsHitTesting(hud).zIndex(20)
            if preferences.stats && !hud { VStack { Text(engine.statistics).font(.caption.monospaced()).padding(8).background(.black.opacity(0.7));Spacer() }.padding(.top,65).allowsHitTesting(false) }
            if playbackControlsVisible {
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
                    controlPanel.background(GeometryReader { geometry in Color.clear.preference(key:PlayerControlsHeight.self,value:geometry.size.height) })
                }
            }
            if !controls && !hud { VStack { HStack { Spacer();Button { engine.stop();dismiss() } label: { Image(systemName:"xmark.circle.fill").font(.title).padding(10).background(.black.opacity(0.4),in:Circle()) }.accessibilityLabel("Sair do ecrã inteiro") };Spacer() }.padding(8) }
        }
        .clipped()
        .foregroundColor(.white)
        .statusBarHidden()
        .onPreferenceChange(PlayerControlsHeight.self) { controlPanelHeight = $0 }
        .onAppear {
            engine.onPlaying = { if channel.kind == .live { library.remember(choice.id) } }
            tune()
        }
        .onDisappear { hideTask?.cancel(); engine.stop();restoreOrientation() }
        .onChange(of: imageMode) { value in engine.setMode(ImageMode(rawValue: value) ?? .fit) }
        .onChange(of: scenePhase) { phase in if phase != .active { engine.pause(); controls = true } }
        .onChange(of: engine.failed) { failed in
            if failed, let next = choice.variants.indices.first(where: { !autoTried.contains($0) }) {
                variant = next
                startVariant()
            }
        }
        .sheet(isPresented: $settings, onDismiss: scheduleHide) { PlayerSettingsScreen(engine:engine,preferences:preferences,channel:channel,imageMode:$imageMode) }
        .sheet(isPresented: $opensubtitles, onDismiss: scheduleHide) { OSSearchScreen(engine:engine,channel:channel) }
        .onChange(of: hud) { _ in if hud { hideTask?.cancel();controls = false } else { controls = true;scheduleHide() } }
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
            if channel.kind != .live {
                HStack {
                    Text(String(format:"%02d:%02d",Int(engine.elapsed)/60,Int(engine.elapsed)%60)).font(.caption.monospacedDigit())
                    Slider(value:Binding(get:{ engine.elapsed },set:engine.seek),in:0...max(1,engine.duration)).disabled(!engine.canSeek)
                    Text(String(format:"%02d:%02d",Int(engine.duration)/60,Int(engine.duration)%60)).font(.caption.monospacedDigit())
                }
            }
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
                    if channel.kind == .live { Button("Guia") { hideTask?.cancel(); guide = true } }
                    Button("HUD") { hideTask?.cancel();controls = false;hud = true }
                    Button("Definições") { hideTask?.cancel();settings = true }
                    if channel.kind != .live { Button("OpenSubtitles") { hideTask?.cancel();opensubtitles = true } }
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
                    Button { enterFullscreen() } label: {
                        Label("Ecrã inteiro",systemImage:"arrow.up.left.and.arrow.down.right")
                    }.accessibilityLabel("Entrar em ecrã inteiro")
                }.buttonStyle(.bordered)
            }
        }.padding().background(.ultraThinMaterial)
    }

    private func enterFullscreen() {
        hideTask?.cancel();hud = false;controls = false
        guard UIDevice.current.userInterfaceIdiom == .phone,
              let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where:{ $0.activationState == .foregroundActive }) else { return }
        if orientationBeforeFullscreen == nil {
            switch scene.interfaceOrientation {
            case .landscapeLeft: orientationBeforeFullscreen = .landscapeLeft
            case .landscapeRight: orientationBeforeFullscreen = .landscapeRight
            case .portraitUpsideDown: orientationBeforeFullscreen = .portraitUpsideDown
            default: orientationBeforeFullscreen = .portrait
            }
        }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations:.landscapeRight)) { _ in
            // The video stays full screen if rotation is unavailable or locked by iOS.
        }
    }
    private func restoreOrientation() {
        guard let orientation = orientationBeforeFullscreen,
              let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where:{ $0.activationState == .foregroundActive }) else { return }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations:orientation)) { _ in }
    }
    private func tune() {
        autoTried = []
        variant = 0
        startVariant()
    }
    private func startVariant() {
        autoTried.insert(variant)
        engine.requestedRate = preferences.rate
        engine.repeatVideo = preferences.repeatVideo && channel.kind != .live
        engine.autoplay = preferences.autoplay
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
        guard controls && !audio && !guide && !settings && !hud && !opensubtitles else { return }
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
