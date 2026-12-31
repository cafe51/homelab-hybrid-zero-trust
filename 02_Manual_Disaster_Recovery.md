# Manual de Sobrevivência: Backup e Restauração (Disaster Recovery) 🛡️

Este documento é o seu plano de recuperação de desastres. Se a Oracle Cloud deletar a sua instância, o seu HD queimar, ou o servidor for irremediavelmente corrompido, este manual garantirá que você reconstrua 100% da sua infraestrutura de mídia em menos de 15 minutos, sem perder históricos, senhas ou configurações.

---

## ⚙️ Como o Backup Funciona Atualmente

O sistema possui um backup automatizado rodando silenciosamente na sua VPS da Oracle.

### O que é salvo?
Toda a pasta `/home/ubuntu/configs` e o porteiro `/home/ubuntu/blackhole_gatekeeper` são backupeados. Isso inclui:
- A "planta baixa" do servidor (`docker-compose.yml`).
- Os bancos de dados e configurações internas de todos os aplicativos (Radarr, Sonarr, Prowlarr, Jellyseerr, NPM, etc).
- Certificados SSL do Nginx Proxy Manager.
- As listas persistentes de servidores da PIA dos 3 túneis Gluetun (`gluetun-us`, `gluetun-nl`, `gluetun-uk`).
- A configuração do servidor anti-bloqueio Nginx do Brazuca TV (`brazuca-proxy`).
- Os scripts e a unidade `systemd` do Porteiro Inteligente Blackhole (`/home/ubuntu/blackhole_gatekeeper/{blackhole_gatekeeper.py,normalize_media.py,blackhole-gatekeeper.service}`).

> [!NOTE]
> **Pastas Ignoradas:** As pastas de `open-webui` (~1,1 GiB), `jellyfin/{cache,temp,data/transcodes,data/temp}` e `bazarr/cache` são propositalmente excluídas do `backup_configs.sh` para manter o pacote principal em **~1,4 GiB** e evitar upload redundante — o Open-WebUI possui um backup dedicado separado às **04:30** (`backup_openwebui.sh`, gerando ~860 MiB em `gdrive:Homelab_Backups/OpenWebUI`). Os seus filmes também não entram no backup, pois já estão seguros nativamente no Google Drive.

### A Mecânica (Automação)
1. **Agendamento:** Um serviço nativo do Linux (`systemd timer` — `homelab-backup.timer`) dispara o script `/home/ubuntu/scripts/backup_configs.sh` todos os dias exatamente às **04:00 da manhã** (Horário de Brasília). Complementarmente, o `crontab` do usuário `ubuntu` dispara `/home/ubuntu/scripts/backup_openwebui.sh` todos os dias às **04:30**.
2. **Renovação Semanal da PIA (Domingos):** Aos domingos, antes de parar a stack, o `backup_configs.sh` executa `qmcgaw/gluetun update -providers "private internet access" -minratio 0.5` (com `timeout 90` e fallback não-fatal) e sincroniza `private internet access.json` e `manifest.json` para os volumes `gluetun-{us,nl,uk}`, compensando o fato de o reinício diário do backup zerar o contador interno `UPDATER_PERIOD=360h`.
3. **Consistência Segura:** O script paralisa todos os contêineres Docker momentaneamente para evitar que bancos de dados SQLite sejam corrompidos se forem lidos no exato momento de uma gravação.
4. **Compactação com Privilégios (`sudo tar`):** A pasta `configs/` é compactada em `.tar.gz` via `sudo tar` (com `chown ubuntu:ubuntu` no arquivo gerado) para incluir sem erros de `Permission denied` arquivos pertencentes a `root`, como os certificados SSL em `configs/npm/letsencrypt/{live,archive,accounts}` e as chaves ASP.NET DataProtection de Radarr, Sonarr, Prowlarr e Jellyfin.
5. **Religamento Garantido:** O Docker é religado instantaneamente após a compactação (mesmo em caso de falha do `tar`).
6. **Nuvem (Blindagem Anti-429):** O `rclone copy` envia o arquivo para `gdrive:Homelab_Backups` utilizando `--drive-chunk-size 128M --tpslimit 2 --retries 5 --low-level-retries 10 --retries-sleep 30s`, reduzindo drasticamente o número de requisições à API do Google Drive a partir de IPs de datacenter e evitando erros `HTTP 429`.
7. **Faxina:** O Rclone deleta do Google Drive backups com mais de 7 dias usando `--max-depth 1`, mantendo isoladas as retenções de `Homelab_Backups/` e `Homelab_Backups/OpenWebUI/`.

