#!/data/data/com.termux/files/usr/bin/bash
export PATH=/data/data/com.termux/files/usr/bin:$PATH
export HOME=/data/data/com.termux/files/home

while true; do
  DAY=$(date +%w)
  HOUR=$(date +%H)
  TODAY=$(date +%F)

  # Agendamento embutido do Backup Semanal (Domingos às 03:00)
  if [ "$DAY" -eq 0 ] && [ "$HOUR" -eq 03 ]; then
    if [ ! -f "$HOME/.backup_$TODAY" ]; then
      # Limpar marcadores antigos antes de disparar o backup
      find "$HOME" -name ".backup_*" -mtime +2 -exec rm {} \; 2>/dev/null
      touch "$HOME/.backup_$TODAY"
      bash "$HOME/backup_termux.sh" &
    fi
  fi

  # Reinício preventivo semanal da PIA VPN (Domingos às 04:00, após o backup)
  if [ "$DAY" -eq 0 ] && [ "$HOUR" -eq 04 ]; then
    if [ ! -f "$HOME/.vpn_refresh_$TODAY" ]; then
      if [ -f "$HOME/vpn_watchdog.sh" ] && bash "$HOME/vpn_watchdog.sh" --force-refresh; then
        find "$HOME" -name ".vpn_refresh_*" -mtime +2 -exec rm {} \; 2>/dev/null
        touch "$HOME/.vpn_refresh_$TODAY"
      fi
    fi
  fi

  # Watchdog de auto-cura da PIA VPN (túnel, DNS e vazamento de tun* zumbis)
  if [ -f "$HOME/vpn_watchdog.sh" ]; then
    bash "$HOME/vpn_watchdog.sh"
  fi

  bash "$HOME/worker.sh"
  python3 "$HOME/queue_manager.py"
  sleep 120
done
