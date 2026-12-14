# astech-ansible-lab

Le projet `astech-gitops-lab` refait **avec Ansible**, sans Kubernetes, Helm ni Argo CD.

La même application (nginx + `index.html`) est déployée en **dev** et en **prod** sur le VPS, derrière **Traefik**,
avec rolling update, rollback automatique, scaling, alertes et une stack d'observabilité complète
(Prometheus, Alertmanager, Grafana, Loki, Tempo, Alloy). Le tout est décrit dans Git et appliqué par Ansible.

```
                         ┌──────────────────────── VPS Hostinger (Ubuntu 24.04) ───────────────────────────┐
 Poste de contrôle       │                                                                                 │
 (VS Code + Ansible) ─SSH┼─► Docker                                                                        │
                         │    ├─ traefik ──► astech-dev-1, astech-dev-2           (réseau astech-web)        │
 Navigateur ──HTTP :80 ──┼─►  │          ├─► astech-prod-1, -2, -3                                         │
                         │    │          └─► grafana                                                       │
                         │    └─ prometheus · alertmanager · loki · tempo · alloy · cadvisor · node-exporter│
                         │                                                       (réseau astech-monitoring) │
                         └─────────────────────────────────────────────────────────────────────────────────┘
```

> Documentation détaillée :
> - [`docs/ansible-guide.md`](docs/ansible-guide.md) : **cours complet Ansible**, illustré par ce projet
> - [`docs/kubernetes-vers-ansible.md`](docs/kubernetes-vers-ansible.md) : chaque notion K8s/Helm/Argo CD et son équivalent ici
> - [`docs/observabilite-requetes.md`](docs/observabilite-requetes.md) : requêtes PromQL / LogQL adaptées à Docker
> - [`docs/exercices-et-entretien.md`](docs/exercices-et-entretien.md) : exercices progressifs et questions d'entretien

---

## Sommaire

