#!/usr/bin/env bash
# ==============================================================================
# Script Update Cepat - SIAKAD YAPI
#
# Topologi (sejak 2026-09-22, lihat ../infra/inventory.yml):
#   siakad-app-1  10.20.30.21  (publik 139.190.97.177)  web + queue + SCHEDULER, server NFS storage
#   siakad-app-2  10.20.30.22  (publik 139.190.97.178)  web + queue saja
# Keduanya dicapai lewat WireGuard (wg0) - SSH publik ditutup. Database di
# cluster Patroni bersama, jadi migrasi cukup jalan SEKALI (dari app-1).
#
# Scheduler hanya di app-1: docker-compose.prod.yml menaruh service
# `scheduler` di profile "scheduler", dan cuma .env app-1 yang berisi
# COMPOSE_PROFILES=scheduler. Script ini tidak pernah menyebut `scheduler`
# secara eksplisit - menyebut nama service profil akan menyalakannya.
#
# Pemakaian (dari lokal/macOS, setelah commit + push):
#   bash update.sh            # deploy ke kedua node
#   bash update.sh app-1      # satu node saja (app-1 / app-2)
#
# Server lama (103.94.239.109, box Odoo) TIDAK lagi dipakai Siakad.
# ==============================================================================
set -euo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m'

COMPOSE="docker compose -f docker-compose.prod.yml"

# ==============================================================================
# ALUR SERVER: dipanggil lewat SSH oleh alur lokal di bawah.
#   bash update.sh --server-only <primary|secondary>
# ==============================================================================
if [ "${1:-}" == "--server-only" ]; then
    ROLE="${2:-secondary}"
    cd "$(dirname "${BASH_SOURCE[0]}")"

    echo "================================================================="
    echo -e "${BOLD}${CYAN}  UPDATE SIAKAD DI $(hostname) (${ROLE})${NC}"
    echo "================================================================="

    # Guard: scheduler wajib di primary, terlarang di secondary.
    PROFILES=$(grep -E '^COMPOSE_PROFILES=' .env | cut -d= -f2- || true)
    if [ "$ROLE" == "primary" ] && [[ "$PROFILES" != *scheduler* ]]; then
        echo -e "${RED}[ERROR] .env node primary tidak berisi COMPOSE_PROFILES=scheduler - scheduler akan mati.${NC}"
        exit 1
    fi
    if [ "$ROLE" == "secondary" ] && [[ "$PROFILES" == *scheduler* ]]; then
        echo -e "${RED}[ERROR] .env node secondary berisi COMPOSE_PROFILES=scheduler - scheduler akan jalan dobel.${NC}"
        exit 1
    fi

    echo -e "${CYAN}[1/6] Build image (service sesuai profile aktif)...${NC}"
    $COMPOSE build

    echo -e "${CYAN}[2/6] Recreate container...${NC}"
    $COMPOSE up -d --remove-orphans

    echo -e "${CYAN}[3/6] Sinkron aset statis ke volume siakad-laravel-public...${NC}"
    LARAVEL_IMAGE=$($COMPOSE images -q laravel)
    PUBLIC_VOL=$(docker volume ls -q | grep "siakad-laravel-public" | head -n 1 || true)
    if [ -n "$LARAVEL_IMAGE" ] && [ -n "$PUBLIC_VOL" ]; then
        docker run --rm -v "${PUBLIC_VOL}:/target" "$LARAVEL_IMAGE" cp -rf /var/www/public/. /target/ 2>/dev/null || true
    fi

    if [ "$ROLE" == "primary" ]; then
        echo -e "${CYAN}[4/6] Migrasi database (sekali, dari primary)...${NC}"
        $COMPOSE exec -T laravel php artisan migrate --force
    else
        echo -e "${CYAN}[4/6] Migrasi dilewati (sudah dijalankan primary).${NC}"
    fi

    echo -e "${CYAN}[5/6] Refresh cache Laravel, restart queue worker & nginx...${NC}"
    $COMPOSE exec -T laravel php artisan config:cache
    $COMPOSE exec -T laravel php artisan route:cache
    $COMPOSE exec -T laravel php artisan view:cache || true
    $COMPOSE exec -T laravel php artisan queue:restart || true
    $COMPOSE restart nginx

    echo -e "${CYAN}[6/6] Status container:${NC}"
    $COMPOSE ps
    exit 0
