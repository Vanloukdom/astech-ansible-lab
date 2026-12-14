FROM nginx:1.27-alpine

# Configuration nginx : /healthz sans log, favicon sans 404, format de log enrichi
COPY nginx.conf /etc/nginx/conf.d/default.conf
COPY index.html /usr/share/nginx/html/index.html

# Le dossier /meta est monté par Ansible (info.json : environnement, version, commit)
RUN mkdir -p /usr/share/nginx/html/meta

EXPOSE 80

# Healthcheck par défaut de l'image (Ansible le redéfinit au lancement du conteneur)
HEALTHCHECK --interval=10s --timeout=2s --retries=3 \
  CMD wget -q -O /dev/null http://127.0.0.1/healthz || exit 1
