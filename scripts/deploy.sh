#!/usr/bin/env bash
# Despliega uno o todos los stacks. Hacer `git pull` en los repos antes.
#
#   scripts/deploy.sh all      # nginx + shared + pos + cca
#   scripts/deploy.sh nginx    # levanta/recarga nginx y certbot (tras cambiar nginx/)
#   scripts/deploy.sh shared   # rebuild + restart jasperservice
#   scripts/deploy.sh pos      # recrea pos_api y pos_static (compilan al arrancar)
#   scripts/deploy.sh cca      # rebuild cms + portal, seeds pendientes, espera al CMS público, rebuild web
#                              #   (CCA_RESEED=1 scripts/deploy.sh cca vuelve a correr los seeds)
#   scripts/deploy.sh web      # solo reconstruye cca_web (tras publicar contenido en Strapi)
source "$(dirname "$0")/lib.sh"

deploy_nginx() {
  info "nginx + certbot"
  dc up -d nginx certbot
  wait_healthy edge_nginx 60
  nginx_reload
}

deploy_shared() {
  info "Stack shared (jasperservice)"
  dc build jasperservice
  dc up -d jasperservice
  wait_healthy jasperservice 180
}

deploy_pos() {
  info "Stack pos"
  dc up -d --force-recreate pos_api pos_static
  wait_healthy pos_api 600
  wait_healthy pos_static 900
}

deploy_web() {
  # cca_web hornea el contenido de Strapi en build time desde la URL PÚBLICA del CMS.
  wait_url "https://$CCA_CMS/_health" 180
  info "Rebuild cca_web (--no-cache: el contenido viene de Strapi, Docker no ve el cambio)"
  dc build --no-cache cca_web
  dc up -d --no-deps cca_web
  ok "cca_web actualizado"
}

# Seeds de contenido de /cca (apps/cms/scripts/) que se aplican UNA vez por entorno: suben fotos y
# PDFs a la Media Library y SOBRESCRIBEN los textos que tocan, así que no se repiten en cada deploy
# (borrarían lo editado en el admin). Cada uno deja una marca en .deploy-state/; para volver a
# correrlos: CCA_RESEED=1 scripts/deploy.sh cca (o borrar la marca). Agregar aquí los de releases nuevos.
CCA_SEEDS=(seed-rediseno-2027.js seed-eventos-2027.js seed-himno.js)
STATE_DIR="$VPS_DIR/.deploy-state"

deploy_cca_seeds() {
  mkdir -p "$STATE_DIR"
  local seed file mark
  for seed in "${CCA_SEEDS[@]}"; do
    file="$CCA_DIR/apps/cms/scripts/$seed"
    mark="$STATE_DIR/cca-${seed%.js}.done"
    if [ -f "$mark" ] && [ "${CCA_RESEED:-0}" != 1 ]; then
      ok "Seed $seed ya aplicado ($(cat "$mark")); CCA_RESEED=1 para repetirlo"
      continue
    fi
    [ -f "$file" ] || fail "No existe $file (¿git pull en $CCA_DIR?)"
    info "Seed $seed (fotos, PDFs y contenido en Strapi)"
    # El script arranca una segunda instancia de Strapi dentro de cca_cms (scripts/assets va en la
    # imagen). Pool de 1 conexión: con el de cms.env se agotaban las conexiones del cluster
    # ("sorry, too many clients already").
    dc exec -T -e DATABASE_POOL_MIN=0 -e DATABASE_POOL_MAX=1 cca_cms node - < "$file"
    date -u +%FT%TZ > "$mark"
    ok "Seed $seed aplicado"
  done
}

deploy_cca() {
  info "Stack cca"
  dc build cca_cms cca_portal
  dc up -d cca_cms cca_portal
  wait_healthy cca_cms 300
  wait_healthy cca_portal 120
  deploy_cca_seeds
  deploy_web
}

case "${1:-}" in
  all)    deploy_nginx; deploy_shared; deploy_pos; deploy_cca ;;
  nginx)  deploy_nginx ;;
  shared) deploy_shared ;;
  pos)    deploy_pos ;;
  cca)    deploy_cca ;;
  web)    deploy_web ;;
  *) sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
