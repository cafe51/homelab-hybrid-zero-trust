# 🛡️ Zero-Trust Hybrid Homelab & Edge Automation

<p align="center">
  <img src="https://img.shields.io/badge/Architecture-Cloud--to--Edge-blue?style=for-the-badge&logo=cloud" alt="Cloud to Edge">
  <img src="https://img.shields.io/badge/Security-Zero--Trust%20Tailscale-2463EB?style=for-the-badge&logo=tailscale" alt="Zero Trust">
  <img src="https://img.shields.io/badge/Orchestration-Docker%20Compose-2496ED?style=for-the-badge&logo=docker" alt="Docker Compose">
  <img src="https://img.shields.io/badge/Edge%20Node-Android%20Termux%20(Root)-3DDC84?style=for-the-badge&logo=android" alt="Android Termux">
  <img src="https://img.shields.io/badge/Backend-Python%203%20%7C%20Flask-3776AB?style=for-the-badge&logo=python" alt="Python Flask">
  <img src="https://img.shields.io/badge/AI--Assisted-Gemini%20%7C%20Antigravity%202.0-8E75B2?style=for-the-badge&logo=google" alt="Antigravity">
</p>

---

## ⚡ Resumo Executivo (TL;DR)

O **Zero-Trust Hybrid Homelab** é uma infraestrutura de automação de mídia e edge computing distribuída em **3 nós**, desenhada sob uma arquitetura **Zero Trust** e de consumo ultrabaixo de energia:

1. **☁️ Nuvem (Oracle Cloud VPS ARM 4C/24GB):** Orquestrador central rodando Docker Compose com túneis VPN multi-região, microsserviços de indexação (*arr stack), streaming (Jellyfin) e reverse proxy com SSL Let's Encrypt.
2. **📱 Borda (Motorola E7+ Android / Termux Root):** Nó *headless* 24/7 responsável pelos downloads P2P pesados, gestão preditiva de espaço em disco, auto-cura de torrents corrompidos e atuando como um **Proxy Residencial SOCKS5** com chamadas de socket a nível de kernel (`SO_BINDTODEVICE`) para contornar bloqueios anti-bot do Cloudflare.
3. **☁️ Barramento de Armazenamento (Google Drive 5TB via Rclone):** Ponte desacoplada que sincroniza filas de download (blackhole), armazena a biblioteca de mídia montada na VPS e retém snapshots semanais de disaster recovery.

> 💡 **Engenharia Assistida por IA (Vibecoding):**  
> Todo o design da arquitetura, depuração de rede de baixo nível, scripts de kernel Android, pipelines de auto-cura e automação de disaster recovery foram concebidos e implementados colaborativamente utilizando **técnicas de Vibecoding com Gemini no Google Antigravity 2.0**.

---

## 📋 Especificação dos Nós da Infraestrutura

| Nó | Hardware / SO | Conectividade | Papel Principal |
|:---|:---|:---|:---|
| 🖥️ **Oracle Cloud VPS** | ARM Ampere (4 vCPU / 24GB RAM) • Ubuntu Linux | IP Público (Portas 80/443) + Tailscale Mesh (`100.x.x.x`) | Orquestração Docker: Radarr, Sonarr, Prowlarr, Bazarr, Jellyfin, Jellyseerr, Nginx Proxy Manager, 3× Gluetun VPNs, Open-WebUI. |
| 📱 **Worker Android (Edge)** | Motorola E7 Plus (Octa-Core / 4GB RAM / 39GB HD) • Android 10 (Root / Termux) | Wi-Fi Residencial + PIA VPN (Kill Switch) + Tailscale Userspace | Downloader Transmission, Proxy Residencial SOCKS5, Smart Queue Manager (Python), Dashboard Flask de Telemetria. |
| ☁️ **Storage Broker** | Google Drive (5TB Cloud Storage) | API Rclone Multithread | Ponte desacoplada de dados: `Fila_Downloads` (.magnet), `Staging_Import` (triagem), `Downloads_Concluidos` (fallback nativo), `Revisao_Manual` (proteção anti-Lixeira), `Homelab_Backups` (snapshots). |
| 💻 **PC Local (Cliente/WOL)** | Desktop Intel i7 • Ubuntu Linux | Rede Local Ethernet / Tailscale | Consumo de mídia sob demanda, Wake-on-LAN via socket direto no Android e servidor HTTP (`pc-remote.py`) para desligamento remoto. |

---

## 🏗️ Topologia da Arquitetura

