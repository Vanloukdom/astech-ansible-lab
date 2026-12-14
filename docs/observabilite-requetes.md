# Observabilité — bibliothèque de requêtes (version Docker / Ansible)

Requêtes PromQL (Prometheus) et LogQL (Loki) adaptées au lab sans Kubernetes.

Stack : Prometheus, Alertmanager, Grafana, Loki, Tempo, Alloy, cAdvisor, node-exporter, métriques Traefik.
Environnements : `astech-dev` (2 → 5 instances) et `astech-prod` (3 instances).

> Grafana → **Explore** → source (Prometheus, Loki ou Tempo) → mode **Code**.
> **Instant** pour un chiffre, **Range** pour une courbe.

---

## 0. D'où viennent les labels ?

| Source | Labels utiles | Remplace (version K8s) |
|---|---|---|
| cAdvisor | `name` (nom du conteneur), `container_label_astech_app`, `container_label_astech_env` | `pod`, `namespace`, `container` |
| Traefik | `service="astech-dev@file"`, `code`, `method`, `url` (instance) | métriques Ingress (absentes avant) |
| Alloy → Loki | `container`, `app`, `env`, `host` | `namespace`, `pod`, `container`, `app` |
| node-exporter | `instance`, `mountpoint`, `device` | — |

Les labels `astech.app` et `astech.env` sont posés par Ansible sur chaque conteneur (`roles/app/tasks/instance.yml`)
et **seuls ceux-là** sont exportés par cAdvisor (`--whitelisted_container_labels`) : cardinalité maîtrisée.

---

## 1. Trafic et erreurs (Traefik)

**Requêtes par seconde, par environnement**
```promql
sum by (service) (rate(traefik_service_requests_total{service=~"astech-.*"}[1m]))
```

**Répartition par code HTTP en prod**
```promql
sum by (code) (rate(traefik_service_requests_total{service="astech-prod@file"}[5m]))
```

**Taux d'erreur 5xx (%)**
```promql
100 * sum(rate(traefik_service_requests_total{service="astech-prod@file", code=~"5.."}[5m]))
    / sum(rate(traefik_service_requests_total{service="astech-prod@file"}[5m]))
```

**Latence p95 (secondes)**
```promql
histogram_quantile(0.95,
  sum by (le) (rate(traefik_service_request_duration_seconds_bucket{service="astech-prod@file"}[5m])))
```

**Instances saines vues par Traefik**
```promql
sum by (service) (traefik_service_server_up{service=~"astech-.*"})
traefik_service_server_up{service="astech-dev@file"}          # détail par instance (label url)
```
> Pendant un rolling update, une instance disparaît puis réapparaît : c'est le retrait volontaire du load balancer.

Méthode **RED** complète : Rate (1re requête), Errors (3e), Duration (4e).

---

## 2. Ressources des conteneurs (cAdvisor)

**Mémoire par instance (Mi)**
```promql
container_memory_working_set_bytes{container_label_astech_app="astech-app", container_label_astech_env="prod"} / 1024 / 1024
```

**Mémoire en % de la limite**
```promql
100 * container_memory_working_set_bytes{container_label_astech_env="prod", container_label_astech_app="astech-app"}
    / container_spec_memory_limit_bytes{container_label_astech_env="prod", container_label_astech_app="astech-app"}
```
> Plus besoin de `sum by (pod)` des deux côtés : les deux métriques viennent de cAdvisor et ont les mêmes labels.

**CPU par instance (millicores)**
```promql
1000 * sum by (name) (rate(container_cpu_usage_seconds_total{container_label_astech_app="astech-app", container_label_astech_env="dev"}[1m]))
```

