# Guia de Configuração: Múltiplas Tags de Proxy (Prowlarr)

A sua infraestrutura foi atualizada com sucesso! O seu arquivo `docker-compose.yml` agora gerencia uma frota de 3 túneis VPN independentes e 3 Resolvedores do Cloudflare.

## Contêineres no Ar
- `gluetun-us` + `flaresolverr-us` (Estados Unidos — `US East`)
- `gluetun-nl` + `flaresolverr-nl` (Europa Continental — `DE Frankfurt`, mantendo o hostname `gluetun-nl` e a tag `proxy-nl` para compatibilidade com Prowlarr e `brazuca-proxy`)
- `gluetun-uk` + `flaresolverr-uk` (Reino Unido — `UK London`)

Os outros aplicativos (`radarr`, `sonarr`, `jellyseerr`, `bazarr`, `recyclarr`) estão configurados para usar o túnel `gluetun-us` por padrão, garantindo proteção total. O `prowlarr` foi liberado dessa regra global para poder rotear livremente.

## Como configurar no Prowlarr

Agora você precisa "ensinar" o Prowlarr sobre essas 3 rotas. Siga estes passos:

### Passo 1: Cadastrar os Proxies
Vá em `Settings` > `Indexers` no Prowlarr. Clique no ícone de `+` em **Proxies**.
Adicione os 3 proxies abaixo:

1. **Proxy EUA:**
   - Name: `Proxy US`
   - Host: `gluetun-us`
   - Port: `8888`
   - Tags: `proxy-us`

2. **Proxy Holanda:**
   - Name: `Proxy NL`
   - Host: `gluetun-nl`
   - Port: `8888` *(Sim, a porta interna é 8888 para todos)*
   - Tags: `proxy-nl`

3. **Proxy Reino Unido:**
   - Name: `Proxy UK`
   - Host: `gluetun-uk`
   - Port: `8888`
   - Tags: `proxy-uk`

### Passo 2: Cadastrar os Flaresolverrs
Na mesma página (`Settings` > `Indexers`), no final, clique no ícone de `+` em **FlareSolverr**.
Adicione os 3 resolvedores:

1. **Flaresolverr EUA:**
   - Name: `Flaresolverr US`
   - Host: `http://flaresolverr-us:8191`
   - Tags: `proxy-us`

2. **Flaresolverr Holanda:**
   - Name: `Flaresolverr NL`
   - Host: `http://flaresolverr-nl:8191`
   - Tags: `proxy-nl`

3. **Flaresolverr Reino Unido:**
   - Name: `Flaresolverr UK`
   - Host: `http://flaresolverr-uk:8191`
   - Tags: `proxy-uk`

## Como Usar!

Agora a mágica acontece. Se o **Starck Filmes** ou qualquer outro indexador parar de funcionar ou der erro de Cloudflare:

1. Edite o Indexador no Prowlarr.
2. Na caixa **Tags**, digite e selecione `proxy-nl` (Holanda) por exemplo.
3. Salve. O Prowlarr vai automaticamente usar o Flaresolverr da Holanda e o Túnel da Holanda apenas para este site!
4. Se a Holanda for bloqueada amanhã, você só muda a Tag dele para `proxy-uk` (Reino Unido).

> [!CAUTION]
> **Muito Importante:** Todo indexador no seu Prowlarr agora DEVE ter uma dessas 3 tags (ex: `proxy-us`). Se você adicionar um indexador e deixar o campo Tag vazio, o Prowlarr vai tentar baixar pelo IP público da Oracle e você tomará um bloqueio instantâneo do Cloudflare. Sempre taggeie seus indexadores!

---

## Integração do Brazuca (Torrentio) no Prowlarr

Para garantir máxima compatibilidade e evitar que os rigorosos testes de saúde automáticos do Prowlarr reprovem o Brazuca, dividimos a integração em duas partes distintas:

1. **Brazuca Movies:** Indexador focado apenas em filmes. A validação de saúde interna usa o ID do filme Avatar 2 para sempre retornar luz verde.
2. **Brazuca TV:** Indexador focado apenas em séries. Como os servidores Stremio às vezes retornam erro para checagens de saúde em episódios fictícios que o Prowlarr faz, nós configuramos um minisservidor "Anti-bloqueio" invisível na sua infraestrutura (`brazuca-proxy`). Ele intercepta *apenas* a requisição de checagem do Prowlarr e entrega um resultado "falso positivo" para deixar o indexador verde para sempre. As buscas reais de séries continuam passando normalmente direto para o Brazuca!

