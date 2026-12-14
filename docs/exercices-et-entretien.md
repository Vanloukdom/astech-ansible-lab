# Exercices progressifs et questions d'entretien

## Partie A — Exercices sur le projet

Chaque exercice se fait sur une branche Git, se vérifie avec `ansible-lint`, `make check` puis un vrai déploiement en dev.

### Niveau 1 — Bases

1. **Ad hoc** : afficher l'espace disque, la version du noyau et la liste des conteneurs du VPS avec trois commandes `ansible`.
2. **Variables** : passer la dev à 3 instances minimum. Où modifier ? Vérifier avec `ansible-inventory --host vps-hostinger --yaml`.
3. **Idempotence** : lancer `make platform` deux fois. Expliquer pourquoi la seconde exécution affiche `changed=0`.
4. **Précédence** : lancer `make deploy ARGS="-e app_replicas=4"` en prod. Que se passe-t-il ? Pourquoi `-e` gagne-t-il ?
5. **Facts** : afficher l'adresse IP et la mémoire totale du VPS depuis un playbook de trois lignes.

### Niveau 2 — Rôles et templates

6. **Nouveau middleware** : ajouter à `roles/traefik/templates/middlewares.yml.j2` un middleware `ratelimit`
   (100 requêtes/s, rafale 50) et l'appliquer à la prod seulement (variable `app_rate_limit_enabled`).
7. **Page d'erreur** : ajouter une page 404 personnalisée dans `app/` et la configuration nginx correspondante ; publier en version 1.4.
8. **Nouveau rôle** : créer `roles/backup` (`ansible-galaxy role init`) qui archive chaque nuit `/opt/astech/observability/data/grafana`
   (module `cron` + script `template`), avec `defaults`, `argument_specs` et un test Molecule.
9. **Handler** : faire en sorte qu'un changement de `nginx.conf` reconstruise l'image **et** affiche un message récapitulatif une seule fois à la fin.
10. **Tags** : lancer uniquement la régénération des règles d'alerte de la prod sans redéployer l'application.

### Niveau 3 — Orchestration

11. **Canari** : ajouter au rôle `app` un mode `app_canary: true` qui ne met à jour que la première instance,
    attend 2 minutes, interroge Prometheus (`uri` sur `/api/v1/query`) et continue seulement si le taux de 5xx reste nul.
12. **Multi-machines** : ajouter une deuxième VM dans `webservers` (Vagrant, Multipass ou EC2). Que faut-il adapter
    (scrape Prometheus, réseau Docker, Traefik devant les deux machines) ? Tester `serial: 1` et `max_fail_percentage`.
13. **Rollback** : provoquer un échec volontaire (image dont `/healthz` renvoie 500) et observer le `rescue`.
    Modifier le rôle pour qu'il envoie aussi une notification (Discord/Slack via `uri`) dans le `rescue`.
14. **Inventaire dynamique** : créer deux instances EC2 taguées `Project=astech` avec Terraform et les cibler avec `inventories/aws/aws_ec2.yml`.
15. **EDA** : ajouter une règle au rulebook qui relance automatiquement `make deploy` quand `AstechInstancesManquantes` passe en `firing`
    (auto-guérison, l'équivalent du `selfHeal` d'Argo CD).

### Niveau 4 — Industrialisation

16. **Execution Environment** : écrire `execution-environment.yml`, construire l'image avec `ansible-builder`,
    lancer le déploiement avec `ansible-navigator`.
17. **CI/CD** : activer le job `deploy-dev` (secrets GitHub), puis ajouter un job `deploy-prod` déclenché par un tag Git
    `v*` avec approbation manuelle (environnement GitHub protégé).
18. **AWX** : installer AWX (opérateur sur k3s) et créer un job template « Déployer AS-Tech » avec un *survey* demandant la version.
19. **Module maison** : écrire le module `library/astech_version.py` (squelette dans le guide, §24), avec support du check mode et documentation.
20. **Sécurité** : activer `common_firewall_enabled` et `common_ssh_hardening_enabled` sur une VM de test, vérifier qu'on garde l'accès,
    puis ajouter fail2ban dans le rôle `common`.

---

## Partie B — Questions d'entretien (avec éléments de réponse)

**1. Qu'est-ce qui distingue Ansible de Terraform ?**
Terraform crée l'infrastructure de façon déclarative avec un état et un plan (graphe de dépendances) ;
Ansible configure et orchestre des machines existantes, sans état, dans l'ordre écrit. On les combine souvent.

**2. Que signifie « idempotent » et comment le garantir ?**
Appliquer plusieurs fois donne le même résultat sans changement supplémentaire. Modules déclaratifs (`state:`),
`changed_when`/`creates` pour `command`/`shell`, test du second passage (`changed=0`, séquence `idempotence` de Molecule).