fi

# ==============================================================================
# ALUR LOKAL (macOS)
# ==============================================================================
SERVER_USER="pmb-siakad"
REMOTE_DIR="/home/pmb-siakad/siakad-app"
# Urutan penting: primary dulu supaya migrasi selesai sebelum secondary restart.
declare -a NODES=("app-1:10.20.30.21:primary" "app-2:10.20.30.22:secondary")

SSH_KEY="${SSH_KEY:-${HOME}/Adi/SSH/y4p1.pem}"
LOCAL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ONLY="${1:-}"

if [ ! -f "$SSH_KEY" ]; then
    echo -e "${RED}[ERROR] SSH key tidak ditemukan: $SSH_KEY${NC}"
    exit 1
fi
chmod 600 "$SSH_KEY" 2>/dev/null || true
SSH_OPTS=(-i "$SSH_KEY" -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10)

if [ -n "$(git -C "$LOCAL_DIR" status --porcelain --untracked-files=no)" ]; then
    echo -e "${YELLOW}[PERINGATAN] Ada perubahan yang belum di-commit - commit & push dulu sebelum deploy.${NC}"
    read -r -p "Tetap lanjut? (y/N) " ans
    [ "$ans" == "y" ] || exit 1
fi

for entry in "${NODES[@]}"; do
    IFS=: read -r NAME HOST ROLE <<< "$entry"
    if [ -n "$ONLY" ] && [ "$ONLY" != "$NAME" ]; then
        continue
    fi

    echo "================================================================="
    echo -e "${BOLD}${CYAN}  SIAKAD UPDATE -> siakad-${NAME} (${HOST}, ${ROLE})${NC}"
    echo "================================================================="

    if ! ssh "${SSH_OPTS[@]}" -o BatchMode=yes "${SERVER_USER}@${HOST}" true 2>/dev/null; then
        echo -e "${RED}[ERROR] ${HOST} tidak terjangkau - WireGuard (wg0) laptop sudah up?${NC}"
        exit 1
    fi

    echo -e "${CYAN}[1/2] rsync kode...${NC}"
    rsync -az --delete \
        -e "ssh ${SSH_OPTS[*]}" \
        --exclude=".git/" \
        --exclude="node_modules/" \
        --exclude="frontend/node_modules/" \
        --exclude="frontend/.next/" \
        --exclude="vendor/" \
        --exclude=".env" \
        --exclude=".env.local" \
        --exclude="frontend/.env.local" \
        --exclude="docs/secret.md" \
        --exclude="*.pem" \
        --exclude="storage/app/" \
        --exclude="storage/framework/cache/*" \
        --exclude="storage/framework/sessions/*" \
        --exclude="storage/framework/views/*" \
        --exclude="storage/logs/*" \
        --exclude="bootstrap/cache/*.php" \
        --exclude=".phpunit.result.cache" \
        --exclude=".DS_Store" \
        "${LOCAL_DIR}/" "${SERVER_USER}@${HOST}:${REMOTE_DIR}/"

    echo -e "${CYAN}[2/2] Build & restart di server...${NC}"
    ssh "${SSH_OPTS[@]}" -t "${SERVER_USER}@${HOST}" "bash ${REMOTE_DIR}/update.sh --server-only ${ROLE}"
done

echo "================================================================="
echo -e "${BOLD}${GREEN}  UPDATE SELESAI${NC}"
echo "================================================================="
