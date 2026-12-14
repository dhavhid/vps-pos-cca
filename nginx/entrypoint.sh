#!/bin/sh
# Arranque de edge_nginx: calcula los hostnames (DOMAIN_PREFIX) y delega en el entrypoint
# oficial, que renderiza /etc/nginx/templates/*.template -> /etc/nginx/conf.d con envsubst.
set -e
. /vps/hosts.sh

# Recarga periódica para tomar los certificados renovados por certbot
# (certbot no tiene acceso al socket de Docker para recargar nginx él mismo).
while :; do sleep 6h; nginx -s reload; done &

# Plantillas *.prod.conf.template: solo en producción (DOMAIN_PREFIX vacío). En otros entornos
# se renderiza desde una copia de templates/ sin ellas (el entrypoint oficial lee
# NGINX_ENVSUBST_TEMPLATE_DIR; /etc/nginx/templates está montado en solo lectura).
if [ -n "${DOMAIN_PREFIX:-}" ]; then
  rm -rf /tmp/templates && mkdir -p /tmp/templates
  for f in /etc/nginx/templates/*.template; do
    case "$f" in *.prod.conf.template) ;; *) cp "$f" /tmp/templates/ ;; esac
  done
  export NGINX_ENVSUBST_TEMPLATE_DIR=/tmp/templates
fi

exec /docker-entrypoint.sh nginx -g "daemon off;"