```mermaid
flowchart TB
    subgraph Userspace [" Camada de Consumo "]
        Client["🖥️ Clientes / Smart TVs / Mobile\n(Interface de Mídia)"]
        Browser["🔒 Navegador Web\n(HTTPS yourdomain.duckdns.org)"]
    end

    subgraph Cloud [" ☁️ Oracle Cloud VPS (ARM 4C / 24GB) "]
        NPM["Nginx Proxy Manager\n(SSL Let's Encrypt / Portas 80/443)"]
        Jellyseerr["Jellyseerr\n(Portal de Requisições)"]
        Jellyfin["Jellyfin Media Server\n(Streaming de Vídeo)"]
        
        subgraph AdminZeroTrust [" Malha Privada Tailscale (Zero Trust) "]
            Radarr["Radarr (Filmes)"]
            Sonarr["Sonarr (Séries)"]
            Prowlarr["Prowlarr (Indexador)"]
            Bazarr["Bazarr (Legendas)"]
            Gatekeeper["Blackhole Gatekeeper\n(systemd • Validador ManualImport API)"]
            OpenWebUI["Open-WebUI (IA Local)"]
        end
        
        subgraph ProxyStack [" Frota Multi-VPN & FlareSolverr "]
            GluetunUS["Gluetun US / NL / UK\n(Túneis VPN Isolados)"]
            FlareUS["FlareSolverr US / NL / UK"]
            TorrentIndexer["torrent-indexer:module195\n(7 indexadores BR em gluetun-uk)"]
            BrazucaProxy["Brazuca Anti-Block Proxy\n(Nginx Health-Check Falso Positivo)"]
        end
    end

    subgraph StorageBroker [" ☁️ Storage & Message Broker (Google Drive) "]
        GDriveQueue["📁 Fila_Downloads\n(.magnet + sidecars .tmdb/.tvdb/.title)"]
        GDriveStaging["📁 Staging_Import\n(Mídia normalizada + .homelab_meta.json)"]
        GDriveReview["📁 Revisao_Manual\n(Extras/não reconhecidos + GATEKEEPER_REPORT)"]
        GDriveBackup["📁 Homelab_Backups\n(Snapshots de Disaster Recovery)"]
    end

    subgraph Edge [" 📱 Edge Worker (Motorola E7+ Android / Termux Root) "]
        SocksProxy["Custom Python SOCKS5 Proxy\n(SO_BINDTODEVICE via wlan0)\n[Bypass Residencial de Cloudflare]"]
        Loop["Orquestrador loop.sh\n(tmux daemon síncrono)"]
        QueueMgr["Smart Queue Manager (Python)\n• Controle de Dívida Ativa\n• Detecção de Poisoned Swarms\n• Auto-cura & 3-Strikes REST API"]
        Transmission["Transmission Daemon\n(Blindado com PIA Kill Switch + Anti-Zombie)"]
        Telemetry["Dashboard Flask & Telemetria\n(Status da Bateria / Rclone / CPU)"]
        AccA["AccA Battery Control\n(Ciclagem 70-75% / Battery Idle Mode)"]
    end

    %% Conexões e Fluxo
    Browser -->|HTTPS| NPM
    NPM -->|Interno| Jellyseerr
    Client -->|Streaming| Jellyfin

    Jellyseerr --> Radarr & Sonarr
    Radarr & Sonarr -->|Busca de Mídia| Prowlarr
    Prowlarr -->|Túnel Tailscale| SocksProxy
    SocksProxy -->|IP Residencial Limpo| Indexers["Trackers / Indexadores (Cloudflare OK)"]
    Prowlarr --> ProxyStack

    Radarr & Sonarr -->|Grava .magnet| GDriveQueue
    Loop -->|rclone sync| GDriveQueue
    Loop -->|Injeta no Blackhole| Transmission
    QueueMgr -.->|Monitora & Limpa| Transmission
    QueueMgr -->|Reporta Falha Irrecuperável| Radarr & Sonarr

    Transmission -->|Conclusão de Download| UploadScript["upload_gdrive.sh (normalize_media.py + flock)"]
    UploadScript -->|Upload atômico + .homelab_meta.json| GDriveStaging
    GDriveStaging -->|Validação por tmdb/tvdb ID| Gatekeeper
    Gatekeeper -->|ManualImport API| Radarr & Sonarr
    Gatekeeper -.->|Vídeos bônus / rejeitados| GDriveReview
    Radarr & Sonarr -->|Webhook host=jellyfin + pastas tmdbid/tvdbid| Jellyfin
    Bazarr -->|Webhook curl pós-legenda| Jellyfin
```

---

## ⚡ Diferenciais Técnicos & Inovações de Engenharia

