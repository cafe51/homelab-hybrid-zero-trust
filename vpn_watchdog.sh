#!/data/data/com.termux/files/usr/bin/bash
# ==============================================================================
# VPN Auto-Heal Watchdog (PIA VPN + Android Kill Switch)
# ==============================================================================
# Monitora a saude real do tunel PIA VPN no Edge Worker Android:
#   1. Interface tun* ativa (UP)
#   2. Vazamento de tuneis/descritores /dev/tun zumbis (> 1 interface tun* ou > 1 FD)
#   3. Conectividade real IPv4 + resolucao DNS atraves do tunel (como usuario Termux)
#
# Modos de uso:
#   bash $HOME/vpn_watchdog.sh                  # Verificacao continua (via loop.sh)
#   bash $HOME/vpn_watchdog.sh --force-refresh  # Reinicio preventivo semanal
#   bash $HOME/vpn_watchdog.sh --status         # Imprime status atual sem alterar nada
#
# Seguranca: o Kill Switch nativo do Android (always_on_vpn_lockdown=1) permanece
# ativo durante todo o am force-stop, impedindo qualquer vazamento de trafego P2P.
# ==============================================================================

export PATH=/data/data/com.termux/files/usr/bin:$PATH
export HOME=/data/data/com.termux/files/home

PIA_PKG="com.privateinternetaccess.android"
PIA_ACTIVITY="com.privateinternetaccess.android/com.kape.vpn.MainActivity"

LOG_FILE="$HOME/vpn_watchdog.log"
LOCK_FILE="$HOME/vpn_watchdog.lock"
FAIL_FILE="$HOME/.vpn_watchdog_fails"
LAST_RESTART_FILE="$HOME/.vpn_watchdog_last_restart"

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

recover_pia() {
    local reason="$1"
    local now
    now=$(date +%s)

    if ! check_wlan_internet; then
        log "[SKIP] Internet residencial (wlan0) indisponivel; adiando recuperacao da PIA ($reason)."
        return 1
    fi

    local ks
    ks=$(su -c "settings get secure always_on_vpn_lockdown" 2>/dev/null | tr -d '\r\n')
    log "[HEAL] Iniciando recuperacao limpa da PIA (motivo: $reason | KillSwitch=${ks:-unknown})..."

    su -c "dumpsys deviceidle whitelist +$PIA_PKG >/dev/null 2>&1 || true"
    su -c "am force-stop $PIA_PKG"
    sleep 3
    su -c "am start -n $PIA_ACTIVITY >/dev/null 2>&1"

    # Aguardar auto-conexao (Connect on Launch funciona com a tela apagada)
    local i connected=0
    for i in 1 2 3 4 5 6 7 8; do
        sleep 2
        get_tun_counts
        if [ "$TUN_UP" -eq 1 ] && [ "$TUN_TOTAL" -eq 1 ]; then
            connected=1
            break
        fi
    done

    # Fallback de toque caso Connect on Launch nao tenha disparado
    if [ "$connected" -eq 0 ]; then
        fallback_tap_connect
        for i in 1 2 3 4 5 6; do
            sleep 2
            get_tun_counts
            if [ "$TUN_UP" -eq 1 ] && [ "$TUN_TOTAL" -eq 1 ]; then
                connected=1
                break
            fi
        done
    fi

    echo "$now" > "$LAST_RESTART_FILE"

    if [ "$connected" -eq 1 ]; then
        sleep 3
        if check_vpn_connectivity; then
            echo 0 > "$FAIL_FILE"
            log "[OK] PIA recuperada com sucesso (tun0 UP, DNS/HTTPS operacionais)."
            trim_log
            return 0
        else
            log "[WARN] PIA subiu tun0, mas verificacao de conectividade/DNS ainda falhou."
            trim_log
            return 1
        fi
    else
        get_tun_counts
        log "[ERR] Falha ao subir tun0 apos reinicio da PIA (tun_up=$TUN_UP, tun_total=$TUN_TOTAL)."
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
    pia_info=$(su -c "PID=\$(pidof $PIA_PKG | awk '{print \$1}'); FDS=\$(ls -la /proc/\$PID/fd 2>/dev/null | grep -c /dev/tun || echo 0); KS=\$(settings get secure always_on_vpn_lockdown 2>/dev/null); echo \"pid=\${PID:-none} tun_fds=\$FDS killswitch=\$KS\"" 2>/dev/null)
    echo "tun_up=$TUN_UP tun_total=$TUN_TOTAL connectivity=$conn fails=$fails $pia_info"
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
    recover_pia "reinicio preventivo semanal"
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
    # Saudavel: zera contador silenciosamente (zero chamadas su no caminho feliz)
    prev_fails=$(cat "$FAIL_FILE" 2>/dev/null || echo 0)
    if [ "$prev_fails" -gt 0 ]; then
        echo 0 > "$FAIL_FILE"
        log "[OK] Tunel PIA voltou ao normal (contador de falhas zerado)."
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
    # Se o Wi-Fi/ISP estava fora, mantem contador em threshold-1 para recuperar
    # imediatamente assim que a internet residencial voltar
    echo $((threshold - 1)) > "$FAIL_FILE"
fi
