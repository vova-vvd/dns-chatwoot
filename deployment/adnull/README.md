# ADnull help center (Chatwoot) — native deployment

`docs.adnull.com`: Chatwoot fork (branch `dns-4.20`) = upstream release **v4.20.3** + a few ADnull commits:
branding, translations, help-center SEO (meta, hreflang, JSON-LD, sitemap, caching) and this deployment.
Rebasing on a new upstream release is a `git rebase` of those commits (see the end).

## How it runs on the server (Nubia X phone, Alpine/OpenRC)

```
Internet ─▶ router :80/:443 ─▶ nginx (TLS, Let's Encrypt) ─▶ puma 127.0.0.1:3000 ┐
                                                            sidekiq ───────────────┤
                                     PostgreSQL 19 (127.0.0.1, role chatwoot) ◀────┤
                     Redis redis.chatwoot (unix socket, owned by chatwoot) ◀───────┘
```

| Piece | Where / how |
|---|---|
| System user | `chatwoot` (no password, no sudo, no SSH from outside; admins use `sudo -iu chatwoot`). Code: `/home/chatwoot/chatwoot` |
| Ruby | shared **read-only** multi-user rvm `/usr/local/rvm/rubies/ruby-<.ruby-version>` (apps cannot modify it); gems in `./vendor/bundle` |
| Node | shared read-only `/opt/node/v<.nvmrc>` (needed for the asset build and at runtime by execjs); pnpm 10 |
| Processes | the user's own pm2 (`deployment/adnull/ecosystem.config.js`: `chatwoot-web` puma cluster, `chatwoot-worker` sidekiq), started at boot by OpenRC `pm2-chatwoot` (`/etc/conf.d/pm2-chatwoot`). At boot the service waits (up to 60 s) for the unix sockets in `PM2_WAIT_SOCKETS` (`/etc/conf.d/pm2-chatwoot`: Postgres and its Redis) — OpenRC marks redis/postgresql started before their sockets exist, and Sidekiq used to log connection errors. Shared script: `/usr/local/libexec/pm2-app.openrc` (calls pm2 via `/opt/node/current/bin/node`, so `stop` works at shutdown) |
| Redis | its own instance `redis.chatwoot`, unix socket `/run/redis-chatwoot/redis.sock` (mode 700, no TCP); DB 0 = Sidekiq/ActionCable, DB 1 = Rails cache (`REDIS_CACHE_URL`) |
| PostgreSQL | role `chatwoot` owns only `chatwoot_production` (`CONNECT` revoked from `PUBLIC`) |
| nginx | `deployment/adnull/nginx_chatwoot.conf` → `/etc/nginx/http.d/chatwoot.conf`. **Public site exposes only the widget and the read-only Help Center** (see below); 60 s microcache for `/hc/` in RAM (`/tmp`). The full app is on an admin listener `127.0.0.1:8081`, reachable only through an SSH tunnel |
| TLS | Let's Encrypt certificate `docs.adnull.com` + `www.docs.adnull.com` (`/etc/letsencrypt/live/docs.adnull.com/`), issued with `certbot certonly --webroot -w /var/www/acme --cert-name docs.adnull.com -d docs.adnull.com -d www.docs.adnull.com`. Every port-80 server includes `/etc/nginx/acme-challenge.conf`; HTTP and `www` redirect to `https://docs.adnull.com`. Renewal: root cron `certbot renew -q` twice a day, deploy hook `/etc/letsencrypt/renewal-hooks/deploy/nginx-reload` reloads nginx |
| Secrets | `/home/chatwoot/chatwoot/.env` (mode 600, never committed) |
| Logs | `~/.pm2/logs/*.log` (STDOUT of puma/sidekiq), rotated daily by logrotate, **7 days kept**, gzip (`/etc/logrotate.d/pm2-apps`; the `log/` dir: `/etc/logrotate.d/rails-apps`). `/etc/periodic/daily/log-maxage` deletes any rotated log older than 7 days |

Every app on the server has its own user, pm2, Redis and DB role, so a compromised app cannot read
another app's code, `.env`, queues or database.

### What the internet can reach (since 2026-12-13)

The old server was hacked through Chatwoot, so the public `docs.adnull.com` server block only
proxies what visitors need. Everything else answers 404 from nginx and never reaches Rails.

