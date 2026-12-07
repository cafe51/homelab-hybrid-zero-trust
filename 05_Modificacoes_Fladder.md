# Documentação de Modificações Personalizadas (Fladder)

Este documento detalha as alterações feitas no código fonte original do Fladder para atender a necessidades e integrações específicas.

---

## 1. Anel de Carregamento de Download (Integração com Transmission)

**Objetivo:** 
Exibir um anel de progresso percentual (% e ícone de loading) sobre os pôsteres no Dashboard do Seerr quando uma mídia correspondente estiver sendo baixada no Transmission.

**Lógica Utilizada:**
O aplicativo faz *polling* periódico a uma API personalizada do Transmission (hospedada em `yourdomain.duckdns.org/transmission-api`). 
Para descobrir se um filme da dashboard é o mesmo que está baixando, utilizamos um algoritmo de **Normalização de Strings**.
1. O título do TMDB (Jellyseerr) e o nome do arquivo do Torrent sofrem uma limpeza.
2. Acentos são removidos, letras são convertidas para minúsculas e pontuações/caracteres especiais são ignorados.
3. Comparamos se a string normalizada do título está contida no nome normalizado do torrent. 
4. Caso haja correspondência, o anel de loading e o status ("Baixando...", "Concluído", etc.) é renderizado por cima da imagem.
*Nota: Devido a bugs de layout onde a tela era pequena, o texto foi encapsulado em um widget `Flexible` para evitar o erro "right overflowed by 44 pixels".*

**Principais Arquivos Modificados:**
- `lib/screens/seerr/widgets/download_status_label.dart`: Contém toda a lógica de fetch da API do transmission e o tratamento visual do anel e percentual de progresso.
- `lib/screens/seerr/widgets/seerr_dashboard_poster.dart`: Modificado para injetar o `DownloadStatusLabel` na pilha (`Stack`) acima da imagem do pôster.

---

## 2. Filtro de Mídias Não Lançadas (Ocultar Lançamentos de Cinema)

**Objetivo:**
Esconder da tela de Descobertas (Trending, Popular) do Jellyseerr todos os filmes que ainda estão exclusivamente nos cinemas ou séries que ainda não foram ao ar, uma vez que eles não estão disponíveis para download via torrent.

**Lógica Utilizada:**
Após investigações, confirmou-se que embora a API do TMDB suporte o filtro `with_release_type` para encontrar lançamentos puramente digitais, o backend do Jellyseerr bloqueia parâmetros de URL não documentados.
Como solução de contorno eficaz, utilizamos uma **Heurística de Atraso em Dias**:
1. Criamos variáveis persistentes de estado (`seerrHideUnreleased` e `seerrDigitalReleaseDelay`) gerenciadas via Riverpod/SharedPreferences.
2. Quando a configuração está ativa, o aplicativo injeta uma restrição de data nas chamadas da API do Jellyseerr.
3. Para **Filmes**: Usa-se o parâmetro `primaryReleaseDateLte` calculado como `Data de Hoje - X Dias de Atraso` (Padrão: 45 dias). Isso faz a janela de cinema ser efetivamente "pulada".
4. Para **Séries**: Usa-se o parâmetro `firstAirDateLte` como a `Data de Hoje`, impedindo séries futuras de aparecerem.
5. As abas inerentes de conteúdos futuros ("Expected Movies" e "Expected Series") são ocultadas completamente da interface de Dashboard para poupar dados e limpar a UI.

**Principais Arquivos Modificados:**
- `lib/models/settings/client_settings_model.dart`: Adição das propriedades `seerrHideUnreleased` e `seerrDigitalReleaseDelay` (e regeração do `.freezed` via `build_runner`).
- `lib/screens/settings/client_sections/client_settings_dashboard.dart`: Inclusão do botão Toggle e do Slider numérico (0 a 90) para o usuário controlar a funcionalidade.
- `lib/providers/seerr_service_provider.dart`: Modificação dos métodos genéricos `discoverMovies` e `discoverTv`, bem como `discoverPopularMovies` e `discoverTrending` para injetar matematicamente as variáveis de data limite na API.
- `lib/providers/seerr_dashboard_provider.dart`: Condição para impedir o processamento das listas de "Expected" caso a configuração esteja habilitada.

