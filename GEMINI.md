# Homelab — Guia Rápido para Agentes

Infraestrutura híbrida de mídia (Oracle Cloud VPS + Android Termux Worker + Google Drive como ponte) acessada via Tailscale.

## Topologia e Acesso
- **Oracle VPS (`100.101.245.114`):** Docker Compose em `/home/ubuntu/configs/docker-compose.yml` (SSH: `ssh -i ~/.ssh/ssh-key-2026-06-15.key ubuntu@100.101.245.114`).
  - Serviços via Tailscale: Prowlarr (`:9696`), Sonarr (`:8989`), Radarr (`:7878`), Bazarr (`:6767`), Jellyfin (`:8096`), Open WebUI (`:3000`), NPM (`:81`).
  - Credenciais locais de API do Sonarr/Radarr e IPs Tailscale ficam em `.env` (nunca expor segredos). Chave da API do Prowlarr fica em `/home/ubuntu/configs/prowlarr/config.xml` na VPS.
- **Worker Android (`100.126.239.43`, SSH `worker` ou contingência `worker-lan`):** Moto E7 Plus (armazenamento útil ~47 GB) rodando PIA VPN (Kill Switch), Transmission 4.x, `socks5.py` (proxy residencial na porta `1081`), `loop.sh`, `worker.sh`, `queue_manager.py`, `normalize_media.py`, `upload_gdrive.sh` e `vpn_watchdog.sh`.
- **Ponte Google Drive e Porteiro Inteligente:** Oracle monta em `/home/ubuntu/GoogleDrive`; fluxo Blackhole em 3 camadas:
  - `Blackhole/Fila_Downloads` (entrada) → Worker normaliza nomes (`normalize_media.py`) e envia atomicamente + `.homelab_meta.json` para `Blackhole/Staging_Import`.
  - Na VPS, `blackhole-gatekeeper.service` (`/home/ubuntu/blackhole_gatekeeper/blackhole_gatekeeper.py`) valida e executa `ManualImport` via API do Radarr/Sonarr usando `tmdb_id`/`tvdb_id` exatos; qualquer vídeo não reconhecido/bônus é preservado em `Blackhole/Revisao_Manual` com `GATEKEEPER_REPORT.txt` (evitando exclusão silenciosa para a Lixeira do Drive).
  - `Blackhole/Downloads_Concluidos` continua funcional como fallback nativo; Radarr/Sonarr usam `[tmdbid-{TmdbId}]` / `[tvdbid-{TvdbId}]` nos templates de pasta para identificação exata no Jellyfin.

## Armadilhas e Comportamentos Esperados (Leia Antes de Operar)
- **Indexadores `*-Torrentio` retornam *Fight Club* em busca por texto (comportamento intencional):**
  - A definição customizada `/home/ubuntu/configs/prowlarr/Definitions/Custom/torrentio.yml` só consulta a API do Torrentio quando recebe `.Query.IMDBID`.
  - Qualquer busca **sem `IMDBID`** (busca manual por texto no Prowlarr, script via `query=...` sem token, ou fallback automático por texto do Radarr/Sonarr) cai propositalmente no fallback de validação (`tt0137523` = *Fight Club* em Movies; `tt9288030` = *Reacher* em TV).
  - **Não remova `q` de `modes` em `torrentio.yml`:** Prowlarr/Radarr/Sonarr exigem `q` para validação (*Test*) e sincronização de capabilities.
  - **Como consultar via API do Prowlarr:** use tokens estruturados no `query` (ex.: `type=tvsearch&query={ImdbId:tt6258754}{Season:2}{Episode:1}&categories=5000`). Lembre também que todos os `*-Torrentio` compartilham `torrentio.strem.fun` com `requestDelay: 2`s — disparar 20 em paralelo leva 40s+.
- **Indexadores customizados no Prowlarr (`/home/ubuntu/configs/prowlarr/Definitions/Custom/`):**
  - `torrent-indexer` roda a imagem local `torrent-indexer:module195` (build de `/home/ubuntu/torrent-indexer-src`, com `INDEXER_STARCK_FILMES_URL` configurável no `docker-compose.yml`) isolada em `network_mode: "container:gluetun-uk"` (acessada pelo Prowlarr em `http://gluetun-uk:7006/` para blindar HTTP e UDP tracker scrape com Kill Switch), servindo `Starck Filmes`, `Rede Torrent`, `BLUDV (ru)`, `Torrent dos Filmes`, `TorrentFilmesHDs`, `BaixaRapido` e `BeTor`.
  - `BeTor` (`torrent-indexer-betor.yml`) só aceita busca por `IMDBID` e usa o mesmo padrão de validação (`tt0137523` / `tt9288030`).
  - `Internet Archive` (`internetarchive-custom.yml`) força `User-Agent` de navegador porque o `archive.org` faz tarpit/429 no `User-Agent` padrão do Prowlarr.
- **Sonarr `Auto Season Search` (`onSeriesAdd`):** adicionar uma série com temporadas monitoradas dispara `/config/auto_season_search.sh` após 8s. Para controle manual de releases, adicione primeiro com todas as temporadas `monitored: false`, aguarde >10s e só depois habilite as temporadas desejadas.
- **Limites do Worker:** downloads individuais/season packs devem ficar abaixo de **20 GB** (Custom Format no Sonarr/Radarr). `queue_manager.py` pausa automaticamente excedentes conforme o espaço livre.
- **Sidecars Blackhole e Transmission 4.x:** para injetar downloads manuais em `Fila_Downloads`, grave primeiro `<base>.tvdb.txt`, `<base>.tmdb.txt` e `<base>.title.txt` e por último o `.magnet`/`.torrent` (evita corrida com o `worker.sh`). No Transmission 4.x, `transmission-show` exibe `Hash v1:` (não `Hash:`).
- **Sonarr v4 `/api/v3/manualimport`:** nunca passar `seriesId` junto com `folder` no `GET /api/v3/manualimport`, pois o Sonarr ignora `folder` e escaneia a biblioteca da série; usar apenas `folder` e validar que todos os paths retornados estão dentro do diretório de staging.
- **Jellyfin:** nunca ativar *"Enable real-time monitoring"* nas bibliotecas montadas via Rclone (risco de 403 Rate Limit na API do Google Drive). Atualizações devem ser via webhook (`host=jellyfin` no Radarr e Sonarr) ou `POST /Library/Refresh` / `POST /Library/Media/Updated`.

## Documentação Detalhada (Progressive Disclosure)
- Arquitetura completa e fluxo ponta a ponta: `01_Documentacao_Arquitetura.md`
- Disaster recovery e snapshots: `02_Manual_Disaster_Recovery.md`
- Multi-VPN (Gluetun), tags de proxy, Brazuca e Torrentio no Prowlarr: `04_Guia_Multi_VPN_Prowlarr.md`
- Customizações do cliente Fladder: `05_Modificacoes_Fladder.md`