---

## 🆘 Guia de Restauração (Como reviver o servidor)

Se você perdeu tudo e está olhando para um servidor ou PC completamente "cru" e recém-formatado, siga estes passos para clonar a infraestrutura anterior:

### Passo 1: Preparar o Terreno (Requisitos Básicos)
No novo servidor (Oracle, AWS, PC Local), instale as ferramentas base:
1. Instale o **Docker** e o **Docker Compose**.
2. Instale o **Rclone**.
3. Configure o Rclone executando `rclone config` e reconecte a sua conta do Google Drive com o exato mesmo nome de antes (`gdrive`).

### Passo 2: O Resgate
Navegue até a pasta onde deseja reconstruir a infraestrutura (recomendado `/home/ubuntu` na Oracle, ou na sua pasta de usuário local).

1. Crie a pasta de destino temporária:
   ```bash
   mkdir -p /home/ubuntu/backups
   ```
2. Puxe o último backup do seu Google Drive via Rclone:
   ```bash
   rclone copy gdrive:Homelab_Backups /home/ubuntu/backups
   ```
   *(Caso não queira usar o comando rclone, você pode simplesmente baixar o `.tar.gz` pelo aplicativo do Google Drive no seu celular/PC e enviar para a máquina via app cliente SSH como o Termux ou SFTP).*

### Passo 3: A Ressurreição
Com o arquivo `.tar.gz` em mãos, vamos desempacotar:

1. Extraia o conteúdo na raiz do seu usuário:
   ```bash
   tar -xzvf /home/ubuntu/backups/homelab_backup_DATA_AQUI.tar.gz -C /home/ubuntu/
   ```
2. Isso criará automaticamente a pasta `/home/ubuntu/configs` com tudo lá dentro intacto (incluindo certificados SSL do NPM e chaves ASP.NET).
   - *(Opcional — Open-WebUI)* Como o `open-webui` é backupeado separadamente às `04:30`, para restaurá-lo também, baixe o arquivo mais recente de `gdrive:Homelab_Backups/OpenWebUI` e extraia com `tar -xzvf openwebui_backup_DATA_AQUI.tar.gz -C /home/ubuntu/configs/`.
3. Entre na pasta e ligue a infraestrutura:
   ```bash
   cd /home/ubuntu/configs
   docker compose up -d
   ```

> [!TIP]
> **A Mágica:** Neste exato momento, o Docker fará o download da internet das "carcaças" dos aplicativos mais atualizados e injetará nelas o "cérebro" que acabamos de extrair do backup. Tudo subirá no ar perfeitamente, sem necessidade de refazer login em contas ou reconfigurar indexadores no Prowlarr.

### Passo 4: Ajustes Finais de Rede (Pós-Restauração)
Como você mudou de máquina, a única coisa que realmente mudou foi o seu endereço na rede. Faça o seguinte check-up:

