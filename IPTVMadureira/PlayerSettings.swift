import SwiftUI
import UniformTypeIdentifiers

@MainActor final class PlayerPreferences: ObservableObject {
    @Published var rate = UserDefaults.standard.object(forKey:"playbackRate") as? Double ?? 1
    @Published var autoplay = UserDefaults.standard.object(forKey:"autoplay") as? Bool ?? true
    @Published var repeatVideo = UserDefaults.standard.bool(forKey:"repeatVideo")
    @Published var zoom = UserDefaults.standard.object(forKey:"imageZoom") as? Double ?? 1
    @Published var rotation = UserDefaults.standard.integer(forKey:"imageRotation")
    @Published var mirror = UserDefaults.standard.bool(forKey:"imageMirror")
    @Published var stats = false
    func save() {
        UserDefaults.standard.set(rate,forKey:"playbackRate");UserDefaults.standard.set(autoplay,forKey:"autoplay");UserDefaults.standard.set(repeatVideo,forKey:"repeatVideo")
        UserDefaults.standard.set(zoom,forKey:"imageZoom");UserDefaults.standard.set(rotation,forKey:"imageRotation");UserDefaults.standard.set(mirror,forKey:"imageMirror")
    }
    func resetImage() { zoom = 1;rotation = 0;mirror = false;save() }
}
struct PlayerSettingsScreen: View {
    @ObservedObject var engine: PlaybackEngine
    @ObservedObject var preferences: PlayerPreferences
    let channel: Channel
    @Binding var imageMode: String
    @Environment(\.dismiss) private var dismiss
    @AppStorage("darkAppearance") private var dark = true
    @State private var section = "Reprodução"
    @State private var opensubtitles = false
    @State private var importFile = false
    @State private var message = ""
    var body: some View {
        NavigationStack {
            Form {
                Picker("Secção",selection:$section) { ForEach(["Reprodução","Vídeo","Áudio","Legendas","OpenSubtitles","Aparência","Atalhos"],id:\.self) { Text($0) } }
                if section == "Reprodução" { playback }
                if section == "Vídeo" { video }
                if section == "Áudio" { audio }
                if section == "Legendas" { captions }
                if section == "OpenSubtitles" {
                    Section { Button("Pesquisar legendas OpenSubtitles") { opensubtitles = true }.disabled(channel.kind == .live)
                        Text("Disponível para filmes e episódios. Descarregar uma legenda consome quota da tua conta.").font(.caption) }
                }
                if section == "Aparência" { Toggle("Modo escuro",isOn:$dark) }
                if section == "Atalhos" {
                    Section("Gestos") { Text("Um toque: mostrar/esconder controlos");Text("Dois toques no vídeo: sair do ecrã inteiro");Text("HUD: arrastar as legendas com um dedo");Text("Ajuste de volume: botão de áudio ou botões físicos do iPhone") }
                }
                if !message.isEmpty { Text(message).font(.caption) }
            }.navigationTitle("Definições do leitor").toolbar { ToolbarItem(placement:.confirmationAction) { Button("Fechar") { dismiss() } } }
            .sheet(isPresented:$opensubtitles) { OSSearchScreen(engine:engine,channel:channel) }
            .fileImporter(isPresented:$importFile,allowedContentTypes:[.plainText,UTType(filenameExtension:"srt") ?? .plainText,UTType(filenameExtension:"vtt") ?? .plainText]) { result in
                do { let url = try result.get();let access = url.startAccessingSecurityScopedResource();defer { if access { url.stopAccessingSecurityScopedResource() } }
                    let size = (try url.resourceValues(forKeys:[.fileSizeKey])).fileSize ?? Int.max
                    guard size<=2*1024*1024 else { throw AppError.message("A legenda ultrapassa 2 MB.") }
                    try engine.loadCaptions(String(contentsOf:url,encoding:.utf8));message = "Legenda carregada. Usa HUD para ajustar a posição e o tamanho."
                } catch { message = error is AppError ? error.localizedDescription : "Não foi possível ler a legenda SRT/WebVTT." }
            }
            .onChange(of:preferences.rate) { _ in engine.setRate(preferences.rate);preferences.save() }
            .onChange(of:preferences.autoplay) { _ in preferences.save() }
            .onChange(of:preferences.repeatVideo) { _ in engine.repeatVideo = preferences.repeatVideo;preferences.save() }
            .onChange(of:preferences.zoom) { _ in preferences.save() }
            .onChange(of:preferences.rotation) { _ in preferences.save() }
            .onChange(of:preferences.mirror) { _ in preferences.save() }
        }
    }
    private var playback: some View {
        Group {
            Section("Velocidade") { Picker("Velocidade",selection:$preferences.rate) { ForEach([0.5,0.75,1,1.25,1.5,2],id:\.self) { Text($0 == 1 ? "Normal" : String($0)+"×").tag($0) } }
                Toggle("Iniciar automaticamente",isOn:$preferences.autoplay)
                Toggle("Repetir vídeo",isOn:$preferences.repeatVideo).disabled(channel.kind == .live)
            }
            Section("Ciclo A–B") {
                Text(engine.loopDescription)
                Button("Definir A aqui") { engine.loopA = engine.elapsed;engine.loopB = nil }
                Button("Definir B aqui") { if let a = engine.loopA,engine.elapsed>a+0.2 { engine.loopB = engine.elapsed } }
                Button("Limpar ciclo") { engine.loopA = nil;engine.loopB = nil }
            }.disabled(!engine.canSeek)
            Section { Text("Picture-in-picture não está disponível nesta versão do leitor VLC para iPhone.").font(.caption) }
        }
    }
    private var video: some View {
        Group {
            Section("Imagem") {
                Picker("Formato",selection:$imageMode) { ForEach(ImageMode.allCases,id:\.rawValue) { Text($0.rawValue).tag($0.rawValue) } }
                Picker("Zoom",selection:$preferences.zoom) { ForEach([1,1.25,1.5,1.75,2,2.5,3],id:\.self) { Text("\(Int($0*100))%").tag($0) } }
                Picker("Rodar",selection:$preferences.rotation) { ForEach([0,90,180,270],id:\.self) { Text("\($0)°").tag($0) } }
                Toggle("Espelhar imagem",isOn:$preferences.mirror)
                Button("Restaurar imagem") { preferences.resetImage();imageMode = ImageMode.fit.rawValue }
            }
            Section("Qualidade e estatísticas") { Text("A resolução é definida pela transmissão do fornecedor. As fontes alternativas estão nos controlos do canal.").font(.caption)
                Toggle("Mostrar estatísticas",isOn:$preferences.stats)
                Text(engine.statistics).font(.caption.monospaced())
                Text("Modo ambiente desfocado indisponível neste leitor nativo.").font(.caption)
            }
        }
    }
    private var audio: some View {
        Group {
            Section("Áudio") {
                Toggle("Silenciar",isOn:Binding(get:{ engine.muted },set:engine.setMuted))
                Text("Volume da app · \(Int(engine.volume))%")
                Slider(value:Binding(get:{ engine.volume },set:engine.setVolume),in:0...200,step:5)
                Text("Acima de 100% pode causar distorção. O volume físico do iPhone continua independente.").font(.caption)
                DeviceVolume().frame(height:44)
                Picker("Faixa",selection:Binding(get:{ engine.audioTrack },set:engine.selectAudio)) { ForEach(engine.audioChoices,id:\.0) { item in Text(item.1).tag(item.0) } }
                Text("Normalização automática indisponível nesta versão.").font(.caption)
            }
        }
    }
    private var captions: some View {
        Group {
            Section("Legendas") {
                Toggle("Mostrar legendas importadas",isOn:$engine.captionsEnabled)
                Button("Abrir ficheiro SRT / WebVTT") { importFile = true }
                Button("Remover legenda importada") { engine.cues = [];engine.captionText = "" }
                Text("O botão HUD do leitor permite arrastar, alterar o tamanho, redefinir e sincronizar as legendas de texto importadas.").font(.caption)
                Picker("Legenda interna VLC",selection:Binding(get:{ engine.nativeSubtitle },set:engine.selectSubtitle)) { Text("Desativadas").tag(-1);ForEach(engine.subtitleChoices.filter { $0.0 != -1 },id:\.0) { item in Text(item.1).tag(item.0) } }
                Text("Legendas gravadas na imagem ou internas do VLC não podem ser arrastadas pelo HUD.").font(.caption)
            }
        }
    }
}

