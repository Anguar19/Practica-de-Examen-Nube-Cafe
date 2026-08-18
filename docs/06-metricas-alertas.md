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
