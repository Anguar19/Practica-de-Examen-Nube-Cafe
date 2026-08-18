[README-importacion-VM.md](https://github.com/user-attachments/files/31163006/README-importacion-VM.md)
# Café Aurora S.R.L. — Imagen de VM (Examen Integral ITI-522)

Este documento explica cómo importar y arrancar la máquina virtual que contiene
**toda la solución integrada** del examen (microservicios en k3s, módulo legado,
reverse proxy HTTPS, observabilidad, pruebas y respaldos).

## 1. Contenido de la entrega

- Imagen de VM exportada (formato `.vhdx` para Hyper-V).
- Repositorio público del proyecto: https://github.com/Anguar19/Practica-de-Examen-Nube-Cafe
- Este README de importación.

## 2. Requisitos del anfitrión

- Windows 10/11 Pro o Enterprise con **Hyper-V** habilitado
  (Panel de control → Programas → Activar características de Windows → Hyper-V).
- Recursos recomendados para la VM: **4 vCPU, 6–8 GB de RAM, 60 GB de disco**.
- Virtualización habilitada en el BIOS/UEFI.

## 3. Importar la VM en Hyper-V

1. Abre el **Administrador de Hyper-V**.
2. Menú **Acción → Importar máquina virtual…**
3. **Siguiente** → selecciona la **carpeta exportada** (la que contiene las
   subcarpetas `Virtual Machines`, `Virtual Hard Disks`, `Snapshots`).
4. Elige el tipo de importación:
   **"Copiar la máquina virtual (crear un id. único)"** (recomendado).
5. Deja las rutas por defecto o elígelas → **Siguiente** hasta **Finalizar**.
6. Cuando aparezca en la lista, verifica en **Configuración** que el
   adaptador de red esté conectado al conmutador correcto (p. ej. *Default Switch*).

> Si solo se entregó el archivo `.vhdx` (sin carpeta de exportación):
> crea una VM nueva de **Generación 2** (o 1, según cómo se creó), y en el paso
> de disco duro elige **"Usar un disco duro virtual existente"** apuntando al `.vhdx`.

## 4. Arrancar e iniciar sesión

1. Clic derecho sobre la VM → **Iniciar**, luego **Conectar**.
2. Inicia sesión en la consola (Ubuntu Server, solo texto):
   - Usuario: `<usuario>`
   - Contraseña: `<contraseña>`
   (Al escribir la contraseña no se muestra nada; es normal.)
3. Obtén la IP de la VM: `hostname -I` (usa la dirección `172.x` o `192.168.x`).

## 5. Servicios y accesos

Desde un navegador del anfitrión (acepta el aviso de certificado autofirmado):

| Servicio            | URL                                   | Credenciales        |
|---------------------|---------------------------------------|---------------------|
| Panel de operación  | `https://<IP-de-la-VM>`               | —                   |
| API catálogo        | `https://<IP-de-la-VM>/api/catalog`   | —                   |
| API clientes        | `https://<IP-de-la-VM>/api/customers` | —                   |
| Módulo legado       | `https://<IP-de-la-VM>/legacy/inventory` | —                |
| Grafana             | `http://<IP-de-la-VM>:30300`          | admin / aurora2026  |
| Prometheus          | `http://<IP-de-la-VM>:30900`          | —                   |

## 6. Verificación rápida (dentro de la VM)

```bash
curl -sI http://localhost/                          # 301 -> HTTPS
curl -sk https://localhost/api/catalog   | jq length   # 30
curl -sk https://localhost/legacy/inventory | jq .total # 30
sudo k3s kubectl -n aurora get pods                 # microservicios Running
sudo k3s kubectl -n obs    get pods                 # observabilidad Running
cat ~/cafe-aurora/evidence/B-09-carga-resumen.txt   # pruebas de carga
```

## 7. Reproducir desde cero (opcional)

Los scripts son idempotentes y están en el repositorio:

```bash
git clone https://github.com/Anguar19/Practica-de-Examen-Nube-Cafe.git
cd Practica-de-Examen-Nube-Cafe
# 1) Persona A (infraestructura + microservicios en k3s)
./01-persona-A-*.sh
# 2) Persona B (legado, proxy HTTPS, observabilidad, pruebas, respaldo)
./02-persona-B-legado-proxy-observabilidad.sh
```

## 8. Respaldo y restauración

```bash
cd ~/cafe-aurora
./deploy/scripts/backup.sh                                  # genera dumps en backups/
./deploy/scripts/restore.sh backups/postgres-<fecha>.dump backups/mariadb-<fecha>.sql
```

---
Equipo: `<Estudiante 1>` y `<Estudiante 2>` — ITI-522 Computación en la Nube — Café Aurora S.R.L.
