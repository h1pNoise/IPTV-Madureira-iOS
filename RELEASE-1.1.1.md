IPTV Madureira iOS 1.1.1 — correção da pesquisa OpenSubtitles

Corrige HTTP 301 ao pesquisar legendas. Os parâmetros passam a ser ordenados e normalizados para minúsculas, omitindo parâmetros de ordenação desnecessários. O leitor aceita até três redirecionamentos HTTPS validados: pesquisas GET apenas entre api.opensubtitles.com e vip-api.opensubtitles.com, preservando o caminho /api/v1/subtitles. Não permite destinos externos, portas diferentes de 443, credenciais no URL ou downgrade para HTTP. As credenciais da API não são encaminhadas para downloads de ficheiros.

Inclui todas as funções da versão de teste 1.1: filmes/séries com capas, OpenSubtitles, HUD, definições e dois toques no vídeo para sair do ecrã inteiro. Mantém o mesmo identificador da app para atualização sem desinstalar.

Novo botão Ecrã inteiro no fundo, imediatamente à direita de Vídeo. Esconde os controlos e solicita orientação horizontal no iPhone; ao fechar o leitor repõe a orientação anterior. O pedido de rotação depende das permissões/estado do iOS. Os dois toques continuam a fechar o leitor.

Corrige toques para mostrar/esconder controlos: a zona de interação fica acima do vídeo nativo VLC, e a camada de legendas só recebe toques quando o HUD está em edição. Um toque no vídeo alterna as opções tanto antes como depois de entrar em ecrã inteiro.

Testes automáticos verificam normalização de parâmetros e aceitação/rejeição de destinos de redirecionamento, além das regressões de catálogo e legendas. Sem teste com conta real OpenSubtitles nesta sessão; reprodução e sincronização experimental ainda precisam de validação num iPhone físico.
