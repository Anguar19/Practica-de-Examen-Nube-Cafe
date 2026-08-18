#!/usr/bin/env bash
# Restauracion verificable. Uso: ./restore.sh <archivo.dump> [archivo.sql]
set -euo pipefail
DUMP="${1:?Uso: ./restore.sh <postgres-*.dump> [mariadb-*.sql]}"
SQL="${2:-}"
NS=aurora
K="sudo k3s kubectl"

POD=$($K -n $NS get pod -l app=postgres -o jsonpath='{.items[0].metadata.name}')
USR=$($K -n $NS get secret aurora-db-secret -o jsonpath='{.data.POSTGRES_USER}' | base64 -d)
DB=$($K -n $NS get secret aurora-db-secret  -o jsonpath='{.data.POSTGRES_DB}'   | base64 -d)

echo "[1/4] Conteo ANTES de restaurar:"
$K -n $NS exec "$POD" -- psql -U "$USR" -d "$DB" -t -c \
  "SELECT 'productos=' || count(*) FROM productos;"

echo "[2/4] Restaurando PostgreSQL (pg_restore --clean)..."
$K -n $NS exec -i "$POD" -- pg_restore -U "$USR" -d "$DB" --clean --if-exists < "$DUMP"

if [ -n "$SQL" ]; then
  echo "[3/4] Restaurando MariaDB legado..."
  sudo mysql legacy_inventario < "$SQL"
else
  echo "[3/4] Sin archivo de MariaDB, se omite."
fi

echo "[4/4] Validacion funcional posterior al restore:"
$K -n $NS exec "$POD" -- psql -U "$USR" -d "$DB" -t -c \
  "SELECT 'productos=' || count(*) || ' clientes=' || (SELECT count(*) FROM clientes) FROM productos;"
curl -sk https://localhost/api/catalog | jq 'length'
curl -sk https://localhost/legacy/inventory | jq '.total'
echo "Restauracion verificada. (RTO objetivo: 2 h)"