### 1. 🛡️ Segurança Zero Trust & Isolamento de Portas
- **Superfície de Ataque Mínima:** Nenhuma porta administrativa (7878, 8989, 9696, 6767, 3000) é exposta para a internet pública na VPS da Oracle.
- **Isolamento de Redes:** Todas as ferramentas de gestão são vinculadas exclusivamente aos IPs virtuais `100.x.x.x` da malha privada **Tailscale**. Apenas as portas `80` e `443` estão abertas para o mundo, roteadas pelo **Nginx Proxy Manager** com certificados SSL automáticos Let's Encrypt para o domínio público configurado (ex: `yourdomain.duckdns.org`).

---

### 2. 🌐 Proxy Residencial SOCKS5 com `SO_BINDTODEVICE` (Bypass de Cloudflare)
- **O Desafio:** Os IPs de datacenters da Oracle Cloud e VPNs comerciais sofrem bloqueios severos de anti-bot do Cloudflare (Erro 403) ao consultar sites e indexadores torrent.
- **A Solução:** Um proxy SOCKS5 customizado em Python roda como root no celular Android (`socks5.py`). Utilizando a chamada de socket de baixo nível no kernel Linux `SO_BINDTODEVICE` associada à interface física `wlan0`:
  - O proxy "fura" o Kill Switch da VPN ativa no aparelho e encaminha as requisições do Prowlarr/FlareSolverr diretamente pela conexão de banda larga residencial.
  - Para os indexadores, as buscas partem de um usuário residencial comum, eliminando 100% dos bloqueios de Cloudflare.

---

### 3. 🌍 Frota Multi-VPN & Roteamento por Tags no Prowlarr
- **3 Túneis VPN Independentes:** O `docker-compose.yml` gerencia 3 instâncias isoladas do Gluetun com seus respectivos FlareSolverrs:
  - `gluetun-us` + `flaresolverr-us` (Estados Unidos — `US East`)
  - `gluetun-nl` + `flaresolverr-nl` (Europa Continental — `DE Frankfurt`, preservando o hostname `gluetun-nl`)
  - `gluetun-uk` + `flaresolverr-uk` (Reino Unido — `UK London`)
- **Auto-Atualização de Servidores PIA (`UPDATER_PERIOD=360h` + Refresh Semanal):** Cada instância do Gluetun monta um volume persistente dedicado (`/home/ubuntu/configs/gluetun-{us,nl,uk}:/gluetun`) e conta com renovação semanal automática da lista de IPs da PIA todo domingo via `backup_configs.sh` (antes do reinício dos containers, compensando o reset diário do timer interno de 15 dias).
- **Roteamento Dinâmico:** Os indexadores no Prowlarr são taggeados individualmente (`proxy-us`, `proxy-nl`, `proxy-uk` ou `proxy-residencial`). Se um provedor internacional bloquear determinada região, basta alternar a tag no painel sem reiniciar nenhum container.
- **Indexadores Brasileiros Isolados (`torrent-indexer:module195` em `gluetun-uk`):** Build local do fork `module195/torrent-indexer` rodando em `network_mode: "container:gluetun-uk"` (blindando buscas HTTP e *scrape* UDP de trackers com Kill Switch UK), servindo 7 indexadores nacionais no Prowlarr (`Starck Filmes`, `Rede Torrent`, `BLUDV (ru)`, `Torrent dos Filmes`, `TorrentFilmesHDs`, `BaixaRapido` e `BeTor`).
- **Minisservidor Anti-Bloqueio Nginx (`brazuca-proxy`):** Com `depends_on: gluetun-nl` e `network_mode: "container:gluetun-nl"`, intercepta checagens de saúde do Prowlarr para feeds específicos de séries que falham em requisições sintéticas, respondendo com falso-positivo para manter o status sempre verde sem interferir nas buscas reais.

---