- **DuckDNS:** Se o novo servidor tiver um IP Público diferente da Oracle original, o contêiner do DuckDNS vai automaticamente atualizar seu domínio (`yourdomain.duckdns.org`) em menos de 5 minutos, apontando para a nova máquina. Apenas aguarde.
- **Tailscale:** O Tailscale no novo servidor precisará ser logado e autenticado novamente. Rode `sudo tailscale up` na máquina nova para ingressá-la na sua malha. *Atenção:* Como o IP `100.x.x.x` da máquina nova será diferente da antiga, você deve abrir o `docker-compose.yml`, procurar onde estava o IP `100.x.x.x` antigo nas portas expostas e substituir pelo seu NOVO IP do Tailscale, rodando `docker compose up -d` em seguida para aplicar a mudança.
- **Montagem do Google Drive:** Lembre-se de configurar a montagem contínua do Google Drive (o script de Rclone mount) no servidor novo, pois o Jellyfin precisa da pasta `/home/ubuntu/GoogleDrive` pronta para ler os filmes.
- **Porteiro Inteligente Blackhole (`blackhole-gatekeeper.service`):** Após extrair o backup (que restaura `/home/ubuntu/blackhole_gatekeeper/`), reinstale e ative o serviço systemd na máquina nova:
  ```bash
  sudo cp /home/ubuntu/blackhole_gatekeeper/blackhole-gatekeeper.service /etc/systemd/system/
  sudo systemctl daemon-reload
  sudo systemctl enable --now blackhole-gatekeeper.service
  ```
- **Imagem local `torrent-indexer:module195`:** Se a máquina nova ainda não tiver a imagem Docker local buildada, clone o fork `https://github.com/module195/torrent-indexer.git` em `/home/ubuntu/torrent-indexer-src` e rode `cd /home/ubuntu/configs && docker compose build torrent-indexer && docker compose up -d torrent-indexer`.
- **Lista de servidores PIA no Gluetun (Cold-Start):** Os túneis `gluetun-*` possuem `UPDATER_PERIOD=360h` e volumes `/home/ubuntu/configs/gluetun-*`, além da **renovação semanal automática integrada ao `backup_configs.sh` todo domingo** (executada antes da parada/reinício dos contêineres, compensando o fato de o restart diário das 04:00 zerar o timer interno de 15 dias). Caso um túnel fique `unhealthy` com `EHOSTUNREACH` / `TLS handshake failed` antes da próxima janela semanal (o que impede o Jellyseerr/Fladder de consultar o TMDB), force a atualização manual dos servidores da PIA e reinicie os túneis:
  ```bash
  docker run --rm -v /home/ubuntu/configs/gluetun-us:/gluetun qmcgaw/gluetun update -providers "private internet access" -minratio 0.5
  sudo cp -a /home/ubuntu/configs/gluetun-us/servers/"private internet access.json" /home/ubuntu/configs/gluetun-us/servers/manifest.json /home/ubuntu/configs/gluetun-nl/servers/
  sudo cp -a /home/ubuntu/configs/gluetun-us/servers/"private internet access.json" /home/ubuntu/configs/gluetun-us/servers/manifest.json /home/ubuntu/configs/gluetun-uk/servers/
  cd /home/ubuntu/configs && docker compose up -d --force-recreate gluetun-us gluetun-nl gluetun-uk && docker compose up -d --force-recreate brazuca-proxy
  ```

---

## 📱 Recuperação do Worker Android (Termux)

Se o celular que funciona como worker (Motorola E7+) precisar ser restaurado — seja por formatação, falha no sistema, ou migração para outro dispositivo — existem **duas estratégias** de restore, dependendo se o Termux está ou não instalado.

### Pré-requisito comum: Backup descompactado no celular

Ambos os scripts esperam encontrar o backup extraído em `/sdcard/Download/TermuxBackup/`. O backup semanal automático (domingos às 03:00) salva o snapshot em `gdrive:Blackhole/Backups_Termux/`. Para extrair:

```bash
# No celular, baixe o snapshot mais recente do Google Drive
# e extraia para a pasta esperada:
mkdir -p /sdcard/Download/TermuxBackup
tar -xzvf termux-snapshot-YYYY-MM-DD_HH-MM.tar.gz -C /sdcard/Download/TermuxBackup/
```

### Estratégia 1: `restore.sh` — Recuperação total (sem Termux)