1. [Ce qui change par rapport à la version Kubernetes](#1-ce-qui-change-par-rapport-à-la-version-kubernetes)
2. [Arborescence](#2-arborescence)
3. [Prérequis](#3-prérequis)
4. [Déploiement pas à pas](#4-déploiement-pas-à-pas) (étapes 0 à 12)
5. [Opérations courantes](#5-opérations-courantes) (étapes 13 à 20)
6. [Commandes Ansible utiles](#6-commandes-ansible-utiles)
7. [Dépannage](#7-dépannage)
8. [Ce que ce projet démontre](#8-ce-que-ce-projet-démontre)

---

## 1. Ce qui change par rapport à la version Kubernetes

| Version Kubernetes | Version Ansible |
|---|---|
| Cluster kind + `kubectl` | Docker sur le VPS, piloté en SSH par Ansible |
| Chart Helm (`values.yaml`, `values-dev.yaml`) | Rôle `app` (`defaults/main.yml`) + `inventories/<env>/group_vars` |
| Deployment / `replicas` | Conteneurs `astech-<env>-N` créés en boucle |
| Readiness / liveness probes | `HEALTHCHECK` Docker + `healthCheck` Traefik sur `/healthz` |
| Service + Ingress Traefik | Fichier de routes Traefik généré par Ansible (file provider) |
| Rolling update | Remplacement instance par instance, retrait/remise dans le load balancer |
| Argo CD (sync auto en dev, manuelle en prod) | `make deploy` (dev) / confirmation obligatoire (prod) / job CI optionnel |
| HPA | Alerte Prometheus → Alertmanager → **Event-Driven Ansible** → `scale.yml` |
| PodDisruptionBudget | `serial: 1`, retrait d'une seule instance à la fois, avertissement si 1 seule instance |
| `kube-prometheus-stack` (CRD, PrometheusRule) | Conteneurs + fichiers de règles déposés par Ansible (`delegate_to`) |
| Secrets Kubernetes | **Ansible Vault** |
| `helm template` pour vérifier le rendu | `--check --diff`, `ansible-lint`, Molecule |

Améliorations apportées au passage (manques listés dans la version K8s) :

- latence (`rt=`) et IP client réelle (`xff=`) dans les logs nginx ;
- métriques Traefik collectées (débit, erreurs, latence p95) ;
- traces OpenTelemetry Traefik → Alloy → Tempo, avec lien **log ↔ trace** dans Grafana ;
- `/healthz` et `favicon.ico` ne polluent plus les logs ;
- Prometheus, Loki, Grafana : données **persistantes** sur le disque du VPS ;
- **rollback automatique** si la nouvelle version ne devient pas saine.

---

## 2. Arborescence

```
astech-ansible-lab/
├── ansible.cfg                     # configuration d'Ansible (inventaire par défaut, SSH, cache...)
├── requirements.yml                # collections Galaxy à installer
├── Makefile                        # raccourcis : make deploy ENV=prod ...
├── app/                            # source de l'image (Dockerfile, nginx.conf, index.html)
├── inventories/
│   ├── dev/
│   │   ├── hosts.yml               # QUELS serveurs (groupes webservers, monitoring)
│   │   └── group_vars/all/
│   │       ├── main.yml            # variables de la dev (≈ values-dev.yaml)
│   │       └── vault.yml.example   # modèle des secrets → vault.yml chiffré
│   ├── prod/                       # idem pour la prod
│   └── aws/aws_ec2.yml             # exemple d'inventaire dynamique AWS (non utilisé)
├── playbooks/
│   ├── group_vars/all/main.yml     # variables communes à tous les environnements
│   ├── bootstrap.yml               # 1re connexion en root : crée l'utilisateur deploy
│   ├── site.yml                    # tout : platform + monitoring + deploy
│   ├── platform.yml                # système, Docker, Traefik
│   ├── monitoring.yml              # stack d'observabilité
│   ├── deploy.yml                  # application (rolling update)
│   ├── scale.yml                   # scaling manuel / EDA
│   ├── status.yml                  # rapport d'état
│   ├── loadtest.yml                # test de charge (hey)
│   ├── chaos.yml                   # test de résilience
│   └── destroy.yml                 # suppression
├── roles/
│   ├── common/                     # paquets, sysctl, journald, UFW, SSH (+ tests Molecule)
│   ├── docker/                     # Docker Engine, daemon.json, réseaux
│   ├── traefik/                    # reverse proxy
│   ├── observability/              # Prometheus, Alertmanager, Grafana, Loki, Tempo, Alloy, exporters
│   └── app/                        # l'application : image, instances, routes, alertes
├── plugins/filter/astech.py        # filtres Jinja2 maison
├── extensions/eda/rulebooks/       # Event-Driven Ansible (autoscaling)
├── .github/workflows/ci.yml        # lint, syntaxe, Molecule, déploiement dev
└── docs/                           # cours Ansible, correspondances K8s, requêtes, exercices
```

Anatomie d'un rôle (exemple `roles/app`) :

```
roles/app/
├── defaults/main.yml          # valeurs par défaut (priorité la plus basse)
├── meta/main.yml              # description, plateformes, dépendances
├── meta/argument_specs.yml    # validation automatique des variables d'entrée
├── tasks/main.yml             # point d'entrée → importe les autres fichiers de tâches
├── handlers/main.yml          # actions déclenchées par "notify" (rechargement Prometheus)
└── templates/*.j2             # fichiers générés avec Jinja2
```

---

## 3. Prérequis

**Sur le poste de contrôle** (Linux, macOS ou WSL2 sous Windows — Ansible ne tourne pas nativement sous Windows) :

- Python 3.10 ou plus, `git`, `make`
- une clé SSH (`~/.ssh/id_ed25519` et `~/.ssh/id_ed25519.pub`)

**Sur le serveur** : Ubuntu 22.04 ou 24.04, accès root par SSH (cas du VPS Hostinger).

**Ports** : Traefik écoute sur le port 80. Si un cluster k3s ou kind tourne encore sur le VPS et occupe ce port,
le contrôle préalable du rôle `traefik` s'arrête avec un message clair. Deux solutions :
arrêter l'ancien cluster, ou mettre `astech_http_port: 8090` dans `playbooks/group_vars/all/main.yml`
(les URL deviennent alors `http://dev.astech.93.127.162.226.nip.io:8090`).

---

## 4. Déploiement pas à pas

### Étape 0 — Récupérer le projet et créer le dépôt Git

```bash
unzip astech-ansible-lab.zip && cd astech-ansible-lab
git init -b main && git add . && git commit -m "Lab AS-Tech avec Ansible"
gh repo create Vanloukdom/astech-ansible-lab --private --source . --push   # ou créer le dépôt sur github.com puis git push
```

Les fois suivantes : `git clone https://github.com/Vanloukdom/astech-ansible-lab.git`.

### Étape 1 — Installer Ansible dans un environnement Python isolé

```bash
python3 -m venv .venv
source .venv/bin/activate
pip install "ansible-core>=2.17,<2.19" ansible-lint yamllint
ansible --version            # vérifier la ligne "config file = .../astech-ansible-lab/ansible.cfg"
```

> Pourquoi un venv ? La version d'Ansible est figée **par projet** : pas de conflit avec la version du système.

### Étape 2 — Installer les collections

```bash
make deps                    # = ansible-galaxy collection install -r requirements.yml
ansible-galaxy collection list | grep -E "community.docker|community.general|ansible.posix"
```

Les modules utilisés s'écrivent avec leur **nom complet (FQCN)** : `community.docker.docker_container`,
`ansible.builtin.template`... Le préfixe indique la collection qui les fournit.

### Étape 3 — Préparer la clé SSH

```bash
ls ~/.ssh/id_ed25519.pub || ssh-keygen -t ed25519 -C "van@astech"
ssh root@93.127.162.226 'echo connexion OK'    # accepte aussi l'empreinte du serveur (known_hosts)
```

### Étape 4 — Vérifier l'inventaire

L'inventaire dit **où** Ansible agit. Ouvrir `inventories/dev/hosts.yml` et adapter `ansible_host` si besoin.

```bash
make graph                   # = ansible-inventory -i inventories/dev/hosts.yml --graph --vars
```

Résultat attendu :

```
@all:
  |--@ungrouped:
  |--@webservers:
  |  |--vps-hostinger
  |--@monitoring:
  |  |--vps-hostinger
```

### Étape 5 — Créer les secrets avec Ansible Vault

```bash
# 1. Mot de passe Vault, stocké hors de Git (.gitignore)
openssl rand -base64 32 > .vault_pass && chmod 600 .vault_pass

# 2. Fichier de secrets à partir du modèle (dev puis prod)
cp inventories/dev/group_vars/all/vault.yml.example  inventories/dev/group_vars/all/vault.yml
cp inventories/prod/group_vars/all/vault.yml.example inventories/prod/group_vars/all/vault.yml

# 3. Mettre un vrai mot de passe Grafana (12 caractères minimum, le même dans les deux fichiers)
nano inventories/dev/group_vars/all/vault.yml
nano inventories/prod/group_vars/all/vault.yml

# 4. Chiffrer
ansible-vault encrypt --vault-password-file .vault_pass inventories/*/group_vars/all/vault.yml

# 5. Vérifier : le fichier commence par $ANSIBLE_VAULT;1.1;AES256
head -1 inventories/dev/group_vars/all/vault.yml
```

```bash
# 6. Déclarer le fichier de mot de passe dans ansible.cfg (décommenter la ligne)
sed -i 's|^# vault_password_file = .vault_pass|vault_password_file = .vault_pass|' ansible.cfg
```

Sans l'étape 6, **toute** commande qui lit l'inventaire (même `ansible all -m ping`) échoue avec
`Attempting to decrypt but no vault secrets found` : les `group_vars` sont déchiffrés dès leur chargement.

Ensuite : `make vault-edit` (ou `ENV=prod`) pour modifier, `ansible-vault view ...` pour lire.

> Les fichiers `vault.yml` **chiffrés** se commitent. Le fichier `.vault_pass` **jamais**.

### Étape 6 — Bootstrap : créer l'utilisateur `deploy` (une seule fois)

Le VPS ne connaît que `root`. Ce playbook crée `deploy`, y dépose votre clé publique et lui donne `sudo` :

```bash
make bootstrap               # ajouter ARGS=-k si root se connecte par mot de passe (paquet sshpass requis)
```

À partir de là, Ansible se connecte toujours en `deploy` (défini dans `hosts.yml`) et utilise `become: true` (sudo)
uniquement dans les plays qui en ont besoin.

### Étape 7 — Tester la connexion (commandes ad hoc)

```bash
make ping                                                    # → "pong"
ansible all -m ansible.builtin.command -a "uptime"
ansible all -m ansible.builtin.setup -a "filter=ansible_distribution*"
ansible all -b -m ansible.builtin.apt -a "name=htop state=present"   # -b = become (sudo)
```

### Étape 8 — Simuler avant d'appliquer

```bash
ansible-lint && yamllint .                    # qualité du code
make syntax                                   # syntaxe de tous les playbooks
ansible-playbook playbooks/site.yml --list-tasks   # ce qui va être exécuté
make check                                    # --check --diff : rien n'est modifié sur le serveur
```

> En `--check`, certaines tâches dépendent du résultat d'une tâche précédente qui n'a pas réellement eu lieu
> (par exemple attendre qu'un conteneur soit sain) : elles sont sautées. Le check est une **estimation**.

### Étape 9 — Installer la plateforme (système, Docker, Traefik)

```bash
make platform
```

Ce que fait le playbook :

1. `common` : paquets de base, fuseau horaire, sysctl, rotation de journald, mises à jour de sécurité automatiques
   (pare-feu UFW et durcissement SSH disponibles, désactivés par défaut : voir `roles/common/defaults/main.yml`) ;
2. `docker` : dépôt officiel Docker, `daemon.json` (rotation des logs), réseaux `astech-web` et `astech-monitoring` ;
   si le paquet Ubuntu `docker.io` est déjà installé (cas d'un VPS qui faisait tourner kind), il est conservé ;
3. `traefik` : contrôle du port 80, configuration statique, middlewares, conteneur, test de `/ping`.

Relancer `make platform` une seconde fois : le récapitulatif doit afficher **`changed=0`** → c'est l'**idempotence**.

### Étape 10 — Installer l'observabilité

```bash
make monitoring
```

Ordre de déploiement : exporters → Loki → Tempo → Alloy → Alertmanager → Prometheus → Grafana, puis vérification
de `/ready` sur chaque brique (tâche répétée jusqu'au succès avec `until` / `retries`).

Accès :

| Outil | Accès |
|---|---|
| Grafana | `http://grafana.93.127.162.226.nip.io` — utilisateur `admin`, mot de passe du Vault |
| Prometheus | `ssh -L 9090:127.0.0.1:9090 deploy@93.127.162.226` puis http://localhost:9090 |
| Traefik (tableau de bord) | `ssh -L 8080:127.0.0.1:8080 deploy@93.127.162.226` puis http://localhost:8080 |
| Alertmanager | `ssh -L 9093:127.0.0.1:9093 deploy@93.127.162.226` puis http://localhost:9093 |

Seul Traefik (port 80) est exposé publiquement ; tout le reste écoute sur `127.0.0.1`.

### Étape 11 — Déployer l'application en dev

```bash
make deploy                  # ENV=dev par défaut
```

Le rôle `app` :

1. valide les variables (`meta/argument_specs.yml` + `assert`) ;
2. copie `app/` sur le serveur et construit l'image `astech-app:1.3` ;
3. compte les instances existantes et calcule le nombre voulu (2 en dev) ;
4. pour chaque instance : simulation → si changement, retrait du load balancer → recréation → attente `healthy` → remise en service ;
5. supprime les instances en trop, écrit `info.json`, dépose les règles d'alerte sur l'hôte de monitoring, teste l'URL à travers Traefik.

Vérifier :

```bash
curl http://dev.astech.93.127.162.226.nip.io
curl http://dev.astech.93.127.162.226.nip.io/meta/info.json
make status
```

### Étape 12 — Déployer en prod

```bash
make deploy ENV=prod
```

Ansible affiche un récapitulatif et attend que l'on tape **`oui`** (équivalent de la sync manuelle d'Argo CD).
En CI ou en script : `make deploy ENV=prod ARGS="-e app_deploy_confirm=false"`.

```bash
curl http://astech.93.127.162.226.nip.io/meta/info.json      # 3 instances derrière Traefik
```

Pour tout enchaîner sur un serveur neuf : `make bootstrap && make site && make deploy ENV=prod`.

---

## 5. Opérations courantes

### Étape 13 — Publier une nouvelle version (rolling update)

1. Modifier `app/index.html` (ou `nginx.conf`).
2. Augmenter la version : `app_version: "1.4"` dans `roles/app/defaults/main.yml`
   (ou ponctuellement : `make deploy ARGS="-e app_version=1.4"`).
3. Commit, push, puis :

```bash
make deploy
make deploy ENV=prod
```

Pendant la mise à jour, lancer dans un autre terminal :

```bash
while true; do curl -s -o /dev/null -w "%{http_code} " http://dev.astech.93.127.162.226.nip.io; sleep 0.2; done
```

Les codes restent à `200` : chaque instance est retirée de Traefik **avant** d'être remplacée.

> Toujours changer le numéro de version. Reconstruire le même tag écrase l'image précédente :
> le rollback n'aurait plus rien vers quoi revenir.

### Étape 14 — Rollback

**Automatique** : si une instance n'est pas `healthy` en 60 s, le bloc `rescue` la recrée avec l'image précédente,
la remet dans Traefik et arrête le déploiement ; les instances suivantes ne sont pas touchées.

**Manuel** : redéployer la version précédente.

```bash
make deploy ARGS="-e app_version=1.3"
```

### Étape 15 — Changer le nombre d'instances

- **Prod (nombre fixe)** : modifier `app_replicas` dans `inventories/prod/group_vars/all/main.yml`, puis `make deploy ENV=prod`.
- **Dev (autoscaling entre 2 et 5)** :

```bash
make scale-up                # +1 instance (maximum 5)
make scale-down              # retour à 2
```

Un `make deploy` **conserve** le nombre d'instances en place tant qu'il reste entre min et max :
c'est l'équivalent du `replicas` conditionnel du chart Helm (pas de conflit avec le scaling).

### Étape 16 — Test de charge

```bash
make loadtest                                                  # 3 min, 50 connexions
make loadtest ARGS="-e loadtest_duration=1m -e loadtest_concurrency=20"
```

Pendant le test : Grafana → dossier **AS-Tech** → tableau **Vue d'ensemble** (requêtes/s, latence p95, CPU par conteneur).

### Étape 17 — Autoscaling automatique avec Event-Driven Ansible (avancé, optionnel)

Chaîne : `AstechChargeElevee` (CPU > 50 % de la limite pendant 1 min) → Alertmanager → webhook → `ansible-rulebook` → `scale.yml`.

```bash
# Sur le VPS (le rulebook doit joindre Alertmanager et le serveur en local)
sudo apt install -y openjdk-17-jre-headless
pip install ansible-rulebook && ansible-galaxy collection install ansible.eda

# 1. Activer le webhook : ajouter dans inventories/dev/group_vars/all/main.yml
#    observability_alertmanager_eda_webhook_url: http://host.docker.internal:5000/endpoint
make monitoring

# 2. Lancer le rulebook (il reste à l'écoute)
make eda

# 3. Dans un autre terminal : générer de la charge et observer
make loadtest
watch -n2 'docker ps --filter label=astech.env=dev --format "{{.Names}} {{.Status}}"'
```

À la fin de la charge, l'alerte passe en `resolved` et le rulebook ramène la dev à 2 instances.

### Étape 18 — Test de résilience

```bash
make chaos
```

Le playbook arrête nginx dans `astech-dev-1` et envoie 20 requêtes pendant l'incident. Docker relance le conteneur
(`restart_policy: unless-stopped`) et Traefik écarte l'instance le temps qu'elle redevienne saine.

### Étape 19 — Observer et alerter

Requêtes prêtes à l'emploi : [`docs/observabilite-requetes.md`](docs/observabilite-requetes.md).

Exemples dans Grafana → **Explore** :

```logql
{app="astech-app", env="prod"}                                   # logs de la prod
{app="traefik"} | json | DownstreamStatus >= 500                 # erreurs vues par Traefik
```

```promql
sum by (service) (rate(traefik_service_requests_total{service=~"astech-.*"}[1m]))
```

Dans une ligne de log nginx, le champ `traceparent` devient un lien **TraceID** qui ouvre la trace dans Tempo.

Déclencher une alerte : `make chaos` plusieurs fois (redémarrages) ou

```bash
ssh deploy@93.127.162.226 'docker stop astech-prod-3'   # AstechInstancesManquantes au bout de 2 min
make deploy ENV=prod                                     # Ansible recrée l'instance manquante
```

### Étape 20 — Nettoyer

```bash
make destroy                                              # supprime la dev (confirmation : taper "dev")
make destroy ENV=prod ARGS="-e destroy_platform=true"     # + Traefik et observabilité
make destroy ENV=prod ARGS="-e destroy_platform=true -e destroy_data=true"   # + toutes les données
```

---

## 6. Commandes Ansible utiles

```bash
# Exécuter seulement une partie
ansible-playbook playbooks/site.yml --tags traefik
ansible-playbook playbooks/site.yml --skip-tags observability
ansible-playbook playbooks/monitoring.yml --tags grafana
ansible-playbook playbooks/deploy.yml --start-at-task "Mettre à jour chaque instance"
ansible-playbook playbooks/site.yml --limit vps-hostinger

# Explorer
ansible-playbook playbooks/site.yml --list-tasks
ansible-playbook playbooks/site.yml --list-tags
ansible-inventory --host vps-hostinger --yaml          # toutes les variables d'un hôte
ansible-config dump --only-changed
ansible-doc community.docker.docker_container          # documentation d'un module
ansible-doc -l | grep docker

# Déboguer
ansible-playbook playbooks/deploy.yml -vvv             # très verbeux (connexion SSH incluse)
ansible-playbook playbooks/deploy.yml --step           # confirmer chaque tâche
ansible localhost -m ansible.builtin.debug -a "msg={{ 'astech-dev' | astech_instance_names(3) }}"
```

---

## 7. Dépannage

| Symptôme | Cause probable | Solution |
|---|---|---|
| `UNREACHABLE! ... Permission denied (publickey)` | Clé non autorisée ou mauvais utilisateur | `make bootstrap` ; tester `ssh deploy@IP` |
| `Host key verification failed` | Empreinte inconnue ou changée | `ssh-keygen -R 93.127.162.226` puis se reconnecter une fois à la main |
| `Missing sudo password` | `deploy` sans NOPASSWD | relancer `make bootstrap` |
| `Attempting to decrypt but no vault secrets found` | Mot de passe Vault non fourni | créer `.vault_pass` ou ajouter `--ask-vault-pass` |
| `vault_grafana_admin_password absent, trop court...` | Vault non créé | étape 5 |
| `Le port 80 est déjà utilisé` | k3s/kind/nginx sur le VPS | `astech_http_port: 8090` ou arrêter l'ancien service |
| `Failed to import the required Python library (requests)` | Paquet manquant sur le serveur | `make platform` (installe `python3-requests`) |
| Instance jamais `healthy` → rollback | Erreur dans l'image | `docker logs astech-dev-1`, `docker inspect --format '{{json .State.Health}}' astech-dev-1` |
| 404 sur l'URL | Mauvais en-tête Host / route absente | `ls /opt/astech/traefik/dynamic/`, tableau de bord Traefik |
| Grafana vide | Prometheus ne collecte pas | Prometheus → Status → Targets |
| Pas de logs dans Loki | Alloy ne lit pas le socket Docker | `docker logs alloy`, http://localhost:12345 (tunnel SSH) |
| Tâche toujours `changed` | Module non idempotent (`command`, `shell`) | ajouter `changed_when` / `creates` |

---

## 8. Ce que ce projet démontre

- Structurer un projet Ansible professionnel : inventaires par environnement, rôles réutilisables, `group_vars`, Vault.
- Écrire des rôles **idempotents** (relancer = `changed=0`), testés avec **ansible-lint**, `--check --diff` et **Molecule**.
- Orchestrer un **rolling update sans coupure** avec rollback automatique (`block` / `rescue`), `serial`, `max_fail_percentage`.
- Utiliser les fonctions avancées : `delegate_to`, `run_once`, `async`/`poll`, `until`/`retries`, `check_mode` par tâche,
  `include_tasks` en boucle, ancres YAML, `argument_specs`, plugin de filtre Python, `lookup`, `vars_prompt`, `pause`.
- Gérer les secrets avec **Ansible Vault** et `no_log`.
- Déployer et configurer une stack d'observabilité complète (métriques, logs, traces, alertes) sans Kubernetes.
- Relier supervision et automatisation avec **Event-Driven Ansible** (autoscaling sur alerte).
- Intégrer Ansible dans une **CI GitHub Actions** (lint, syntaxe, Molecule, déploiement).
