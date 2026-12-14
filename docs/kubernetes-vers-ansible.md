# De Kubernetes/Helm/Argo CD à Ansible

Ce document reprend chaque élément de `astech-gitops-lab` et montre comment il est réalisé ici,
ce qu'on gagne et ce qu'on perd.

## 1. Le changement de modèle

| | Version Kubernetes | Version Ansible |
|---|---|---|
| Modèle | **Réconciliation continue** : des contrôleurs comparent sans arrêt l'état réel à l'état voulu | **Exécution à la demande** : Ansible compare et corrige quand on le lance |
| Qui détecte une dérive ? | Kubernetes (instance morte → recréée), Argo CD (`selfHeal`) | Docker (`restart_policy`), Traefik (`healthCheck`), et la prochaine exécution d'Ansible |
| État voulu stocké dans | etcd (+ Git via Argo CD) | Git uniquement (inventaires, rôles) |
| Unité déployée | Pod | Conteneur Docker |
| Réseau | Services, DNS du cluster | Réseaux Docker, DNS par nom de conteneur |

Conséquence : si quelqu'un supprime un conteneur à la main, rien ne le recrée avant le prochain `make deploy`
(sauf crash du processus, que Docker relance). Pour s'en rapprocher : exécution planifiée (cron, AAP), ou Event-Driven Ansible.

## 2. Correspondance élément par élément

| Kubernetes / Helm / Argo CD | Ici | Fichier |
|---|---|---|
| `values.yaml` | `defaults/main.yml` du rôle | `roles/app/defaults/main.yml` |
| `values-dev.yaml`, `values-prod.yaml` | `group_vars` par inventaire | `inventories/*/group_vars/all/main.yml` |
| `values.schema.json` | `meta/argument_specs.yml` | `roles/app/meta/argument_specs.yml` |
| Templates Helm (Go templates) | Templates Jinja2 | `roles/*/templates/*.j2` |
| ``{{`{{ $value }}`}}`` (échappement Helm) | `{% raw %}{{ $value }}{% endraw %}` | `roles/app/templates/prometheus-rules.yml.j2` |
| `helm template` | `--check --diff`, rendu des templates | `make check` |
| Deployment `replicas: 3` | Boucle sur `astech-prod-1..3` | `roles/app/tasks/rolling.yml` |
| `image` + `imagePullPolicy` | `docker_image` (build ou pull) + `pull: missing` | `roles/app/tasks/image.yml` |
| `imagePullSecrets` | `docker_login` + Vault | `roles/app/tasks/image.yml` |
| `resources.requests/limits` | `memory_reservation`, `memory`, `cpus` | `roles/app/tasks/instance.yml` |
| `readinessProbe` | `healthCheck` Traefik (instance écartée du trafic) + attente `healthy` avant remise en service | `traefik-dynamic.yml.j2`, `instance.yml` |
| `livenessProbe` | `HEALTHCHECK` Docker + `restart_policy` | `instance.yml` |
| `progressDeadlineSeconds: 120` | `app_health_retries × app_health_delay` (60 s) | `roles/app/defaults/main.yml` |
| Rolling update (`maxUnavailable`) | Une instance à la fois, retirée de Traefik avant remplacement | `roles/app/tasks/instance.yml` |
| `kubectl rollout undo` | Rollback automatique (`rescue`) ou `-e app_version=<précédente>` | `instance.yml` |
| Service (ClusterIP) | Service Traefik `loadBalancer.servers` | `traefik-dynamic.yml.j2` |
| Ingress `host:` | Router Traefik `Host(...)` | `traefik-dynamic.yml.j2` |
| Namespace `astech-dev` | Préfixe `astech-dev-*` + labels `astech.env=dev` | — |
| HPA | Alerte + Event-Driven Ansible + `scale.yml` | `extensions/eda/rulebooks/autoscale.yml` |
| `replicas` retiré quand l'HPA est actif | Nombre d'instances conservé entre min et max | `roles/app/tasks/replicas.yml` |
| PodDisruptionBudget `minAvailable: 1` | Une seule instance retirée à la fois, `serial: 1`, avertissement si 1 instance | `instance.yml`, `validate.yml`, `deploy.yml` |
| `kubectl drain --dry-run` | `--check` / `check_mode: true` | — |
| Argo CD `automated` (dev) | `make deploy` ou job CI `deploy-dev` | `.github/workflows/ci.yml` |
| Argo CD sans `automated` (prod) | Confirmation `pause` + `assert` | `roles/app/tasks/confirm.yml` |
| Argo CD `prune: true` | Suppression des instances en trop | `roles/app/tasks/scale_down.yml` |
| Argo CD `selfHeal: true` | Pas d'équivalent continu (voir §1) | — |
| État `Synced` / `Healthy` | `changed=0` au second passage / `verify.yml` + `status.yml` | `playbooks/status.yml` |
| metrics-server | cAdvisor | `roles/observability/tasks/exporters.yml` |
| kube-state-metrics | Labels Docker via cAdvisor + métriques Traefik | idem |
| PrometheusRule (CRD + label `release`) | Fichier de règles déposé dans `rules/` + rechargement | `roles/app/tasks/alerts.yml` |
| Secret `alertmanager-config` | Template Alertmanager + Vault | `roles/observability/templates/alertmanager.yml.j2` |
| Alloy `discovery.kubernetes` | Alloy `discovery.docker` | `roles/observability/templates/config.alloy.j2` |
| `traefik-values.yaml` (NodePort, ingressendpoint) | Port publié directement par Docker | `roles/traefik/` |
| Relais `socat` (kind) | Inutile : Traefik écoute directement sur l'hôte | — |

## 3. L'incident « Progressing » n'existe plus

Dans la version K8s, Argo CD restait en `Progressing` car l'Ingress n'avait pas d'adresse (Traefik en NodePort).
Ici, il n'y a ni Ingress ni évaluation de santé par Argo CD : la santé est vérifiée **de bout en bout**
(`roles/app/tasks/verify.yml` interroge l'URL à travers Traefik et contrôle la version servie).
La leçon reste valable : un indicateur de santé n'a de valeur que si l'on sait ce qu'il mesure.

## 4. Ce qu'on gagne, ce qu'on perd

**Gains**

- Beaucoup moins de briques : pas de plan de contrôle, pas d'etcd, pas de CRD, pas d'opérateur. Moins de mémoire consommée sur un VPS de 8 Go.
- Chaque étape est lisible dans l'ordre d'exécution ; pas de « magie » de contrôleur à comprendre.
- Ansible configure aussi **la machine** (paquets, sysctl, SSH, pare-feu), ce que Kubernetes ne fait pas.
- Parfait pour les applications simples, les VM existantes, les environnements réglementés sans Kubernetes.

**Pertes**

- Pas de réconciliation continue ni de replanification sur un autre nœud si la machine tombe.
- Scaling dynamique à construire soi-même (EDA) et plus lent (dizaines de secondes).
- Découverte de services et load balancing multi-machines à câbler (Traefik, Consul...).
- Pas d'écosystème d'opérateurs (bases de données, certificats...).

**Quand choisir quoi**

- Quelques services sur une poignée de machines, équipe réduite → **Ansible + Docker** (ce projet).
- Beaucoup de services, scaling fréquent, plusieurs équipes, besoin d'auto-guérison → **Kubernetes**.
- Dans les deux cas, Ansible reste utile : préparer les nœuds, installer k3s/kubeadm, opérations de maintenance
  (collection `kubernetes.core` pour piloter `kubectl` et Helm depuis Ansible).
