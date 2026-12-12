IPTV Madureira iOS 1.1.2 — HUD e sincronização

- HUD e legendas passam para uma camada acima dos menus do leitor. Abrir o HUD esconde os controlos normais; Concluir volta a mostrá-los.
- Ao mostrar os controlos, a legenda sobe temporariamente para evitar a barra de progresso. A posição guardada mantém-se e é reposta quando os controlos desaparecem. As dimensões reais do texto são consideradas para evitar cortar as legendas nos limites do ecrã.
- A tentativa de sincronização deixa de usar AVAssetReader para abrir uma segunda cópia do vídeo. Usa a medição de intensidade do áudio que o VLC já está a reproduzir. A análise é local, demora cerca de 40 segundos e não abre outra ligação ao fornecedor nem usa microfone/IA remota.
- A medição de tempo é convertida corretamente para os processadores ARM do iPhone. A análise é cancelada ao pausar, procurar, trocar de vídeo ou carregar em Cancelar. Sugestões com baixa confiança são rejeitadas e nenhuma alteração é aplicada automaticamente.

A sincronização continua experimental: música, dobragem, cortes diferentes e faixas sem medições podem impedir encontrar um ajuste. Nesse caso continua disponível −/+ 0,1 s. O resultado precisa de validação num iPhone físico. Mantém as correções HTTP 301, botão Ecrã inteiro e gestos da 1.1.1. Mesmo identificador de aplicação; atualizar sem desinstalar.
