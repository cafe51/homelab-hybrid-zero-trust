#!/bin/bash
CONFIG_DIR="/home/ubuntu/configs"
BACKUP_DIR="/home/ubuntu/backups"
RCLONE_DEST="gdrive:Homelab_Backups"
DATE=$(date +%F_%H-%M)
ARCHIVE_NAME="homelab_backup_${DATE}.tar.gz"

echo "======================================"
echo "Iniciando Backup do Homelab: $DATE"
echo "======================================"

mkdir -p "$BACKUP_DIR"

# Atualizacao semanal da lista de servidores PIA (Domingos)
# Evita que o reinicio diario do backup zere o UPDATER_PERIOD=360h interno do Gluetun
if [ "$(date +%w)" -eq 0 ]; then
    echo "Atualizando lista semanal de servidores PIA (Gluetun)..."
    if timeout 90 docker run --rm -v "$CONFIG_DIR/gluetun-us:/gluetun" qmcgaw/gluetun update -providers "private internet access" -minratio 0.5; then
        sudo cp -a "$CONFIG_DIR/gluetun-us/servers/private internet access.json" "$CONFIG_DIR/gluetun-us/servers/manifest.json" "$CONFIG_DIR/gluetun-nl/servers/"
        sudo cp -a "$CONFIG_DIR/gluetun-us/servers/private internet access.json" "$CONFIG_DIR/gluetun-us/servers/manifest.json" "$CONFIG_DIR/gluetun-uk/servers/"
        echo "Lista de servidores PIA atualizada e sincronizada (us/nl/uk)."
    else
        echo "AVISO: Falha ao atualizar lista de servidores PIA (mantendo lista atual)."
    fi
fi

echo "Parando os conteineres Docker..."
cd "$CONFIG_DIR" || exit 1
docker compose stop

echo "Compactando a pasta de configuracoes e o gatekeeper..."
cd /home/ubuntu || exit 1
EXTRA_DIRS=()
[ -d /home/ubuntu/blackhole_gatekeeper ] && EXTRA_DIRS+=(blackhole_gatekeeper/)
sudo tar \
    --exclude="configs/open-webui" \
    --exclude="configs/jellyfin/cache" \
    --exclude="configs/jellyfin/temp" \
    --exclude="configs/jellyfin/data/transcodes" \
    --exclude="configs/jellyfin/data/temp" \
    --exclude="configs/bazarr/cache" \
    -czf "$BACKUP_DIR/$ARCHIVE_NAME" configs/ "${EXTRA_DIRS[@]}"
TAR_RC=$?
sudo chown ubuntu:ubuntu "$BACKUP_DIR/$ARCHIVE_NAME" 2>/dev/null || true

echo "Religando os conteineres Docker..."
cd "$CONFIG_DIR" || exit 1
docker compose start

if [ $TAR_RC -ne 0 ] && [ $TAR_RC -ne 1 ]; then
    echo "ERRO critico na compactacao do backup (status: $TAR_RC)."
    rm -f "$BACKUP_DIR/$ARCHIVE_NAME"
    exit 1
fi

echo "Enviando para o Google Drive..."
rclone copy "$BACKUP_DIR/$ARCHIVE_NAME" "$RCLONE_DEST" \
    --drive-chunk-size 128M \
    --tpslimit 2 \
    --retries 5 \
    --low-level-retries 10 \
    --retries-sleep 30s

if [ $? -eq 0 ]; then
    echo "Upload concluido com sucesso."
    echo "Limpando backup local..."
    rm -f "$BACKUP_DIR/$ARCHIVE_NAME"
    echo "Limpando backups antigos no Google Drive (> 7 dias)..."
    rclone delete --min-age 7d --max-depth 1 "$RCLONE_DEST"
    echo "Backup finalizado com Sucesso!"
else
    echo "ERRO no upload do backup para o Google Drive."
    exit 1
fi
