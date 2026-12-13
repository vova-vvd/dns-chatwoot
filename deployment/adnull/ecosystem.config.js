// pm2 apps for Chatwoot on the native (non-Docker) host.
//
// Runs as the dedicated `chatwoot` system user with its own pm2 daemon
// (OpenRC service pm2-chatwoot). Ruby comes from the shared, read-only multi-user
// rvm (/usr/local/rvm/rubies/ruby-<.ruby-version>), Node from /opt/node/v<.nvmrc>;
// gems live in ./vendor/bundle. Versions are read from the checkout, so an upgrade
// only needs the matching Ruby/Node installed on the host.
//   pm2 start deployment/adnull/ecosystem.config.js && pm2 save
const fs = require('fs');
const path = require('path');

const APP = process.env.CHATWOOT_DIR || path.resolve(__dirname, '../..');
const read = (file) => fs.readFileSync(path.join(APP, file), 'utf8').trim();

const RUBY_BIN = `/usr/local/rvm/rubies/ruby-${read('.ruby-version').replace(/^ruby-/, '').split('@')[0]}/bin`;
const NODE_BIN = `/opt/node/v${read('.nvmrc').replace(/^v/, '')}/bin`;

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
  PATH: `${RUBY_BIN}:${NODE_BIN}:/usr/local/bin:/usr/bin:/bin`,
  RAILS_ENV: 'production',
  NODE_ENV: 'production',
  MALLOC_ARENA_MAX: '2',
  // libvips: refuse untrusted loaders (ImageMagick, MATLAB, FITS, ...) for user uploads;
  // only the common web formats (JPEG/PNG/WebP/GIF/...) are decoded.
  VIPS_BLOCK_UNTRUSTED: 'true',
  ...dotenv,
};

const rubyApp = (name, args, extra) => ({
  name,
  cwd: APP,
  script: path.join(RUBY_BIN, 'bundle'),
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