| Public | Why |
|---|---|
| `/hc/*` (GET/HEAD only) | Help Center pages, search, article view pixel |
| `/widget`, `/api/v1/widget/*`, `/cable` | website chat widget embedded on adnull.com (needs the inbox `website_token`; `/cable` needs the visitor's pubsub token) |
| `/rails/active_storage/*` (GET/HEAD only) | article images and widget attachments (signed ids) |
| static files in `public/` (`/packs/js/sdk.js`, `/vite/*`, icons) | widget SDK and assets; served from disk, never proxied |

Closed (404): `/`, `/app/*` (dashboard), `/auth/*` (login, **`POST /auth` user registration**),
`/api/v1/*` and `/api/v2/*` except the widget, `/super_admin`, `/monitoring/sidekiq`,
`/platform/api/*`, `/public/api/*`, `/installation/onboarding`, `/webhooks/*` and other inbound
channel callbacks, `/rails/action_mailbox/*`, `/survey/*`, `/swagger`.
Note: inbound channels that need webhooks (Telegram bot, etc.) therefore do not work; open the
exact path in the nginx file if one is needed.

**Admin access** (dashboard, login, `/super_admin`, Sidekiq at `/monitoring/sidekiq`):

```sh
ssh -p 5556 -N -L 8081:127.0.0.1:8081 user@mobilsensor.com
# then open http://localhost:8081 in the browser
```

The admin listener sends `X-Forwarded-Proto: https`, because `.env` has `FORCE_SSL=true` and the
SSH tunnel is already encrypted. Browsers allow secure cookies on `http://localhost`.

### `.env` highlights

| Variable | Meaning |
|---|---|
| `FRONTEND_URL`, `HELPCENTER_URL` | `https://docs.adnull.com` |
| `POSTGRES_*` | role `chatwoot` @ 127.0.0.1 |
| `REDIS_URL` / `REDIS_CACHE_URL` | `unix:///run/redis-chatwoot/redis.sock?db=0` / `?db=1` |
| `SECRET_KEY_BASE` | Rails secret |
| `ACTIVE_RECORD_ENCRYPTION_*` | enable 2FA; **losing them loses enrolled 2FA secrets** |
| `WEB_CONCURRENCY`, `RAILS_MAX_THREADS` | puma workers/threads (pm2 passes them to puma, which reads them before `.env` is loaded) |
| `VIPS_BLOCK_UNTRUSTED=1` | restrict libvips to safe image loaders |
| `ENABLE_ACCOUNT_SIGNUP=false` | no public sign-up |
| `SMTP_*` | outgoing mail |

### Rotating `SECRET_KEY_BASE` breaks article images

Images inside Help Center articles are stored in the article HTML as
`/rails/active_storage/blobs/redirect/<signed id>/<file>` links. The signed id is signed with
`SECRET_KEY_BASE`, so after the key changes every image answers 404, although the files are fine.
Fix: `deployment/adnull/resign_article_images.rb` reads the blob id from each old link and writes a
freshly signed link (dry run first, then `APPLY=1`; back up the `articles` table before). It was run
on 2026-12-13 after moving off the hacked server: 90 links in 30 articles. Never put the old,
leaked key back as a fallback: with it anyone could forge links to any stored file.

### Portal data (stored in the DB, not in code)

GA4 id, localized portal name / page title / header text (uk, ru) live in the portal settings
(`config.analytics`, `config.locale_translations`). SEO helpers:

```sh
bin/rails seo:link_article_translations    # hreflang groups by slug token (unambiguous only)
bin/rails seo:link_category_translations   # after articles
bin/rails seo:generate_article_meta        # title/description/keywords from the content
```

## First install

1. `git clone` as the `chatwoot` user, put `.env` in place (mode 600),
   `mkdir -p tmp/pids tmp/cache tmp/sockets log`.
2. Gems: `GRPC_RUBY_BUILD_PROCS=2 MAKEFLAGS=-j2 bundle install` (without development/test).
   The grpc native build runs one compiler per CPU core by default and gets OOM-killed on the phone.
3. JS: `pnpm install --frozen-lockfile`.
4. `NODE_OPTIONS=--max-old-space-size=4608 bin/rails assets:precompile` (Vite needs a bigger V8 heap),
   then `pnpm run build:sdk`: it builds the widget loader `public/packs/js/sdk.js` that adnull.com embeds.
   `assets:precompile` does **not** build it.
5. `bin/rails db:migrate`, then `pm2 start deployment/adnull/ecosystem.config.js && pm2 save`.

## Deploy an update (as `chatwoot`)

```sh
git pull --ff-only
bundle install
pnpm install --frozen-lockfile
NODE_OPTIONS=--max-old-space-size=4608 bin/rails assets:precompile
pnpm run build:sdk          # widget loader public/packs/js/sdk.js (not part of assets:precompile)
bin/rails db:migrate
pm2 reload deployment/adnull/ecosystem.config.js
```

After a Ruby or Node version bump the new version must be installed on the host first
(root: `rvm install X`, or unpack Node into `/opt/node/vX`); the ecosystem file picks it up from
`.ruby-version` / `.nvmrc`.

## Rebasing on a new Chatwoot release

```sh
git fetch upstream --tags
git rebase --onto vX.Y.Z v4.20.3 dns-4.20
```

Conflicts are usually limited to the help-center views and translations.
