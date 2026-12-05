# IPTV Madureira para iPhone e iPad

App nativa para iOS 16 ou superior com leitor MobileVLCKit. Liga diretamente ao fornecedor Xtream Codes ou M3U do utilizador.

Inclui pastas, Canais Portugal por ordem NOS, variantes de transmissão, favoritos, últimos canais vistos, limpeza de histórico, reprodução em ecrã inteiro, guia Xtream, formatos de imagem e volume.

## Compilar

No GitHub, abre Actions, escolhe **Compilar IPA para AltStore** e carrega em **Run workflow**. Descarrega o artefacto **IPTV-Madureira-iOS**, extrai o ZIP e importa o ficheiro `.ipa` no AltStore Classic.

Em macOS com Xcode e CocoaPods, executa `bash scripts/build-ipa.sh`. O resultado fica em `output/IPTV-Madureira-iOS.ipa`. O IPA arm64 é produzido sem assinatura e o AltStore assina-o com a conta Apple do utilizador.

Os dados de acesso ficam no Keychain. A cópia local dos canais usa a proteção de ficheiros do iOS. Favoritos e histórico ficam no dispositivo. O guia e as capas dependem dos dados fornecidos pelo serviço IPTV.

MobileVLCKit 3.7.5 é distribuído pela VideoLAN sob LGPL 2.1 ou posterior. Código-fonte e licenças em https://code.videolan.org/videolan/VLCKit e https://code.videolan.org/videolan/vlc. Os avisos acompanham a aplicação.