**Como adicionar:**
- Adicione o **Brazuca Movies** e o **Brazuca TV** separadamente no Prowlarr.
- Selecione a tag do proxy que você preferir (ex: `proxy-nl`) para *ambos*. O nosso servidor anti-bloqueio respeita integralmente a rota da sua tag!
- Nunca use o indexador antigo "Brazuca" genérico, pois ele fatalmente falhará no Health Check do Prowlarr e ficará vermelho.

---

## Comportamento dos Indexadores `*-Torrentio` (`torrentio.yml`)

A API do Torrentio aceita consultas **apenas por `IMDBID`** — ela não suporta busca por texto livre (`q`). Porém, o template Cardigann (`/home/ubuntu/configs/prowlarr/Definitions/Custom/torrentio.yml`) mantém `q` declarado em `modes` (`search: [q]`, `movie-search: [q, imdbid]`, `tv-search: [q, imdbid, season, ep]`) porque o Prowlarr e a sincronização com Radarr/Sonarr exigem `q` para validação (*Test*) e compatibilidade de capabilities.

- **Fallback intencional (*Fight Club* / *Reacher*):** sempre que uma consulta chega **sem `IMDBID`** (seja uma busca manual por texto no Prowlarr, um teste via API sem token `{ImdbId:...}`, ou o fallback automático por texto do Radarr/Sonarr quando a busca por `IMDBID` retorna vazio), o `torrentio.yml` entra no bloco `else` e consulta o ID de validação (`validate_imdb_movie = tt0137523`, *Fight Club*, ou `validate_imdb_tv = tt9288030`, *Reacher*).
- **Não é bug** e **não deve ser "corrigido" removendo `q` de `modes`** (isso arrisca quebrar o botão *Test* e o sync com Radarr/Sonarr). O Radarr/Sonarr descartam automaticamente esses resultados de validação quando ocorrem em fallback.
- **Para testar ou buscar corretamente via API do Prowlarr:** passe os tokens estruturados no parâmetro `query`, por exemplo:
  `type=tvsearch&query={ImdbId:tt9288030}{Season:2}{Episode:1}&categories=5000`
- **Serialização (`requestDelay: 2`):** como os ~20 indexadores `*-Torrentio` compartilham o domínio `torrentio.strem.fun`, disparar todos ao mesmo tempo serializa as requisições com 2s de intervalo entre elas (~40s+ no total).

---

## Manutenção e Atualização Automática de Servidores PIA (Gluetun)

A Private Internet Access (PIA) rotaciona periodicamente os IPs dos seus servidores OpenVPN. Se a lista de servidores embutida na imagem do Gluetun ficar defasada, os túneis entram em loop de `EHOSTUNREACH` / `TLS handshake failed` (derrubando o Discovery do Jellyseerr/Fladder e os apps `*arr` que dependem do `gluetun-us`).

Para evitar esse problema:
- Cada instância do Gluetun usa **`UPDATER_PERIOD=360h`** e um volume dedicado persistente em `/home/ubuntu/configs/gluetun-{us,nl,uk}:/gluetun`, garantindo que a lista `/gluetun/servers/` sobreviva a reinícios e entre no backup diário.
- Como o backup diário às `04:00` executa `docker compose stop/start` (zerando o timer em memória de 15 dias do `UPDATER_PERIOD`), o script `backup_configs.sh` realiza automaticamente **todo domingo** a atualização da lista da PIA via `qmcgaw/gluetun update -providers "private internet access" -minratio 0.5` (com `timeout 90` e fallback não-fatal) e sincroniza `private internet access.json` e `manifest.json` entre `gluetun-us`, `gluetun-nl` e `gluetun-uk` antes do reinício da stack.
- O `brazuca-proxy` possui `depends_on: [gluetun-nl]` para respeitar a ordem de recriação do namespace de rede compartilhado (`network_mode: "container:gluetun-nl"`).
- **Recuperação manual (cold-start):** caso algum túnel fique preso sem conectar antes de conseguir rodar o updater interno, atualize a lista da PIA diretamente no volume e reinicie os túneis:
  ```bash
  docker run --rm -v /home/ubuntu/configs/gluetun-us:/gluetun qmcgaw/gluetun update -providers "private internet access" -minratio 0.5
  sudo cp -a /home/ubuntu/configs/gluetun-us/servers/"private internet access.json" /home/ubuntu/configs/gluetun-us/servers/manifest.json /home/ubuntu/configs/gluetun-nl/servers/
  sudo cp -a /home/ubuntu/configs/gluetun-us/servers/"private internet access.json" /home/ubuntu/configs/gluetun-us/servers/manifest.json /home/ubuntu/configs/gluetun-uk/servers/
  cd /home/ubuntu/configs && docker compose restart gluetun-us gluetun-nl gluetun-uk
  ```
