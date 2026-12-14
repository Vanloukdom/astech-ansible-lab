# Raccourcis pour les commandes Ansible du lab.
# Usage :  make deploy ENV=prod     make help
ENV       ?= dev
INV       := inventories/$(ENV)/hosts.yml
VAULT     := $(if $(wildcard .vault_pass),--vault-password-file .vault_pass,--ask-vault-pass)
PLAY      := ansible-playbook -i $(INV) $(VAULT)
ARGS      ?=

.DEFAULT_GOAL := help
.PHONY: help deps lint syntax ping graph facts bootstrap check site platform monitoring deploy \
        status scale-up scale-down loadtest chaos destroy vault-edit eda

help: ## Affiche cette aide
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN{FS=":.*?## "}{printf "  \033[36m%-12s\033[0m %s\n",$$1,$$2}'
	@echo "\n  Variables : ENV=dev|prod (défaut dev), ARGS='--tags app -v' ..."

deps: ## Installe les collections Galaxy
	ansible-galaxy collection install -r requirements.yml

lint: ## yamllint + ansible-lint
	yamllint .
	ansible-lint

syntax: ## Vérifie la syntaxe de tous les playbooks
	@for p in playbooks/*.yml; do ansible-playbook -i $(INV) --syntax-check $$p || exit 1; done

ping: ## Teste la connexion (module ping)
	ansible -i $(INV) all -m ansible.builtin.ping

graph: ## Affiche l'arbre de l'inventaire
	ansible-inventory -i $(INV) --graph --vars

facts: ## Affiche quelques facts de l'hôte
	ansible -i $(INV) all -m ansible.builtin.setup -a 'filter=ansible_distribution*'

bootstrap: ## Crée l'utilisateur deploy (1re fois, en root)
	ansible-playbook -i $(INV) playbooks/bootstrap.yml $(ARGS)

check: ## Simulation complète (dry-run) avec diff
	$(PLAY) playbooks/site.yml --check --diff $(ARGS)

site: ## Déploie tout : plateforme + observabilité + appli
	$(PLAY) playbooks/site.yml $(ARGS)

platform: ## Système, Docker, Traefik
	$(PLAY) playbooks/platform.yml $(ARGS)

monitoring: ## Prometheus, Grafana, Loki, Tempo, Alloy, Alertmanager
	$(PLAY) playbooks/monitoring.yml $(ARGS)

deploy: ## Déploie l'application (rolling update)
	$(PLAY) playbooks/deploy.yml $(ARGS)

status: ## État de santé de l'environnement
	$(PLAY) playbooks/status.yml $(ARGS)

scale-up: ## +1 instance (si autoscaling activé)
	$(PLAY) playbooks/scale.yml -e scale_action=up $(ARGS)

scale-down: ## Retour au minimum d'instances
	$(PLAY) playbooks/scale.yml -e scale_action=down $(ARGS)

loadtest: ## Test de charge avec hey
	$(PLAY) playbooks/loadtest.yml $(ARGS)

chaos: ## Fait planter une instance pour tester la résilience
	$(PLAY) playbooks/chaos.yml $(ARGS)

destroy: ## Supprime l'environnement (confirmation demandée)
	$(PLAY) playbooks/destroy.yml $(ARGS)

vault-edit: ## Édite le fichier Vault de l'environnement
	ansible-vault edit $(VAULT) inventories/$(ENV)/group_vars/all/vault.yml

eda: ## Lance le rulebook Event-Driven Ansible (autoscaling)
	ansible-rulebook -r extensions/eda/rulebooks/autoscale.yml -i $(INV) $(VAULT) --verbose
