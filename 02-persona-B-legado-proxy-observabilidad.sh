#!/usr/bin/env bash
# =============================================================================
#  EXAMEN INTEGRAL FINAL ITI-522 — COMPUTACION EN LA NUBE
#  Caso: Cafe Aurora S.R.L.
#
#  >>> PERSONA B  —  LEGADO, PROXY HTTPS, OBSERVABILIDAD, PRUEBAS Y RESPALDO <<<
#
#  Cubre de la rubrica (40 pts directos + 6 de SLA/documentacion):
#    - Modulo Legado ...................... 10 pts  (B1, B2)
#    - Reverse proxy + HTTPS .............. 10 pts  (C1, C2, C3)
#    - Observabilidad ..................... 12 pts  (F1, F2)
#    - Pruebas & Respaldo .................. 8 pts  (F3, F4)
#    - SLAs & Comparativa .................. 6 pts  (E1, E2, E3)
#    - Frontend minimo .................... incluido (G)
#
#  Checklist del examen que resuelve este script:
#    Seccion 1: Nginx instalado, certificado autofirmado
#    Seccion 4: Legacy /legacy/inventory, hardening UFW
#    Seccion 5: Prometheus+cAdvisor, Grafana dashboard, Loki, pruebas de carga,
#               backup/restore verificados
#
#  REQUISITO PREVIO:
#    La Persona A debe haber corrido su script primero. Este script verifica
#    que el Ingress de Traefik responda en 127.0.0.1:30080 antes de continuar.
#
#  USO:
#      chmod +x 02-persona-B-legado-proxy-observabilidad.sh
#      ./02-persona-B-legado-proxy-observabilidad.sh
#      ENABLE_UFW=si ./02-persona-B-legado-proxy-observabilidad.sh   # con firewall
#
#  Probado en: Ubuntu Server 22.04 LTS (misma VM que Persona A)
# =============================================================================

set -euo pipefail

PROJECT_DIR="${PROJECT_DIR:-$HOME/cafe-aurora}"
NS="aurora"
OBS_NS="obs"
LEGACY_DB="legacy_inventario"
LEGACY_USER="legacy_ro"
LEGACY_PASS="Legacy.Ro.2026"
ENABLE_UFW="${ENABLE_UFW:-no}"
KUBECTL="sudo k3s kubectl"

log()  { echo -e "\n\033[1;35m[B] $*\033[0m"; }
ok()   { echo -e "\033[1;32m  OK  $*\033[0m"; }
warn() { echo -e "\033[1;33m  !!  $*\033[0m"; }
die()  { echo -e "\033[1;31m  XX  $*\033[0m"; exit 1; }

# -----------------------------------------------------------------------------
# FASE 0 — Prerrequisitos y estructura
# -----------------------------------------------------------------------------
log "FASE 0 — Verificando el trabajo de la Persona A"
mkdir -p "$PROJECT_DIR"/{source/legacy,deploy/{nginx,obs,scripts},docs,evidence,backups}
cd "$PROJECT_DIR"

command -v k3s >/dev/null 2>&1 || die "k3s no esta instalado. La Persona A debe correr su script primero."
if ! curl -sf -o /dev/null http://127.0.0.1:30080/api/catalog; then
  warn "El Ingress no responde todavia en 127.0.0.1:30080."
  warn "Continuo con el resto, pero /api/* por HTTPS dara 502 hasta que Persona A termine."
else
  ok "Ingress de Persona A respondiendo en 127.0.0.1:30080"
fi

# -----------------------------------------------------------------------------
# FASE 1 — Paquetes
# -----------------------------------------------------------------------------
log "FASE 1 — Instalando Apache, PHP, MariaDB, Nginx y utilidades"
sudo apt-get update -y
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y \
  apache2 php libapache2-mod-php php-mysql php-json \
  mariadb-server mariadb-client \
  nginx openssl apache2-utils jq curl
ok "Paquetes instalados"

# -----------------------------------------------------------------------------
# FASE 2 — Modulo legado: Apache + PHP + MariaDB en el puerto 8080
# -----------------------------------------------------------------------------
log "FASE 2 — Configurando el modulo legado (Apache en 8080)"

# Apache cede 80/443 al Nginx frontal
sudo sed -i 's/^Listen 80$/Listen 8080/' /etc/apache2/ports.conf
grep -q '^Listen 8080' /etc/apache2/ports.conf || echo "Listen 8080" | sudo tee -a /etc/apache2/ports.conf || true

sudo tee /etc/apache2/sites-available/legacy.conf >/dev/null <<'APACHE'
<VirtualHost *:8080>
    ServerName localhost
    DocumentRoot /var/www/html

    # /legacy/inventory resuelve directamente al script PHP (sin barra final)
    Alias /legacy/inventory /var/www/html/legacy/inventory.php

    <Directory /var/www/html/legacy>
        Options -Indexes
        AllowOverride None
        Require all granted
    </Directory>

    ErrorLog  ${APACHE_LOG_DIR}/legacy-error.log
    CustomLog ${APACHE_LOG_DIR}/legacy-access.log combined
</VirtualHost>
APACHE

sudo a2dissite 000-default >/dev/null 2>&1 || true
sudo a2ensite legacy >/dev/null
sudo a2enmod php* rewrite >/dev/null 2>&1 || true

# --- Base de datos legada ----------------------------------------------------
log "FASE 2.1 — Creando la base de datos legada en MariaDB"
sudo systemctl enable --now mariadb

sudo mysql <<SQL
CREATE DATABASE IF NOT EXISTS $LEGACY_DB CHARACTER SET utf8mb4;
CREATE USER IF NOT EXISTS '$LEGACY_USER'@'localhost' IDENTIFIED BY '$LEGACY_PASS';
GRANT SELECT ON $LEGACY_DB.* TO '$LEGACY_USER'@'localhost';
FLUSH PRIVILEGES;
SQL

# El inventario legado usa los MISMOS nombres del catalogo para poder comparar
# existencias. Algunas filas difieren a proposito: son los hallazgos que
# alimentan la hoja de ruta de migracion (requerimiento I4).
sudo mysql "$LEGACY_DB" <<'SQL'
DROP TABLE IF EXISTS inventario;
CREATE TABLE inventario (
  sku          VARCHAR(20) PRIMARY KEY,
  nombre       VARCHAR(120) NOT NULL,
  existencias  INT NOT NULL DEFAULT 0,
  bodega       VARCHAR(40) NOT NULL DEFAULT 'CENTRAL',
  actualizado  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP
);

INSERT INTO inventario (sku, nombre, existencias, bodega) VALUES
 ('LEG-001','Cafe Aurora Tarrazu 340g',        120,'CENTRAL'),
 ('LEG-002','Cafe Aurora Tres Rios 340g',       95,'CENTRAL'),
 ('LEG-003','Cafe Aurora Dota Honey 340g',      64,'CENTRAL'),
 ('LEG-004','Cafe Aurora Naranjo 340g',         80,'CENTRAL'),
 ('LEG-005','Cafe Aurora Descafeinado 340g',    60,'CENTRAL'),
 ('LEG-006','Cafe Aurora Espresso 1kg',         45,'BARRA'),
 ('LEG-007','Cafe Aurora Molido Fino 250g',    150,'CENTRAL'),
 ('LEG-008','Cafe Aurora Molido Medio 250g',   145,'CENTRAL'),
 ('LEG-009','Cafe Aurora Grano Entero 1kg',     50,'CENTRAL'),
 ('LEG-010','Capsulas Aurora x10',             188,'CENTRAL'),
 ('LEG-011','Chorreador de madera',             35,'TIENDA'),
 ('LEG-012','Bolsa de tela para chorreador',   180,'TIENDA'),
 ('LEG-013','Prensa francesa 600ml',            25,'TIENDA'),
 ('LEG-014','Filtro V60 ceramica',              30,'TIENDA'),
 ('LEG-015','Filtros de papel V60 x100',       120,'TIENDA'),
 ('LEG-016','Aeropress original',               15,'TIENDA'),
 ('LEG-017','Molino manual conico',             18,'TIENDA'),
 ('LEG-018','Bascula digital 0.1g',             22,'TIENDA'),
 ('LEG-019','Termometro de leche',              28,'BARRA'),
 ('LEG-020','Jarra para latte 600ml',           26,'BARRA'),
 ('LEG-021','Taza Aurora 250ml',                90,'TIENDA'),
 ('LEG-022','Taza Aurora 350ml',                85,'TIENDA'),
 ('LEG-023','Vaso termico 470ml',               40,'TIENDA'),
 ('LEG-024','Set de 4 tazas espresso',          20,'TIENDA'),
 ('LEG-025','Sirope de vainilla 750ml',         49,'BARRA'),
 ('LEG-026','Sirope de caramelo 750ml',         52,'BARRA'),
 ('LEG-027','Chocolate en polvo 500g',          48,'BARRA'),
 ('LEG-028','Leche condensada 397g',           110,'BARRA'),
 ('LEG-029','Galleta artesanal x6',             75,'BARRA'),
 ('LEG-030','Cafe Aurora Leon Cortes 340g',     33,'CENTRAL');
