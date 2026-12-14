# vps — infraestructura unificada

Un solo VPS, un solo `docker compose`, un solo nginx con certbot al frente de todos los proyectos.
Postgres **no** corre aquí: todas las apps usan el cluster administrado de DigitalOcean.

```
                   Internet :80/:443
                          │
                 ┌────────▼────────┐   edge_certbot (renew 12h)
                 │   edge_nginx    │◄─────────────
                 └───┬─────────┬───┘
       red vps_edge  │         │
   ┌─────────────────┘         └──────────────────┐
   │ sistemasrm.com                                │ aulasv.com
   │  apex / www → website estático               │  apex / www     → mantenimiento
   │  pos.       → pos_static:3001                 │  web.           → cca_web:80
   │  posapi.    → pos_api:3000                    │  cms-web.       → cca_cms:1337
   │                                               │  portal-padres. → cca_portal:3000
   └──────────┬────────────────────────────────────┴──────┬─────────┘
              │         red vps_services (interna)         │
              └─────────► jasperservice:8080 ◄─────────────┘
                                  │
                   Postgres DigitalOcean (TLS, :25060)
```

Todos los hostnames llevan el prefijo `DOMAIN_PREFIX` (ver [Stage vs producción](#stage-vs-producción)).

Solo `edge_nginx` publica puertos. `jasperservice` es interno: cualquier contenedor en la red
`services` lo alcanza en `http://jasperservice:8080`.

## Estructura

| Ruta | Contenido |
|---|---|
| `compose.yml` | nginx, certbot, redes |
| `stacks/shared/` | `jasperservice` (build desde `/pos-backend/services/jasperservice`) |
| `stacks/pos/` | `pos_api` (`/pos-backend`), `pos_static` (`/pos-frontend`) |
| `stacks/cca/` | `cca_cms`, `cca_web`, `cca_portal` (build desde `/cca`) |
| `nginx/` | `nginx.conf`, `snippets/`, `templates/` (una plantilla por dominio), `entrypoint.sh` |
| `static/colegiaturas/` | placeholder de mantenimiento de aulasv.com |
| `scripts/` | `hosts.sh` (hostnames según `DOMAIN_PREFIX`), `deploy.sh`, `init-ssl.sh`, `migrate-from-pos.sh`, `rebuild-web.sh`, `backup.sh` |
| `docs/` | `migracion.md` (corte desde el despliegue actual de pos), `postgres-do.md` |

El website de sistemasrm.com se sirve directo desde el repo de pos (`/pos-backend/infra/website`).

Los stacks se combinan con `COMPOSE_FILE` en `.env`, así que cualquier `docker compose ...`
ejecutado en este directorio opera sobre todos.

## Configuración

```bash
cp .env.example .env                                   # DOMAIN_PREFIX, rutas a repos, email LE
cp stacks/shared/jasper.env.example stacks/shared/jasper.env
cp stacks/pos/pos.env.example       stacks/pos/pos.env  # opcional (JASPER_URL)
cp stacks/cca/cms.env.example       stacks/cca/cms.env
cp stacks/cca/portal.env.example    stacks/cca/portal.env
# CA del cluster DO -> secrets/do-postgres-ca.crt (ver secrets/README.md)
docker compose config >/dev/null && echo OK
```

`pos_api` y `pos_static` siguen leyendo `/pos-backend/.env.production` como antes.
`EXPO_PUBLIC_API_URL` (pos_static) y `PORTAL_PUBLIC_URL` (cca_portal) los fija compose según
`DOMAIN_PREFIX`.

## Stage vs producción

Un solo valor en `.env` decide todos los hostnames públicos (nginx, certificados, URLs horneadas
en los builds). Regla: subdominio = `${DOMAIN_PREFIX}<sub>`, apex = `${DOMAIN_PREFIX}.<dominio>`.

| Servicio | `DOMAIN_PREFIX=stage` | `DOMAIN_PREFIX=` (producción) |
|---|---|---|
| Website SRM | stage.sistemasrm.com | sistemasrm.com |
| www SRM (301) | stagewww.sistemasrm.com | www.sistemasrm.com |
| POS frontend | stagepos.sistemasrm.com | pos.sistemasrm.com |
| POS API | stageposapi.sistemasrm.com | posapi.sistemasrm.com |
| CCA mantenimiento | stage.aulasv.com | aulasv.com |
| www CCA | stagewww.aulasv.com | www.aulasv.com |
| CCA web | stageweb.aulasv.com | web.aulasv.com |
| CCA CMS | stagecms-web.aulasv.com | cms-web.aulasv.com |
| Portal Familiar | stageportal-padres.aulasv.com | portal-padres.aulasv.com |

Ver los hostnames efectivos: `set -a; . ./.env; . scripts/hosts.sh; env | grep -E '^(SRM|CCA)_'`.

Pasar a producción:
1. DNS de los hostnames de producción → IP de este VPS.
2. `.env`: `DOMAIN_PREFIX=` (vacío).
3. `scripts/init-ssl.sh` (emite los certificados de los hostnames nuevos; los de stage quedan sin uso).
4. `scripts/deploy.sh all` (recrea nginx con las plantillas nuevas y reconstruye pos_static/cca_web
   con las URLs nuevas).

## Operación diaria

| Tarea | Comando |
|---|---|
| Desplegar un stack (tras `git pull` en su repo) | `scripts/deploy.sh pos\|cca\|shared` (`cca` también aplica los seeds pendientes, ver abajo) |
| Cambié algo en `nginx/` | `scripts/deploy.sh nginx` |
| Publiqué contenido en Strapi | `scripts/rebuild-web.sh` |
| Publicar el rediseño 2027 de CCA | ver [CCA: publicar el rediseño 2027](#cca-publicar-el-rediseño-2027) |
| Nuevo dominio / certificado faltante | hostname en `scripts/hosts.sh` + `LINEAGES` en `scripts/init-ssl.sh` → `scripts/init-ssl.sh <lineage>` |
| Logs | `make logs s=cca_portal` |
| Respaldo de medios de Strapi | `scripts/backup.sh` |

Notas:
- `cca_web` hornea el contenido de Strapi **en build time** desde la URL pública del CMS, así que el CMS
  debe estar público (DNS + certificado) antes de construirlo. `deploy.sh cca` espera a que lo esté.
- nginx resuelve los upstreams en cada request (`resolver 127.0.0.11` + `set $upstream`): si un
  stack está caído, nginx arranca igual y los demás sitios siguen funcionando (ese sitio da 502).
- Certificados: `edge_certbot` intenta renovar cada 12h; `edge_nginx` se recarga cada 6h para
  tomarlos. Verificar con `docker compose run --rm --entrypoint certbot certbot renew --dry-run`.

## CCA: publicar el rediseño 2027

Release de `/cca` con: logo y hero nuevos, fotos reales, página **Descargas** (`/descargas`, 7 listas
de útiles 2027 en PDF), "Laboratorio de cómputo" en Nosotros y el formulario de pre-registro de
Admisiones funcionando (Strapi envía un correo por SMTP con la plantilla `apps/cms/templates/ni_solicitud.html`).
Después se agregaron: PDFs con descarga forzada, redes sociales en el pie, fechas clave 2027 en
"Próximos eventos" de Inicio, himno (YouTube + letra en PDF) y favicon del escudo. Detalle completo
en el README de `/cca` (sección "Publicar el rediseño 2027").

Staging (`DOMAIN_PREFIX=stage`) y producción (`DOMAIN_PREFIX=` vacío) tienen la misma estructura
(`/root/vps-pos-cca`, `/root/cca`) y **comparten la base de datos** del CMS: ver
[Producción](#producción-db-compartida-con-staging) para lo que cambia.

1. **Código** — en los servidores los repos se actualizan con el CLI de GitHub, no con `git pull`:

   ```bash
   cd /root/cca && gh repo sync
   cd /root/vps-pos-cca && gh repo sync
   ```

2. **SMTP del CMS** — agregar a `stacks/cca/cms.env` el bloque nuevo de `stacks/cca/cms.env.example`
   (`SMTP_HOST`, `SMTP_PORT`, `SMTP_SECURE`, `SMTP_USER`, `SMTP_PASS`, `SMTP_FROM`, `PREREGISTRO_TO`).
   Mismo servidor que `stacks/cca/portal.env`; confirmar el destino (`PREREGISTRO_TO`, por defecto
   `info@colegiocentroamerica.com`).

3. **Desplegar** — reconstruye `cca_cms` (dependencia y esquemas nuevos), espera a que esté sano,
   **corre `seed-rediseno-2027.js`** y reconstruye `cca_web` con el contenido nuevo:

   ```bash
   scripts/deploy.sh cca
   ```

   El seed sube `apps/cms/scripts/assets/` (va dentro de la imagen) a la Media Library y actualiza el
   contenido: hero de Inicio, niveles, fotos, hito 2027, título del laboratorio, documentos y página de
   Descargas. Como **sobrescribe** esos textos, `deploy.sh` lo corre **una sola vez por entorno** y deja
   la marca `.deploy-state/cca-seed-rediseno-2027.done`; los deploys siguientes lo saltan.
   - Repetirlo a propósito: `CCA_RESEED=1 scripts/deploy.sh cca` (o borrar la marca).
   - Necesita que ya existan niveles, instalaciones, personal e hitos (`seed-oferta-academica.js`,
     `seed-nosotros.js`). Si en la salida aparece `aviso: ... no existe`, cargar lo que falta, borrar
     la marca y volver a desplegar.
   - Correrlo a mano (pool de 1 conexión para no agotar las del cluster de Postgres):
     `docker compose exec -T -e DATABASE_POOL_MIN=0 -e DATABASE_POOL_MAX=1 cca_cms node - < "$CCA_DIR/apps/cms/scripts/seed-rediseno-2027.js"`
     y luego `scripts/rebuild-web.sh`.
   - También corre `seed-eventos-2027.js` (una vez): fechas clave del año lectivo 2027 como eventos
     de Inicio (marca `.deploy-state/cca-seed-eventos-2027.done`).
   - También corre `seed-himno.js` (una vez): enlace del himno a YouTube y letra en PDF en Nosotros.
   - Seeds de releases futuros: agregarlos a `CCA_SEEDS` en `scripts/deploy.sh`.

4. **Verificar** (hostnames según `DOMAIN_PREFIX`):
   - `https://${DOMAIN_PREFIX}web.aulasv.com/descargas`: 7 documentos, filtros, búsqueda y descarga.
   - `/nosotros`: tarjeta "Laboratorio de cómputo" con foto.
   - `/admisiones`: enviar el formulario con datos de prueba → alerta de confirmación, formulario
     limpio y correo en `PREREGISTRO_TO`. Errores de envío: `make logs s=cca_cms` (`pre-registro: ...`).
   - Endpoint sin enviar correo (debe responder `400`):

     ```bash
     curl -s -X POST https://${DOMAIN_PREFIX}cms-web.aulasv.com/api/pre-registro \
       -H 'Content-Type: application/json' -d '{}'
     ```

   El límite de 5 envíos por IP por hora usa la IP real del visitante: `nginx/snippets/proxy.conf`
   ya agrega `X-Forwarded-For` (no quitarlo).

### Producción (DB compartida con staging)

Producción usa la misma base de datos que staging (en `cms.env`, `DATABASE_NAME` apunta al mismo
cluster: `cca` en staging, el pool `cca-pool` en producción). Por eso el **contenido** ya está en la
DB cuando staging lo tiene, pero los **archivos** de la Media Library no: viven en el volumen local
`vps_cms_uploads` de cada servidor. Staging es la fuente; producción se replica desde ahí.

1. **Código** — igual que el paso 1 (`gh repo sync` en `/root/cca` y `/root/vps-pos-cca`).

2. **Configuración** — mismas variables que staging en `stacks/cca/*.env` y `.env` (SMTP en
   `cms.env`, variables del portal). Comparar solo los nombres, sin mostrar valores:

   ```bash
   for h in <staging> <produccion>; do
     ssh root@$h 'cd /root/vps-pos-cca && for f in stacks/cca/*.env .env; do echo "## $f"; grep -oE "^[A-Z_0-9]+=" $f | sort; done' > env-$h.txt
   done
   diff env-<staging>.txt env-<produccion>.txt
   ```

3. **Archivos de staging → producción** — desde una máquina con SSH a ambos. Usa los contenedores
   `cca_cms` que ya corren (no hace falta instalar nada ni bajar imágenes); sobrescribe con lo de staging:

   ```bash
   ssh root@<staging> 'docker exec cca_cms tar -C /app/apps/cms/public/uploads -cf - .' \
     | ssh root@<produccion> 'docker exec -i cca_cms tar -C /app/apps/cms/public/uploads -xf -'
   ```

   Comprobar que quedaron iguales (los dos hashes deben coincidir):

   ```bash
   for h in <staging> <produccion>; do
     ssh root@$h 'docker exec cca_cms sh -c "cd /app/apps/cms/public/uploads && find . -type f -exec md5sum {} + | sort -k2 | md5sum"'
   done
   ```

4. **Marcar los seeds como aplicados** — ya corrieron contra la DB compartida desde staging;
   repetirlos levantaría otra instancia de Strapi contra el cluster sin cambiar nada:

   ```bash
   cd /root/vps-pos-cca && mkdir -p .deploy-state
   for s in seed-rediseno-2027 seed-eventos-2027 seed-himno; do
     echo "$(date -u +%FT%TZ) (aplicado desde staging, DB compartida)" > .deploy-state/cca-$s.done
   done
   ```

   En releases futuros: correr el seed nuevo en staging y crear su marca a mano en producción.

5. **Desplegar** — `scripts/deploy.sh cca`: reconstruye CMS y portal, salta los seeds marcados y
   reconstruye `cca_web` con los hostnames de producción (`web.aulasv.com`, `cms-web.aulasv.com`).

6. **Verificar** — lo del paso 4 de arriba sobre `https://web.aulasv.com`, y además que todas las
   imágenes y PDFs respondan `200` (si falta alguno, repetir el paso 3).

**Cuidados con la DB compartida:**
- Al arrancar, Strapi ajusta la DB a **su** código. Tras desplegar un cambio de esquema en un
  entorno, desplegar el otro pronto y no reiniciar el CMS viejo mientras tanto: podría quitar las
  tablas o campos nuevos.
- Editar contenido en **un solo** admin (staging); lo que se suba ahí hay que copiarlo a producción
  (paso 3) para que sus archivos existan en ambos volúmenes.

### Dominio canónico: colegiocentroamerica.edu.sv (solo producción)

En producción el sitio público responde en `https://colegiocentroamerica.edu.sv` (mismo `cca_web`).
`web.aulasv.com` y `www.colegiocentroamerica.edu.sv` redirigen con **301** al canónico, conservando
ruta y query. `cms-web` y `portal-padres` no cambian. En staging no aplica: `stageweb.aulasv.com`
se sirve normal.

- Hostnames: `CCA_SITE` / `CCA_SITE_WWW` en `scripts/hosts.sh` (vacíos si `DOMAIN_PREFIX` no lo está).
- nginx: `nginx/templates/colegiocentroamerica.edu.sv.prod.conf.template`. Las plantillas
  `*.prod.conf.template` solo se renderizan en producción (`nginx/entrypoint.sh`). El 301 de
  `web.aulasv.com` está en `aulasv.com.conf.template` (`$cca_site`).
- TLS: un certificado (lineage `colegiocentroamerica.edu.sv`) para apex + www, emitido con
  `scripts/init-ssl.sh colegiocentroamerica.edu.sv` (requiere el DNS apuntando al servidor; reinicia
  `edge_nginx` unos segundos para tomar la plantilla nueva). Se renueva con `edge_certbot` como los demás.
- `colegiocentroamerica.com` no se usa.

### Google Tag Manager (solo producción)

El sitio carga GTM solo si el build recibe un ID: `CCA_GTM_ID=GTM-XXXXXXX` en el `.env` de
**producción** (→ build arg `PUBLIC_GTM_ID` de `cca_web`). En staging se deja vacío y el HTML no
incluye GTM. Además, en el navegador el snippet solo arranca en `colegiocentroamerica.edu.sv`.

- Activar o cambiar el ID: editar `.env` y `scripts/rebuild-web.sh`.
- Comprobar: `curl -s https://colegiocentroamerica.edu.sv/ | grep -o 'GTM-[A-Z0-9]*' | sort -u`.
- Evento propio: al enviar el formulario de Admisiones el sitio hace
  `dataLayer.push({ event: 'preregistro_enviado', grado, anio })` (sin datos personales); en GTM se
  mapea al evento GA4 `generate_lead`. Las descargas de PDF las mide la medición mejorada de GA4.

## Agregar un proyecto nuevo

1. `stacks/<nuevo>/compose.yml` con sus servicios en la red `edge` (y `services` si usa jasper).
2. Añadirlo a `COMPOSE_FILE` en `.env`.
3. Hostnames en `scripts/hosts.sh` (con `DOMAIN_PREFIX`) y en `NGINX_ENVSUBST_FILTER` de
   `compose.yml` si usan un prefijo de variable nuevo.
4. `nginx/templates/<dominio>.conf.template` siguiendo las existentes.
5. Lineage nuevo en `scripts/init-ssl.sh`, luego `scripts/init-ssl.sh <lineage>`.