---

## 3. Quick Request de Filmes (Serviço Padrão)

**Objetivo:**
Agilizar o processo de solicitação de filmes, permitindo pular a janela de configurações manuais (onde se escolhe o Servidor, Perfil de Qualidade e Pasta Raiz). Ideal para facilitar o uso por contas infantis ou automatizar opções comuns para usuários que sempre baixam na mesma configuração.

**Lógica Utilizada:**
Adicionamos campos específicos no `SeerrCredentialsModel` salvo no banco de dados local daquele usuário (Riverpod/SharedPreferences) para memorizar um ID de Servidor Radarr, Perfil e Diretório escolhido como padrão. 
Na interface de detalhes e do card de pôster, inserimos um interceptador na ação do botão **Request**. Se a flag `enableQuickRequest` estiver ligada (e o item for um filme), ele ignora a abertura do Modal (`SeerrRequestPopup`) e invoca o provedor de API injetando silenciosamente esses parâmetros pré-salvos.
Por segurança, a chave mestra para habilitar isso na tela de Configurações só é renderizada se a conta logada atender a **ambos os requisitos de proteção**: ter permissão administrativa (Admin ou AutoApproveMovie) e possuir "Cota de Filmes Ilimitada" (Sem limites numéricos).

**Principais Arquivos Modificados:**
- `lib/models/seerr_credentials_model.dart`: Inclusão das propriedades `enableQuickRequest`, `defaultRadarrServerId`, `defaultRadarrProfileId`, `defaultRadarrRootFolder`.
- `lib/screens/settings/widgets/seerr_quick_request_dialog.dart`: Nova tela (Dialog) criada para fornecer os dropdowns de seleção das pastas e perfis vindos da API do Radarr/Jellyseerr.
- `lib/screens/settings/profile_settings_page.dart`: Modificada para renderizar condicionalmente o botão que abre esse Dialog com base nos limites e permissões da classe `SeerrUserModel`.
- `lib/providers/seerr/seerr_request_provider.dart`: Novo método `submitQuickMovieRequest` que abstrai e pula toda a validação de UI, realizando o post REST diretamente.
- `lib/screens/seerr/widgets/seerr_poster_card.dart` e `lib/screens/seerr/seerr_details_screen.dart`: Interceptação do botão "Request" original.

---

## 4. Filtro Parental (Kids Mode)

**Objetivo:**
Adicionar uma camada de segurança por conta de usuário, onde contas de crianças fiquem completamente blindadas e isoladas de conteúdos adultos, exibindo apenas Animações e Filmes/Séries familiares (estilo Disney, Dreamworks).

**Lógica Utilizada:**
Como a API de Busca (Search) do Jellyseerr não recebe e nem retorna faixa etária (Livre, 12 anos, etc.), uma filtragem extra usando `genreIds` se provou a única alternativa inteligente, rápida e segura.
Criou-se uma chave booleana salva localmente por conta de usuário (no provedor principal `userProvider`).
- **Dashboard & Recomendações:** O Fladder injeta os gêneros 16 (Animação) e 10751 (Família) diretamente na API do TMDB/Jellyseerr. Toda a tela inicial é repovoada de forma nativa pela API para exibir apenas conteúdo infantil. Na seção de Tendências (Trending), que não suporta filtros de gêneros nativamente, o Fladder puxa secretamente a "Página 2" de Filmes Populares e a "Página 2" de Séries Populares, misturando-as dinamicamente para preservar a essência do "Trending" sem sobrepor os itens da página inicial.
- **Barra de Busca (Search):** O Fladder intercepta os resultados no lado do cliente. Exigimos que o filme/série contenha ao menos um gênero infantil (16, 10751 ou 10762) para poder aparecer, e destruímos da lista qualquer resultado que possua gêneros inapropriados (como 27-Terror, 80-Crime ou 53-Thriller). O bloqueio de busca acontece na velocidade da luz (memória local) sem precisar de requisições N+1.
- **Pedidos Recentes e Mídias Adicionadas:** Estas seções constroem imagens diretamente pelas IDs. O motor gerador de pôsteres (`fetchDashboardPosterFromIds`) foi blindado; caso ele detecte gêneros adultos no momento em que monta a imagem, ele aborta a renderização, ocultando completamente itens inapropriados das prateleiras de "Recentes".