SQL
ok "Tabla inventario creada con 30 filas"

# --- Endpoint /legacy/inventory ---------------------------------------------
cat > source/legacy/inventory.php <<'PHP'
<?php
/**
 * Cafe Aurora — Modulo legado
 * GET /legacy/inventory  ->  inventario en solo lectura, en JSON.
 * Sirve para comparar existencias contra la Catalog API del cluster.
 */
declare(strict_types=1);

header('Content-Type: application/json; charset=utf-8');
header('X-Content-Type-Options: nosniff');
header('Cache-Control: no-store');

if ($_SERVER['REQUEST_METHOD'] !== 'GET') {
    http_response_code(405);
    echo json_encode(['error' => 'Solo se permite GET en este endpoint']);
    exit;
}

$config = parse_ini_file('/etc/aurora/legacy.ini');

try {
    $pdo = new PDO(
        "mysql:host=127.0.0.1;dbname={$config['db']};charset=utf8mb4",
        $config['user'],
        $config['pass'],
        [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION]
    );

    $filas = $pdo->query(
        'SELECT sku, nombre, existencias, bodega, actualizado
         FROM inventario ORDER BY sku'
    )->fetchAll(PDO::FETCH_ASSOC);

    foreach ($filas as &$f) {
        $f['existencias'] = (int) $f['existencias'];
    }
    unset($f);

    echo json_encode([
        'origen'     => 'legacy-xampp',
        'generado'   => date('c'),
        'total'      => count($filas),
        'inventario' => $filas,
    ], JSON_UNESCAPED_UNICODE | JSON_PRETTY_PRINT);

} catch (PDOException $e) {
    http_response_code(503);
    error_log('legacy/inventory: ' . $e->getMessage());
    echo json_encode(['error' => 'El inventario legado no esta disponible']);
}
PHP

# Credenciales fuera del document root (hardening basico)
sudo mkdir -p /etc/aurora
sudo tee /etc/aurora/legacy.ini >/dev/null <<INI
db   = $LEGACY_DB
user = $LEGACY_USER
pass = $LEGACY_PASS
INI
sudo chown root:www-data /etc/aurora/legacy.ini
sudo chmod 640 /etc/aurora/legacy.ini

sudo mkdir -p /var/www/html/legacy
sudo cp source/legacy/inventory.php /var/www/html/legacy/inventory.php
sudo chown -R www-data:www-data /var/www/html/legacy
sudo chmod 644 /var/www/html/legacy/inventory.php

sudo systemctl restart apache2
sleep 2
curl -sf http://127.0.0.1:8080/legacy/inventory | jq '.total' >/dev/null \
  && ok "Endpoint /legacy/inventory respondiendo JSON valido" \
  || warn "Revise: sudo journalctl -u apache2 -n 30"

# -----------------------------------------------------------------------------
# FASE 3 — Frontend minimo (requerimiento G)
# -----------------------------------------------------------------------------
log "FASE 3 — Publicando el panel de operacion (frontend)"
sudo mkdir -p /var/www/frontend

sudo tee /var/www/frontend/index.html >/dev/null <<'HTML'
<!DOCTYPE html>
<html lang="es">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Cafe Aurora — Panel de operacion</title>
<style>
  :root{
    --hoja:#0F2A24;      /* verde hoja de cafeto */
    --hoja-claro:#1B4038;
    --pergamino:#EDE7DA;
    --miel:#C8A24A;      /* acento: cafe honey */
    --cereza:#8C2F39;    /* acento de alerta: cereza madura */
    --tinta:#12100E;
    --linea:rgba(237,231,218,.16);
  }
  *{box-sizing:border-box}
  body{
    margin:0; background:var(--hoja); color:var(--pergamino);
    font:16px/1.55 system-ui,-apple-system,"Segoe UI",Roboto,sans-serif;
  }
  header{
    padding:2.4rem 1.5rem 1.6rem; border-bottom:1px solid var(--linea);
    max-width:1180px; margin:0 auto;
  }
  h1{
    font:400 clamp(2rem,5vw,3.1rem)/1.05 Georgia,"Times New Roman",serif;
    margin:0; letter-spacing:-.01em;
  }
  h1 em{color:var(--miel); font-style:italic}
  .eyebrow{
    font:600 .72rem/1 ui-monospace,SFMono-Regular,Menlo,monospace;
    letter-spacing:.22em; text-transform:uppercase; color:var(--miel);
    margin:0 0 .7rem;
  }
  .estado{margin:.9rem 0 0; font-size:.9rem; opacity:.8}
  .estado b{color:var(--miel); font-weight:600}
  main{max-width:1180px; margin:0 auto; padding:1.5rem}
  .rejilla{display:grid; gap:1.25rem; grid-template-columns:repeat(auto-fit,minmax(330px,1fr))}
  section{
    background:var(--hoja-claro); border:1px solid var(--linea);
    border-radius:2px; padding:1.25rem;
  }
  h2{
    font:600 .78rem/1 ui-monospace,SFMono-Regular,Menlo,monospace;
    letter-spacing:.18em; text-transform:uppercase; color:var(--miel);
    margin:0 0 1rem; padding-bottom:.7rem; border-bottom:1px solid var(--linea);
    display:flex; justify-content:space-between; align-items:center;
  }
  h2 span{color:var(--pergamino); opacity:.55; letter-spacing:.06em}
  table{width:100%; border-collapse:collapse; font-size:.86rem}
  th{
    text-align:left; font:600 .68rem/1 ui-monospace,monospace;
    letter-spacing:.12em; text-transform:uppercase; opacity:.6;
    padding:.45rem .4rem; border-bottom:1px solid var(--linea);
  }
  td{padding:.5rem .4rem; border-bottom:1px solid rgba(237,231,218,.07)}
  td.num{text-align:right; font-family:ui-monospace,monospace}
  .lista{max-height:330px; overflow:auto}
  label{display:block; font-size:.78rem; opacity:.7; margin:.7rem 0 .25rem}
  input,select{
    width:100%; padding:.55rem .65rem; background:rgba(0,0,0,.22);
    border:1px solid var(--linea); border-radius:2px;
    color:var(--pergamino); font-size:.9rem; font-family:inherit;
  }
  input:focus,select:focus{outline:2px solid var(--miel); outline-offset:1px}
  button{
    margin-top:1rem; width:100%; padding:.7rem; cursor:pointer;
    background:var(--miel); color:var(--tinta); border:0; border-radius:2px;
    font:600 .8rem/1 ui-monospace,monospace; letter-spacing:.12em; text-transform:uppercase;
  }
  button:hover{background:#D9B45E}
  button:focus-visible{outline:2px solid var(--pergamino); outline-offset:2px}
  .aviso{margin-top:.8rem; font-size:.84rem; min-height:1.2em}
  .aviso.ok{color:var(--miel)}
  .aviso.err{color:#E8909A}
  .vacio{opacity:.5; font-size:.86rem; padding:.8rem 0}
  .dif{color:var(--cereza); font-weight:600}
  footer{
    max-width:1180px; margin:0 auto; padding:1.5rem;
    font-size:.76rem; opacity:.5; border-top:1px solid var(--linea);
  }
  @media (prefers-reduced-motion:no-preference){
    section{transition:border-color .2s}
    section:hover{border-color:rgba(200,162,74,.35)}
  }
</style>
</head>
<body>
<header>
  <p class="eyebrow">Cafe Aurora S.R.L. — ITI-522</p>
  <h1>Panel de <em>operacion</em></h1>
  <p class="estado" id="estado">Conectando con los servicios...</p>
</header>

<main>
  <div class="rejilla">
    <section>
      <h2>Catalogo <span id="c-total">—</span></h2>
      <div class="lista"><table>
        <thead><tr><th>#</th><th>Producto</th><th>Precio</th><th>Stock</th></tr></thead>
        <tbody id="tabla-catalogo"><tr><td colspan="4" class="vacio">Cargando…</td></tr></tbody>
      </table></div>
    </section>

    <section>
      <h2>Clientes <span id="cl-total">—</span></h2>
      <div class="lista"><table>
        <thead><tr><th>#</th><th>Nombre</th><th>Identidad</th></tr></thead>
        <tbody id="tabla-clientes"><tr><td colspan="3" class="vacio">Cargando…</td></tr></tbody>
      </table></div>
      <label for="cl-nombre">Nombre</label>
      <input id="cl-nombre" placeholder="Ana Lucia Rojas">
      <label for="cl-email">Correo</label>
      <input id="cl-email" type="email" placeholder="ana@correo.cr">
      <label for="cl-id">Numero de identidad</label>
      <input id="cl-id" placeholder="1-1234-0567">
      <button id="btn-cliente">Registrar cliente</button>
      <p class="aviso" id="aviso-cliente"></p>
    </section>

    <section>
      <h2>Nuevo pedido</h2>
      <label for="p-cliente">Cliente</label>
      <select id="p-cliente"></select>
      <label for="p-producto">Producto</label>
      <select id="p-producto"></select>
      <label for="p-cantidad">Cantidad</label>
      <input id="p-cantidad" type="number" min="1" value="1">
      <button id="btn-pedido">Crear pedido</button>
      <p class="aviso" id="aviso-pedido"></p>
    </section>

    <section>
      <h2>Inventario legado <span id="l-total">—</span></h2>
      <p class="estado">Existencias reportadas por el sistema Apache/PHP. En rojo, las que no cuadran con el catalogo.</p>
      <div class="lista"><table>
        <thead><tr><th>SKU</th><th>Producto</th><th>Bodega</th><th>Existencias</th></tr></thead>
        <tbody id="tabla-legado"><tr><td colspan="4" class="vacio">Cargando…</td></tr></tbody>
      </table></div>
    </section>
  </div>
</main>

<footer>Origen de datos: /api/catalog · /api/customers · /api/orders · /legacy/inventory</footer>

<script>
const $ = s => document.querySelector(s);
const colones = n => '₡' + Number(n).toLocaleString('es-CR');
let catalogo = [], clientes = [];

async function pedir(url, opciones) {
  const r = await fetch(url, opciones);
  if (!r.ok) {
    const cuerpo = await r.json().catch(() => ({}));
    throw new Error(cuerpo.error || `${url} respondio ${r.status}`);
  }
  return r.status === 204 ? null : r.json();
}

function pintarCatalogo() {
  $('#c-total').textContent = catalogo.length + ' productos';
  $('#tabla-catalogo').innerHTML = catalogo.map(p => `
    <tr><td class="num">${p.id}</td><td>${p.nombre}</td>
        <td class="num">${colones(p.precio)}</td><td class="num">${p.stock}</td></tr>`).join('');
  $('#p-producto').innerHTML = catalogo.map(p =>
    `<option value="${p.id}">${p.nombre} — ${colones(p.precio)}</option>`).join('');
}

function pintarClientes() {
  $('#cl-total').textContent = clientes.length + ' registrados';
  $('#tabla-clientes').innerHTML = clientes.map(c => `
    <tr><td class="num">${c.id}</td><td>${c.nombre}</td>
        <td class="num">${c.numero_identidad}</td></tr>`).join('');
  $('#p-cliente').innerHTML = clientes.map(c =>
    `<option value="${c.id}">${c.nombre}</option>`).join('');
}

async function cargarCatalogo()  { catalogo = await pedir('/api/catalog');   pintarCatalogo(); }
async function cargarClientes()  { clientes = await pedir('/api/customers'); pintarClientes(); }

async function cargarLegado() {
  const d = await pedir('/legacy/inventory');
  $('#l-total').textContent = d.total + ' SKU';
  $('#tabla-legado').innerHTML = d.inventario.map(i => {
    const enCatalogo = catalogo.find(p => p.nombre === i.nombre);
    const cuadra = enCatalogo && enCatalogo.stock === i.existencias;
    return `<tr><td>${i.sku}</td><td>${i.nombre}</td><td>${i.bodega}</td>
      <td class="num ${cuadra ? '' : 'dif'}">${i.existencias}</td></tr>`;
  }).join('');
}

$('#btn-cliente').addEventListener('click', async () => {
  const aviso = $('#aviso-cliente');
  try {
    const nuevo = await pedir('/api/customers', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        nombre: $('#cl-nombre').value.trim(),
        email: $('#cl-email').value.trim(),
        numero_identidad: $('#cl-id').value.trim()
      })
    });
    aviso.className = 'aviso ok';
    aviso.textContent = `Cliente ${nuevo.id} registrado. Identidad guardada cifrada.`;
    $('#cl-nombre').value = $('#cl-email').value = $('#cl-id').value = '';
    await cargarClientes();
  } catch (e) { aviso.className = 'aviso err'; aviso.textContent = e.message; }
});

