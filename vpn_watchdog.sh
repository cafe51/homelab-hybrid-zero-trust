#!/data/data/com.termux/files/usr/bin/bash
# ==============================================================================
# VPN Auto-Heal Watchdog (PIA VPN + Android Kill Switch)
# ==============================================================================
# Monitora a saude real do tunel PIA VPN no Edge Worker Android:
#   1. Interface tun* ativa (UP)
#   2. Vazamento de tuneis/descritores /dev/tun zumbis (> 1 interface tun* ou > 1 FD)
#   3. Conectividade real IPv4 + resolucao DNS atraves do tunel (como usuario Termux)
#
# Recuperacao escalonada automatica (sem nunca desativar o Kill Switch):
#   - Nivel 1 (tentativas 1-2): force-stop + start + Connect on Launch / fallback toque
#   - Nivel 2 (tentativa 3, impares >=5): reset do Wi-Fi (svc wifi) + Nivel 1
#   - Nivel 3 (tentativa 4, pares >=6): bounce de regiao (AR -> BR) via UI
#     (se BR continuar indisponivel, mantem contingencia em AR e tenta retornar a cada 1h)
#
# Modos de uso:
#   bash $HOME/vpn_watchdog.sh                  # Verificacao continua (via loop.sh)
#   bash $HOME/vpn_watchdog.sh --force-refresh  # Reinicio preventivo semanal
#   bash $HOME/vpn_watchdog.sh --status         # Imprime status atual sem alterar nada
#
# Seguranca: o Kill Switch nativo do Android (always_on_vpn_lockdown=1) permanece
# ativo durante todo o ciclo, impedindo qualquer vazamento de trafego P2P.
# ==============================================================================

export PATH=/data/data/com.termux/files/usr/bin:$PATH
export HOME=/data/data/com.termux/files/home

PIA_PKG="com.privateinternetaccess.android"
PIA_ACTIVITY="com.privateinternetaccess.android/com.kape.vpn.MainActivity"

LOG_FILE="$HOME/vpn_watchdog.log"
LOCK_FILE="$HOME/vpn_watchdog.lock"
FAIL_FILE="$HOME/.vpn_watchdog_fails"
HEAL_FAILS_FILE="$HOME/.vpn_watchdog_heal_fails"
LAST_RESTART_FILE="$HOME/.vpn_watchdog_last_restart"
FALLBACK_REGION_FILE="$HOME/.vpn_watchdog_on_fallback"

PRIMARY_REGION="BR"
FALLBACK_REGION="AR"
RETURN_PRIMARY_SECONDS=3600

FAIL_THRESHOLD=3      # ~6 min (3 ciclos de 2 min) sem conectividade antes de reiniciar
ZOMBIE_THRESHOLD=2    # ~4 min (2 ciclos) com tuneis tun* vazados antes de reiniciar
COOLDOWN_SECONDS=300  # Intervalo minimo (5 min) entre reinicios automaticos

MODE="${1:-check}"

log() {
    local msg="[$(date '+%Y-%m-%d %H:%M:%S')] $*"
    echo "$msg" >> "$LOG_FILE"
    echo "$msg"
}

trim_log() {
    if [ -f "$LOG_FILE" ]; then
        local lines
        lines=$(wc -l < "$LOG_FILE" 2>/dev/null || echo 0)
        if [ "$lines" -gt 1000 ]; then
            tail -n 500 "$LOG_FILE" > "${LOG_FILE}.tmp" && mv "${LOG_FILE}.tmp" "$LOG_FILE"
        fi
    fi
}

get_tun_counts() {
    local out
    out=$(ip -o link show 2>/dev/null | grep -E '^[0-9]+: tun[0-9]+:')
    if [ -z "$out" ]; then
        TUN_TOTAL=0
        TUN_UP=0
    else
        TUN_TOTAL=$(printf '%s\n' "$out" | wc -l | tr -d ' ')
        TUN_UP=$(printf '%s\n' "$out" | grep -cE '[,<]UP[,>]' || true)
    fi
}

