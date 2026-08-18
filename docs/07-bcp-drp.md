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
