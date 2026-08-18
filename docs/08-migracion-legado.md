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