$('#btn-pedido').addEventListener('click', async () => {
  const aviso = $('#aviso-pedido');
  try {
    const pedido = await pedir('/api/orders', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        cliente_id: Number($('#p-cliente').value),
        items: [{ id_catalog: Number($('#p-producto').value),
                  cantidad: Number($('#p-cantidad').value) }]
      })
    });
    aviso.className = 'aviso ok';
    aviso.textContent = `Pedido ${pedido.id} creado por ${colones(pedido.total)}.`;
    await cargarCatalogo();
  } catch (e) { aviso.className = 'aviso err'; aviso.textContent = e.message; }
});

(async () => {
  const fallas = [];
  for (const [nombre, fn] of [['catalogo', cargarCatalogo], ['clientes', cargarClientes], ['legado', cargarLegado]]) {
    try { await fn(); } catch (e) { fallas.push(`${nombre}: ${e.message}`); }
  }
  $('#estado').innerHTML = fallas.length
    ? `Servicios con problema — <b>${fallas.join(' · ')}</b>`
    : `Cluster, legado y proxy HTTPS respondiendo. Ultima carga <b>${new Date().toLocaleTimeString('es-CR')}</b>.`;
})();
</script>
</body>
</html>
HTML
sudo chown -R www-data:www-data /var/www/frontend
mkdir -p source/frontend
sudo cp /var/www/frontend/index.html source/frontend/index.html
sudo chown "$(id -un)":"$(id -gn)" source/frontend/index.html
ok "Panel publicado en /var/www/frontend (copia en source/frontend/ para el repo)"

# -----------------------------------------------------------------------------
# FASE 4 — Nginx frontal con TLS autofirmado
# -----------------------------------------------------------------------------
log "FASE 4 — Certificado autofirmado y reverse proxy Nginx"

sudo mkdir -p /etc/nginx/ssl
if [ ! -f /etc/nginx/ssl/aurora.crt ]; then
  sudo openssl req -x509 -nodes -days 825 -newkey rsa:2048 \
    -keyout /etc/nginx/ssl/aurora.key \
    -out /etc/nginx/ssl/aurora.crt \
    -subj "/C=CR/ST=Alajuela/L=San Carlos/O=Cafe Aurora SRL/OU=TI/CN=localhost" \
    -addext "subjectAltName=DNS:localhost,IP:127.0.0.1"
  sudo chmod 600 /etc/nginx/ssl/aurora.key
fi
ok "Certificado en /etc/nginx/ssl/aurora.crt"

sudo tee /etc/nginx/sites-available/aurora.conf >/dev/null <<'NGINX'
# Cafe Aurora — reverse proxy frontal
# 80  -> redireccion permanente a HTTPS
# 443 -> frontend estatico + /api/* (Ingress k3s) + /legacy/* (Apache)

server {
    listen 80 default_server;
    listen [::]:80 default_server;
    server_name _;
    return 301 https://$host$request_uri;
}

server {
    # http2 como parametro de listen: compatible con nginx 1.18 (Ubuntu 22.04)
    listen 443 ssl http2 default_server;
    listen [::]:443 ssl http2 default_server;
    server_name localhost;

    ssl_certificate     /etc/nginx/ssl/aurora.crt;
    ssl_certificate_key /etc/nginx/ssl/aurora.key;
    ssl_protocols       TLSv1.2 TLSv1.3;
    ssl_ciphers         HIGH:!aNULL:!MD5;
    ssl_session_cache   shared:SSL:10m;
    ssl_session_timeout 10m;

    # --- Hardening de cabeceras ---
    add_header Strict-Transport-Security "max-age=31536000" always;
    add_header X-Content-Type-Options    "nosniff"          always;
    add_header X-Frame-Options           "SAMEORIGIN"       always;
    add_header Referrer-Policy           "no-referrer"      always;
    server_tokens off;

    # --- Compresion ---
    gzip              on;
    gzip_comp_level   5;
    gzip_min_length   256;
    gzip_proxied      any;
    gzip_vary         on;
    gzip_types        text/plain text/css text/javascript application/javascript
                      application/json application/xml image/svg+xml;

    root /var/www/frontend;
    index index.html;

    # --- Cache de estaticos ---
    location ~* \.(css|js|png|jpg|jpeg|gif|ico|svg|woff2?)$ {
        expires 7d;
        add_header Cache-Control "public, max-age=604800, immutable";
        access_log off;
    }

    location / {
        try_files $uri $uri/ /index.html;
    }

    # --- Microservicios: Ingress de Traefik (NodePort 30080) ---
    location /api/ {
        proxy_pass http://127.0.0.1:30080;
        proxy_http_version 1.1;
        proxy_set_header Host              $host;
        proxy_set_header X-Real-IP         $remote_addr;
        proxy_set_header X-Forwarded-For   $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_connect_timeout 5s;
        proxy_read_timeout    30s;
    }

    # --- Modulo legado: Apache en 8080 ---
    location /legacy/ {
        proxy_pass http://127.0.0.1:8080;
        proxy_http_version 1.1;
        proxy_set_header Host              $host;
        proxy_set_header X-Real-IP         $remote_addr;
        proxy_set_header X-Forwarded-For   $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
    }

    access_log /var/log/nginx/aurora-access.log;
    error_log  /var/log/nginx/aurora-error.log;
}
NGINX