### 4. 🧠 Smart Queue Manager & Auto-Cura de Torrents (`queue_manager.py`)
- **Gestão de Dívida Ativa:** Como o nó de borda conta com apenas 39GB de disco, o daemon Python calcula o espaço livre real (`df -k`) e cruza com o tamanho pendente de todos os downloads ativos (*dívida ativa*). Se a soma ultrapassar a margem de segurança de 4GB, os downloads excedentes sofrem pausa instantânea.
- **Congelamento de Torrents Travados (*Stalled*):** Torrents sem atividade ou seeds há mais de 5 minutos são congelados temporariamente, devolvendo orçamento de disco para downloads saudáveis da fila.
- **Detector de Poisoned Swarms (Redes Corrompidas):** O script analisa a proporção de dados brutos (`downloadedEver` vs `haveValid`). Se um download receber > 200MB de dados mas descartar 5x mais dados corrompidos do que os gravados no disco (com < 10% concluído), é classificado como *Poisoned Swarm* (ataques de poluição ou honeypots).
- **Filtro Prévio de Torrents Sem Vídeo:** Assim que os metadados do torrent são lidos pelo Transmission (`files`), o script checa se o torrent contém ao menos um vídeo ou compactado. Torrents exclusivamente não-vídeo (ex: malwares `.exe`) são abortados na hora, reportados via API e removidos sem consumir dados ou espaço.
- **Política de 3 Strikes & Auto-Cura:**
  - *Strikes 1 e 2:* O script purga os dados locais corrompidos, extrai o Magnet Link original via RPC e re-injeta o torrent para forçar uma nova seleção de peers saudáveis.
  - *Strike 3 (ou Falha Crítica):* O script dispara uma requisição HTTP via proxy Tailscale para a API REST do Radarr/Sonarr, cruza o hash com o histórico (`eventType=grabbed`), marca o release como falho (`/api/v3/history/failed/{id}`), coloca o hash na blocklist e força a busca autônoma de um release alternativo (via `autoRedownloadFailed`). Também suporta acionamento direto via CLI (`--report-fail <HASH> <NOME>`).
- **Watchdog de Conclusão e Resgate de Uploads:** Se um download é finalizado mas por qualquer motivo o hook do Transmission não disparar (ou falhar devido a instabilidade pontual de rede), o watchdog do script detecta torrents concluídos estagnados há mais de 5 minutos, valida se não há upload concorrente em andamento via semáforo `flock` (`upload.lock`) e redispara o `upload_gdrive.sh` passando o hash, garantindo zero downloads presos no celular.

---

### 5. 🎯 Engenharia de Pontuação de Qualidade & Idiomas (TRaSH Guides Híbrido)
- **Quebra da "Ditadura do 4K":** No Radarr e Sonarr, as resoluções foram mescladas em um único grupo aceito. Isso impede que arquivos 4K gigantes vençam arquivos 1080p bem compactados por padrão.
- **Desempate por Resolução:** Custom Format `Tiebreaker: Alta Resolução (1080p+)` valendo `+1` ponto (desempata apenas quando tamanho e idioma forem rigorosamente iguais).
- **Exclusão de Estruturas de Disco Bruto (`DVD`, `DVD-R`, `BR-DISK`):** Formatos de imagem de disco e pastas fatiadas (`VIDEO_TS`/`.VOB` e `.m2ts`) foram desativados nos perfis de qualidade, restringindo o ecossistema a contêineres modernos de vídeo (`.mkv`, `.mp4`).
- **Filtro Inteligente para Trackers Russos com Áudio Original:** Em vez de banir indexadores russos (que frequentemente possuem releases de altíssima qualidade com áudio original em inglês), o Custom Format `Russo Sem Áudio Original` (`-10000` pontos) analisa títulos com cirílico ou termos russos (`DVO`, `MVO`, `AVO`, `Dub`) e só os penaliza caso **não possuam** tags de áudio original (`Original Eng`, `+ Original`, etc.), permitindo que releases bilíngues de ponta sejam aproveitados.
- **Matemática Superior de Tamanhos:**
  - *Perfil Pessoal:* Pontuações na casa dos milhares (`+5000` para ideal, `-5000` para pesados) para calibrar com o Recyclarr.
  - *Perfil Família:* Pontuações na casa das dezenas (`+40` a `+50` para ideais, `-500` para pesados).
  - *Bloqueio Letal:* Releases > 20GB recebem `-20000` pontos.
- **Blindagem de Dublagens Nacionais:** O indexador injeta tags no título Cardigann (`torrentio.yml`). O Custom Format `Brazuca Groups / Trackers` (`+1000` pontos) somado a `DUAL` (`+1000` pontos) atinge `+2000+` pontos, garantindo a prioridade absoluta de releases dublados limpos sobre falsos dual-audios gringos.
- **Proteção do Armazenamento Móvel no Sonarr:** Bloqueio de Season Packs gigantes (>20GB) com a regra `Lixo: Maior que 20GB (Celular)` (`-20000` pontos), forçando o download em cascata episódio a episódio (limitados a max 100 MB/min).
- **Webhook Instantâneo no Bazarr:** Custom Post-Processing com `curl` acionando a API do Jellyfin no exato segundo em que uma legenda é salva.
- **Prevenção de Banimento da API do Google Drive:** Monitoramento em tempo real desativado no Jellyfin para evitar erros 403 Rate Limit, utilizando apenas Webhooks direcionados disparados pelo Radarr e Sonarr (`host=jellyfin`) ao concluir cada importação.
- **Proteção contra Loop de Upgrades Pós-Renomeação (`cutoffFormatScore`):** Os perfis calibram o `cutoffFormatScore` (`1000` em `Perfil Família` no Radarr/Sonarr e `100` em `Perfil Pessoal` no Sonarr) para que arquivos já importados e renomeados (sem o nome do tracker original) não entrem em loops infinitos de RSS upgrade.