**Principais Arquivos Modificados:**
- `lib/models/seerr_credentials_model.dart`: Adicionada a propriedade `enableKidsMode` vinculada ao usuário logado.
- `lib/seerr/seerr_models.dart`: O modelo `SeerrDiscoverItem` foi re-mapeado para ler e reter a lista `genreIds` que vem do TMDB (que antes era ignorada).
- `lib/screens/settings/profile_settings_page.dart`: Inclusão do "switch" visual de Liga/Desliga para configurar a conta, dentro da aba "Configurações de Perfil".
- `lib/providers/seerr_service_provider.dart`: Interceptação das quatro rotas de `Discover` (Trendings/Populares) para injetar strings de gêneros e re-codificação do método de `Search` para excluir resultados perigosos localmente.

## Solução Definitiva de Rastreio (Blackhole TMDB Tracking)

### O Problema do Blackhole
Em um setup tradicional, o Radarr/Sonarr envia o torrent via API para o cliente, recebe o Hash, e repassa esse Hash para o Jellyseerr rastrear o download pelo Fladder.
Como utilizamos uma estratégia de Blackhole (arquivos `.magnet` no Google Drive), o Radarr **não sabe o Hash**, portanto o pareamento do Fladder ficava dependente apenas do *Nome do Título*, que quebra frequentemente devido a traduções de idiomas (ex: "Marty Supreme" vs "Marty Supremo").

### A Solução
Criamos um pipeline de transporte de ID utilizando "arquivos carona" (`sidecar txt`) criados no momento do *Grab*, permitindo uma precisão de 100% no rastreio:

1. **Scripts Personalizados (Oracle VM - Radarr/Sonarr):**
   - Ao puxar um download, o Radarr/Sonarr invoca um script (`radarr_tmdb.sh` ou `sonarr_ids.sh`).
   - O script cria um arquivo `.txt` com o ID exato (TMDB ou TVDB), nomeado com o **mesmo título do release** (ex: `Nome.do.Filme.2025.tmdb.txt`).
   - Esse arquivo desce via Rclone pelo Google Drive acompanhando o `.magnet`.

2. **Worker no Celular (Termux - worker.sh):**
   - Antes de enviar o `.magnet` para o Transmission, o worker intercepta ambos os arquivos.
   - O script `worker.sh` calcula localmente o **verdadeiro InfoHash** do `.magnet` (via Python Base32) ou do `.torrent` (via `transmission-show`).
   - Ele renomeia o `.txt` associado para `<HASH>.tmdb.txt` e guarda numa pasta blindada `mappings/`.

3. **Transmission API (Termux - app.py):**
   - A API local que envia as estatísticas para fora agora lê o diretório `mappings/`.
   - Se houver um `.txt` compatível com o Hash do torrent ativo, a API injeta a propriedade `"tmdbId": "..."` diretamente no JSON de resposta.

4. **Fladder (Dart):**
   - A função `isMatchByIds` no `download_status_label.dart` lê a propriedade `tmdbId`/`tvdbId` da API e faz a correspondência garantida por ID.
   - O fallback de título `isMatchByTitle` foi refinado para higienizar pontuações e ter margem de tolerância de $\pm 1$ ano para cobrir casos residuais.