check_vpn_connectivity() {
    curl -4 -fsS --connect-timeout 4 --max-time 6 -o /dev/null https://www.google.com/generate_204 2>/dev/null && return 0
    curl -4 -fsS --connect-timeout 4 --max-time 6 -o /dev/null https://connectivitycheck.gstatic.com/generate_204 2>/dev/null && return 0
    curl -4 -fsS --connect-timeout 4 --max-time 6 -o /dev/null https://cloudflare.com/cdn-cgi/trace 2>/dev/null && return 0
    return 1
}

check_wlan_internet() {
    su -c "ping -c 1 -W 2 -I wlan0 1.1.1.1 >/dev/null 2>&1 || ping -c 1 -W 2 -I wlan0 8.8.8.8 >/dev/null 2>&1" 2>/dev/null
}

wait_for_tunnel() {
    local max_iters="${1:-8}"
    local i
    for i in $(seq 1 "$max_iters"); do
        sleep 2
        get_tun_counts
        if [ "$TUN_UP" -eq 1 ] && [ "$TUN_TOTAL" -eq 1 ]; then
            return 0
        fi
    done
    return 1
}

sleep_screen() {
    su -c "input keyevent KEYCODE_SLEEP" >/dev/null 2>&1 || true
}

find_quick_connect_coords() {
    local target_code="$1"
    local xml
    xml=$(su -c "uiautomator dump /data/local/tmp/pia_wd_ui.xml >/dev/null 2>&1 && cat /data/local/tmp/pia_wd_ui.xml; rm -f /data/local/tmp/pia_wd_ui.xml" 2>/dev/null)
    [ -n "$xml" ] || return 1

    printf '%s' "$xml" | python3 -c "
import sys, re, xml.etree.ElementTree as ET

target = sys.argv[1].strip().upper()
primary = sys.argv[2].strip().upper()
raw = sys.stdin.read().strip()
if not raw:
    sys.exit(1)

try:
    root = ET.fromstring(raw)
except Exception:
    sys.exit(1)

def parse_bounds(b):
    m = re.match(r'^\[(\d+),(\d+)\]\[(\d+),(\d+)\]$', b or '')
    if not m:
        return None
    x1, y1, x2, y2 = map(int, m.groups())
    return (x1 + x2) // 2, (y1 + y2) // 2

# 1. Prefer :QuickConnect:server_* containers matched by descendant label text
for elem in root.iter('node'):
    rid = elem.attrib.get('resource-id', '')
    if ':QuickConnect:server_' in rid:
        texts = [c.attrib.get('text', '').strip().upper() for c in elem.iter('node') if c.attrib.get('text', '').strip()]
        matched = False
        if target == 'ANY_ALT':
            matched = any(t != primary for t in texts)
        else:
            matched = target in texts
        if matched:
            coords = parse_bounds(elem.attrib.get('bounds', ''))
            if coords:
                print(f'{coords[0]} {coords[1]}')
                sys.exit(0)

# 2. Fallback: direct text match on a node (skip ANY_ALT in loose fallback)
if target != 'ANY_ALT':
    for elem in root.iter('node'):
        if elem.attrib.get('text', '').strip().upper() == target:
            coords = parse_bounds(elem.attrib.get('bounds', ''))
            if coords:
                print(f'{coords[0]} {coords[1]}')
                sys.exit(0)

sys.exit(1)
" "$target_code" "$PRIMARY_REGION" 2>/dev/null
}

tap_quick_connect() {
    local target_code="$1"
    su -c "
        input keyevent KEYCODE_WAKEUP
        wm dismiss-keyguard
        am start -n $PIA_ACTIVITY >/dev/null 2>&1
    " >/dev/null 2>&1
    sleep 2

    local coords x y
    coords=$(find_quick_connect_coords "$target_code") || return 1
    set -- $coords
    x="$1"
    y="$2"
    [ -n "$x" ] && [ -n "$y" ] || return 1
    su -c "input tap $x $y" >/dev/null 2>&1
}