**Quando usar:** Celular formatado, Termux **não está instalado**, ou você está partindo do zero absoluto (acesso via ADB shell ou recovery customizado).

**Shebang:** `#!/system/bin/sh` — roda fora do ambiente Termux, exportando manualmente o prefixo.

**O que ele faz:**
1. Define `$PREFIX` apontando para `/data/data/com.termux/files/usr`
2. Copia `.ssh`, `.config`, `.termux`, scripts `.sh`, `.py` e `templates/` para o home do Termux
3. Instala todos os pacotes: `openssh`, `python`, `transmission`, `tailscale`, `rclone`, `tmux`, `termux-services`, `jq`
4. Instala o **wrapper anti-zumbi** do Transmission
5. Instala pacotes Python: `flask`, `requests`
6. Ao final, **inicia todos os serviços**: `termux-wake-lock` → `start-proxy` → `start_servers.sh`

```bash
# Executar via ADB shell (conectado por USB ou WiFi):
adb shell
cd /sdcard/Download/TermuxBackup
sh restore.sh
```

### Estratégia 2: `restore2.sh` — Recuperação parcial (com Termux)

**Quando usar:** O Termux **já está instalado** e funcionando, mas os scripts/configs foram perdidos ou corrompidos. Ideal para recuperação rápida onde você quer fazer o grosso do trabalho via SSH depois.

**Shebang:** Nenhum — roda **dentro** do ambiente Termux, usando `~` e as variáveis de ambiente já configuradas.

**O que ele faz:**
1. Copia os mesmos arquivos do backup usando caminhos relativos (`~`)
2. Instala os mesmos pacotes e wrapper anti-zumbi
3. Instala os pacotes Python
4. Ao final, **inicia apenas o SSHD**, permitindo que você se conecte remotamente e termine a configuração manualmente

```bash
# Executar de dentro do Termux (app aberto no celular):
cd /sdcard/Download/TermuxBackup
bash restore2.sh
# Depois, de outro dispositivo na rede Tailscale:
ssh worker
# E finalizar com start_servers.sh para subir todos os serviços
```

### Resumo das diferenças

| | `restore.sh` | `restore2.sh` |
|---|---|---|
| **Contexto** | Fora do Termux (ADB/recovery) | Dentro do Termux |
| **Shebang** | `#!/system/bin/sh` | Nenhum |
| **Caminhos** | Absolutos (`$PREFIX/../home/`) | Relativos (`~`) |
| **Serviços ao final** | Todos (proxy + workers + transmission) | Apenas SSH |
| **Uso típico** | Celular zerado, reconstrução total | Scripts perdidos, recuperação rápida |

### Configuração e Recuperação da PIA VPN no Android

Ao reconfigurar o app da **Private Internet Access (PIA)** no Android após uma restauração, valide as configurações abaixo:
- **Sistema Android (`Configurações → Rede e Internet → VPN → PIA`):** ativar **VPN sempre ativa** (`always_on_vpn_app`) e **Bloquear conexões sem VPN** (`always_on_vpn_lockdown=1` — Kill Switch de kernel).
- **Exceção de bateria (Doze):** colocar a PIA na whitelist de economia de energia via root:
  ```bash
  su -c "dumpsys deviceidle whitelist +com.privateinternetaccess.android"
  ```
- **Protocolo:** `WireGuard` (região `Brazil`).
- **General (`Settings → General`):** ativar **Launch on System Startup**, **Connect on Launch** e **Connect on app update** (permite reconexão automática sem toque na tela após reboot ou `am force-stop` do watchdog).
- **Networks (`Settings → Networks`):**
  - **DNS:** configurar **DNS personalizado** com `1.1.1.1` (primário) e `1.0.0.1` (secundário). As consultas continuam 100% dentro do túnel `tun0` (com DNS-over-TLS), evitando falhas/respostas `REFUSED` do DNS interno `10.0.0.243` da PIA Brasil.
  - **Request Port Forwarding:** ativado.
  - **Allow LAN Traffic:** ativado (mantém o SSH local pela rede Wi-Fi na porta `8022` acessível mesmo com a VPN conectada, via `ssh worker-lan` em `192.168.0.3:8022`, como contingência caso o Tailscale caia).

