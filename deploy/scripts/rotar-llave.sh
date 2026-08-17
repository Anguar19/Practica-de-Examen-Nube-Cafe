#!/usr/bin/env bash

set -e

NS="aurora"

LLAVE_VIEJA=$(sudo k3s kubectl -n "$NS" \
  get secret aurora-db-secret \
  -o jsonpath='{.data.ENC_KEY}' | base64 -d)

LLAVE_NUEVA="${1:?Uso: ./rotar-llave.sh LLAVE_NUEVA}"

POD=$(sudo k3s kubectl -n "$NS" \
  get pod \
  -l app=postgres \
  -o jsonpath='{.items[0].metadata.name}')

USR=$(sudo k3s kubectl -n "$NS" \
  get secret aurora-db-secret \
  -o jsonpath='{.data.POSTGRES_USER}' | base64 -d)

DB=$(sudo k3s kubectl -n "$NS" \
  get secret aurora-db-secret \
  -o jsonpath='{.data.POSTGRES_DB}' | base64 -d)

echo
echo "[1/3] Re-cifrando identidades"

sudo k3s kubectl -n "$NS" exec "$POD" -- \
  psql \
  -U "$USR" \
  -d "$DB" \
  -v ON_ERROR_STOP=1 \
  -c "BEGIN;
      UPDATE clientes
      SET identidad_cifrada =
        pgp_sym_encrypt(
          pgp_sym_decrypt(
            identidad_cifrada,
            '$LLAVE_VIEJA'
          ),
          '$LLAVE_NUEVA'
        );
      COMMIT;"

echo
echo "[2/3] Actualizando Secret"

NUEVA_BASE64=$(printf '%s' "$LLAVE_NUEVA" | base64 -w0)

sudo k3s kubectl -n "$NS" \
  patch secret aurora-db-secret \
  -p "{\"data\":{\"ENC_KEY\":\"$NUEVA_BASE64\"}}"

echo
echo "[3/3] Reiniciando APIs"

sudo k3s kubectl -n "$NS" rollout restart deployment/catalog
sudo k3s kubectl -n "$NS" rollout restart deployment/orders
sudo k3s kubectl -n "$NS" rollout restart deployment/customers

sudo k3s kubectl -n "$NS" rollout status deployment/catalog --timeout=180s
sudo k3s kubectl -n "$NS" rollout status deployment/orders --timeout=180s
sudo k3s kubectl -n "$NS" rollout status deployment/customers --timeout=180s

echo
echo "ROTACION COMPLETADA"