---

### 6. 🔋 Otimização de Hardware 24/7 & Kernel Android
- **Segurança Térmica com AccA (Root):** O módulo de controle de carga AccA foi configurado para ciclar a bateria entre 70% e 75% (`pause_capacity=75`, `resume_capacity=70`). Isso ativa o **Battery Idle Mode**, onde a energia da tomada alimenta diretamente o processador, evitando estufamento e degradação da bateria ao operar 24/7.
- **Isolamento de Redes no Android:** A PIA VPN opera via Android VpnService nativo (WireGuard, região Brasil, Port Forwarding, *Allow LAN Traffic* e *Connect on Launch* ativos, na whitelist do Doze) com Kill Switch ("Block connections without VPN") e **DNS personalizado (`1.1.1.1` / `1.0.0.1`)** encapsulado dentro do túnel `tun0` (DNS-over-TLS), blindando contra indisponibilidade do DNS interno `10.0.0.243` da PIA. O Tailscale roda paralelamente em modo userspace (`--tun=userspace-networking --socks5-server=localhost:1055`), contornando a limitação nativa do Android de 1 VPN por vez.
- **Watchdog de Auto-Cura da VPN (`vpn_watchdog.sh`):** Integrado ao `loop.sh`, monitora o túnel `tun0` sem overhead de root no estado saudável. Em caso de perda sustentada de conectividade/DNS (3 ciclos) ou vazamento de túneis WireGuard zumbis (`> 1` interface `tun*` por 2 ciclos), confirma que o Wi-Fi residencial (`wlan0`) tem internet e aplica **escalonamento progressivo em 3 níveis** mantendo o Kill Switch ativo o tempo todo (**Nível 1:** `am force-stop` + `am start` silencioso com tela apagada; **Nível 2:** reset do Wi-Fi via `svc wifi disable/enable` + Nível 1; **Nível 3:** *region bounce* `AR → BR` via `uiautomator`, mantendo contingência temporária em `AR` com retorno automático a `BR` após 1h), além de realizar um reinício preventivo semanal aos domingos às 04:00 (pós-backup) para renovar a lista de servidores.
- **Wrapper Anti-Zumbi do Transmission:** Script transparente em `/data/data/com.termux/files/usr/bin/transmission-daemon` que executa `kill -9` em instâncias órfãs na memória antes de iniciar novos daemons.
- **Desempenho de Peers sem Sobrecarga de Roteador:** Limite de 1000 conexões globais no Transmission. Como todo o tráfego passa encapsulado pelo túnel criptografado `tun0` da VPN, o roteador residencial enxerga apenas 1 conexão contínua, sem estourar tabelas NAT.
- **Uploads Sequenciais com `flock` & Validação MD5:** O script `upload_gdrive.sh` utiliza um lock de arquivo (`flock $HOME/upload.lock`) para enfileirar uploads pesados via Rclone multithread (`--transfers=4`). O arquivo local só é excluído após confirmação do **Checksum MD5** e tamanho exato junto à API do Google Drive.
- **Descompactação Automática Recursiva e Sanitização (7-Zip):** Arquivos compactados (`.7z`, `.rar`, `.zip`, etc.) são extraídos localmente de forma silenciosa com `7z x -y -p-`. Os compactados de origem são excluídos para liberar espaço. Se houver pastas aninhadas, os vídeos e legendas são achatados (*flattened*) para a raiz do release, amostras (*samples* < 150MB) e arquivos maliciosos (`.exe`, etc.) são purgados. Se nenhum vídeo legítimo existir pós-extração, o upload é cancelado, os resíduos são deletados e a falha é reportada via API para o Sonarr/Radarr disparar um auto-redownload.
- **Sala de Espera (Staging Area) & Bypass de Cache RAM:** O `worker.sh` injeta carimbos de data Unix Epoch nos nomes dos arquivos `.magnet`, permitindo que o Transmission baixe repetidamente mídias com o mesmo nome sem travas em seu cache de memória RAM.

---