**CPU en % de la limite (base de l'autoscaling)**
```promql
sum(rate(container_cpu_usage_seconds_total{container_label_astech_env="dev", container_label_astech_app="astech-app"}[1m]))
  / sum(container_spec_cpu_quota{container_label_astech_env="dev", container_label_astech_app="astech-app"}
        / container_spec_cpu_period{container_label_astech_env="dev", container_label_astech_app="astech-app"})
```

**CPU bridé (throttling)**
```promql
rate(container_cpu_cfs_throttled_periods_total{container_label_astech_env="dev"}[1m])
```

**Nombre d'instances en cours d'exécution**
```promql
count by (container_label_astech_env) (container_memory_working_set_bytes{container_label_astech_app="astech-app"})
```

**Redémarrages (changements de date de démarrage)**
```promql
changes(container_start_time_seconds{container_label_astech_app="astech-app"}[10m])
```
> Docker n'expose pas de compteur de redémarrages à Prometheus : on compte les changements de `container_start_time_seconds`.

---

## 3. Hôte (node-exporter)

```promql
100 * (1 - node_filesystem_avail_bytes{mountpoint="/"} / node_filesystem_size_bytes{mountpoint="/"})   # disque utilisé %
100 * (1 - node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes)                                 # mémoire utilisée %
1 - avg(rate(node_cpu_seconds_total{mode="idle"}[5m]))                                                  # CPU utilisé
node_load1
```

---

## 4. Logs (Loki)

**Logs de la prod**
```logql
{app="astech-app", env="prod"}
```

**Un seul conteneur**
```logql
{container="astech-prod-2"}
```

**Logs d'accès Traefik en erreur**
```logql
{app="traefik"} | json | DownstreamStatus >= 500
```

**Requêtes lentes (> 200 ms) côté nginx**
```logql
{app="astech-app"} | regexp `rt=(?P<rt>[0-9.]+)` | rt > 0.2
```

**Nombre de requêtes par environnement (15 min)**
```logql
sum by (env) (count_over_time({app="astech-app"} |= "HTTP/" [15m]))
```

**Top 5 des URL**
```logql
topk(5, sum by (path) (count_over_time({app="astech-app", env="dev"}
  | pattern `<_> - <_> [<_>] "<method> <path> <_>" <status> <_>` [1h])))
```

**Taux d'erreur HTTP depuis les logs nginx**
```logql
100 *
sum(count_over_time({app="astech-app", env="prod"} | pattern `<_> - <_> [<_>] "<_>" <status> <_>` | status >= 400 [15m]))
/
sum(count_over_time({app="astech-app", env="prod"} | pattern `<_> - <_> [<_>] "<_>" <status> <_>` | status != "" [15m]))
```

**IP réelle des clients (transmise par Traefik)**
```logql
sum by (client) (count_over_time({app="astech-app"} | regexp `xff="(?P<client>[^",]+)` [1h]))
```

**Plus de bruit de sondes ni de favicon**
```logql
{app="astech-app"} |= "healthz"        # doit être vide : access_log off dans nginx.conf
{app="astech-app"} |= "favicon.ico"    # vide aussi : réponse 204 sans log
```

**Logs des conteneurs gérés par Ansible, par composant**
```logql
sum by (app) (count_over_time({app=~".+"}[5m]))
```

---

## 5. Traces (Tempo) et corrélation

Traefik crée une trace par requête et transmet l'en-tête `traceparent` à nginx, qui l'écrit dans son log.

1. Explore → **Loki** → `{app="astech-app", env="dev"}` → déplier une ligne → bouton **TraceID** → la trace s'ouvre dans Tempo.
2. Explore → **Tempo** → recherche TraceQL :
   ```traceql
   { resource.service.name = "traefik" && span.http.response.status_code >= 500 }
   { resource.service.name = "traefik" && duration > 200ms }
   ```
3. Depuis une trace : bouton **Logs for this span** → retour aux logs correspondants dans Loki.

---

## 6. Alertes en place

| Alerte | Fichier | Condition |
|---|---|---|
| `AstechInstancesManquantes` | `roles/app/templates/prometheus-rules.yml.j2` | Instances saines (Traefik) < attendu pendant 2 min |
| `AstechRedemarragesFrequents` | idem | > 2 redémarrages en 10 min |
| `AstechMemoireProcheLimite` | idem | > 80 % de la limite mémoire pendant 5 min |
| `AstechErreurs5xx` | idem | > 5 % de 5xx pendant 5 min |
| `AstechLatenceElevee` | idem | p95 > 500 ms pendant 10 min |
| `AstechChargeElevee` (dev) | idem | CPU > 50 % de la limite pendant 1 min → autoscaling |
| `CibleInjoignable` | `roles/observability/templates/rules-platform.yml.j2` | `up == 0` pendant 2 min |
| `DisqueBientotPlein` | idem | < 10 % libre pendant 10 min |
| `MemoireHoteSaturee` | idem | < 10 % disponible pendant 5 min |

Vérifier : Prometheus → **Alerts**, Alertmanager (tunnel SSH 9093), ou `make status`.

Déclencher `AstechInstancesManquantes` en prod :

```bash
ssh deploy@93.127.162.226 'docker stop astech-prod-3'
# attendre 2 min → alerte "firing"
make deploy ENV=prod ARGS="-e app_deploy_confirm=false"    # Ansible recrée l'instance → "resolved"
```

---

## 7. À retenir

1. Exclure le bruit **à la source** (nginx `access_log off`) plutôt qu'à chaque requête.
2. Métriques côté **proxy** (Traefik) pour l'expérience utilisateur ; métriques **conteneur** (cAdvisor) pour la capacité.
3. Logs, métriques et traces **reliés** (traceparent → Tempo, Tempo → Loki).
4. Cardinalité : peu de labels, stables (`app`, `env`, `container`). Jamais d'IP, d'URL ou d'identifiant en label : les extraire à la requête.
5. `for:` sur les alertes pour ne signaler que les problèmes qui durent.
