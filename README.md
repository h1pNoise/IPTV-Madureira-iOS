# IPTV Madureira para iPhone e iPad

App nativa para iOS 16 ou superior com leitor MobileVLCKit. Liga diretamente ao fornecedor Xtream Codes ou M3U do utilizador.

Inclui pastas, Canais Portugal por ordem NOS, variantes de transmissão, favoritos, últimos canais vistos, limpeza de histórico, reprodução em ecrã inteiro, guia Xtream, formatos de imagem e volume.

A versão de teste 1.1 acrescenta filmes e séries a pedido com capas, temporadas/episódios Xtream, conta OpenSubtitles com chave API pessoal, importação SRT/WebVTT, HUD para arrastar e redimensionar legendas, atraso manual e tentativa experimental de sincronização por áudio. Dois toques no vídeo fecham o leitor e regressam ao catálogo; um toque mostra/esconde os controlos. Existe saída visível também com controlos ocultos.

Definições nativas com reprodução (velocidade, início automático, repetição, ciclo A–B), vídeo (formato, zoom, rotação e espelho), áudio (faixas, silêncio e amplificação até 200%), legendas, OpenSubtitles, aparência e gestos. Picture-in-picture, modo ambiente e normalização automática não estão disponíveis nesta versão do leitor nativo e são identificados como tal na interface.

A partir da 1.1.2, a análise experimental usa a medição de intensidade do áudio que o VLC já reproduz durante cerca de 40 segundos. Não abre outra ligação ao fornecedor. Música, dobragem, faixas sem medições ou cortes diferentes podem impedir o ajuste. Não envia áudio para serviços de IA, não usa microfone e não aplica a sugestão sem confirmação do utilizador. Legendas gravadas no vídeo e legendas internas do VLC não são arrastadas pelo HUD. A reprodução e os gestos precisam de validação num iPhone físico.

## Compilar

No GitHub, abre Actions, escolhe **Compilar IPA para AltStore** e carrega em **Run workflow**. Descarrega o artefacto **IPTV-Madureira-iOS**, extrai o ZIP e importa o ficheiro `.ipa` no AltStore Classic.

Em macOS com Xcode e CocoaPods, executa `bash scripts/build-ipa.sh`. O resultado fica em `output/IPTV-Madureira-iOS.ipa`. O IPA arm64 é produzido sem assinatura e o AltStore assina-o com a conta Apple do utilizador.

Os dados de acesso ficam no Keychain. A cópia local dos canais usa a proteção de ficheiros do iOS. Favoritos e histórico ficam no dispositivo. O guia e as capas dependem dos dados fornecidos pelo serviço IPTV.

MobileVLCKit 3.7.5 é distribuído pela VideoLAN sob LGPL 2.1 ou posterior. Código-fonte e licenças em https://code.videolan.org/videolan/VLCKit e https://code.videolan.org/videolan/vlc. Os avisos acompanham a aplicação.
