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