> [!TIP]
> **Auto-cura automática escalonada (`vpn_watchdog.sh`) e recuperação manual:**
> O script `vpn_watchdog.sh` (integrado ao `loop.sh`) monitora continuamente a saúde do `tun0` (conectividade, DNS e vazamento de interfaces `tun*` zumbis), aplica recuperação escalonada em 3 níveis mantendo o Kill Switch ativo (**Nível 1:** `force-stop` + *Connect on Launch*/toque; **Nível 2:** reset de Wi-Fi `svc wifi` + Nível 1; **Nível 3:** *region bounce* `AR → BR` via `uiautomator`, mantendo contingência em `AR` com retorno automático a `BR` após 1h) e executa um reinício preventivo semanal aos domingos às 04:00. Para diagnóstico ou recuperação manual sob demanda:
> ```bash
> bash ~/vpn_watchdog.sh --status          # Consulta saúde do túnel, FDs, escalonamento e Kill Switch
> bash ~/vpn_watchdog.sh --force-refresh   # Encerra (am force-stop) e reconecta a PIA de forma limpa
> ```

---

## 🖥️ Configurações de BIOS e Wake-on-LAN (PC Desktop)

Se a bateria da placa-mãe (CR2032) zerar, ocorrer uma queda abrupta de energia ou a BIOS resetar para os padrões de fábrica, siga esta tabela para reativar o Wake-on-LAN (WOL) e a recuperação automática de energia na placa-mãe **MSI H310M PRO-M2 (MS-7B28)** com placa de rede integrada **Intel I219-V**:

### 1. `Settings \ Advanced \ Wake Up Event Setup`
| Opção | Valor | Finalidade |
|---|---|---|
| **`Wake Up Event By`** | **`[BIOS]`** | **Obrigatório.** Se estiver em `[OS]`, a placa-mãe ignora o sinal de rede para ligar quando desligada. |
| **`Resume By Onboard Intel LAN`** | **`[Enabled]`** | **Obrigatório.** Habilita a escuta do Magic Packet pelo chip de rede Intel integrado (I219-V). |
| **`Resume By PCI-E Device`** | **`[Disabled]`** | **Obrigatório.** Evita que a placa de vídeo AMD Radeon (PEG0 / amdgpu) trave ao desligar o PC. |
| `Resume By RTC Alarm` | `[Disabled]` | Evita inicializações automáticas por timer. |
| `Resume By USB Device` | `[Disabled]` | Evita que o PC ligue por toque acidental em mouse/teclado. |

### 2. `Settings \ Advanced \ Power Management Setup`
| Opção | Valor | Finalidade |
|---|---|---|
| **`ErP Ready`** | **`[Disabled]`** | **Obrigatório.** Se estiver `[Enabled]`, corta a alimentação de standby (+5VSB), apagando a placa de rede com o PC desligado. |
| **`Restore after AC Power Loss`** | **`[Power On]`** ou **`[Last State]`** | Faz o PC ligar sozinho assim que a energia da tomada voltar após o no-break descarregar. |

### 3. `Settings \ Boot`
| Opção | Valor | Finalidade |
|---|---|---|
| **`Fast Boot` / `MSI Fast Boot`** | **`[Disabled]`** | Garante que o hardware de rede seja inicializado apropriadamente em todos os desligamentos. |

> [!TIP]
> **Diagnóstico Rápido pelos LEDs:**
> Com o PC desligado (mas conectado à tomada/no-break), olhe para a porta RJ-45 na traseira do PC:
> - **LED aceso (verde/laranja):** Hardware pronto e em escuta.
> - **LED 100% apagado:** Falha de alimentação em standby — a BIOS perdeu as configurações acima (ou ErP está ativado).