---

## 6. Fechamento do Ciclo de Volta (Importação Automática sem Retenção no Blackhole)

Além de viabilizar a telemetria visual de progresso no Fladder, o pipeline de sidecars foi expandido para resolver o gargalo de **retorno do Blackhole**:

- **O Problema:** Quando o download terminava, o `upload_gdrive.sh` subia os arquivos com o nome bruto da release ou com nomes internos do torrent. Em releases russas ou com formatações atípicas (ex: `Капитан Фантастик.720p.i. Ton.mkv` ou parênteses antes do ano), o scanner de Blackhole do Radarr/Sonarr acusava `Unknown Movie` e o download concluído ficava preso no Google Drive indefinidamente. Além disso, no Sonarr, gravar apenas o nome bruto da série no `.title.txt` fazia vários episódios colidirem dentro da mesma pasta e falharem no parse automático com `Unable to parse download, automatic import is not possible`.
- **A Solução:**
  1. `radarr_tmdb.sh` gera um arquivo sidecar `.title.txt` contendo o nome canônico limpo para filmes (`Nome do Filme (Ano)`). Já o `sonarr_ids.sh` monta um título canônico estruturado usando as variáveis `On Grab` do Sonarr (`<Série> - S01E05 [WEBDL-1080p]-Grupo` para episódio único, `<Série> - S01E05-E06 [WEBDL-1080p]-Grupo` para duplos, `<Série> - Season 1 S01 [WEBDL-1080p]-Grupo` para season packs ou `$sonarr_release_title` sanitizado como fallback — nunca apenas `$sonarr_series_title`), higienizando caracteres problemáticos para filesystem (`:`, `/`, `\`, etc.) para evitar colisões entre episódios e bloqueios de importação no Blackhole.
  2. O `worker.sh` arquiva esse mapeamento em `mappings/<HASH>.title.txt`.
  3. No gatilho de conclusão, o `upload_gdrive.sh` lê o hash, recupera o nome canônico e sobe o arquivo encapsulado dentro de `Downloads_Concluidos/<Pasta_Canonica>/`.
  4. O Radarr e o Sonarr leem o nome da pasta canônica em vez do nome do arquivo interno, identificando filmes, episódios individuais e season packs imediatamente e realizando a importação de forma 100% autônoma.

---

## 7. Tag de Diretor na Página de Detalhes de Filmes

**Objetivo:**
Exibir uma tag visual com o nome do(s) diretor(es) diretamente no cabeçalho da página de detalhes de filmes — tanto nos filmes já presentes na Biblioteca (Jellyfin) quanto nos filmes do catálogo de Descoberta (Jellyseerr / Seerr) — aproveitando os dados que já vêm na resposta original das APIs, sem requisições adicionais.

**Lógica Utilizada:**
- **Biblioteca (Jellyfin):** A requisição `GET /Users/{userId}/Items/{itemId}` já retorna `BaseItemDto.people` com `PersonKind.director`, exposto por `details.overview.directors`. A tela extrai, deduplica por nome (case-insensitive) e limita a até 3 diretores, exibindo cada um em um `SimpleLabel` (`Diretor: <Nome>`). Como o `SimpleLabel` recebeu suporte opcional a `onTap` (envolvido por `FocusButton`), clicar na tag na Biblioteca abre a tela `PersonDetailScreen` do diretor.
- **Descobrir (Jellyseerr / Seerr):** A requisição `movieDetails` já retorna `credits.crew`. Em `SeerrDetailsModel`, foi adicionado o getter `directors` filtrando **exatamente** `person.role.toLowerCase().trim() == 'director'` (evitando `person.type == PersonKind.director`, pois `_mapCrewKind` usa `.contains('director')` e acabaria incluindo *Assistant Director*, *Art Director*, *Director of Photography*, etc.), também deduplicado por nome e limitado a até 3 tags exibidas junto às tags de lançamento (`Cinema:`, `Digital:`, `Disco:`). No Seerr as tags não são clicáveis, pois os IDs vêm do TMDB e não do Jellyfin.

**Principais Arquivos Modificados:**
- `lib/screens/details_screens/components/overview_header.dart`: Adicionado parâmetro opcional `onTap` em `SimpleLabel` utilizando `FocusButton`.
- `lib/screens/details_screens/movie_detail_screen.dart`: Renderização das tags clicáveis de diretor na Biblioteca (Jellyfin).
- `lib/providers/seerr/seerr_details_provider.dart`: Adicionado getter `directors` em `SeerrDetailsModel` filtrando exatamente pelo cargo `director`.
- `lib/screens/seerr/seerr_details_screen.dart`: Renderização das tags de diretor para filmes (`SeerrMediaType.movie`).

---

## 8. Distribuição e Atualização Automática (Obtainium + Repositório APT)

**Objetivo:**
Permitir atualizar o JAPHEFLIX (Fladder personalizado) com um toque no celular Android (via **Obtainium**, sem precisar pagar conta do Google Play Console) e diretamente pelo gerenciador de pacotes do Ubuntu (`sudo apt update && sudo apt upgrade`), a partir de uma única tag `v*` enviada ao GitHub (`cafe51/fladder-personalizado`).

**Alterações no CI/CD (`.github/workflows/build.yml`):**
- **Releases publicadas direto (`draft: false`):** O job `create_release` foi ajustado para não criar rascunho em tags de release, tornando a nova versão imediatamente visível para o Obtainium.
- **Resiliência do `create_release`:** Passou a exigir sucesso apenas dos builds principais (`build-android`, `build-windows` e `build-linux`), usando `if: needs.<job>.result == 'success'` nos artefatos opcionais (`build-macos`, `build-ios`, `build-web`, `build-linux-flatpak`) para evitar que o cancelamento de um runner secundário impeça a publicação da release.
- **Jobs externos desabilitados:** `release_play_console` e `release_web` foram desativados (`if: false`) neste fork pessoal por não utilizarem credenciais da Play Store e para evitar sobrescrever a branch `gh-pages`.
- **Empacotamento `.deb` (`build-linux`):** Gera o pacote `japheflix_<versao>_amd64.deb` instalando o bundle em `/opt/japheflix/`, wrappers em `/usr/bin/japheflix` e `/usr/bin/fladder`, ícone em `/usr/share/icons/hicolor/512x512/apps/japheflix.png`, atalho em `/usr/share/applications/japheflix.desktop`, `Provides: fladder, fladder-personalizado` e dependências compatíveis com Ubuntu 24.04/26.04 (`libgtk-3-0t64 | libgtk-3-0`, `libmpv2 | libmpv1`, `libepoxy0`, `libasound2t64 | libasound2`).
- **Repositório APT assinado (`publish_apt_repo`):** Em builds de release (`v*`), baixa o `.deb` gerado, importa a chave privada GPG (RSA-4096) do secret `APT_GPG_PRIVATE_KEY` do GitHub, gera `Packages`/`Packages.gz` e `Release` assinado com SHA-256 (`Release.gpg` e `InRelease`, compatível com `apt` 3.x / Sequoia `sqv`), e publica como branch órfã `gh-pages` via GitHub Pages (`https://cafe51.github.io/fladder-personalizado`).

**Guia de Configuração (Celular e Ubuntu / Disaster Recovery):**
- **Android (Obtainium):**
  - Baixar em `https://github.com/ImranR98/Obtainium/releases/latest` (arquivo `app-arm64-v8a-release.apk`).
  - Adicionar app apontando para `https://github.com/cafe51/fladder-personalizado` (repositório público; opcionalmente filtrar por `arm64-v8a`).
- **Ubuntu / Debian (`apt`):**
  ```bash
  sudo install -d -m 755 /etc/apt/keyrings
  curl -fsSL https://cafe51.github.io/fladder-personalizado/japheflix.gpg | sudo tee /etc/apt/keyrings/japheflix.gpg >/dev/null
  sudo chmod 644 /etc/apt/keyrings/japheflix.gpg

  sudo tee /etc/apt/sources.list.d/japheflix.sources >/dev/null <<'EOF'
  Types: deb
  URIs: https://cafe51.github.io/fladder-personalizado
  Suites: stable
  Components: main
  Architectures: amd64
  Signed-By: /etc/apt/keyrings/japheflix.gpg
  EOF

  sudo apt update && sudo apt install -y japheflix
  ```
- **Notas operacionais:**
  - Caso exista um atalho local antigo em `~/.local/share/applications/japheflix.desktop` (ex.: apontando para um `.AppImage`), ele tem prioridade no menu do GNOME e deve ser removido para que `/usr/share/applications/japheflix.desktop` assuma.
  - O GitHub desativa automaticamente workflows após **60 dias sem atividade** no repositório (`disabled_inactivity`). Se passar mais de 2 meses sem commits, reative o workflow `Build Fladder` na aba *Actions* (ou com `gh workflow enable`) antes de enviar uma nova tag `v*`.

---

## 9. Busca Global Direta no Discover (Seerr)

**Objetivo:**
Eliminar a tela intermediária de busca na biblioteca local (`LibrarySearchScreen`) ao clicar em **Search** no menu de navegação (ou usar o atalho global de busca), abrindo diretamente a busca global online do Discover/Seerr (`SeerrSearchRoute`), reduzindo o atrito no fluxo mais comum de pesquisa.

**Lógica Utilizada:**
- Sempre que a conta logada tiver credenciais do Seerr configuradas (`user?.seerrCredentials?.isConfigured ?? false`), o botão **Search** da barra lateral, barra superior (layout TV), FAB das abas **Início (`dashboard`)** e **Bibliotecas (`library`)** e o atalho global de teclado (`GlobalHotKeys.search`) navegam diretamente para `SeerrSearchRoute(mode: SeerrSearchMode.search)` (que já abre com foco automático no campo de pesquisa).
- Caso a conta não tenha Seerr configurado, mantém-se o fallback automático para `LibrarySearchRoute()`.
- Em `SeerrSearchScreen`, foi adicionado `didUpdateWidget` para garantir que, se o usuário estiver navegando em outro modo do Discover (ex.: `discoverMovies` ou `discoverTv`) e acionar **Search** na barra de navegação, a tela troque corretamente para `SeerrSearchMode.search`.
- **Fluxos locais preservados:** Clicar nas bibliotecas individuais no menu de navegação (**Filmes**, **Kids**, **Shows**, **Animes**, etc.), usar o botão `"Search <Biblioteca>..."` na aba Bibliotecas e o botão **Filtrar** na aba Favoritos (`LibrarySearchRoute(favourites: true)`) permanecem inalterados.

**Principais Arquivos Modificados:**
- `lib/screens/home_screen.dart`: Redirecionamento do botão/FAB **Search** em `HomeTabs.dashboard` e `HomeTabs.library`.
- `lib/widgets/navigation_scaffold/components/side_navigation_bar.dart`: Atualização do fallback `actionButton` na barra lateral (telas internas, detalhes, Sync).
- `lib/widgets/navigation_scaffold/components/top_navigation_bar.dart`: Atualização do fallback `actionButton` no layout de barra superior (TV).
- `lib/screens/shared/global_hotkeys.dart`: Atualização do atalho `GlobalHotKeys.search`.
- `lib/screens/seerr/seerr_search_screen.dart`: Adição de `didUpdateWidget` para alternância de `mode` ao navegar para a rota já aberta.