fallback_tap_connect() {
    log "[WARN] Connect on Launch nao subiu tun0 a tempo; tentando fallback via UI..."
    su -c '
        input keyevent KEYCODE_WAKEUP
        wm dismiss-keyguard
        sleep 1
        am start -n com.privateinternetaccess.android/com.kape.vpn.MainActivity >/dev/null 2>&1
        sleep 2
        uiautomator dump /data/local/tmp/pia_wd_ui.xml >/dev/null 2>&1
        BOUNDS=$(grep -oE "content-desc=\"Toggle connection button:Connect to VPN\"[^>]*bounds=\"\[[0-9]+,[0-9]+\]\[[0-9]+,[0-9]+\]\"" /data/local/tmp/pia_wd_ui.xml | grep -oE "\[[0-9]+,[0-9]+\]\[[0-9]+,[0-9]+\]" | head -n 1)
        if [ -n "$BOUNDS" ]; then
            COORDS=$(echo "$BOUNDS" | tr -d "[]" | tr "," " ")
            set -- $COORDS
            X=$(( ($1 + $3) / 2 ))
            Y=$(( ($2 + $4) / 2 ))
            input tap "$X" "$Y"
        fi
        rm -f /data/local/tmp/pia_wd_ui.xml
        sleep 1
        input keyevent KEYCODE_SLEEP
    ' >/dev/null 2>&1
}

reset_wifi_wlan0() {
    log "[HEAL][L2] Reiniciando Wi-Fi (wlan0) para limpar sockets/DNS do Android..."
    su -c "svc wifi disable" >/dev/null 2>&1
    sleep 4
    su -c "svc wifi enable" >/dev/null 2>&1

    local i
    for i in $(seq 1 15); do
        sleep 2
        if check_wlan_internet; then
            log "[HEAL][L2] Wi-Fi (wlan0) restabelecido apos ${i}x2s."
            return 0
        fi
    done
    log "[WARN][L2] Wi-Fi (wlan0) nao respondeu dentro de 30s apos reset."
    return 1
}

level1_restart_and_connect() {
    su -c "dumpsys deviceidle whitelist +$PIA_PKG >/dev/null 2>&1 || true"
    su -c "am force-stop $PIA_PKG"
    sleep 3
    su -c "am start -n $PIA_ACTIVITY >/dev/null 2>&1"

    local connected=0
    if wait_for_tunnel 8; then
        connected=1
    else
        fallback_tap_connect
        if wait_for_tunnel 6; then
            connected=1
        fi
    fi

    if [ "$connected" -eq 1 ]; then
        sleep 3
        if check_vpn_connectivity; then
            return 0
        fi
        log "[WARN] PIA subiu tun0, mas verificacao de conectividade/DNS ainda falhou."
        return 1
    fi

    get_tun_counts
    log "[ERR] Falha ao subir tun0 apos reinicio da PIA (tun_up=$TUN_UP, tun_total=$TUN_TOTAL)."
    return 1
}

level3_region_bounce() {
    log "[HEAL][L3] Executando bounce de regiao (${FALLBACK_REGION} -> ${PRIMARY_REGION}) para renovar estado WireGuard..."
    su -c "dumpsys deviceidle whitelist +$PIA_PKG >/dev/null 2>&1 || true"
    su -c "am force-stop $PIA_PKG"
    sleep 3
    su -c "am start -n $PIA_ACTIVITY >/dev/null 2>&1"
    sleep 4

    local used_fallback="$FALLBACK_REGION"
    if ! tap_quick_connect "$FALLBACK_REGION"; then
        if tap_quick_connect "ANY_ALT"; then
            used_fallback="alternativa"
        else
            log "[ERR][L3] Nao foi possivel localizar regiao alternativa no Quick Connect da PIA."
            sleep_screen
            return 1
        fi
    fi

    if wait_for_tunnel 8 && sleep 3 && check_vpn_connectivity; then
        log "[HEAL][L3] Tunel estabelecido em ${used_fallback}; tentando retornar para ${PRIMARY_REGION}..."
        if tap_quick_connect "$PRIMARY_REGION"; then
            sleep 2
            if wait_for_tunnel 8 && sleep 3 && check_vpn_connectivity; then
                sleep_screen
                rm -f "$FALLBACK_REGION_FILE"
                log "[OK] PIA recuperada em ${PRIMARY_REGION} apos bounce de regiao."
                return 0
            fi
        fi

        log "[WARN][L3] ${PRIMARY_REGION} ainda indisponivel; reconectando em ${FALLBACK_REGION} como contingencia..."
        if tap_quick_connect "$FALLBACK_REGION" || tap_quick_connect "ANY_ALT"; then
            if wait_for_tunnel 8 && sleep 3 && check_vpn_connectivity; then
                sleep_screen
                date +%s > "$FALLBACK_REGION_FILE"
                log "[WARN] Mantido temporariamente em ${FALLBACK_REGION} (retorno automatico a ${PRIMARY_REGION} em 1h)."
                return 0
            fi
        fi
    fi

    sleep_screen
    get_tun_counts
    log "[ERR][L3] Bounce de regiao falhou (tun_up=$TUN_UP, tun_total=$TUN_TOTAL)."
    return 1
}

