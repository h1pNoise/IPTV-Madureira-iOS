import SwiftUI

enum ChannelSection: String {
    case live = "TV em direto"
    case portugal = "Canais Portugal"
    case favorites = "Favoritos"
    case recent = "Últimos canais vistos"
    case movies = "Filmes"
    case series = "Séries"
}

struct PlaybackSelection: Identifiable {
    let id = UUID()
    var queue: [ChannelChoice]
    var index: Int
}

struct HomeScreen: View {
    @ObservedObject var library: LibraryModel
    @State private var section: ChannelSection?
    @State private var showAccount = false
    @State private var showAbout = false
    @State private var showSubtitles = false
    private let columns = [GridItem(.adaptive(minimum: 250), spacing: 14)]

    var body: some View {
        NavigationStack {
            Group {
                if let index = library.index {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 22) {
                            Text("O que vamos ver hoje?").font(.largeTitle.bold())
                            LazyVGrid(columns: columns, spacing: 14) {
                                tile(.live, icon: "tv", color: .blue, detail: "\(index.channels.count) canais · \(index.folders.count) pastas")
                                tile(.portugal, icon: "flag", color: .green, detail: "Ordem NOS · Transmissões alternativas")
                                tile(.favorites, icon: "star.fill", color: .orange, detail: "Os teus canais de sempre")
                                tile(.recent, icon: "clock", color: .purple, detail: "Retoma os canais recentes")
                                tile(.movies, icon: "film", color: .indigo, detail: "Filmes a pedido com capas")
                                tile(.series, icon: "play.rectangle", color: .teal, detail: "Séries, temporadas e episódios")
                            }
                            Button { library.connect() } label: { Label("Atualizar lista", systemImage: "arrow.clockwise") }
                                .disabled(library.busy)
                            if library.busy { ProgressView("A atualizar os canais…") }
                        }.padding()
                    }
                } else {
                    LoginScreen(library: library)
                }
            }
            .background(Color(red: 0.035, green: 0.06, blue: 0.10))
            .navigationTitle("IPTV Madureira")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) { Button("OpenSubtitles") { showSubtitles = true } }
                if library.index != nil {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Menu("Conta") {
                            Button("Alterar acesso") { library.signOut(forget: false) }
                            Button("Esquecer acesso", role: .destructive) { showAccount = true }
                            Button("Sobre o leitor") { showAbout = true }
                        }
                    }
                }
            }
            .navigationDestination(isPresented: Binding(get: { section != nil }, set: { if !$0 { section = nil } })) {
                if let section {
                    if section == .movies { OnDemandScreen(library: library, kind: .movie) }
                    else if section == .series { OnDemandScreen(library: library, kind: .series) }
                    else if section == .live { FoldersScreen(library: library) }
                    else { ChannelsScreen(library: library, section: section) }
                }
            }
            .sheet(isPresented: $showSubtitles) { OSAccountScreen() }
            .confirmationDialog("Esquecer o acesso guardado?", isPresented: $showAccount, titleVisibility: .visible) {
                Button("Esquecer", role: .destructive) { library.signOut(forget: true) }
            }
            .alert("IPTV Madureira", isPresented: Binding(get: { library.message != nil }, set: { if !$0 { library.message = nil } })) {
                Button("OK") { library.message = nil }
            } message: { Text(library.message ?? "") }
            .alert("Sobre o leitor", isPresented: $showAbout) { Button("Fechar", role: .cancel) {} } message: {
                Text("IPTV Madureira iOS 1.1.3 · Teste\nLeitor nativo com MobileVLCKit 3.7.5.\n© VideoLAN e contribuidores, LGPL 2.1 ou posterior.\nCódigo-fonte e licenças em code.videolan.org/videolan/VLCKit e code.videolan.org/videolan/vlc.\nA app não fornece canais.")
            }
        }
    }

    private func tile(_ destination: ChannelSection, icon: String, color: Color, detail: String) -> some View {
        Button { section = destination } label: {
            VStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 36))
                Text(destination.rawValue).font(.title2.bold())
                Text(detail).font(.caption)
            }.frame(maxWidth: .infinity, minHeight: 160).padding(10)
                .background(color.opacity(0.65), in: RoundedRectangle(cornerRadius: 16))
                .foregroundColor(.white)
        }.buttonStyle(.plain)
    }
}

struct LoginScreen: View {
    @ObservedObject var library: LibraryModel

