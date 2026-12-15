#!/bin/bash
CONFIG_DIR="/home/ubuntu/configs/open-webui"
BACKUP_DIR="/home/ubuntu/backups"
RCLONE_DEST="gdrive:Homelab_Backups/OpenWebUI"
DATE=$(date +%F_%H-%M)
ARCHIVE_NAME="openwebui_backup_${DATE}.tar.gz"

echo "======================================"
echo "Iniciando Backup do OpenWebUI: $DATE"
echo "======================================"

mkdir -p "$BACKUP_DIR"

echo "Parando o conteiner open-webui..."
cd /home/ubuntu/configs || exit 1
docker compose stop open-webui

echo "Compactando a pasta de configuracoes..."
cd /home/ubuntu/configs || exit 1
tar -czf "$BACKUP_DIR/$ARCHIVE_NAME" open-webui/
TAR_RC=$?

echo "Religando o conteiner open-webui..."
cd /home/ubuntu/configs || exit 1
docker compose start open-webui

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
