# ADnull help center deployment

Native install (no Docker): Cloudflare Tunnel → nginx :80 → puma 127.0.0.1:3000,
sidekiq under pm2, PostgreSQL + pgvector and Redis on localhost. Everything app
related runs as the unprivileged `deploy` user (no sudo).

| Piece | Where |
|---|---|
| App | `/home/deploy/chatwoot` (branch `dns-4.20`) |
| Ruby | rvm, `ruby-<.ruby-version>@chatwoot` |
| Node | nvm, version from `.nvmrc`; pnpm 10 |
| Processes | pm2, `deployment/adnull/ecosystem.config.js` → `~/ecosystem.config.js` |
| nginx | `deployment/adnull/nginx_chatwoot.conf` → `/etc/nginx/http.d/chatwoot.conf` |
| Secrets | `/home/deploy/chatwoot/.env` (mode 600, never committed) |

## First install

After cloning, create the runtime dirs puma/sidekiq expect: `mkdir -p tmp/pids tmp/cache tmp/sockets log`.
`WEB_CONCURRENCY` / `RAILS_MAX_THREADS` live in `.env`; the pm2 ecosystem passes them to puma
(puma reads them before Rails loads `.env`).

## Deploy an update (as `deploy`)

```sh
cd ~/chatwoot
git pull
rvm use            # picks .ruby-version / .ruby-gemset
nvm use            # picks .nvmrc
bundle install
pnpm install --frozen-lockfile
# Vite needs a bigger V8 heap than the default for the Chatwoot frontend
NODE_OPTIONS=--max-old-space-size=4608 RAILS_ENV=production bundle exec rails assets:precompile
RAILS_ENV=production bundle exec rails db:migrate
pm2 reload ~/ecosystem.config.js
```

After a Ruby or Node version change, install it first (`rvm install`,
`nvm install`) and re-run `pm2 startup` (as root) so the boot service uses the new pm2 path.

## One-off help center tasks

```sh
RAILS_ENV=production bundle exec rails seo:link_article_translations
RAILS_ENV=production bundle exec rails seo:link_category_translations
RAILS_ENV=production bundle exec rails seo:generate_article_meta
```

## Rebasing on a new Chatwoot release

ADnull changes are kept as a few commits on top of an upstream release tag:

```sh
git fetch upstream --tags
git rebase --onto vX.Y.Z vOLD dns-4.20
```