**3. Différence entre `command` et `shell` ?**
`command` n'utilise pas de shell (pas de pipes ni de redirections) : plus sûr. `shell` passe par `/bin/sh`.
Dans les deux cas, préférer un module dédié.

**4. `import_tasks` ou `include_tasks` ?**
Import = statique (chargé au démarrage, tags hérités, visible par `--list-tasks`). Include = dynamique (boucles, nom de fichier calculé).

**5. Donnez l'ordre de précédence des variables.**
Defaults de rôle < inventaire (group_vars all < group_vars groupe < host_vars) < facts < vars de play < vars de rôle
< vars de bloc/tâche < `set_fact`/`register` < paramètres de rôle/include < extra vars (`-e`).

**6. Comment gérez-vous les secrets ?**
Ansible Vault (fichiers `vault.yml` chiffrés, préfixe `vault_`, indirection), `no_log`, mot de passe hors Git
(fichier, script ou gestionnaire de secrets) ; à grande échelle : lookups HashiCorp Vault / AWS Secrets Manager, credentials AWX.

**7. Qu'est-ce qu'un handler et quand s'exécute-t-il ?**
Une tâche déclenchée par `notify` si la tâche est `changed`, une seule fois, en fin de play (ou à `flush_handlers`).

**8. Comment faire un déploiement sans interruption sur 10 serveurs derrière un load balancer ?**
`serial` (ex. `[1, "30%"]`), `max_fail_percentage: 0`, `pre_tasks` qui retirent l'hôte du LB (`delegate_to`),
test de santé (`uri` + `until`), `post_tasks` qui le remettent ; `block`/`rescue` pour le rollback.

**9. Que fait `delegate_to` ? Et `run_once` ?**
Exécuter une tâche sur un autre hôte avec le contexte de l'hôte courant ; exécuter une tâche une seule fois par lot.

**10. Comment accélérer un playbook lent ?**
Mesurer (`profile_tasks`), pipelining, ControlPersist, forks, désactiver/cacher les facts, listes passées aux modules,
`async` pour les tâches longues, stratégie `free` si les hôtes sont indépendants.

**11. Comment tester un rôle ?**
`yamllint`, `ansible-lint`, `--syntax-check`, `--check --diff`, Molecule (converge, idempotence, verify), tests de bout en bout, CI.

**12. Que se passe-t-il techniquement quand une tâche s'exécute ?**
Rendu Jinja2 sur le contrôleur, empaquetage AnsiballZ, transfert SSH (ou pipelining), exécution Python sur la cible, retour JSON.

**13. `vars/` ou `defaults/` dans un rôle ?**
`defaults` pour ce que l'utilisateur doit pouvoir régler (priorité minimale) ; `vars` pour des constantes internes.

**14. Comment cibler dynamiquement des instances EC2 ?**
Plugin `amazon.aws.aws_ec2` avec filtres, `keyed_groups` sur les tags, `compose` pour `ansible_host` ; connexion SSM ou bastion.

**15. Ansible peut-il remplacer Kubernetes ?**
Pour quelques services simples, oui (ce projet), mais il n'y a ni réconciliation continue, ni replanification,
ni scaling natif. Ansible reste complémentaire : préparer les nœuds, installer le cluster, opérations ponctuelles.

**16. Qu'apportent AWX/AAP et Event-Driven Ansible ?**
AWX/AAP : interface, API, RBAC, credentials, planification, audit, workflows. EDA : déclenchement d'automatisations
sur des événements (alertes, webhooks), pour la remédiation automatique.

**17. Un handler ne s'exécute pas, pourquoi ?**
La tâche n'était pas `changed`, le nom notifié ne correspond pas, le play a échoué avant la fin (sauf `force_handlers`),
ou la tâche était dans un include dont le handler n'est pas visible.

**18. Comment éviter qu'un `lineinfile` casse un fichier de configuration critique ?**
Préférer `template`, utiliser `validate:` (ex. `visudo -cf %s`, `sshd -t -f %s`), `backup: true`, tester en `--check --diff`.

**19. Pourquoi des FQCN ?**
Lever toute ambiguïté entre collections qui fournissent un module de même nom, et rendre explicites les dépendances.

**20. Racontez un incident résolu avec Ansible.**
Exemple tiré de ce projet : le rolling update provoquait des erreurs 502 pendant quelques secondes, car Traefik envoyait encore
du trafic à l'instance en cours de remplacement. Solution : retirer l'instance de la configuration du load balancer avant
de la recréer, attendre `healthy`, puis la remettre — et détecter avec `check_mode: true` si le remplacement est nécessaire
pour ne pas vider le load balancer inutilement.