try_return_primary_region() {
    if pgrep -f "backup_termux.sh" >/dev/null 2>&1; then
        return 0
    fi
    log "[INFO] Tentando retorno automatico da regiao de contingencia (${FALLBACK_REGION}) para ${PRIMARY_REGION}..."
    if tap_quick_connect "$PRIMARY_REGION"; then
        sleep 2
        if wait_for_tunnel 8 && sleep 3 && check_vpn_connectivity; then
            rm -f "$FALLBACK_REGION_FILE"
            sleep_screen
            log "[OK] Retorno automatico para ${PRIMARY_REGION} concluido."
            trim_log
            return 0
        fi
    fi

    log "[WARN] ${PRIMARY_REGION} ainda indisponivel; permanecendo em ${FALLBACK_REGION} por mais 1h."
    tap_quick_connect "$FALLBACK_REGION" || tap_quick_connect "ANY_ALT" || true
    wait_for_tunnel 8 || true
    sleep_screen
    date +%s > "$FALLBACK_REGION_FILE"
    trim_log
    return 1
}

recover_pia() {
    local reason="$1"
    local force_level="${2:-}"
    local now
    now=$(date +%s)

    if ! check_wlan_internet; then
        log "[SKIP] Internet residencial (wlan0) indisponivel; adiando recuperacao da PIA ($reason)."
        return 1
    fi

    local ks heal_fails attempt level ok=0
    ks=$(su -c "settings get secure always_on_vpn_lockdown" 2>/dev/null | tr -d '\r\n')
    heal_fails=$(cat "$HEAL_FAILS_FILE" 2>/dev/null || echo 0)
    attempt=$((heal_fails + 1))

    if [ "$force_level" = "1" ]; then
        level=1
    elif [ "$attempt" -le 2 ]; then
        level=1
    elif [ "$attempt" -eq 3 ]; then
        level=2
    elif [ "$attempt" -eq 4 ]; then
        level=3
    elif [ $((attempt % 2)) -eq 1 ]; then
        level=2
    else
        level=3
    fi

    log "[HEAL][L${level}] Iniciando recuperacao da PIA (tentativa=${attempt} | motivo: $reason | KillSwitch=${ks:-unknown})..."

    case "$level" in
        1)
            if level1_restart_and_connect; then
                ok=1
                log "[OK] PIA recuperada com sucesso (Nivel 1 | tun0 UP, DNS/HTTPS operacionais)."
            fi
            ;;
        2)
            if reset_wifi_wlan0; then
                if level1_restart_and_connect; then
                    ok=1
                    log "[OK] PIA recuperada com sucesso apos reset de Wi-Fi (Nivel 2 | tun0 UP, DNS/HTTPS operacionais)."
                fi
            fi
            ;;
        3)
            if level3_region_bounce; then
                ok=1
            fi
            ;;
    esac

    echo "$now" > "$LAST_RESTART_FILE"

    if [ "$ok" -eq 1 ]; then
        echo 0 > "$FAIL_FILE"
        echo 0 > "$HEAL_FAILS_FILE"
        if [ "$force_level" = "1" ] && [ -f "$FALLBACK_REGION_FILE" ]; then
            try_return_primary_region || true
        fi
        trim_log
        return 0
    else
        echo "$attempt" > "$HEAL_FAILS_FILE"
        trim_log
        return 1
    fi
}

