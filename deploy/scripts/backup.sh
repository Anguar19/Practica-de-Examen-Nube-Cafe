#!/usr/bin/env bash
# Respaldo completo: PostgreSQL (microservicios) + MariaDB (legado).
set -euo pipefail
DEST="${1:-$HOME/cafe-aurora/backups}"
NS=aurora
K="sudo k3s kubectl"
STAMP=$(date +%Y%m%d-%H%M%S)
mkdir -p "$DEST"

POD=$($K -n $NS get pod -l app=postgres -o jsonpath='{.items[0].metadata.name}')
USR=$($K -n $NS get secret aurora-db-secret -o jsonpath='{.data.POSTGRES_USER}' | base64 -d)
DB=$($K -n $NS get secret aurora-db-secret  -o jsonpath='{.data.POSTGRES_DB}'   | base64 -d)

echo "[1/3] pg_dump de $DB desde el pod $POD..."
$K -n $NS exec "$POD" -- pg_dump -U "$USR" -d "$DB" -Fc > "$DEST/postgres-$STAMP.dump"

echo "[2/3] mysqldump del inventario legado..."
sudo mysqldump --single-transaction legacy_inventario > "$DEST/mariadb-$STAMP.sql"

echo "[3/3] Verificando integridad..."
ls -lh "$DEST/postgres-$STAMP.dump" "$DEST/mariadb-$STAMP.sql"
sha256sum "$DEST/postgres-$STAMP.dump" "$DEST/mariadb-$STAMP.sql" | tee "$DEST/checksums-$STAMP.txt"
echo "Respaldo completado: $STAMP  (RPO objetivo: 24 h)"