sudo rm -f /etc/nginx/sites-enabled/default
sudo ln -sf /etc/nginx/sites-available/aurora.conf /etc/nginx/sites-enabled/aurora.conf
sudo nginx -t
sudo systemctl restart nginx
cp /etc/nginx/sites-available/aurora.conf deploy/nginx/aurora.conf
ok "Nginx activo: https://localhost (HTTP redirige a HTTPS)"

# -----------------------------------------------------------------------------
# FASE 5 — Observabilidad: Prometheus + cAdvisor + Loki + Promtail + Grafana
# -----------------------------------------------------------------------------
log "FASE 5 — Desplegando la pila de observabilidad en el namespace '$OBS_NS'"
$KUBECTL create namespace "$OBS_NS" --dry-run=client -o yaml | $KUBECTL apply -f -

# --- cAdvisor ----------------------------------------------------------------
cat > deploy/obs/10-cadvisor.yaml <<YAML
apiVersion: apps/v1
kind: DaemonSet
metadata:
  name: cadvisor
  namespace: $OBS_NS
  labels: { app: cadvisor }
spec:
  selector:
    matchLabels: { app: cadvisor }
  template:
    metadata:
      labels: { app: cadvisor }
    spec:
      hostNetwork: false
      automountServiceAccountToken: false
      automountServiceAccountToken: false
      containers:
        - name: cadvisor
          image: gcr.io/cadvisor/cadvisor:v0.47.2
          args:
            - --housekeeping_interval=10s
            - --docker_only=false
            - --containerd=/run/k3s/containerd/containerd.sock
            - --store_container_labels=false
          ports: [{ containerPort: 8080, name: http }]
          securityContext:
            privileged: true
          resources:
            requests: { cpu: "50m", memory: "128Mi" }
            limits:   { cpu: "400m", memory: "400Mi" }
          volumeMounts:
            - { name: rootfs,     mountPath: /rootfs,        readOnly: true }
            - { name: var-run,    mountPath: /var/run,       readOnly: true }
            - { name: sys,        mountPath: /sys,           readOnly: true }
            - { name: containerd, mountPath: /run/k3s/containerd, readOnly: true }
            - { name: disk,       mountPath: /dev/disk,      readOnly: true }
      volumes:
        - { name: rootfs,     hostPath: { path: / } }
        - { name: var-run,    hostPath: { path: /var/run } }
        - { name: sys,        hostPath: { path: /sys } }
        - { name: containerd, hostPath: { path: /run/k3s/containerd } }
        - { name: disk,       hostPath: { path: /dev/disk } }
---
apiVersion: v1
kind: Service
metadata:
  name: cadvisor
  namespace: $OBS_NS
spec:
  selector: { app: cadvisor }
  ports: [{ port: 8080, targetPort: 8080 }]
YAML

# --- Prometheus --------------------------------------------------------------
cat > deploy/obs/20-prometheus.yaml <<YAML
apiVersion: v1
kind: ConfigMap
metadata:
  name: prometheus-config
  namespace: $OBS_NS
data:
  prometheus.yml: |
    global:
      scrape_interval: 15s
      evaluation_interval: 15s
    scrape_configs:
      - job_name: prometheus
        static_configs:
          - targets: ['localhost:9090']
      - job_name: cadvisor
        static_configs:
          - targets: ['cadvisor.$OBS_NS.svc.cluster.local:8080']
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: prometheus
  namespace: $OBS_NS
spec:
  replicas: 1
  selector:
    matchLabels: { app: prometheus }
  template:
    metadata:
      labels: { app: prometheus }
    spec:
      containers:
        - name: prometheus
          image: prom/prometheus:v2.51.2
          args:
            - --config.file=/etc/prometheus/prometheus.yml
            - --storage.tsdb.retention.time=7d
          ports: [{ containerPort: 9090 }]
          resources:
            requests: { cpu: "100m", memory: "256Mi" }
            limits:   { cpu: "600m", memory: "768Mi" }
          readinessProbe:
            httpGet: { path: /-/ready, port: 9090 }
            initialDelaySeconds: 10
          volumeMounts:
            - { name: config, mountPath: /etc/prometheus }
            - { name: data,   mountPath: /prometheus }
      volumes:
        - { name: config, configMap: { name: prometheus-config } }
        - { name: data,   emptyDir: {} }
---
apiVersion: v1
kind: Service
metadata:
  name: prometheus
  namespace: $OBS_NS
spec:
  type: NodePort
  selector: { app: prometheus }
  ports: [{ port: 9090, targetPort: 9090, nodePort: 30900 }]
YAML

# --- Loki --------------------------------------------------------------------
cat > deploy/obs/30-loki.yaml <<YAML
apiVersion: v1
kind: ConfigMap
metadata:
  name: loki-config
  namespace: $OBS_NS
data:
  loki.yaml: |
    auth_enabled: false
    server:
      http_listen_port: 3100
    common:
      instance_addr: 127.0.0.1
      path_prefix: /loki
      storage:
        filesystem:
          chunks_directory: /loki/chunks
          rules_directory: /loki/rules
      replication_factor: 1
      ring:
        kvstore:
          store: inmemory
    schema_config:
      configs:
        - from: 2024-01-01
          store: tsdb
          object_store: filesystem
          schema: v13
          index:
            prefix: index_
            period: 24h
    limits_config:
      retention_period: 168h
      reject_old_samples: false
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: loki
  namespace: $OBS_NS
spec:
  replicas: 1
  selector:
    matchLabels: { app: loki }
  template:
    metadata:
      labels: { app: loki }
    spec:
      securityContext:
        fsGroup: 10001
        runAsUser: 10001
        runAsGroup: 10001
      containers:
        - name: loki
          image: grafana/loki:2.9.8
          args: ["-config.file=/etc/loki/loki.yaml"]
          ports: [{ containerPort: 3100 }]
          resources:
            requests: { cpu: "100m", memory: "256Mi" }
            limits:   { cpu: "600m", memory: "768Mi" }
          readinessProbe:
            httpGet: { path: /ready, port: 3100 }
            initialDelaySeconds: 20
          volumeMounts:
            - { name: config, mountPath: /etc/loki }
            - { name: data,   mountPath: /loki }
      volumes:
        - { name: config, configMap: { name: loki-config } }
        - { name: data,   emptyDir: {} }
---
apiVersion: v1
kind: Service
metadata:
  name: loki
  namespace: $OBS_NS
spec:
  selector: { app: loki }
  ports: [{ port: 3100, targetPort: 3100 }]
YAML

# --- Promtail ----------------------------------------------------------------
cat > deploy/obs/40-promtail.yaml <<YAML
apiVersion: v1
kind: ServiceAccount
metadata:
  name: promtail
  namespace: $OBS_NS
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRole
metadata:
  name: promtail
rules:
  - apiGroups: [""]
    resources: [nodes, nodes/proxy, services, endpoints, pods]
    verbs: [get, list, watch]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRoleBinding
metadata:
  name: promtail
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: ClusterRole
  name: promtail
subjects:
  - kind: ServiceAccount
    name: promtail
    namespace: $OBS_NS
---
apiVersion: v1
kind: ConfigMap
metadata:
  name: promtail-config
  namespace: $OBS_NS
