# Ansible — le guide complet, illustré par ce projet

Ce guide couvre Ansible de zéro jusqu'aux usages avancés. Chaque notion renvoie au fichier du projet qui l'utilise,
pour passer immédiatement de la théorie à un exemple réel.

## Sommaire

1. [Ansible en une page](#1-ansible-en-une-page)
2. [Architecture et fonctionnement interne](#2-architecture-et-fonctionnement-interne)
3. [Installation et configuration](#3-installation-et-configuration)
4. [Inventaire](#4-inventaire)
5. [Commandes ad hoc](#5-commandes-ad-hoc)
6. [Playbooks](#6-playbooks)
7. [Modules essentiels](#7-modules-essentiels)
8. [Variables, facts et précédence](#8-variables-facts-et-précédence)
9. [Jinja2 : templates, filtres, tests, lookups](#9-jinja2--templates-filtres-tests-lookups)
10. [Conditions et boucles](#10-conditions-et-boucles)
11. [Handlers](#11-handlers)
12. [Gestion des erreurs](#12-gestion-des-erreurs)
13. [Rôles](#13-rôles)
14. [import_* ou include_* ?](#14-import_-ou-include_-)
15. [Collections et Ansible Galaxy](#15-collections-et-ansible-galaxy)
16. [Ansible Vault et secrets](#16-ansible-vault-et-secrets)
17. [Élévation de privilèges (become)](#17-élévation-de-privilèges-become)
18. [Exécution : stratégies, parallélisme, performance](#18-exécution--stratégies-parallélisme-performance)
19. [Délégation](#19-délégation)
20. [Check mode et diff](#20-check-mode-et-diff)
21. [Tags](#21-tags)
22. [Tests et qualité](#22-tests-et-qualité)
23. [Débogage](#23-débogage)
24. [Étendre Ansible : plugins et modules](#24-étendre-ansible--plugins-et-modules)
25. [Ansible à l'échelle : AAP/AWX, EDA, Execution Environments](#25-ansible-à-léchelle--aapawx-eda-execution-environments)
26. [Ansible avec Terraform et AWS](#26-ansible-avec-terraform-et-aws)
27. [Bonnes pratiques et pièges classiques](#27-bonnes-pratiques-et-pièges-classiques)
28. [Aide-mémoire](#28-aide-mémoire)

---

## 1. Ansible en une page

Ansible est un outil d'**automatisation** : configuration de serveurs, déploiement d'applications, orchestration
d'opérations (mises à jour progressives, bascules), provisionnement simple.

Ses caractéristiques :

| Caractéristique | Ce que cela signifie |
|---|---|
| **Sans agent** | Rien à installer sur les serveurs gérés : SSH (Linux) ou WinRM/SSH (Windows) et Python suffisent. |
| **Push** | Le poste de contrôle pousse les changements quand on lance une commande (≠ Puppet/Chef en mode pull). `ansible-pull` existe pour l'inverse. |
| **Déclaratif (la plupart du temps)** | On décrit l'état voulu (`state: present`), le module décide s'il faut agir. |
| **Idempotent** | Relancer un playbook sur un système déjà conforme ne change rien (`changed=0`). |
| **Ordonné** | Les tâches s'exécutent dans l'ordre écrit : idéal pour orchestrer (≠ Terraform qui calcule un graphe). |
| **YAML** | Playbooks lisibles, versionnables, relisibles en revue de code. |

**Ansible, Terraform, Kubernetes : qui fait quoi ?**

| Outil | Rôle principal | État |
|---|---|---|
| Terraform | Créer l'**infrastructure** (VPC, EC2, RDS, DNS) | Fichier d'état (`tfstate`) |
| Ansible | **Configurer** les machines et **orchestrer** les opérations | Aucun état : il lit l'état réel à chaque exécution |
| Kubernetes | **Faire tourner** des conteneurs et réconcilier en continu | etcd + boucles de contrôle |

Ansible n'a pas de boucle de réconciliation : il agit **quand on le lance**. Kubernetes corrige en permanence.
C'est la différence de fond entre ce projet et la version Kubernetes (voir `kubernetes-vers-ansible.md`).

---

## 2. Architecture et fonctionnement interne

```
 Poste de contrôle (control node)                          Nœuds gérés (managed nodes)
 ┌───────────────────────────────────┐                      ┌───────────────────────────┐
 │ ansible.cfg                       │                      │                           │
 │ inventaire  ──► liste des hôtes   │     SSH              │  python3                  │
 │ playbook    ──► tâches            │ ──────────────────►  │  exécute le module        │
 │ modules + plugins (collections)   │  module (AnsiballZ)  │  renvoie un JSON          │
 │                                   │ ◄──────────────────  │  {"changed": true, ...}   │
 └───────────────────────────────────┘                      └───────────────────────────┘
```

**Vocabulaire**

- **Control node** : la machine où Ansible est installé (votre poste, un runner CI, AWX). Linux/macOS/WSL uniquement.
- **Managed node** : un serveur géré. Il lui faut Python (sauf modules `raw` et `script`, et Windows).
- **Inventaire** : la liste des hôtes et leurs groupes.
- **Module** : une unité de travail (`apt`, `copy`, `docker_container`...). Il s'exécute **sur le nœud géré** et renvoie du JSON.
- **Plugin** : du code qui s'exécute **sur le poste de contrôle** et étend Ansible (connexion, filtres, lookups, callbacks, inventaires, cache, stratégies, become...).
- **Tâche** : l'appel d'un module avec des arguments. **Play** : des tâches appliquées à un groupe d'hôtes. **Playbook** : une suite de plays.
- **Rôle** : un paquet réutilisable de tâches, handlers, templates et variables.
- **Collection** : un format de distribution qui regroupe modules, plugins, rôles et playbooks (`community.docker`).

**Ce qui se passe pour chaque tâche**

1. Ansible évalue les variables et les templates Jinja2 des arguments **sur le poste de contrôle**.
2. Il emballe le module et ses arguments dans un fichier Python autonome (**AnsiballZ**).
3. Il l'envoie en SSH (fichier temporaire dans `~/.ansible/tmp`, ou directement sur l'entrée standard avec **pipelining**).
4. Le nœud exécute le module, qui compare l'état actuel à l'état voulu et agit si nécessaire.
5. Le module renvoie un JSON (`changed`, `failed`, `msg`, valeurs propres au module) récupéré par `register`.

Conséquences pratiques :

- `lookup()` et les filtres s'exécutent **sur le poste de contrôle** (ex. `lookup('pipe', 'git rev-parse ...')` dans `roles/app/tasks/meta.yml`).
- Les modules s'exécutent **sur le serveur** : les bibliothèques Python qu'ils requièrent (ex. `requests` pour `community.docker`) doivent y être installées (`roles/common/defaults/main.yml`).
- Le **pipelining** (`ansible.cfg`) supprime l'écriture du fichier temporaire : gain de vitesse important.

---

## 3. Installation et configuration

### Paquets

| Paquet pip | Contenu |
|---|---|
| `ansible-core` | Le moteur + `ansible.builtin` (≈ 70 modules). Léger, versionné finement. |
| `ansible` | `ansible-core` + une sélection d'environ 90 collections. Pratique pour débuter. |

```bash
python3 -m venv .venv && source .venv/bin/activate
pip install "ansible-core>=2.17,<2.19"
ansible-galaxy collection install -r requirements.yml
```

Outils associés : `ansible-lint`, `yamllint`, `molecule`, `ansible-navigator`, `ansible-builder`, `ansible-rulebook`.

### Les exécutables

| Commande | Usage |
|---|---|
| `ansible` | Commandes ad hoc (une tâche, tout de suite) |
| `ansible-playbook` | Exécuter un playbook |
| `ansible-inventory` | Afficher/valider l'inventaire |
| `ansible-galaxy` | Installer/créer rôles et collections |
| `ansible-vault` | Chiffrer/déchiffrer des secrets |
| `ansible-doc` | Documentation des modules et plugins (hors ligne) |
| `ansible-config` | Voir la configuration effective |
| `ansible-console` | Console interactive |
| `ansible-pull` | Mode pull : le serveur clone un dépôt et s'applique le playbook |

### `ansible.cfg`

Ordre de recherche (le **premier** trouvé gagne, pas de fusion) :

1. variable d'environnement `ANSIBLE_CONFIG`
2. `./ansible.cfg` (répertoire courant)
3. `~/.ansible.cfg`
4. `/etc/ansible/ansible.cfg`

Chaque option a aussi une variable d'environnement (`ANSIBLE_FORKS=20`). Voir `ansible.cfg` du projet, commenté ligne à ligne.

```bash
ansible --version                       # quel fichier est utilisé
ansible-config dump --only-changed      # options modifiées
ansible-config list                     # toutes les options documentées
```

> Sécurité : Ansible ignore un `ansible.cfg` situé dans un répertoire accessible en écriture à tous.

---

## 4. Inventaire

### Formats

**INI** (historique) :

```ini
[webservers]
web1 ansible_host=10.0.1.10
web2 ansible_host=10.0.1.11

[monitoring]
mon1 ansible_host=10.0.2.10

[prod:children]
webservers
monitoring

[prod:vars]
ansible_user=deploy
```

**YAML** (utilisé ici, `inventories/dev/hosts.yml`) : même contenu, plus lisible pour les structures imbriquées.

Groupes implicites : `all` (tous les hôtes) et `ungrouped` (hôtes sans groupe). Un hôte peut appartenir à plusieurs groupes
(ici `vps-hostinger` est dans `webservers` **et** `monitoring`).

### Organisation des variables

```
inventories/dev/
├── hosts.yml
├── group_vars/
│   ├── all/              # un dossier : tous ses fichiers sont chargés (main.yml, vault.yml...)
│   └── webservers.yml    # variables du groupe webservers
└── host_vars/
    └── vps-hostinger.yml # variables d'un seul hôte
```

`group_vars/` et `host_vars/` sont lus à côté de **l'inventaire** et à côté du **playbook** (`playbooks/group_vars/` ici).

### Variables de connexion

| Variable | Rôle |
|---|---|
| `ansible_host` | Adresse réelle (le nom d'inventaire peut être un alias) |
| `ansible_port` | Port SSH (22) |
| `ansible_user` | Utilisateur de connexion |
| `ansible_ssh_private_key_file` | Clé privée |
| `ansible_connection` | `ssh` (défaut), `local`, `docker`, `community.aws.aws_ssm`, `winrm`, `psrp` |
| `ansible_python_interpreter` | Chemin de Python sur la cible |
| `ansible_become`, `ansible_become_user`, `ansible_become_method` | Élévation de privilèges |

### Patterns de sélection d'hôtes

```bash
ansible webservers -m ping                 # un groupe
ansible 'webservers:monitoring' -m ping    # union
ansible 'webservers:&prod' -m ping         # intersection
ansible 'all:!monitoring' -m ping          # exclusion
ansible 'web*' -m ping                     # joker
ansible-playbook site.yml --limit vps-hostinger
ansible-playbook site.yml --limit @retry_hosts.txt
```

### Inventaires dynamiques

Pour le cloud, on ne liste pas les IP : un **plugin d'inventaire** interroge l'API à chaque exécution.
Exemple commenté : `inventories/aws/aws_ec2.yml` (groupes créés à partir des tags EC2 avec `keyed_groups`).
Autres plugins : `azure.azcollection.azure_rm`, `google.cloud.gcp_compute`, `community.vmware.vmware_vm_inventory`,
`ansible.builtin.constructed` (créer des groupes à partir de variables).

```bash
ansible-inventory -i inventories/dev/hosts.yml --graph
ansible-inventory -i inventories/dev/hosts.yml --list          # JSON complet
ansible-inventory -i inventories/dev/hosts.yml --host vps-hostinger
```

### Un inventaire par environnement

Ce projet a `inventories/dev` et `inventories/prod` : les mêmes playbooks, des variables différentes.
On choisit l'environnement avec `-i` (ou `ENV=` dans le Makefile). C'est la pratique la plus répandue,
car elle rend impossible de toucher la prod « par accident » avec les variables de la dev.

---

## 5. Commandes ad hoc

Une tâche unique, sans écrire de playbook :

```bash
ansible <pattern> -m <module> -a "<arguments>" [options]

ansible all -m ansible.builtin.ping
ansible all -m ansible.builtin.command -a "df -h /"
ansible all -m ansible.builtin.shell -a "docker ps | grep astech"
ansible all -b -m ansible.builtin.apt -a "name=htop state=present update_cache=true"
ansible all -b -m ansible.builtin.systemd_service -a "name=docker state=restarted"
ansible all -m ansible.builtin.setup -a "filter=ansible_memory_mb"
ansible all -m ansible.builtin.copy -a "src=./fichier dest=/tmp/fichier mode=0644"
ansible all -b -m ansible.builtin.reboot
ansible all -m ansible.builtin.fetch -a "src=/var/log/syslog dest=./logs/"
```

Options utiles : `-b` (become/sudo), `-K` (demander le mot de passe sudo), `-k` (mot de passe SSH), `-u` (utilisateur),
`-f 20` (forks), `-o` (sortie sur une ligne), `-C` (check), `-D` (diff), `-e` (variables).

Usage : diagnostics rapides, actions ponctuelles (redémarrage, collecte de logs). Tout ce qui doit être **reproductible** va dans un playbook.

---

## 6. Playbooks

### Structure

```yaml
---
- name: Reverse proxy Traefik            # un PLAY
  hosts: webservers                       # sur quels hôtes
  become: true                            # sudo pour tout le play
  gather_facts: true                      # collecte des facts (défaut)
  vars:
    exemple: 42

  pre_tasks:                              # 1. avant les rôles
    - name: Vérifier quelque chose
      ansible.builtin.assert:
        that: exemple > 0

  roles:                                  # 2. les rôles
    - role: traefik

  tasks:                                  # 3. après les rôles
    - name: Afficher un message
      ansible.builtin.debug:
        msg: "Traefik est en place"

  post_tasks:                             # 4. à la fin
    - name: ...

  handlers:                               # déclenchés par notify
    - name: ...
```

Ordre d'exécution d'un play : `pre_tasks` → handlers notifiés → `roles` → `tasks` → handlers notifiés → `post_tasks` → handlers notifiés.

### Mots-clés de play les plus utiles

| Mot-clé | Effet | Dans le projet |
|---|---|---|
| `hosts` | Hôtes ciblés (pattern) | tous les playbooks |
| `become` | Élévation de privilèges | `platform.yml` |
| `gather_facts` | Collecter les facts | `false` dans `scale.yml`, `status.yml` |
| `serial` | Taille des lots d'hôtes | `deploy.yml` (`serial: 1`) |
| `max_fail_percentage` | Arrêt si trop d'échecs | `deploy.yml` |
| `any_errors_fatal` | Arrêt global au premier échec | — |
| `vars`, `vars_files`, `vars_prompt` | Variables | `destroy.yml` (`vars_prompt`) |
| `environment` | Variables d'environnement des tâches | — |
| `strategy` | `linear`, `free`, `host_pinned`, `debug` | — |
| `order` | Ordre des hôtes (`sorted`, `shuffle`...) | — |
| `tags` | Étiquettes | `platform.yml` |
| `module_defaults` | Arguments par défaut d'un module | — |

### Composer des playbooks

`playbooks/site.yml` assemble `platform.yml`, `monitoring.yml` et `deploy.yml` avec `import_playbook`.
On peut ainsi lancer le tout ou une seule partie.

### Écrire une bonne tâche

```yaml
- name: Lancer le conteneur Traefik          # toujours un nom explicite (il apparaît dans la sortie)
  community.docker.docker_container:          # FQCN : collection.module
    name: traefik
    image: "{{ traefik_image }}"              # les guillemets sont obligatoires si la valeur COMMENCE par {{
    state: started
  register: traefik_result                    # garder le résultat
  when: traefik_enabled | bool                # condition
  tags: [traefik]
  notify: Redémarrer Traefik                  # handler
```

---

## 7. Modules essentiels

| Catégorie | Modules | Remarques |
|---|---|---|
| Fichiers | `copy`, `template`, `file`, `lineinfile`, `blockinfile`, `replace`, `stat`, `fetch`, `slurp`, `find`, `unarchive`, `ansible.posix.synchronize` | `template` = `copy` + Jinja2. Préférer un fichier complet (`template`) à des retouches (`lineinfile`). |
| Paquets | `apt`, `dnf`, `package` (générique), `pip`, `deb822_repository`, `apt_key` (obsolète) | Passer une **liste** à `name` plutôt qu'une boucle. |
| Services | `systemd_service`, `service` | `state: started/restarted`, `enabled: true`. |
| Utilisateurs | `user`, `group`, `ansible.posix.authorized_key` | `append: true` pour ne pas retirer les autres groupes. |
| Commandes | `command`, `shell`, `raw`, `script`, `expect` | Voir ci-dessous. |
| Réseau / HTTP | `uri`, `get_url`, `wait_for`, `wait_for_connection` | `uri` + `until` = test de santé. |
| Système | `cron`, `mount`, `ansible.posix.sysctl`, `reboot`, `hostname`, `community.general.timezone`, `community.general.ufw`, `setup`, `package_facts`, `service_facts` | |
| Conteneurs | `community.docker.docker_container`, `docker_image`, `docker_network`, `docker_volume`, `docker_compose_v2`, `docker_container_info`, `docker_host_info`, `docker_login`, `docker_container_exec` | Tout le rôle `app`. |
| Contrôle | `debug`, `assert`, `fail`, `set_fact`, `pause`, `meta`, `include_vars`, `add_host`, `group_by`, `import_*`/`include_*` | |
| Cloud | `amazon.aws.ec2_instance`, `amazon.aws.s3_object`, `community.aws.*`, `kubernetes.core.k8s`, `kubernetes.core.helm` | |

### `command`, `shell`, `raw`, `script`

| Module | Shell (`|`, `>`, `&&`, `$VAR`) ? | Besoin de Python ? | Usage |
|---|---|---|---|
| `command` | Non (plus sûr) | Oui | Commande simple. **Par défaut.** |
| `shell` | Oui | Oui | Redirections, pipes. Attention à l'injection. |
| `raw` | Oui | **Non** | Installer Python (`bootstrap.yml`), équipements réseau. |
| `script` | — | Non | Copier et exécuter un script local. |

Ces modules ne sont **pas idempotents** par nature : toujours ajouter `changed_when`, `creates`/`removes`, ou une condition.

```yaml
- name: Lire les ports en écoute
  ansible.builtin.command: ss -ltnH "sport = :80"
  register: port_check
  changed_when: false          # simple lecture
  check_mode: false            # s'exécute aussi en --check
```
(`roles/traefik/tasks/preflight.yml`)

**Règle d'or** : s'il existe un module dédié, l'utiliser plutôt que `command`/`shell`.

---

## 8. Variables, facts et précédence

### Où définir une variable

```
role defaults  →  inventaire (group_vars, host_vars)  →  play (vars, vars_files)  →  role vars
→  block / task vars  →  set_fact / register  →  -e (extra vars)
```

### Précédence complète (de la plus faible à la plus forte)

1. valeurs de la ligne de commande comme `-u` (ce ne sont pas des variables)
2. **defaults de rôle** (`roles/x/defaults/main.yml`)
3. variables de groupe du fichier d'inventaire
4. `group_vars/all` de l'inventaire
5. `group_vars/all` du playbook
6. `group_vars/<groupe>` de l'inventaire
7. `group_vars/<groupe>` du playbook
8. variables d'hôte du fichier d'inventaire
9. `host_vars/<hôte>` de l'inventaire
10. `host_vars/<hôte>` du playbook
11. facts et `set_fact` mis en cache
12. `vars` du play
13. `vars_prompt` du play
14. `vars_files` du play
15. **vars de rôle** (`roles/x/vars/main.yml`)
16. vars de bloc
17. vars de tâche
18. `include_vars`
19. `set_fact` et `register`
20. paramètres de rôle (`roles: - role: x  param: 1`) et d'`include_role`
21. paramètres d'include
22. **extra vars** (`-e`) : gagnent toujours

À retenir :

- `defaults/` = « réglable par l'utilisateur » ; `vars/` = « constante interne du rôle, difficile à surcharger ».
- Une variable d'inventaire (`ansible_user`) l'emporte sur `-u` : c'est pourquoi `bootstrap.yml` fixe `ansible_user` dans les `vars` du play.
- `playbooks/group_vars/all` l'emporte sur `inventories/<env>/group_vars/all` : on n'y met que des valeurs **communes**.
- `-e` écrase tout, y compris ce qu'un rôle calcule avec `set_fact`. À réserver aux surcharges ponctuelles.

### Les facts

Informations collectées sur chaque hôte par le module `setup` au début du play (`gather_facts`) :
OS, IP, CPU, mémoire, disques...

```yaml
ansible_facts['distribution']             # Ubuntu
ansible_facts['distribution_release']     # noble
ansible_facts['default_ipv4']['address']
ansible_facts['memtotal_mb']
```

- Filtrer : `ansible all -m setup -a "filter=ansible_mem*"`, ou `gather_subset: [min, network]`.
- Désactiver si inutile : `gather_facts: false` (gain de temps).
- Mettre en cache : `fact_caching = jsonfile` dans `ansible.cfg` + `gathering = smart`.
- **Facts personnalisés** : un fichier `/etc/ansible/facts.d/app.fact` (INI ou JSON) apparaît dans `ansible_local.app`.
- Facts spécialisés : `package_facts` (`roles/docker/tasks/main.yml`), `service_facts`.

### Variables magiques

| Variable | Contenu |
|---|---|
| `inventory_hostname` | Nom de l'hôte dans l'inventaire |
| `hostvars['web1']` | Toutes les variables d'un autre hôte |
| `groups['monitoring']` | Liste des hôtes d'un groupe (`roles/app/defaults/main.yml`) |
| `group_names` | Groupes de l'hôte courant |
| `ansible_play_hosts` | Hôtes encore actifs dans le play (`roles/app/tasks/confirm.yml`) |
| `playbook_dir`, `role_path`, `inventory_dir` | Chemins utiles |
| `ansible_check_mode` | Vrai en `--check` (`roles/app/tasks/verify.yml`) |
| `ansible_version` | Version d'Ansible (`playbooks/deploy.yml`) |
| `ansible_loop`, `ansible_index_var` | Infos de boucle (`loop_control.extended`) |

### `register` et `set_fact`

```yaml
- name: Lister les instances
  community.docker.docker_host_info:
    containers: true
  register: app_host_info                 # résultat du module

- name: Calculer
  ansible.builtin.set_fact:               # nouvelle variable pour la suite du play (par hôte)
    app_existing_instances: "{{ app_host_info.containers | map(attribute='Names') | map('first') | list }}"
```

Contenu typique d'un résultat : `changed`, `failed`, `skipped`, `msg`, `rc`, `stdout`, `stdout_lines`, `stderr`,
`results` (si boucle), plus les clés propres au module. Afficher : `- ansible.builtin.debug: var=app_host_info`.

### Évaluation paresseuse

Une variable contenant `{{ }}` est évaluée **au moment où on l'utilise**, pas où on la définit.
`app_hostname: "dev.astech.{{ astech_base_domain }}"` (inventaire) utilise une variable définie dans `playbooks/group_vars` : cela fonctionne.

### Convention de nommage

Préfixer les variables d'un rôle par le nom du rôle (`traefik_image`, `app_replicas`) : pas de collision entre rôles.
`ansible-lint` le vérifie (`var-naming[no-role-prefix]`).

---

## 9. Jinja2 : templates, filtres, tests, lookups

### Syntaxe

| Syntaxe | Rôle |
|---|---|
| `{{ variable }}` | Afficher une expression |
| `{% if %} {% for %} {% set %}` | Instructions |
| `{# commentaire #}` | Commentaire |
| `{%- ... -%}` | Supprimer les espaces/retours à la ligne autour |
| `{% raw %} ... {% endraw %}` | Texte non interprété |

Exemple réel : `roles/app/templates/traefik-dynamic.yml.j2` (boucle sur les instances) et
`roles/observability/templates/prometheus.yml.j2` (dictionnaire + boucle filtrée).

**`{% raw %}`** : indispensable quand le fichier généré contient lui-même des `{{ }}` (règles Prometheus, modèles Go, Helm).
C'est l'équivalent du ``{{`...`}}`` de Helm (`roles/app/templates/prometheus-rules.yml.j2`).
Pour un fichier qui en contient beaucoup (tableau de bord Grafana JSON), utiliser `copy` au lieu de `template`.

**`{{ ansible_managed }}`** : en tête de fichier, signale qu'il est géré par Ansible (ne pas le modifier à la main).

### Filtres incontournables

```jinja
{{ var | default('valeur') }}              {{ var | default(omit) }}   ← omet le paramètre du module
{{ var | mandatory }}                      {{ "yes" | bool }}   {{ "3" | int }}
{{ liste | join(', ') }}                   {{ liste | length }}   {{ liste | first }}   {{ liste | unique | sort }}
{{ liste | map(attribute='name') | list }}
{{ liste | selectattr('state', 'equalto', 'firing') | list }}
{{ liste | reject('search', '^tmp') | list }}
{{ a | union(b) }}  {{ a | difference(b) }}  {{ a | intersect(b) }}       ← roles/app/tasks/rolling.yml
{{ dict | dict2items }}   {{ liste | items2dict }}   {{ d1 | combine(d2, recursive=true) }}
{{ data | to_nice_json }}   {{ data | to_nice_yaml }}   {{ texte | from_json }}
{{ texte | regex_replace('^/', '') }}   {{ texte | regex_search('v(\\d+)') }}
{{ contenu | b64decode }}   {{ 'motdepasse' | password_hash('sha512') }}
{{ chemin | basename }}   {{ chemin | dirname }}
{{ '10.0.1.5/24' | ansible.utils.ipaddr('network') }}
```

### Tests

```jinja
{% if var is defined %}   {% if var is none %}   {% if liste is iterable %}
{% if resultat is changed %}  {% if resultat is failed %}  {% if resultat is skipped %}
{% if ansible_version.full is version('2.15', '>=') %}
{% if texte is search('erreur') %}   {% if texte is match('^v') %}
```

### Lookups

Un lookup lit une donnée **sur le poste de contrôle** :

```yaml
key: "{{ lookup('ansible.builtin.file', '~/.ssh/id_ed25519.pub') }}"          # bootstrap.yml
commit: "{{ lookup('ansible.builtin.pipe', 'git rev-parse --short HEAD') }}"   # roles/app/tasks/meta.yml
home: "{{ lookup('ansible.builtin.env', 'HOME') }}"
pwd: "{{ lookup('ansible.builtin.password', 'secrets/db length=24 chars=ascii_letters,digits') }}"
secret: "{{ lookup('amazon.aws.aws_secret', 'prod/db') }}"
```

`lookup()` renvoie une chaîne (valeurs jointes par des virgules) ; `query()` (ou `lookup(..., wantlist=true)`) renvoie une liste.

### Où le template est-il rendu ?

Sur le poste de contrôle. Le serveur reçoit le fichier final. `validate:` permet de le tester **sur le serveur avant** de le mettre en place
(`visudo -cf %s`, `sshd -t -f %s`, `promtool check rules`).

---

## 10. Conditions et boucles

### `when`

```yaml
when: common_firewall_enabled | bool               # pas de {{ }} dans when (c'est déjà une expression)
when:                                               # une liste = ET logique
  - ansible_facts['distribution'] == 'Ubuntu'
  - app_replicas | int == 1
when: (a and b) or c
when: resultat is changed
when: "'docker.io' in ansible_facts.packages"
```

`when` sur un `import_tasks` est copié sur **chaque** tâche importée ; sur un `include_tasks`, il est évalué **une fois**.

### `loop`

```yaml
- name: Créer les réseaux
  community.docker.docker_network:
    name: "{{ item }}"
  loop: "{{ docker_networks }}"

- name: Paramètres noyau (boucle sur un dictionnaire)
  ansible.posix.sysctl:
    name: "{{ item.key }}"
    value: "{{ item.value }}"
  loop: "{{ common_sysctl | dict2items }}"
  loop_control:
    label: "{{ item.key }}"        # sortie lisible
```

`loop_control` : `label` (affichage), `loop_var` (renommer `item`, indispensable avec `include_tasks` en boucle,
voir `roles/app/tasks/rolling.yml`), `index_var`, `pause` (`playbooks/chaos.yml`), `extended` (`ansible_loop.first`, `.last`...).

Les anciens `with_items`, `with_dict`, `with_nested`... fonctionnent encore ; `loop` + filtres est la forme moderne
(`with_nested` → `loop: "{{ a | product(b) | list }}"`, `with_subelements` → filtre `subelements`).

Une boucle avec `register` produit `resultat.results`, une liste de résultats (`playbooks/chaos.yml`).

### Réessayer : `until`

```yaml
- name: Attendre que Traefik réponde
  ansible.builtin.uri:
    url: http://127.0.0.1:8080/ping
  register: traefik_ping
  until: traefik_ping.status == 200
  retries: 15
  delay: 2
```

---

## 11. Handlers

Un handler est une tâche déclenchée par `notify`, **seulement si** la tâche notifiante est `changed`,
**une seule fois**, **à la fin du play** (ou au prochain `meta: flush_handlers`).

```yaml
tasks:
  - name: Générer la configuration statique de Traefik
    ansible.builtin.template:
      src: traefik.yml.j2
      dest: /opt/astech/traefik/traefik.yml
    notify: Redémarrer Traefik

handlers:
  - name: Redémarrer Traefik
    community.docker.docker_container:
      name: traefik
      state: started
      restart: true
```

Points clés :

- Les handlers s'exécutent dans l'ordre de **leur définition**, pas de la notification.
- `listen: reload prometheus` : un nom générique que plusieurs handlers peuvent écouter (`roles/observability/handlers/main.yml`).
- `meta: flush_handlers` : les exécuter tout de suite (`roles/docker/tasks/main.yml` : Docker doit être reconfiguré avant la suite).
- Si le play échoue, les handlers notifiés ne s'exécutent pas, sauf `--force-handlers` ou `force_handlers: true`.
- Un handler peut être délégué (`roles/app/handlers/main.yml` : rechargement de Prometheus sur l'hôte de monitoring).
- Préférer un **rechargement à chaud** (API, `SIGHUP`) à un redémarrage quand c'est possible.

---

## 12. Gestion des erreurs

| Outil | Effet |
|---|---|
| `failed_when: <condition>` | Définir soi-même l'échec |
| `changed_when: <condition>` / `false` | Définir soi-même le changement |
| `ignore_errors: true` | Continuer malgré l'échec (à éviter : masque les problèmes) |
| `ignore_unreachable: true` | Continuer si l'hôte est injoignable |
| `block` / `rescue` / `always` | try / catch / finally |
| `any_errors_fatal: true` | Tout arrêter au premier échec sur n'importe quel hôte |
| `max_fail_percentage: 0` | Arrêter si plus de X % des hôtes du lot ont échoué |
| `assert` | Vérifier une condition avec un message clair |
| `fail` | Échouer volontairement |

### `block` / `rescue` / `always` : le rollback de ce projet

```yaml
- name: Remplacer l'instance
  block:
    - name: Créer ou recréer le conteneur        # nouvelle version
      ...
    - name: Attendre l'état healthy
      ...
  rescue:                                         # en cas d'échec d'une tâche du block
    - name: Rollback sur l'image précédente
      ...
    - name: Arrêter le déploiement
      ansible.builtin.fail:
        msg: "..."
  always:                                         # dans tous les cas (non utilisé ici)
    - name: Nettoyer
      ...
```
(`roles/app/tasks/instance.yml`)

Dans `rescue`, les variables `ansible_failed_task` et `ansible_failed_result` décrivent l'erreur.
Une erreur « rattrapée » apparaît dans le récapitulatif sous `rescued=1`.

### Valider tôt

Échouer **avant** de modifier quoi que ce soit, avec un message utile :

- `meta/argument_specs.yml` : validation automatique des variables d'un rôle (types, valeurs permises, obligatoires) ;
- `assert` en début de rôle (`roles/app/tasks/validate.yml`, `roles/observability/tasks/prepare.yml`) ;
- contrôles d'environnement (`roles/traefik/tasks/preflight.yml` : port déjà occupé ?).

---

## 13. Rôles

### Structure

```bash
ansible-galaxy role init roles/monrole     # crée l'arborescence complète
```

| Dossier | Contenu | Chargé automatiquement |
|---|---|---|
| `tasks/main.yml` | Tâches | oui |
| `handlers/main.yml` | Handlers | oui |
| `defaults/main.yml` | Variables surchargeables | oui |
| `vars/main.yml` | Variables internes (priorité haute) | oui |
| `templates/` | Fichiers `.j2` | cherchés par `template` |
| `files/` | Fichiers statiques | cherchés par `copy`, `script` |
| `meta/main.yml` | Infos Galaxy, plateformes, **dépendances** | oui |
| `meta/argument_specs.yml` | Contrat d'entrée | oui (validation) |
| `library/`, `filter_plugins/`... | Modules/plugins propres au rôle | oui |
| `molecule/` | Tests | par Molecule |

### Utiliser un rôle

```yaml
roles:                                    # statique, au niveau du play
  - role: traefik
    tags: [traefik]

tasks:
  - ansible.builtin.import_role:           # statique, dans les tâches
      name: app
  - ansible.builtin.include_role:          # dynamique (conditions, boucles, tasks_from)
      name: app
      tasks_from: rolling.yml              # n'exécuter qu'un fichier du rôle (playbooks/scale.yml)
```

### Dépendances

`meta/main.yml` du rôle `traefik` déclare `dependencies: [docker]` : `docker` s'exécute automatiquement avant,
**une seule fois** même si plusieurs rôles en dépendent (sauf `allow_duplicates: true`).
À utiliser avec modération : une dépendance cachée rend l'ordre d'exécution moins évident.

### Concevoir un bon rôle

- **Une responsabilité** : `docker` installe Docker, `traefik` gère Traefik.
- Tout ce qui est réglable dans `defaults/`, avec des valeurs sûres.
- Variables préfixées, `argument_specs`, `README` du rôle.
- Idempotent, testé (Molecule), utilisable sans le reste du projet.
- Pas de secrets en dur ; pas de `hosts:` (c'est le playbook qui choisit les hôtes).

---

## 14. `import_*` ou `include_*` ?

| | `import_tasks` / `import_role` / `import_playbook` | `include_tasks` / `include_role` |
|---|---|---|
| Moment | **Statique** : au chargement du playbook | **Dynamique** : à l'exécution |
| Boucles (`loop`) | Impossible | Possible (`roles/app/tasks/rolling.yml`) |
| Nom de fichier variable | Non | Oui (`"{{ ansible_os_family }}.yml"`) |
| `when` | Copié sur chaque tâche | Évalué une fois pour l'include |
| `tags` | Hérités par les tâches importées | S'appliquent à l'include seulement (utiliser `apply:`) |
| `--list-tasks`, `--start-at-task` | Voient les tâches | Ne les voient pas |
| Handlers | Notifiables par nom | Plus limité |

Règle pratique : **import par défaut**, include quand il faut une boucle, un nom de fichier calculé ou une exécution conditionnelle de tout un bloc.

---

## 15. Collections et Ansible Galaxy

Depuis Ansible 2.10, les modules sont distribués en **collections** `espace_de_noms.collection`.
`ansible.builtin` est toujours disponible ; les autres s'installent.

```bash
ansible-galaxy collection install community.docker
ansible-galaxy collection install -r requirements.yml       # versions bornées (voir le fichier)
ansible-galaxy collection list
ansible-galaxy collection install amazon.aws:==9.0.0 --upgrade
```

- Toujours écrire le **FQCN** (`community.docker.docker_container`) : pas d'ambiguïté, `ansible-lint` l'exige.
- Borner les versions dans `requirements.yml` : une mise à jour majeure peut casser un playbook.
- Sources : Ansible Galaxy (public), Red Hat Automation Hub (certifié), Private Automation Hub, dépôt Git, archive locale.
- Créer sa propre collection : `ansible-galaxy collection init astech.platform`, puis `build` et `publish`.

Rôles Galaxy (format historique) : `ansible-galaxy role install geerlingguy.docker` — utile pour démarrer,
mais relire le code avant d'utiliser un rôle tiers en production.

---

## 16. Ansible Vault et secrets

Vault chiffre (AES-256) des fichiers ou des valeurs, qui restent versionnables dans Git.

```bash
ansible-vault create  secrets.yml
ansible-vault encrypt inventories/dev/group_vars/all/vault.yml
ansible-vault edit    inventories/dev/group_vars/all/vault.yml
ansible-vault view    inventories/dev/group_vars/all/vault.yml
ansible-vault decrypt fichier.yml                       # à éviter : laisse le secret en clair
ansible-vault rekey   fichier.yml                       # changer le mot de passe
ansible-vault encrypt_string 'S3cr3t!' --name 'vault_db_password'   # une seule valeur, à coller dans un YAML
```

Fournir le mot de passe : `--ask-vault-pass`, `--vault-password-file .vault_pass`, `vault_password_file` dans `ansible.cfg`,
ou un **script** qui le lit dans un gestionnaire de secrets (Bitwarden, AWS Secrets Manager...).

**Vault IDs** : plusieurs mots de passe (un par environnement).

```bash
ansible-vault encrypt --vault-id prod@prompt inventories/prod/group_vars/all/vault.yml
ansible-playbook site.yml --vault-id dev@.vault_pass_dev --vault-id prod@prompt
```

**Bonnes pratiques appliquées dans ce projet**

- Fichier `vault.yml` à côté d'un `main.yml` en clair ; les secrets sont préfixés `vault_` et **référencés** depuis une variable normale :
  `observability_grafana_admin_password: "{{ vault_grafana_admin_password }}"`. On voit ainsi où chaque secret est utilisé sans déchiffrer.
- `no_log: true` sur les tâches qui manipulent un secret (`docker_login`, conteneur Grafana) : rien dans la sortie ni dans les logs.
- `.vault_pass` dans `.gitignore` ; modèle `vault.yml.example` versionné.
- `assert` qui refuse un mot de passe trop court ou laissé à sa valeur d'exemple.
- Alternatives à grande échelle : lookups vers HashiCorp Vault (`community.hashi_vault`), AWS Secrets Manager (`amazon.aws.aws_secret`), SSM Parameter Store.

---

## 17. Élévation de privilèges (`become`)

```yaml
- hosts: all
  become: true                  # sudo vers root
  tasks:
    - name: Tâche en tant qu'un autre utilisateur
      ansible.builtin.command: whoami
      become_user: postgres
```

| Variable / option | Effet |
|---|---|
| `become: true` / `-b` | Activer |
| `become_user` | Utilisateur cible (root par défaut) |
| `become_method` | `sudo` (défaut), `su`, `doas`, `runas` (Windows)... |
| `-K` / `--ask-become-pass` | Demander le mot de passe sudo |

- Principe du moindre privilège : `become` au niveau du play ou de la tâche, pas dans `ansible.cfg`.
- Vers un utilisateur **non privilégié**, le paquet `acl` est nécessaire sur la cible (fichiers temporaires partagés) : installé par `common`.
- `bootstrap.yml` crée `/etc/sudoers.d/90-deploy` avec `validate: visudo -cf %s` : un fichier sudoers invalide bloquerait sudo.

---

## 18. Exécution : stratégies, parallélisme, performance

### Parallélisme

- `forks` (défaut 5, ici 10) : nombre d'hôtes traités **en même temps**.
- Stratégie `linear` (défaut) : chaque tâche est terminée sur tous les hôtes avant la suivante.
- Stratégie `free` : chaque hôte avance à son rythme. `host_pinned` : comme `free` mais un worker par hôte.
- `throttle: 2` sur une tâche : limiter la concurrence de cette seule tâche (ex. appels d'API).

### `serial` : déploiements progressifs entre machines

```yaml
serial: 1                 # un hôte à la fois
serial: "25%"             # par quarts
serial: [1, 5, "50%"]     # canari : 1, puis 5, puis la moitié restante par moitié
max_fail_percentage: 0    # arrêt dès le premier hôte en échec
```

`playbooks/deploy.yml` utilise `serial: 1` : sur une ferme de serveurs, la mise à jour avance machine par machine,
et un échec arrête tout avant d'atteindre les autres. **À l'intérieur** de chaque machine, le rôle `app` remplace les conteneurs un par un.

### Tâches longues : `async` / `poll`

```yaml
- name: Mettre à jour tout le système
  ansible.builtin.apt:
    upgrade: dist
  async: 1800              # durée maximale
  poll: 15                 # vérifier toutes les 15 s (la connexion SSH n'expire pas)
```

`poll: 0` = « lancer et oublier » ; on récupère le résultat plus tard avec `async_status` et `until`.
Exemples : `roles/common/tasks/packages.yml`, `playbooks/loadtest.yml`.

### `run_once`

Exécuter une tâche une seule fois pour tout le lot d'hôtes (migration de base de données, message, appel d'API).
Attention : avec `serial`, c'est une fois **par lot**.

### Accélérer

| Levier | Gain |
|---|---|
| `pipelining = True` | Moins d'allers-retours SSH par tâche |
| `ControlPersist` | Connexion SSH réutilisée |
| `gather_facts: false` / `gather_subset` / cache de facts | Collecte évitée |
| `forks` plus élevé | Plus d'hôtes en parallèle |
| Liste passée au module (`apt name: [a, b, c]`) au lieu d'une boucle | Un seul appel |
| `callbacks_enabled = profile_tasks, timer` | Mesurer avant d'optimiser |

---

## 19. Délégation

| Outil | Effet |
|---|---|
| `delegate_to: autre_hôte` | Exécuter la tâche **sur un autre hôte**, avec les variables de l'hôte courant |
| `delegate_to: localhost` / `local_action` | Exécuter sur le poste de contrôle |
| `delegate_facts: true` | Ranger les facts collectés sur l'hôte délégué |
| `connection: local` | Tout le play en local (API cloud, génération de fichiers) |

Exemples :

- `roles/app/tasks/alerts.yml` : les règles d'alerte de l'environnement sont déposées **sur l'hôte de monitoring**
  (`delegate_to: "{{ app_monitoring_host }}"`), même si Prometheus tourne sur une autre machine que l'application.
- `playbooks/deploy.yml` : la vérification de la version d'Ansible est déléguée à `localhost`.
- Cas classique : retirer un serveur d'un load balancer avant sa mise à jour
  (`delegate_to: "{{ item }}"` sur les hôtes du LB, `loop: "{{ groups['lb'] }}"`).

---

## 20. Check mode et diff

```bash
ansible-playbook site.yml --check          # simulation : aucun changement
ansible-playbook site.yml --diff           # afficher les différences de fichiers
ansible-playbook site.yml --check --diff   # la combinaison la plus utile avant un déploiement
```

- Les modules qui supportent le check mode prédisent `changed` sans agir. `command`/`shell` sont sautés (sauf `check_mode: false`).
- Par tâche : `check_mode: true` (toujours simuler) ou `check_mode: false` (toujours exécuter, pour une lecture).
- `ansible_check_mode` permet de sauter les attentes qui n'ont pas de sens en simulation (`roles/app/tasks/verify.yml`).
- Astuce de ce projet : `check_mode: true` sur une **seule** tâche pour savoir si un conteneur *devrait* changer,
  et ne lancer le retrait du load balancer que dans ce cas (`roles/app/tasks/instance.yml`).
- `diff: false` sur une tâche qui manipule un secret.

---

## 21. Tags

```yaml
- name: Lancer Grafana
  ...
  tags: [observability, grafana]
```

```bash
ansible-playbook site.yml --tags grafana
ansible-playbook site.yml --skip-tags observability
ansible-playbook site.yml --list-tags
```

- Tags spéciaux : `always` (toujours exécuté sauf `--skip-tags always`), `never` (jamais, sauf si demandé explicitement).
- Avec `import_*`, les tags sont hérités par les tâches importées ; avec `include_*`, utiliser `apply: {tags: [...]}`.
- `tags: [molecule-notest]` (`roles/common/tasks/system.yml`) : convention pour sauter une tâche dans les tests Molecule.

---

## 22. Tests et qualité

| Niveau | Outil | Dans le projet |
|---|---|---|
| Syntaxe YAML | `yamllint` | `.yamllint` |
| Bonnes pratiques Ansible | `ansible-lint` (profils `min` → `production`) | `.ansible-lint`, profil `production` |
| Syntaxe playbook | `ansible-playbook --syntax-check` | `make syntax` |
| Simulation | `--check --diff` | `make check` |
| Test de rôle isolé | **Molecule** | `roles/common/molecule/default/` |
| Idempotence | 2e exécution → `changed=0` | séquence Molecule `idempotence` |
| Tests de bout en bout | `uri`, `assert`, `verify.yml` | `roles/app/tasks/verify.yml`, `status.yml` |
| CI | GitHub Actions | `.github/workflows/ci.yml` |

### Molecule

Molecule crée une machine de test (conteneur Docker, VM, instance EC2), applique le rôle, vérifie, puis détruit.

```bash
pip install molecule "molecule-plugins[docker]"
cd roles/common
molecule test          # séquence complète
molecule converge      # appliquer seulement (itérer rapidement)
molecule verify        # lancer les vérifications
molecule login         # entrer dans la machine de test
molecule destroy
```

Fichiers : `molecule.yml` (plateforme, séquence), `converge.yml` (application du rôle), `verify.yml` (assertions).

### Règles `ansible-lint` les plus fréquentes

`fqcn` (nom complet des modules), `name[missing]` (toute tâche doit avoir un nom), `no-changed-when`
(`command` sans `changed_when`), `risky-file-permissions` (préciser `mode`), `var-naming`, `yaml[truthy]`
(`true`/`false` et non `yes`/`no`), `no-handler`, `jinja[spacing]`.
Ignorer une règle ponctuellement : commentaire `# noqa: nom-de-règle` (avec la raison).

---

## 23. Débogage

```bash
ansible-playbook deploy.yml -v / -vv / -vvv / -vvvv     # de plus en plus de détails (-vvv : SSH)
ansible-playbook deploy.yml --step                      # confirmer chaque tâche
ansible-playbook deploy.yml --start-at-task "Mettre à jour chaque instance"
ansible-playbook deploy.yml --list-tasks
ANSIBLE_KEEP_REMOTE_FILES=1 ansible-playbook ...       # garder les modules sur la cible pour les rejouer
```

```yaml
- ansible.builtin.debug:
    var: app_host_info                     # afficher une variable
- ansible.builtin.debug:
    msg: "{{ hostvars[inventory_hostname] | to_nice_yaml }}"
    verbosity: 2                           # seulement avec -vv
```

**Débogueur interactif** : `debugger: on_failed` sur une tâche ou un play, puis dans la console
`p task_vars['app_image']`, `task.args['name'] = 'x'`, `redo`, `continue`, `quit`.

Tester un filtre ou une expression sans playbook :

```bash
ansible localhost -m ansible.builtin.debug -a "msg={{ [3,1,2] | sort }}"
```

---

## 24. Étendre Ansible : plugins et modules

### Plugin de filtre (dans ce projet)

`plugins/filter/astech.py` définit `astech_instance_names` et `astech_clamp`. Une classe `FilterModule`
dont la méthode `filters()` renvoie `{nom: fonction}`. Déclaré dans `ansible.cfg` (`filter_plugins`),
ou placé dans `filter_plugins/` à côté du playbook ou dans un rôle.

### Module personnalisé (squelette)

```python
#!/usr/bin/python
# library/astech_version.py — placé dans library/ (à côté du playbook) ou dans un rôle
from ansible.module_utils.basic import AnsibleModule

def main():
    module = AnsibleModule(
        argument_spec=dict(
            path=dict(type="path", required=True),
            version=dict(type="str", required=True),
        ),
        supports_check_mode=True,
    )
    path, version = module.params["path"], module.params["version"]
    try:
        current = open(path).read().strip()
    except FileNotFoundError:
        current = None

    changed = current != version
    if changed and not module.check_mode:
        with open(path, "w") as f:
            f.write(version + "\n")

    module.exit_json(changed=changed, previous=current, version=version)

if __name__ == "__main__":
    main()
```

Règles : idempotence (ne rien faire si l'état est déjà bon), support du check mode, sortie JSON via `exit_json`/`fail_json`,
documentation (`DOCUMENTATION`, `EXAMPLES`, `RETURN`) pour `ansible-doc`.

Autres types de plugins : `lookup`, `callback` (format de sortie, notifications), `inventory`, `connection`, `vars`, `test`, `cache`, `strategy`.

---

## 25. Ansible à l'échelle : AAP/AWX, EDA, Execution Environments

### Ansible Automation Platform (AAP) / AWX

AWX est la version libre ; AAP la version supportée par Red Hat. Le **Controller** apporte :

- interface web et **API REST** pour lancer les playbooks ;
- **projets** (dépôts Git), **inventaires** synchronisés (dont inventaires dynamiques cloud), **credentials** chiffrés ;
- **job templates** (playbook + inventaire + credentials + variables), **workflows** (enchaînements avec conditions) ;
- **RBAC** (qui peut lancer quoi sur quel environnement), **planification**, **journal d'audit** ;
- **surveys** : formulaires de saisie pour les opérateurs.

C'est la réponse à « comment éviter que chacun lance Ansible depuis son poste avec ses propres clés ».

### Event-Driven Ansible (EDA)

Un **rulebook** écoute des **sources** d'événements (webhook, Alertmanager, Kafka, journaux, files de messages)
et déclenche des **actions** (`run_playbook`, `run_job_template`, `post_event`...) selon des **conditions**.

Dans ce projet : `extensions/eda/rulebooks/autoscale.yml` reçoit les alertes `AstechChargeElevee` d'Alertmanager
et lance `playbooks/scale.yml`. Autres usages : redémarrer un service sur alerte, ouvrir un ticket, remédiation automatique.

### Execution Environments et ansible-navigator

Un **Execution Environment** (EE) est une image de conteneur contenant `ansible-core`, les collections et les dépendances Python/système.
Tout le monde (postes, CI, AAP) exécute exactement le même environnement.

```bash
pip install ansible-builder ansible-navigator
ansible-builder build -t astech-ee:1.0          # à partir d'un execution-environment.yml
ansible-navigator run playbooks/site.yml --eei astech-ee:1.0 -i inventories/dev/hosts.yml
```

### `ansible-pull`

Inverse le modèle : chaque serveur clone le dépôt et s'applique le playbook (via cron/systemd timer).
Utile pour des flottes de machines éphémères ou derrière un NAT.

---

## 26. Ansible avec Terraform et AWS

Répartition classique :

```
Terraform : VPC, sous-réseaux, groupes de sécurité, EC2, ALB, RDS, IAM   (créer)
Ansible   : paquets, configuration, déploiement, opérations             (configurer, orchestrer)
```

Les relier :

1. **Inventaire dynamique** `amazon.aws.aws_ec2` filtré par tags posés par Terraform (`inventories/aws/aws_ec2.yml`).
2. Sorties Terraform → variables Ansible : `terraform output -json > tf.json` puis `include_vars`.
3. Connexion sans SSH ouvert : plugin `community.aws.aws_ssm` (Session Manager), ou bastion (`ProxyJump` dans `ansible_ssh_common_args`).
4. Images préconfigurées : **Packer** avec le provisionneur `ansible`, puis Terraform déploie l'AMI.
5. Secrets : `amazon.aws.aws_secret` / `aws_ssm` lookups plutôt que Vault à grande échelle.
6. Authentification CI sans clé longue durée : OIDC GitHub Actions → rôle IAM, comme pour Terraform.

À éviter : provisionner de l'infrastructure lourde avec Ansible (pas d'état, pas de plan) ou configurer des serveurs
avec des `user_data` Terraform interminables (pas d'idempotence, pas de rejeu).

---

## 27. Bonnes pratiques et pièges classiques

### Bonnes pratiques

1. **FQCN** partout, `name:` sur toutes les tâches, `ansible-lint` en CI.
2. **Idempotence** : un second passage doit donner `changed=0`. Tester avec Molecule.
3. **Modules dédiés** plutôt que `command`/`shell` ; sinon `changed_when`, `creates`, `failed_when`.
4. **Un inventaire par environnement** ; les secrets dans Vault ; `no_log` sur les tâches sensibles.
5. **Rôles petits et ciblés**, variables préfixées, `defaults` documentés, `argument_specs`.
6. **Valider tôt** (`assert`, `argument_specs`, `validate:`) et échouer avec un message actionnable.
7. **Versions épinglées** : collections, images Docker, paquets critiques.
8. `--check --diff` avant chaque déploiement en prod ; `serial` + `max_fail_percentage` pour les déploiements.
9. Préférer un **fichier complet** (`template`) aux modifications ligne par ligne (`lineinfile`).
10. Pas de logique métier complexe en Jinja2 : un filtre Python est plus lisible et testable.

### Pièges

| Piège | Explication |
|---|---|
| `"{{ var }}"` sans guillemets en début de valeur | YAML lit `{` comme un dictionnaire → erreur |
| `when: "{{ condition }}"` | `when` est déjà une expression : pas de `{{ }}` |
| `yes`/`no`, `on`/`off` | Booléens YAML 1.1 ; écrire `true`/`false` |
| `mode: 644` | Interprété comme décimal → droits erronés ; écrire `"0644"` |
| `ansible_user` dans l'inventaire et `-u` | L'inventaire gagne (voir précédence) |
| `user` sans `append: true` | L'utilisateur perd ses autres groupes |
| Fichier monté seul dans un conteneur puis modifié par `template` | Le conteneur garde l'ancien inode : monter le **dossier** |
| Activer UFW avant d'autoriser SSH | On se coupe l'accès |
| Variable de boucle `item` dans un `include_tasks` en boucle | Conflit avec les boucles internes : `loop_var` |
| `run_once` + `serial` | Une fois par lot, pas une fois en tout |
| Handler jamais exécuté | La tâche n'était pas `changed`, ou le play a échoué avant la fin |
| Facts manquants avec `gather_facts: false` | Appeler `setup` ou réactiver la collecte |
| `ignore_errors: true` partout | Les erreurs passent inaperçues ; préférer `failed_when` précis ou `block`/`rescue` |
| Secret affiché en `-v` | `no_log: true` |
| Docker et UFW | Les ports publiés par Docker contournent UFW : publier sur `127.0.0.1` |

---

## 28. Aide-mémoire

```bash
# Inventaire
ansible-inventory -i inventories/dev/hosts.yml --graph
ansible-inventory --host vps-hostinger --yaml

# Ad hoc
ansible all -m ping
ansible all -b -m ansible.builtin.apt -a "name=htop state=present"
ansible all -m ansible.builtin.setup -a "filter=ansible_distribution*"

# Playbooks
ansible-playbook playbooks/site.yml -i inventories/prod/hosts.yml
ansible-playbook playbooks/site.yml --check --diff
ansible-playbook playbooks/site.yml --tags traefik --limit vps-hostinger
ansible-playbook playbooks/deploy.yml -e app_version=1.4
ansible-playbook playbooks/site.yml --list-tasks --list-tags --list-hosts
ansible-playbook playbooks/site.yml --syntax-check

# Vault
ansible-vault create|edit|view|encrypt|decrypt|rekey fichier.yml
ansible-vault encrypt_string 'valeur' --name 'vault_variable'

# Galaxy
ansible-galaxy collection install -r requirements.yml
ansible-galaxy role init roles/nouveau

# Documentation
ansible-doc community.docker.docker_container
ansible-doc -t filter ansible.builtin.combine
ansible-doc -t lookup -l

# Qualité
yamllint . && ansible-lint
cd roles/common && molecule test
```

Codes du récapitulatif : `ok` (conforme), `changed` (modifié), `failed`, `unreachable`, `skipped` (condition fausse),
`rescued` (échec rattrapé par `rescue`), `ignored` (`ignore_errors`).