### 7. 🔄 Pipeline Inteligente em 3 Camadas (Nomes, Sidecars e Porteiro Pré-Importação)
- **O Desafio:** Em setups desacoplados de Blackhole via Google Drive, além de perder o InfoHash na ida, arquivos com espaçamento atípico (`S02 E01`), anos no título (*Blade Runner 2049*), conflitos de qualidade (`1080p Upscale - DVDRip`) ou filmes bônus embutidos em packs de séries faziam o Blackhole nativo travar com *Movie title mismatch* ou importar apenas 1 episódio e apagar a pasta inteira (enviando os demais episódios para a Lixeira do Google Drive). Além disso, pastas sem ID explícito no Jellyfin podiam gerar identificações erradas (*O Retorno (2024)* → *O Retorno do Rei*; *Blade Runner 2099* → ano `2099`).
- **A Solução em 3 Camadas:**
  1. **Camada 1 — IDs Explícitos nas Pastas (Radarr/Sonarr → Jellyfin):** Templates nativos `{Movie Title} ({Release Year}) [tmdbid-{TmdbId}]` (Radarr) e `{Series Title} ({Series Year}) [tvdbid-{TvdbId}]` (Sonarr), garantindo correspondência exata no Jellyfin desde o primeiro scan.
  2. **Camada 2 — Normalização na Borda (`normalize_media.py` + `.homelab_meta.json`):** No `grab`, `radarr_tmdb.sh` e `sonarr_ids.sh` gravam `.tmdb.txt`, `.tvdb.txt` e `.title.txt` (capturados pelo `worker.sh` em `mappings/<HASH>.*`, com suporte a `Hash v1:` do Transmission 4.x). Ao concluir o download, `upload_gdrive.sh` executa `normalize_media.py` — removendo prefixos de trackers (`www.UIndex.org -`, `COMANDO.TO -`, `[TGx]`), normalizando `S02 E01` / `S02_E01` / `2x01` / `Season 2 Episode 1` → `S02E01`, corrigindo `1080p + DVDRip` e renomeando legendas em pareamento (preservando tags de Custom Formats) — e entrega o pacote + `.homelab_meta.json` atomicamente em `Blackhole/Staging_Import/`.
  3. **Camada 3 — Porteiro Inteligente na VPS (`blackhole-gatekeeper.service`):** Serviço `systemd` leve (`blackhole_gatekeeper.py`, ~12 MB RAM) que monitora `Blackhole/Staging_Import`, reaplica normalização idempotente, consulta `/api/v3/manualimport` do Radarr/Sonarr usando os IDs exatos (`tmdb_id`/`tvdb_id`) e dispara o comando `ManualImport` (`importMode: Move`) apenas para os vídeos válidos (ignorando *title mismatch* em filmes quando o `tmdb_id` é exato, mas respeitando bloqueios reais de Custom Format/upgrade). Qualquer vídeo bônus ou não reconhecido **nunca vai para a Lixeira** — é preservado em `Blackhole/Revisao_Manual/` acompanhado de um `GATEKEEPER_REPORT.txt` explicando o motivo exato. (`Blackhole/Downloads_Concluidos` permanece funcional como fallback nativo.)

---

### 8. 💻 Automação e Controle Remoto do PC Local
- **Wake-on-LAN com Redundância Multicast/Unicast (`wol-pc.py`):** Envio de Magic Packet através da interface física `wlan0` no Android (usando `SO_BINDTODEVICE` para furar a VPN). O script dispara em rajadas sequenciais para múltiplos alvos (`192.168.0.255`, `255.255.255.255` e IP direto do PC) nas portas 7 e 9, com leitura autônoma do `.env` e fallbacks sanitizados.
- **Mini Servidor HTTP no PC com Flush Seguro (`pc-remote.py`):** Servidor Python rodando como serviço de usuário systemd (porta 9876), expondo endpoints para `/status`, `/shutdown` e `/hibernate` integrados ao dashboard mobile. No desligamento, executa `sync` preventivo antes de `systemctl poweroff -i` para garantir que buffers do sistema de arquivos sejam completamente descarregados.
- **Discrição com GDM Blanking:** Configuração no display manager (`greeter.dconf-defaults`) para apagar os monitores na tela de login em 30 segundos durante inicializações remotas.

---

### 9. 🚨 Disaster Recovery em < 15 Minutos (Snapshots Automatizados)

| Componente | Agendamento | Conteúdo do Snapshot | Retenção | Procedimento de Restauração |
|:---|:---|:---|:---|:---|
| **☁️ Oracle VPS (`backup_configs.sh`)** | Diário às 04:00 (systemd timer) | `/home/ubuntu/configs` + `/home/ubuntu/blackhole_gatekeeper` via `sudo tar` (Docker Compose, SQLite DBs, SSL NPM, chaves ASP.NET, Gatekeeper; exclui `open-webui`/caches; `rclone` 128M anti-429) | 7 Dias | `tar -xzvf homelab_backup.tar.gz -C /home/ubuntu/` + `docker compose up -d` + `systemctl enable --now blackhole-gatekeeper` |
| **🤖 Open-WebUI (`backup_openwebui.sh`)** | Diário às 04:30 (`crontab`) | `/home/ubuntu/configs/open-webui` enviado para `gdrive:Homelab_Backups/OpenWebUI` (`rclone` 128M anti-429) | 7 Dias | `tar -xzvf openwebui_backup.tar.gz -C /home/ubuntu/configs/` + `docker compose up -d open-webui` |
| **📱 Worker Android** | Semanal (Domingos às 03:00) | Raiz `/usr` e `/home` do Termux (scripts, binários, configs, SSH) | 30 Dias | Imagem Fantasma via `restore.sh` (ADB) ou `restore2.sh` (Termux) |