# Modo somente leitura (--status) nao precisa de lock
if [ "$MODE" = "--status" ]; then
    get_tun_counts
    conn="FAIL"
    check_vpn_connectivity && conn="OK"
    fails=$(cat "$FAIL_FILE" 2>/dev/null || echo 0)
    heal_fails=$(cat "$HEAL_FAILS_FILE" 2>/dev/null || echo 0)
    fb="none"
    [ -f "$FALLBACK_REGION_FILE" ] && fb="$FALLBACK_REGION"
    pia_info=$(su -c "PID=\$(pidof $PIA_PKG | awk '{print \$1}'); FDS=\$([ -n \"\$PID\" ] && ls -la /proc/\$PID/fd 2>/dev/null | grep -c /dev/tun || true); FDS=\${FDS:-0}; KS=\$(settings get secure always_on_vpn_lockdown 2>/dev/null); echo \"pid=\${PID:-none} tun_fds=\$FDS killswitch=\$KS\"" 2>/dev/null)
    echo "tun_up=$TUN_UP tun_total=$TUN_TOTAL connectivity=$conn fails=$fails heal_fails=$heal_fails fallback=$fb $pia_info"
    exit 0
fi

# Lock exclusivo para evitar execucoes concorrentes
exec 200>"$LOCK_FILE"
flock -n 200 || exit 0

# Modo de reinicio preventivo semanal (--force-refresh)
if [ "$MODE" = "--force-refresh" ]; then
    if pgrep -f "backup_termux.sh" >/dev/null 2>&1; then
        log "[SKIP] backup_termux.sh em execucao; adiando reinicio preventivo semanal da PIA."
        exit 1
    fi
    recover_pia "reinicio preventivo semanal" "1"
    exit $?
fi

# Modo padrao: verificacao leve sem root no caminho feliz
get_tun_counts
CONN_OK=0
if [ "$TUN_UP" -eq 1 ] && [ "$TUN_TOTAL" -eq 1 ]; then
    if check_vpn_connectivity; then
        CONN_OK=1
    fi
fi

if [ "$TUN_UP" -eq 1 ] && [ "$TUN_TOTAL" -eq 1 ] && [ "$CONN_OK" -eq 1 ]; then
    # Saudavel: zera contadores silenciosamente (zero chamadas su no caminho feliz)
    prev_fails=$(cat "$FAIL_FILE" 2>/dev/null || echo 0)
    prev_heal_fails=$(cat "$HEAL_FAILS_FILE" 2>/dev/null || echo 0)
    if [ "$prev_fails" -gt 0 ] || [ "$prev_heal_fails" -gt 0 ]; then
        echo 0 > "$FAIL_FILE"
        echo 0 > "$HEAL_FAILS_FILE"
        log "[OK] Tunel PIA voltou ao normal (contadores de falha zerados)."
    fi

    # Se estiver em regiao de contingencia, tenta retornar ao Brasil apos 1h
    if [ -f "$FALLBACK_REGION_FILE" ]; then
        now=$(date +%s)
        fb_ts=$(cat "$FALLBACK_REGION_FILE" 2>/dev/null || echo 0)
        if [ $((now - fb_ts)) -ge "$RETURN_PRIMARY_SECONDS" ]; then
            try_return_primary_region || true
        fi
    fi
    exit 0
fi

# Falha detectada: identificar motivo e incrementar contador
fails=$(cat "$FAIL_FILE" 2>/dev/null || echo 0)
fails=$((fails + 1))
echo "$fails" > "$FAIL_FILE"

reason="tun_up=$TUN_UP tun_total=$TUN_TOTAL conn_ok=$CONN_OK"
threshold="$FAIL_THRESHOLD"
if [ "$TUN_TOTAL" -gt 1 ]; then
    reason="vazamento de tuneis zumbis ($reason)"
    threshold="$ZOMBIE_THRESHOLD"
fi

log "[ALERTA] Falha $fails/$threshold na PIA VPN ($reason)."

if [ "$fails" -lt "$threshold" ]; then
    trim_log
    exit 0
fi

# Respeitar cooldown minimo entre reinicios
now=$(date +%s)
last_restart=$(cat "$LAST_RESTART_FILE" 2>/dev/null || echo 0)
elapsed=$((now - last_restart))
if [ "$elapsed" -lt "$COOLDOWN_SECONDS" ]; then
    log "[COOLDOWN] Ultimo reinicio ha ${elapsed}s (< ${COOLDOWN_SECONDS}s); aguardando."
    trim_log
    exit 0
fi

if ! recover_pia "$reason"; then
    # Se o Wi-Fi/ISP estava fora ou recuperacao falhou, mantem contador em threshold-1
    # para tentar proximo nivel logo apos o cooldown
    echo $((threshold - 1)) > "$FAIL_FILE"
fi
