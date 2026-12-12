// pm2 apps for Chatwoot on a native (non-Docker) host.
// Ruby comes from rvm (<.ruby-version>@<.ruby-gemset>), Node from nvm (<.nvmrc>);
// versions are read from the app checkout so an upgrade needs no edits here.
// Copy to ~/ecosystem.config.js (it may also hold other sites) and run:
//   pm2 start ~/ecosystem.config.js && pm2 save
const fs = require('fs');
const path = require('path');

const HOME = process.env.HOME;
const CHATWOOT = process.env.CHATWOOT_DIR || path.join(HOME, 'chatwoot');
const read = (file) => fs.readFileSync(path.join(CHATWOOT, file), 'utf8').trim();

const RUBY = `ruby-${read('.ruby-version')}@${read('.ruby-gemset')}`;
const NODE_BIN = path.join(HOME, '.nvm/versions/node', `v${read('.nvmrc').replace(/^v/, '')}`, 'bin');
const RUBY_WRAPPERS = path.join(HOME, '.rvm/wrappers', RUBY);

// config/puma.rb reads these before Rails/dotenv loads .env, so pass them through.
const PUMA_KEYS = ['WEB_CONCURRENCY', 'RAILS_MAX_THREADS', 'RAILS_MIN_THREADS'];
const dotenv = (() => {
  try {
    return Object.fromEntries(
      read('.env').split('\n')
        .map((line) => line.match(/^([A-Z_]+)=['"]?(.*?)['"]?\s*$/))
        .filter((m) => m && PUMA_KEYS.includes(m[1]))
        .map((m) => [m[1], m[2]])
    );
  } catch (e) {
    return {};
  }
})();

// Node is needed at runtime too (execjs for the asset pipeline).
const env = {
  PATH: `${RUBY_WRAPPERS}:${NODE_BIN}:/usr/local/bin:/usr/bin:/bin`,
  RAILS_ENV: 'production',
  NODE_ENV: 'production',
  MALLOC_ARENA_MAX: '2',
  ...dotenv,
};

const rubyApp = (name, args, extra) => ({
  name,
  cwd: CHATWOOT,
  script: path.join(RUBY_WRAPPERS, 'bundle'),
  args,
  interpreter: 'none',
  env,
  merge_logs: true,
  time: true,
  ...extra,
});

module.exports = {
  apps: [
    rubyApp('chatwoot-web', 'exec puma -C config/puma.rb -b tcp://127.0.0.1:3000', {
      kill_timeout: 15000,
      max_memory_restart: '1500M',
    }),
    rubyApp('chatwoot-worker', 'exec sidekiq -C config/sidekiq.yml', {
      kill_timeout: 30000, // sidekiq :timeout: 25 -> let running jobs finish
      max_memory_restart: '1200M',
    }),
  ],
};