---

## 🤖 Engenharia com Vibecoding (Antigravity 2.0 + Gemini)

Este projeto foi integralmente concebido e desenvolvido utilizando o fluxo de **Vibecoding**:
- **Design e Modelagem Arquitetural:** Discussão iterativa de topologia de redes, segurança Zero Trust e orquestração de microsserviços.
- **Engenharia de Baixo Nível:** Desenvolvimento de scripts em Python utilizando flags de socket de kernel Linux (`SO_BINDTODEVICE`), manipulação de sysfs de bateria e criação de daemons no Android.
- **Resolução de Problemas Complexos:** Implementação de algoritmos de semáforo de disco, mitigação de vazamentos de memória e criação de bridges de API REST entre a borda e a nuvem.

---

## 📁 Estrutura do Repositório

```text
├── docker-compose.yml              # Orquestração de containers da VPS (NPM, Jellyfin, *arr, Gluetun, etc.)
├── .env.example                    # Template de variáveis de ambiente para a stack
├── .gitignore                      # Proteção de segredos, configs locais e documentação interna
├── app.py                          # Dashboard web (Flask) e API de telemetria do Edge Worker
├── socks5.py                       # Proxy Residencial SOCKS5 com SO_BINDTODEVICE (wlan0)
├── start-proxy.sh                  # Inicializador dos daemons Root (Proxy SOCKS5, Dashboard e Sysfs)
├── queue_manager.py                # Cérebro de alocação de disco, semáforo, detecção de poisoned swarms e filtro pré-download
├── worker.sh                       # Sincronizador de magnets/sidecars e resolvedor de InfoHash
├── loop.sh                         # Loop infinito do orquestrador de borda (executado via tmux)
├── vpn_watchdog.sh                 # Watchdog de auto-cura escalonada da PIA VPN (L1 force-stop, L2 Wi-Fi, L3 bounce AR↔BR e refresh semanal)
├── upload_gdrive.sh                # Gatilho pós-download com auto-extração (7z), normalização, .homelab_meta.json, flock e envio MD5
├── normalize_media.py              # Normalizador idempotente de nomes de vídeo/legenda (S02 E01 -> S02E01, limpeza de trackers)
├── blackhole_gatekeeper.py         # Porteiro inteligente na VPS: valida Staging_Import via API ManualImport e protege extras em Revisao_Manual
├── blackhole-gatekeeper.service    # Unidade systemd do Gatekeeper na Oracle VPS
├── GEMINI.md                       # Guia rápido e armadilhas operacionais do repositório para agentes de IA
├── radarr_tmdb.sh                  # Custom Script do Radarr para exportação de TMDB ID e título canônico
├── sonarr_ids.sh                   # Custom Script do Sonarr para exportação de TVDB/TMDB IDs e título canônico estruturado (SxxExx/Season)
├── start_servers.sh                # Inicializador de todos os daemons e serviços do Worker
├── backup_termux.sh                # Automação de snapshot semanal do sistema Android
├── backup_configs.sh               # Backup diário da VPS (sudo tar, refresh semanal PIA e rclone anti-429)
├── backup_openwebui.sh             # Backup dedicado da base de dados do Open-WebUI (rclone anti-429)
├── restore.sh                      # Disaster Recovery Estratégia 1 (Restauração total via ADB shell)
├── restore2.sh                     # Disaster Recovery Estratégia 2 (Restauração rápida dentro do Termux)
├── wol-pc.py                       # Magic Packet Wake-on-LAN com bypass de VPN via wlan0
├── pc_client.py                    # Cliente HTTP para envio de comandos de energia para o PC
├── pc-remote.py                    # Mini servidor HTTP no PC local (porta 9876) para shutdown/status
├── pc-remote.service               # Unidade systemd para execução do servidor de controle no PC
├── wol-persist.service             # Unidade systemd para persistência de Wake-on-LAN antes do shutdown
├── greeter.dconf-defaults          # Configuração GDM para blanking automático de monitores em 30s
├── custom_formats.json             # Regras customizadas de qualidade e formatos de áudio/vídeo (Radarr)
├── quality_profiles.json           # Perfis de qualidade híbridos Radarr (Pessoal vs Família)
├── sonarr_custom_formats.json      # Regras customizadas de qualidade e formatos de áudio/vídeo (Sonarr)
├── sonarr_quality_profiles.json    # Perfis de qualidade híbridos Sonarr
└── templates/
    └── index.html                  # Interface moderna Glassmorphism do dashboard de telemetria
```