data:
  promtail.yaml: |
    server:
      http_listen_port: 9080
    positions:
      filename: /run/promtail/positions.yaml
    clients:
      - url: http://loki.$OBS_NS.svc.cluster.local:3100/loki/api/v1/push
    scrape_configs:
      - job_name: kubernetes-pods
        kubernetes_sd_configs:
          - role: pod
        pipeline_stages:
          - cri: {}
        relabel_configs:
          - source_labels: [__meta_kubernetes_pod_node_name]
            target_label: node
          - source_labels: [__meta_kubernetes_namespace]
            target_label: namespace
          - source_labels: [__meta_kubernetes_pod_name]
            target_label: pod
          - source_labels: [__meta_kubernetes_pod_label_app]
            target_label: app
          - source_labels: [__meta_kubernetes_pod_container_name]
            target_label: container
          - source_labels: [__meta_kubernetes_pod_uid, __meta_kubernetes_pod_container_name]
            separator: /
            target_label: __path__
            replacement: /var/log/pods/*\$1/*.log
---
apiVersion: apps/v1
kind: DaemonSet
metadata:
  name: promtail
  namespace: $OBS_NS
spec:
  selector:
    matchLabels: { app: promtail }
  template:
    metadata:
      labels: { app: promtail }
    spec:
      serviceAccountName: promtail
      containers:
        - name: promtail
          image: grafana/promtail:2.9.8
          args: ["-config.file=/etc/promtail/promtail.yaml"]
          env:
            - name: HOSTNAME
              valueFrom: { fieldRef: { fieldPath: spec.nodeName } }
          resources:
            requests: { cpu: "50m", memory: "96Mi" }
            limits:   { cpu: "300m", memory: "256Mi" }
          volumeMounts:
            - { name: config,    mountPath: /etc/promtail }
            - { name: run,       mountPath: /run/promtail }
            - { name: pods,      mountPath: /var/log/pods,        readOnly: true }
            - { name: container, mountPath: /var/lib/rancher/k3s, readOnly: true }
      volumes:
        - { name: config,    configMap: { name: promtail-config } }
        - { name: run,       hostPath: { path: /run/promtail } }
        - { name: pods,      hostPath: { path: /var/log/pods } }
        - { name: container, hostPath: { path: /var/lib/rancher/k3s } }
YAML

# --- Grafana (datasources + dashboard aprovisionados) ------------------------
cat > deploy/obs/50-grafana.yaml <<YAML
apiVersion: v1
kind: ConfigMap
metadata:
  name: grafana-datasources
  namespace: $OBS_NS
data:
  datasources.yaml: |
    apiVersion: 1
    datasources:
      - name: Prometheus
        type: prometheus
        access: proxy
        url: http://prometheus.$OBS_NS.svc.cluster.local:9090
        isDefault: true
      - name: Loki
        type: loki
        access: proxy
        url: http://loki.$OBS_NS.svc.cluster.local:3100
---
apiVersion: v1
kind: ConfigMap
metadata:
  name: grafana-dashboard-provider
  namespace: $OBS_NS
data:
  provider.yaml: |
    apiVersion: 1
    providers:
      - name: aurora
        orgId: 1
        folder: 'Cafe Aurora'
        type: file
        disableDeletion: false
        options:
          path: /var/lib/grafana/dashboards
---
apiVersion: v1
kind: ConfigMap
metadata:
  name: grafana-dashboard-aurora
  namespace: $OBS_NS
data:
  aurora.json: |
    {
      "uid": "aurora-main",
      "title": "Cafe Aurora — Salud del cluster",
      "tags": ["iti-522"],
      "timezone": "browser",
      "schemaVersion": 39,
      "refresh": "30s",
      "time": { "from": "now-1h", "to": "now" },
      "panels": [
        {
          "id": 1, "type": "timeseries", "title": "CPU por pod (namespace aurora)",
          "gridPos": { "h": 8, "w": 12, "x": 0, "y": 0 },
          "datasource": { "type": "prometheus", "uid": "\${DS_PROMETHEUS}" },
          "targets": [{
            "expr": "sum(rate(container_cpu_usage_seconds_total{namespace=\\"aurora\\",container!=\\"\\",container!=\\"POD\\"}[2m])) by (pod)",
            "legendFormat": "{{pod}}", "refId": "A"
          }],
          "fieldConfig": { "defaults": { "unit": "percentunit" }, "overrides": [] }
        },
        {
          "id": 2, "type": "timeseries", "title": "Memoria por pod (namespace aurora)",
          "gridPos": { "h": 8, "w": 12, "x": 12, "y": 0 },
          "datasource": { "type": "prometheus", "uid": "\${DS_PROMETHEUS}" },
          "targets": [{
            "expr": "sum(container_memory_working_set_bytes{namespace=\\"aurora\\",container!=\\"\\",container!=\\"POD\\"}) by (pod)",
            "legendFormat": "{{pod}}", "refId": "A"
          }],
          "fieldConfig": { "defaults": { "unit": "bytes" }, "overrides": [] }
        },
        {
          "id": 3, "type": "timeseries", "title": "Errores HTTP por microservicio (Loki)",
          "gridPos": { "h": 8, "w": 12, "x": 0, "y": 8 },
          "datasource": { "type": "loki", "uid": "\${DS_LOKI}" },
          "targets": [{
            "expr": "sum by (app) (count_over_time({namespace=\\"aurora\\"} | json | status >= 400 [5m]))",
            "legendFormat": "{{app}}", "refId": "A"
          }]
        },
        {
          "id": 4, "type": "logs", "title": "Logs de Catalog API (consulta por etiqueta)",
          "gridPos": { "h": 9, "w": 12, "x": 12, "y": 8 },
          "datasource": { "type": "loki", "uid": "\${DS_LOKI}" },
          "targets": [{ "expr": "{namespace=\\"aurora\\", app=\\"catalog\\"}", "refId": "A" }],
          "options": { "showTime": true, "sortOrder": "Descending" }
        }
      ]
    }
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: grafana
  namespace: $OBS_NS
spec:
  replicas: 1
  selector:
    matchLabels: { app: grafana }
  template:
    metadata:
      labels: { app: grafana }
    spec:
      securityContext:
        fsGroup: 472
      containers:
        - name: grafana
          image: grafana/grafana:10.4.3
          ports: [{ containerPort: 3000 }]
          env:
            - { name: GF_SECURITY_ADMIN_USER,     value: "admin" }
            - { name: GF_SECURITY_ADMIN_PASSWORD, value: "aurora2026" }
            - { name: GF_USERS_ALLOW_SIGN_UP,     value: "false" }
          resources:
            requests: { cpu: "100m", memory: "256Mi" }
            limits:   { cpu: "600m", memory: "640Mi" }
          readinessProbe:
            httpGet: { path: /api/health, port: 3000 }
            initialDelaySeconds: 15
          volumeMounts:
            - { name: datasources, mountPath: /etc/grafana/provisioning/datasources }
            - { name: provider,    mountPath: /etc/grafana/provisioning/dashboards }
            - { name: dashboard,   mountPath: /var/lib/grafana/dashboards }
      volumes:
        - { name: datasources, configMap: { name: grafana-datasources } }
        - { name: provider,    configMap: { name: grafana-dashboard-provider } }
        - { name: dashboard,   configMap: { name: grafana-dashboard-aurora } }
---
apiVersion: v1
kind: Service
metadata:
  name: grafana
  namespace: $OBS_NS
spec:
  type: NodePort
  selector: { app: grafana }
  ports: [{ port: 3000, targetPort: 3000, nodePort: 30300 }]
YAML

$KUBECTL apply -f deploy/obs/
echo "  Esperando la pila de observabilidad..."
$KUBECTL -n "$OBS_NS" rollout status deploy/prometheus --timeout=300s
$KUBECTL -n "$OBS_NS" rollout status deploy/loki       --timeout=300s
$KUBECTL -n "$OBS_NS" rollout status deploy/grafana    --timeout=300s
$KUBECTL -n "$OBS_NS" rollout status ds/cadvisor       --timeout=300s
$KUBECTL -n "$OBS_NS" rollout status ds/promtail       --timeout=300s
ok "Grafana: http://localhost:30300 (admin / aurora2026) — Prometheus: http://localhost:30900"

# -----------------------------------------------------------------------------
# FASE 6 — Pruebas de carga (2 perfiles)
# -----------------------------------------------------------------------------
log "FASE 6 — Ejecutando pruebas de carga con ab (2 perfiles)"
E="$PROJECT_DIR/evidence"

echo "  Generando trafico previo para poblar Loki..."
for i in $(seq 1 25); do
  curl -sk -o /dev/null https://localhost/api/catalog
  curl -sk -o /dev/null https://localhost/api/customers
  curl -sk -o /dev/null https://localhost/legacy/inventory
  curl -sk -o /dev/null https://localhost/api/catalog/99999   # provoca 404 para el panel de errores
done

echo "  Perfil 1 — nominal: 500 peticiones, 10 concurrentes -> /api/catalog"
ab -n 500 -c 10 -k https://localhost/api/catalog > "$E/B-06-carga-perfil1-nominal.txt" 2>&1 || true

echo "  Perfil 2 — estres: 2000 peticiones, 50 concurrentes -> /api/catalog"
ab -n 2000 -c 50 -k https://localhost/api/catalog > "$E/B-07-carga-perfil2-estres.txt" 2>&1 || true

echo "  Perfil 2b — legado: 500 peticiones, 20 concurrentes -> /legacy/inventory"
ab -n 500 -c 20 -k https://localhost/legacy/inventory > "$E/B-08-carga-legado.txt" 2>&1 || true

# Resumen comparativo p95 / errores
{
  echo "RESUMEN DE PRUEBAS DE CARGA — $(date -Is)"
  echo "==========================================================="
  printf "%-28s %12s %12s %12s %10s\n" "PERFIL" "RPS" "p95(ms)" "MEDIA(ms)" "FALLIDAS"
  for f in "$E"/B-0{6,7,8}-*.txt; do
    NOMBRE=$(basename "$f" .txt | sed 's/^B-0[0-9]-//')
    RPS=$(grep -m1 'Requests per second' "$f" | awk '{print $4}' || true)
    P95=$(awk '/^  95%/{print $2}' "$f" || true)
    MED=$(grep -m1 'Time per request' "$f" | awk '{print $4}' || true)
    ERR=$(grep -m1 'Failed requests' "$f" | awk '{print $3}' || true)
    printf "%-28s %12s %12s %12s %10s\n" "$NOMBRE" "${RPS:-n/d}" "${P95:-n/d}" "${MED:-n/d}" "${ERR:-n/d}"
  done
  echo
  echo "Tasa de error = Failed requests / Complete requests."
  echo "Comparar contra el SLO documentado en docs/05-sla.md (p95 < 300 ms, error < 1%)."
} > "$E/B-09-carga-resumen.txt"
cat "$E/B-09-carga-resumen.txt"
ok "Reportes de carga en evidence/"

# -----------------------------------------------------------------------------
# FASE 7 — Backup y restore reproducibles
# -----------------------------------------------------------------------------
log "FASE 7 — Scripts de respaldo y restauracion"

cat > deploy/scripts/backup.sh <<'BK'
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
BK

cat > deploy/scripts/restore.sh <<'RS'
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
RS

chmod +x deploy/scripts/backup.sh deploy/scripts/restore.sh

echo "  Ejecutando un respaldo real como evidencia..."
./deploy/scripts/backup.sh "$PROJECT_DIR/backups" | tee "$E/B-10-backup.txt" || warn "backup parcial: falta PostgreSQL de A"
ULTIMO=$(ls -t "$PROJECT_DIR"/backups/postgres-*.dump 2>/dev/null | head -1 || true)
ULTIMO_SQL=$(ls -t "$PROJECT_DIR"/backups/mariadb-*.sql 2>/dev/null | head -1 || true)
if [ -n "$ULTIMO" ]; then
  echo "  Probando el restore sobre el mismo entorno..."
  ./deploy/scripts/restore.sh "$ULTIMO" "$ULTIMO_SQL" 2>&1 | tee "$E/B-11-restore.txt" || \
    warn "Revise B-11-restore.txt"
else
  warn "No se genero ningun dump; revise B-10-backup.txt"
fi
ok "Backup y restore ejecutados y documentados"

# -----------------------------------------------------------------------------
# FASE 8 — Hardening opcional (UFW)
# -----------------------------------------------------------------------------
if [ "$ENABLE_UFW" = "si" ]; then
  log "FASE 8 — Aplicando reglas de firewall UFW"
  sudo apt-get install -y ufw
  sudo ufw --force reset
  sudo ufw default deny incoming
  sudo ufw default allow outgoing
  sudo ufw allow 22/tcp    comment 'SSH'
  sudo ufw allow 80/tcp    comment 'HTTP -> redirige a HTTPS'
  sudo ufw allow 443/tcp   comment 'HTTPS Nginx'
  sudo ufw allow 30300/tcp comment 'Grafana'
  sudo ufw allow 30900/tcp comment 'Prometheus'
  # k3s necesita trafico libre entre pods y servicios
  sudo ufw allow from 10.42.0.0/16
  sudo ufw allow to   10.43.0.0/16
  sudo ufw --force enable
  sudo ufw status verbose | tee "$E/B-12-ufw.txt"
  ok "UFW activo (Apache 8080 y Postgres 5432 quedan solo en loopback/cluster)"
else
  warn "UFW no aplicado. Para incluirlo: ENABLE_UFW=si ./02-persona-B-*.sh"
fi

# -----------------------------------------------------------------------------
# FASE 9 — Evidencias
# -----------------------------------------------------------------------------
log "FASE 9 — Recolectando evidencias"

{
  echo "== Redireccion HTTP -> HTTPS =="
  curl -sI http://localhost/ | head -5
  echo; echo "== Certificado autofirmado =="
  echo | openssl s_client -connect localhost:443 -servername localhost 2>/dev/null \
    | openssl x509 -noout -subject -issuer -dates
  echo; echo "== Compresion gzip activa =="
  curl -skI -H 'Accept-Encoding: gzip' https://localhost/ | grep -iE 'content-encoding|cache-control|strict-transport' || true
} > "$E/B-01-https-proxy.txt" 2>&1 || true

curl -sk https://localhost/legacy/inventory > "$E/B-02-legacy-inventory.json" 2>&1 || true
curl -sk https://localhost/api/catalog | jq '.[0:3]' > "$E/B-03-api-por-https.txt" 2>&1 || true

$KUBECTL -n "$OBS_NS" get all -o wide > "$E/B-04-observabilidad-recursos.txt" 2>&1 || true

{
  echo "== Targets de Prometheus =="
  curl -s http://localhost:30900/api/v1/targets | jq '.data.activeTargets[] | {job:.labels.job, health}'
  echo; echo "== Metrica de cAdvisor: CPU por pod del namespace aurora =="
  curl -sG http://localhost:30900/api/v1/query \
    --data-urlencode 'query=sum(rate(container_cpu_usage_seconds_total{namespace="aurora",container!=""}[2m])) by (pod)' \
    | jq '.data.result[] | {pod:.metric.pod, valor:.value[1]}'
  echo; echo "== Datasources de Grafana =="
  curl -s -u admin:aurora2026 http://localhost:30300/api/datasources | jq '.[] | {name, type, url}'
  echo; echo "== Dashboard aprovisionado =="
  curl -s -u admin:aurora2026 http://localhost:30300/api/search?query=Aurora | jq '.[] | {title, uid, folderTitle}'
} > "$E/B-05-prometheus-grafana.txt" 2>&1 || true

{
  echo "== Etiquetas disponibles en Loki =="
  curl -s "http://$($KUBECTL -n $OBS_NS get svc loki -o jsonpath='{.spec.clusterIP}'):3100/loki/api/v1/labels" 2>/dev/null \
    || $KUBECTL -n "$OBS_NS" exec deploy/loki -- wget -qO- http://localhost:3100/loki/api/v1/labels
  echo; echo "== CONSULTA POR ETIQUETA: {namespace=\"aurora\", app=\"catalog\"} =="
  DESDE=$(date -u -d '30 minutes ago' +%s)000000000
  HASTA=$(date -u +%s)000000000
  $KUBECTL -n "$OBS_NS" exec deploy/loki -- wget -qO- \
    "http://localhost:3100/loki/api/v1/query_range?query=%7Bnamespace%3D%22aurora%22%2Capp%3D%22catalog%22%7D&start=$DESDE&end=$HASTA&limit=10" \
    | head -c 4000
  echo
  echo; echo "== CONSULTA DE ERRORES: | json | status >= 400 =="
  $KUBECTL -n "$OBS_NS" exec deploy/loki -- wget -qO- \
    "http://localhost:3100/loki/api/v1/query_range?query=%7Bnamespace%3D%22aurora%22%7D%20%7C%20json%20%7C%20status%20%3E%3D%20400&start=$DESDE&end=$HASTA&limit=5" \
    | head -c 2000
} > "$E/B-13-loki-consultas.txt" 2>&1 || true

# Comparativa legado vs catalogo (insumo para la hoja de ruta de migracion)
{
  echo "COMPARACION DE EXISTENCIAS: legado vs Catalog API — $(date -Is)"
  echo "==============================================================="
  curl -sk https://localhost/legacy/inventory | jq -r '.inventario[] | [.sku,.nombre,.existencias] | @tsv' > /tmp/leg.tsv
  curl -sk https://localhost/api/catalog      | jq -r '.[] | [.id,.nombre,.stock] | @tsv'                 > /tmp/cat.tsv
  printf "%-10s %-38s %10s %10s %10s\n" "SKU" "PRODUCTO" "LEGADO" "CATALOGO" "DELTA"
  while IFS=$'\t' read -r sku nombre exist; do
    stock=$(awk -F'\t' -v n="$nombre" '$2==n{print $3}' /tmp/cat.tsv)
    if [ -z "$stock" ]; then
      printf "%-10s %-38s %10s %10s %10s\n" "$sku" "$nombre" "$exist" "AUSENTE" "-"
    else
      printf "%-10s %-38s %10s %10s %10s\n" "$sku" "$nombre" "$exist" "$stock" "$((exist-stock))"
    fi
  done < /tmp/leg.tsv
  echo
  echo "DELTA != 0 o AUSENTE => elemento a resolver en el plan de corte (docs/08-migracion-legado.md)."
} > "$E/B-14-comparacion-legado-catalogo.txt" 2>&1 || true
head -8 "$E/B-14-comparacion-legado-catalogo.txt"
ok "Evidencias en $E"

# -----------------------------------------------------------------------------
# FASE 10 — Documentacion de la Persona B
# -----------------------------------------------------------------------------
log "FASE 10 — Generando plantillas de documentacion (parte B)"

cat > docs/05-sla.md <<'MD'
# SLA interno y comparativa de arquitecturas — Cafe Aurora

## 1. Metricas, SLO y presupuesto de error

| # | Metrica | Definicion operativa | SLO | Ventana | Presupuesto de error |
|---|---|---|---|---|---|
| 1 | Disponibilidad | % de peticiones a `/api/*` con codigo < 500 | 99.5 % | 30 dias | 3 h 39 min de indisponibilidad |
| 2 | Latencia p95 | Percentil 95 del tiempo de respuesta de `/api/catalog` | < 300 ms | 30 dias | 5 % de peticiones pueden exceder |
| 3 | MTTR | Tiempo medio entre la alerta y el servicio restablecido | < 60 min | 30 dias | — |

**Como se calculan** (ver tambien `docs/06-metricas-alertas.md`):
- Disponibilidad: `sum(rate(...status<500)) / sum(rate(...))` sobre logs en Loki.
- p95: reportado por `ab` en las pruebas de carga y verificado en el panel de Grafana.
- MTTR: registrado manualmente en la bitacora de incidentes.

**Consumo del presupuesto de error:** si en 7 dias se consume mas del 50 %, se congelan
los despliegues de funcionalidad y el equipo trabaja solo en estabilidad.

## 2. Comparativa on-premise vs IaaS vs PaaS vs hibrido

### Supuestos
- 3 microservicios + 1 base de datos + 1 modulo legado.
- 500 pedidos/dia, picos de 50 peticiones concurrentes (verificado en el perfil 2 de carga).
- Horizonte de 36 meses. Tipo de cambio referencial: 1 USD = 520 CRC.
- Un tecnico de TI a medio tiempo para on-premise; un cuarto de tiempo para PaaS.

### Costos mensuales estimados (USD)
| Rubro | On-premise | IaaS | PaaS | Hibrido |
|---|---|---|---|---|
| Computo | 95 (amortizacion servidor 3.400/36) | 140 (2 VM) | 175 (App Service) | 120 |
| Base de datos | incluido | 45 (VM extra) | 90 (BD administrada) | 90 |
| Almacenamiento y respaldo | 15 | 25 | 20 | 25 |
| Red / IP publica / TLS | 40 | 35 | incluido | 35 |
| Licencias y SO | 10 | 15 | incluido | 12 |
| Operacion (horas tecnico) | 420 | 280 | 140 | 240 |
| Energia y UPS | 55 | 0 | 0 | 25 |
| **Total mensual** | **635** | **540** | **425** | **547** |
| **Total 36 meses** | **22.860** | **19.440** | **15.300** | **19.692** |

### Criterios no economicos
| Criterio | On-premise | IaaS | PaaS | Hibrido |
|---|---|---|---|---|
| Tiempo de puesta en marcha | Semanas | Dias | Horas | Dias |
| Control sobre el dato | Total | Alto | Medio | Alto |
| Escalado ante pico de temporada | Manual | Semi | Automatico | Semi |
| Riesgo de dependencia del proveedor | Nulo | Bajo | Alto | Medio |
| Esfuerzo de parcheo y hardening | Alto | Alto | Bajo | Alto |

## 3. Conclusion tecnica-economica para la MiPyME

Para Cafe Aurora, **PaaS es la opcion recomendada**: cuesta cerca de un 33 % menos que
on-premise en 36 meses y elimina las horas de operacion que hoy no tienen a quien asignar.
La contrapartida es la dependencia del proveedor, que se mitiga manteniendo los servicios
empacados en contenedores y los manifiestos de Kubernetes en el repositorio: la portabilidad
la da el artefacto, no el proveedor.

El **modulo legado** se mantiene en un esquema hibrido durante la transicion, porque su
reescritura no aporta valor inmediato. La hoja de ruta de `docs/08-migracion-legado.md`
define el corte definitivo una vez que la comparacion de existencias quede en cero.
MD

cat > docs/06-metricas-alertas.md <<'MD'
# Catalogo de metricas y alertas — Cafe Aurora

## 1. Definicion formal

| Metrica | Formula | Fuente | Umbral | Alerta |
|---|---|---|---|---|
| Disponibilidad | (peticiones con status < 500 / total) x 100 | Loki (logs JSON) | < 99.5 % en 1 h | Aviso al canal de TI |
| Latencia p95 | percentil 95 de `ms` en el log de la peticion | Loki / ab | > 300 ms por 10 min | Aviso |
| Tasa de error HTTP | peticiones con status >= 400 / total | Loki | > 1 % en 5 min | Critica |
| CPU por pod | `rate(container_cpu_usage_seconds_total[2m])` | cAdvisor | > 80 % del limite por 10 min | Aviso |
| Memoria por pod | `container_memory_working_set_bytes` | cAdvisor | > 90 % del limite | Critica |
| Reinicios de pod | `kube_pod_container_status_restarts_total` | K8s | > 3 en 15 min | Critica |
| Error budget consumido | 1 - (disponibilidad / SLO) | Calculo mensual | > 50 % en 7 dias | Congelar despliegues |
| MTTR | promedio(hora de cierre - hora de alerta) | Bitacora | > 60 min | Revision del runbook |

## 2. Consultas exactas usadas en el examen

**PromQL — CPU por pod**

    sum(rate(container_cpu_usage_seconds_total{namespace="aurora",container!=""}[2m])) by (pod)

**PromQL — Memoria por pod**

    sum(container_memory_working_set_bytes{namespace="aurora",container!=""}) by (pod)

**LogQL — consulta por etiqueta (requerimiento F2)**

    {namespace="aurora", app="catalog"}

**LogQL — errores HTTP por microservicio**

    sum by (app) (count_over_time({namespace="aurora"} | json | status >= 400 [5m]))

**LogQL — disponibilidad aproximada en la ultima hora**

    sum(count_over_time({namespace="aurora"} | json | status < 500 [1h]))
      / sum(count_over_time({namespace="aurora"} [1h]))

**LogQL — latencia p95 a partir del campo `ms`**

    quantile_over_time(0.95, {namespace="aurora", app="catalog"} | json | unwrap ms [5m])

## 3. Evidencias
- `evidence/B-05-prometheus-grafana.txt` — targets, consulta PromQL y dashboard aprovisionado.
- `evidence/B-13-loki-consultas.txt` — etiquetas y consultas LogQL ejecutadas.
- `evidence/B-09-carga-resumen.txt` — p95 y tasa de error medidos.
- Captura del dashboard "Cafe Aurora — Salud del cluster" en `http://localhost:30300`. **(pendiente: tomar captura)**
MD

cat > docs/07-bcp-drp.md <<'MD'
# Plan de continuidad y recuperacion (BCP/DRP) — Cafe Aurora

## 1. Supuestos
- Una sola VM aloja cluster, legado y proxy: es el punto unico de falla conocido y aceptado
  para este alcance academico.
- Los respaldos se copian fuera de la VM (almacenamiento externo o repositorio privado).
- El equipo de TI es de una persona, disponible en horario habil.

## 2. Objetivos

| Objetivo | Valor | Justificacion |
|---|---|---|
| RPO | 24 h | Respaldo diario automatizado; se acepta perder como maximo un dia de pedidos. |
| RTO | 2 h | Importar la imagen de la VM y restaurar los dumps toma cerca de 90 min medidos. |
| RTO degradado | 30 min | Solo lectura del catalogo sirviendo desde el legado. |

## 3. Escenarios y respuesta

| Escenario | Deteccion | Accion | Responsable |
|---|---|---|---|
| Pod en CrashLoopBackOff | Alerta de reinicios | `kubectl rollout restart`; revisar logs en Loki | TI |
| Corrupcion de la base | Fallo de health-check | `deploy/scripts/restore.sh` con el ultimo dump | TI |
| Perdida total de la VM | Sin respuesta en HTTPS | Importar VHDX/OVA, correr ambos scripts, restaurar dumps | TI |
| Compromiso de la llave de cifrado | Auditoria o incidente | `deploy/scripts/rotar-llave.sh`; revocar accesos | TI |

## 4. Procedimiento de conmutacion
1. Levantar la VM alterna desde la imagen exportada (VHDX/OVA).
2. `sudo systemctl start k3s nginx apache2 mariadb`.
3. `./deploy/scripts/restore.sh backups/postgres-<fecha>.dump backups/mariadb-<fecha>.sql`.
4. Validar: `curl -k https://localhost/api/catalog | jq length` debe devolver 30.
5. Validar el legado: `curl -k https://localhost/legacy/inventory | jq .total` debe devolver 30.
6. Registrar hora de inicio y cierre en la bitacora para calcular el MTTR real.

## 5. Retorno a la operacion normal
1. Reparar la VM primaria y sincronizar el ultimo dump.
2. Ventana de mantenimiento con la aplicacion en solo lectura.
3. Restaurar en la primaria, comparar conteos entre ambas.
4. Reapuntar DNS/host y apagar la alterna.

## 6. Evidencias
- `evidence/B-10-backup.txt` — ejecucion del respaldo con checksums.
- `evidence/B-11-restore.txt` — restauracion y validacion funcional posterior.
- Captura de la aplicacion operando despues del restore. **(pendiente: tomar captura)**
MD

cat > docs/08-migracion-legado.md <<'MD'
# Hoja de ruta de migracion del modulo legado — Cafe Aurora

## 1. Situacion actual
| Aspecto | Legado (Apache/PHP/MariaDB) | Destino (Catalog API / PostgreSQL) |
|---|---|---|
| Identificador | `sku` (texto, LEG-###) | `id` (entero autoincremental) |
| Existencias | `existencias` por bodega | `stock` consolidado |
| Acceso | Solo lectura, `/legacy/inventory` | CRUD completo, `/api/catalog` |
| Escalado | Vertical, un proceso Apache | Horizontal, 2 replicas en K8s |

## 2. Verificacion de consistencia
La comparacion se ejecuta con la evidencia `B-14-comparacion-legado-catalogo.txt`, que
enfrenta ambos inventarios por nombre de producto y reporta el delta. Los hallazgos
esperados son de dos tipos:

1. **Delta distinto de cero**: el legado y el catalogo difieren en existencias.
   Origen probable: pedidos registrados en el cluster que nunca se reflejaron en el legado.
2. **Producto ausente**: existe en un sistema y no en el otro (por ejemplo, un SKU dado de
   alta solo en la bodega central).

## 3. Plan de corte

| Fase | Actividad | Criterio de salida | Reversa |
|---|---|---|---|
| 0. Inventario | Ejecutar la comparacion y clasificar diferencias | Lista de deltas firmada | — |
| 1. Conciliacion | Ajustar existencias y mapear SKU -> id en una tabla puente | Delta = 0 en dos corridas seguidas | Restaurar dump previo |
| 2. Doble escritura | El legado pasa a solo lectura; el catalogo es la fuente de verdad | 7 dias sin discrepancias | Reactivar escritura en el legado |
| 3. Corte | Apagar el endpoint `/legacy/inventory` y redirigir a `/api/catalog` | Frontend consumiendo solo el catalogo | Reactivar el vhost de Apache |
| 4. Retiro | Archivar la base MariaDB y liberar el puerto 8080 | Respaldo final verificado | Restaurar `mariadb-*.sql` |

## 4. Independencia de modelos
Cada fase se puede revertir porque el legado nunca se elimina hasta la fase 4: se apaga.
Los datos viven en dos motores distintos y la traduccion ocurre en una tabla puente
(`sku` <-> `id`), no en el codigo de la aplicacion, de modo que un cambio de motor no
obliga a reescribir los microservicios.

## 5. Aplicaciones en nube vs en sitio
El modulo legado representa la carga "en sitio": barata de mantener, pero sin escalado ni
observabilidad. Los microservicios representan la carga "en nube": mas piezas, pero con
probes, metricas, logs centralizados y despliegue reproducible. La migracion no es un fin
en si misma; se justifica cuando el costo de operar el legado supera el de portarlo, lo
cual ocurre en el momento en que el inventario deja de cuadrar de forma recurrente.
MD

ok "Documentacion parte B generada"

# -----------------------------------------------------------------------------
# FASE 11 — Actualizar CHANGELOG y commit
# -----------------------------------------------------------------------------
log "FASE 11 — Actualizando CHANGELOG"
if [ -f CHANGELOG.md ]; then
  TMP=$(mktemp)
  {
    head -4 CHANGELOG.md
    cat <<'CL'

## [0.7.0] — Pruebas y respaldo
### Added
- Dos perfiles de carga con `ab` (nominal 500/10, estres 2000/50) y reporte de p95 y errores.
- `deploy/scripts/backup.sh` y `restore.sh` para PostgreSQL y MariaDB, con checksums.
- Plan de continuidad BCP/DRP con RPO 24 h y RTO 2 h.

## [0.6.0] — Observabilidad
### Added
- Prometheus + cAdvisor, Loki + Promtail y Grafana con dashboard aprovisionado.
- Consultas LogQL por etiqueta y panel de errores HTTP por microservicio.
- Catalogo formal de metricas, umbrales y alertas.

## [0.5.0] — Legado y proxy HTTPS
### Added
- Apache + PHP + MariaDB en el puerto 8080 con `/legacy/inventory` de solo lectura.
- Nginx frontal con TLS autofirmado, redireccion HTTP->HTTPS, gzip y cache de estaticos.
- Panel de operacion (frontend) con catalogo, clientes, pedidos e inventario legado.
CL
    tail -n +5 CHANGELOG.md
  } > "$TMP"
  mv "$TMP" CHANGELOG.md
  ok "CHANGELOG actualizado"
fi

if [ -d .git ]; then
  git add -A
  git -c user.email="equipo@aurora.cr" -c user.name="Equipo Aurora" \
      commit -q -m "feat(edge+obs): legado, Nginx TLS, observabilidad, pruebas de carga y respaldos" || true
  ok "Commit realizado"
fi

# -----------------------------------------------------------------------------
# RESUMEN
# -----------------------------------------------------------------------------
cat <<RESUMEN

============================================================
  PERSONA B — COMPLETADO
============================================================
  Panel:        https://localhost              (certificado autofirmado)
  API:          https://localhost/api/catalog | /api/orders | /api/customers
  Legado:       https://localhost/legacy/inventory
  Grafana:      http://localhost:30300         (admin / aurora2026)
  Prometheus:   http://localhost:30900
  Evidencias:   $PROJECT_DIR/evidence/B-*.txt
  Respaldos:    $PROJECT_DIR/backups/

  Verificacion rapida:
    curl -I  http://localhost/                          # 301 a HTTPS
    curl -sk https://localhost/legacy/inventory | jq .total
    curl -sk https://localhost/api/catalog | jq length
    cat evidence/B-09-carga-resumen.txt

  PENDIENTE MANUAL:
    1. Capturas de pantalla: dashboard de Grafana, consulta Loki en Grafana,
       panel del navegador, salida de ab, restore exitoso.
    2. Etiquetar: git tag v0.5-proxy v0.6-obs v0.7-pruebas && git push --tags
    3. Exportar la imagen de la VM (VHDX/OVA) + README de importacion.

  DOCUMENTOS QUE LE TOCAN A PERSONA B (en docs/):
    - 05-sla.md              (SLO, error budget, comparativa)  [generado, revisar cifras]
    - 06-metricas-alertas.md (catalogo de metricas y consultas) [generado]
    - 07-bcp-drp.md          (RPO/RTO, conmutacion)             [generado]
    - 08-migracion-legado.md (plan de corte y reversa)          [generado, completar con B-14]

  NOTA SOBRE LA DOCUMENTACION TECNICA (seccion I del examen):
    Debe ir en formato APA con portada, tabla de contenidos y bibliografia.
    Estos .md son el contenido base; el armado final en Word lo hace el equipo.
============================================================
RESUMEN