    var body: some View {
        Form {
            Section {
                Text("A tua lista. A tua televisão.").font(.title2.bold())
                Picker("Tipo de acesso", selection: $library.access.mode) {
                    Text("Xtream Codes").tag("xtream")
                    Text("M3U").tag("m3u")
                }.pickerStyle(.segmented)
            }
            Section("Dados do fornecedor") {
                TextField(library.access.mode == "m3u" ? "Endereço da lista M3U" : "Servidor HTTP ou HTTPS", text: $library.access.server)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                if library.access.mode == "xtream" {
                    TextField("Utilizador", text: $library.access.user)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("Palavra-passe", text: $library.access.password)
                }
            }.disabled(library.busy)
            Section {
                Button("Carregar os meus canais") { library.connect() }.disabled(library.busy)
                if library.busy { ProgressView("A carregar e organizar a lista…") }
            } footer: { Text("O acesso fica guardado neste iPhone. A app liga diretamente ao teu fornecedor.") }
        }.scrollContentBackground(.hidden)
    }
}

struct FoldersScreen: View {
    @ObservedObject var library: LibraryModel
    @State private var query = ""
    var body: some View {
        List {
            ForEach((library.index?.folders ?? []).filter { query.isEmpty || normalized($0).contains(normalized(query)) }, id: \.self) { folder in
                NavigationLink {
                    ChannelsScreen(library: library, section: .live, folder: folder)
                } label: {
                    HStack {
                        Image(systemName: "folder").foregroundColor(.green)
                        VStack(alignment: .leading) {
                            Text(folder)
                            Text("\(library.index?.groups[folder]?.count ?? 0) canais").font(.caption).foregroundColor(.secondary)
                        }
                    }.padding(.vertical, 6)
                }
            }
        }.navigationTitle("TV em direto").searchable(text: $query, prompt: "Pesquisar pastas")
    }
}

struct ChannelsScreen: View {
    @ObservedObject var library: LibraryModel
    let section: ChannelSection
    var folder: String?
    @State private var query = ""
    @State private var playback: PlaybackSelection?
    @State private var clearHistory = false

    private var choices: [ChannelChoice] {
        guard let index = library.index else { return [] }
        switch section {
        case .movies, .series: return []
        case .portugal: return index.portugal
        case .recent: return library.recent.compactMap { index.byID[$0] }.map { ChannelChoice(variants: [$0]) }
        case .favorites: return index.channels.filter { library.favorites.contains($0.id) }.map { ChannelChoice(variants: [$0]) }
        case .live: return (index.groups[folder ?? ""] ?? []).map { ChannelChoice(variants: [$0]) }
        }
    }

    private var filtered: [ChannelChoice] {
        let term = normalized(query)
        return choices.filter { term.isEmpty || normalized($0.channel.name + " " + $0.channel.group).contains(term) || String($0.number) == term }
    }

    var body: some View {
        let queue = filtered
        List {
            if queue.isEmpty {
                Text(section == .recent ? "Os canais que vires aparecem aqui." : "Nenhum canal encontrado.")
                    .foregroundColor(.secondary)
            }
            ForEach(Array(queue.enumerated()), id: \.element.id) { position, choice in
                HStack {
                    Button {
                        playback = PlaybackSelection(queue: queue, index: position)
                    } label: {
                        HStack(spacing: 12) {
                            if choice.number > 0 { Text("\(choice.number)").foregroundColor(.green).frame(width: 32) }
                            AsyncImage(url: choice.channel.logo) { image in
                                image.resizable().scaledToFit()
                            } placeholder: { Image(systemName: "tv").foregroundColor(.green) }.frame(width: 44, height: 38)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(choice.channel.name).foregroundColor(.primary)
                                Text(choice.channel.group).font(.caption).foregroundColor(.secondary)
                            }
                            Spacer(minLength: 0)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    Button { library.toggleFavorite(choice.id) } label: {
                        Image(systemName: library.favorites.contains(choice.id) ? "star.fill" : "star")
                            .foregroundColor(.green).frame(width: 36, height: 44)
                    }.buttonStyle(.borderless).accessibilityLabel("Favorito")
                }.padding(.vertical, 3)
            }
        }
        .navigationTitle(folder ?? section.rawValue)
        .searchable(text: $query, prompt: "Pesquisar canais")
        .toolbar {
            if section == .recent {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Apagar histórico", role: .destructive) { clearHistory = true }.disabled(library.recent.isEmpty)
                }
            }
        }
        .confirmationDialog("Apagar todos os últimos canais vistos?", isPresented: $clearHistory, titleVisibility: .visible) {
            Button("Apagar", role: .destructive) { library.clearRecent() }
        }
        .fullScreenCover(item: $playback) { selection in
            PlayerScreen(library: library, selection: selection)
        }
    }
}