---

## 🚀 Como Executar

### 1. Pré-requisitos

- **☁️ Nuvem (VPS):**
  - Instância VPS (Oracle Cloud Free Tier ARM 4C/24GB ou Ubuntu 22.04+) com Docker e Docker Compose instalados.
  - Portas `80` e `443` abertas no firewall para o Nginx Proxy Manager.
- **📱 Borda (Edge Worker):**
  - Smartphone Android com acesso Root, Termux, Termux:Boot e Rclone instalados.
  - Módulo **AccA** (recomendado para controle térmico de bateria em 70–75%).
- **☁️ Armazenamento em Nuvem (Google Drive):**
  - Conta Google Drive (atuando como barramento de mensagens e storage desacoplado, eliminando a necessidade de grandes discos locais na VPS).
  - **Rclone** configurado com o remote chamado `gdrive:` tanto na VPS (para montagem contínua em `/home/ubuntu/GoogleDrive`) quanto no Android (para sincronização de magnets e upload de mídias).
- **🔒 Provedor de VPN Comercial:**
  - Assinatura com suporte a OpenVPN/WireGuard (ex: *Private Internet Access - PIA*, *Mullvad*, *ProtonVPN*).
  - **Na VPS:** Credenciais preenchidas no `.env` para os contêineres `gluetun` (túneis internacionais para os indexadores e FlareSolverr).
  - **No Android:** App da VPN rodando em WireGuard com a opção nativa de sistema *"Bloquear conexões sem VPN" (Kill Switch)* ativada para blindagem do tráfego P2P, *Request Port Forwarding*, *Allow LAN Traffic* (acesso SSH local de contingência via `ssh worker-lan` em `192.168.0.3:8022`), *Connect on Launch*, exceção de bateria (Doze) e **DNS personalizado (`1.1.1.1` / `1.0.0.1`)** configurado em *Settings → Networks → DNS* (roteado integralmente via `tun0`).
- **🌐 Rede Mesh (Zero Trust):**
  - Conta no **Tailscale** conectando a VPS (`100.x.x.x`), o Worker Android (via modo userspace) e seus dispositivos pessoais.

---

### 2. Configuração de Variáveis de Ambiente

Copie o template de exemplo e preencha suas credenciais reais (VPN, DuckDNS, Tailscale IPs, API Keys):
```bash
cp .env.example .env
nano .env
```

---

### 3. Montagem do Armazenamento (VPS)

Monte o Google Drive na VPS para que o Jellyfin e os gerenciadores (*arr) acessem a biblioteca de mídias:
```bash
mkdir -p /home/ubuntu/GoogleDrive
rclone mount gdrive: /home/ubuntu/GoogleDrive --vfs-cache-mode full --allow-other &
```

---

### 4. Inicialização da Stack na VPS

Com as portas da malha Tailscale parametrizadas e o Google Drive montado:
```bash
docker compose up -d
```

---

### 5. Inicialização do Edge Worker (Android / Termux)

No ambiente Termux do celular:
```bash
# Iniciar todos os daemons (SSHD, Tailscale Userspace, Transmission, Proxy SOCKS5 e Orquestrador)
bash start_servers.sh
```

---

## 📊 Dashboard de Telemetria & API

O nó de borda expõe um dashboard web responsivo com design *Glassmorphism* (acessível via Tailscale na porta `5000`):
- **Bateria & Hardware:** Nível percentual de carga, status de alimentação (Battery Idle Mode), temperatura, carga de CPU (`/proc/loadavg`) e uso de RAM.
- **Transmission & Rclone:** Torrents ativos, velocidade instantânea de download/upload, progresso percentual, ETA e status de integridade.
- **Controle de PC Local:** Botões integrados para Wake-on-LAN, Status, Hibernação e Desligamento remoto do computador desktop.
- **Logs de Backup:** Visualização dos últimos logs do snapshot semanal.

---

## 📄 Licença e Aviso Legal

Este projeto foi desenvolvido estritamente para **fins educacionais, pesquisa em redes distribuídas, automação de infraestrutura híbrida e exploração de desenvolvimento assistido por IA (Vibecoding)**.

Distribuído sob a licença MIT. Consulte `LICENSE` para mais detalhes.