struct PlayerControlsHeight: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value:inout CGFloat,nextValue:()->CGFloat) { value = nextValue() }
}
struct SubtitleCaptionSize: PreferenceKey {
    static var defaultValue: CGSize = .zero
    static func reduce(value:inout CGSize,nextValue:()->CGSize) { value = nextValue() }
}
struct SubtitleHUDOverlay: View {
    @ObservedObject var engine: PlaybackEngine
    @Binding var editing: Bool
    var bottomInset: CGFloat = 0
    @AppStorage("subtitleX") private var x = 0.5
    @AppStorage("subtitleY") private var y = 0.72
    @AppStorage("subtitleSize") private var size = 24.0
    @State private var message = ""
    @State private var running = false
    @State private var suggestion: Double?
    @State private var syncTask: Task<Void,Never>?
    @State private var captionSize: CGSize = .zero
    @State private var syncID = UUID()
    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment:.topTrailing) {
                if !engine.captionText.isEmpty || editing {
                    Text(engine.captionText.isEmpty ? "Arrasta as legendas para aqui" : engine.captionText)
                        .font(.system(size:size,weight:.medium)).multilineTextAlignment(.center).foregroundColor(.white)
                        .padding(6).background(.black.opacity(0.65),in:RoundedRectangle(cornerRadius:6))
                        .background(GeometryReader { text in Color.clear.preference(key:SubtitleCaptionSize.self,value:text.size) })
                        .overlay(RoundedRectangle(cornerRadius:6).stroke(editing ? Color.cyan : .clear,lineWidth:2))
                        .frame(maxWidth:geometry.size.width*0.9)
                        .position(x:SubtitleCore.center(fraction:x,length:geometry.size.width,extent:captionSize.width),y:SubtitleCore.center(fraction:y,length:geometry.size.height,extent:captionSize.height,inset:bottomInset))
                        .gesture(DragGesture(minimumDistance:0,coordinateSpace:.named("subtitleHUD")).onChanged { value in
                            guard editing else { return };x = max(0.1,min(0.9,value.location.x/geometry.size.width));y = max(0.1,min(0.9,value.location.y/geometry.size.height))
                        }).allowsHitTesting(editing)
                }
                if editing {
                    ScrollView {
                        VStack(alignment:.leading,spacing:10) {
                            HStack { Text("HUD · Legendas").bold();Spacer();Button("Concluir") { editing = false } }
                            HStack { Button("A−") { size = max(14,size-2) };Text("\(Int(size))");Button("A+") { size = min(64,size+2) } }
                            HStack { Button("←") { x = max(0.1,x-0.02) };Button("↑") { y = max(0.1,y-0.02) };Button("↓") { y = min(0.9,y+0.02) };Button("→") { x = min(0.9,x+0.02) } }
                            HStack { Button("−0,1 s") { engine.subtitleDelay = max(-120,engine.subtitleDelay-0.1) };Text(String(format:"%+.1f s",engine.subtitleDelay));Button("+0,1 s") { engine.subtitleDelay = min(120,engine.subtitleDelay+0.1) } }
                            Button("Redefinir") { syncTask?.cancel();suggestion = nil;x = 0.5;y = 0.72;size = 24;engine.subtitleDelay = 0 }
                            Button(running ? "Cancelar análise" : "Tentar sincronizar com áudio") {
                                if running { syncID = UUID();syncTask?.cancel();running = false;message = "Análise cancelada.";return }
                                guard !engine.cues.isEmpty else { message = "Ativa uma legenda de texto antes de analisar.";return }
                                running = true;suggestion = nil;syncID = UUID();message = "A analisar o áudio já reproduzido pelo VLC. Mantém uma cena com diálogo durante 40 s."
                                let source = engine.sourceID,cues = engine.cues,token = syncID
                                syncTask = Task { do { let result = try await SubtitleAudio.estimate(engine:engine,cues:cues) { remaining in if syncID == token { message = "A analisar o áudio do VLC… \(remaining) s. Não pauses nem avances o vídeo." } };try Task.checkCancellation();guard source == engine.sourceID,syncID == token else { return };suggestion = result;message = result.map { String(format:"Sugestão: %+.1f s. Aplica e confirma ao ouvir.",$0) } ?? "Não foi encontrado um ajuste seguro. Usa o atraso manual." } catch { if !Task.isCancelled && syncID == token { message = error is AppError ? error.localizedDescription : "Não foi possível recolher medições do VLC. Usa o ajuste manual." } };if syncID == token { running = false } }
                            }
                            if let suggestion { Button("Aplicar sugestão") { engine.subtitleDelay = suggestion } }
                            Text(message.isEmpty ? "Arrasta o texto. + atraso = aparece mais tarde." : message).font(.caption)
                        }.padding().buttonStyle(.bordered)
                    }.frame(width:min(320,geometry.size.width-24),height:min(380,geometry.size.height*0.65)).background(.ultraThinMaterial,in:RoundedRectangle(cornerRadius:14)).padding(12)
                }
            }.coordinateSpace(name:"subtitleHUD").onPreferenceChange(SubtitleCaptionSize.self) { captionSize = $0 }
        }.onDisappear { syncTask?.cancel() }.onChange(of:engine.sourceID) { _ in syncTask?.cancel();running = false;suggestion = nil;editing = false }
    }
}
