# npm-run-build

Automatic build and deploy for React, Angular and other static front-end
apps on your own Linux server. It works like the "connect a Git repository"
builds of hosted platforms:

**push to Git → the server builds the app → the new version goes live in one step → one command rolls it back.**

It works on any server with systemd: a VPS, a bare-metal machine or an
on-premises box. You don't need a CI service, and nothing connects into
your server.

```
 Developer ──git push──► GitHub / GitLab / Gitea / any Git server
                                   ▲
                                   │ git fetch every 2 minutes (read-only deploy key)
 ┌─────────────────────────────────┼────────────────────────────────────────┐
 │ Your server                     │                                        │
 │   systemd timer ─► npm-run-build deploy my-app                           │
 │                      1. new commit?  no → do nothing                     │
 │                      2. npm ci (only if the lock file changed)           │
 │                      3. npm run build  (with your build variables)       │
 │                      4. copy dist/ → /var/www/my-app/releases/<id>       │
 │                      5. switch /var/www/my-app/current → releases/<id>   │
 │                      6. optional smoke check, else switch back           │
 │                                                                          │
 │   nginx  root /var/www/my-app/current;  ──► visitors                     │
 └──────────────────────────────────────────────────────────────────────────┘
```

## Contents

- [What you get](#what-you-get)
- [Requirements](#requirements)
- [1. Install on the server (once)](#1-install-on-the-server-once)
- [2. Add a site](#2-add-a-site)
- [3. Settings for your framework](#3-settings-for-your-framework)
- [4. Build variables](#4-build-variables)
- [5. Serve it with nginx](#5-serve-it-with-nginx)
- [6. Day-to-day commands](#6-day-to-day-commands)
- [7. Deploying releases (tags) instead of every push](#7-deploying-releases-tags-instead-of-every-push)
- [8. How a deploy works](#8-how-a-deploy-works)
- [9. All settings](#9-all-settings)
- [10. Security](#10-security)
- [11. Troubleshooting](#11-troubleshooting)
- [12. Update or uninstall](#12-update-or-uninstall)

## What you get

- **Automatic deploys** of a branch (every push) or of release tags (`v1.2.3`).
- **No broken site.** The build runs next to the live version. If it fails,
  visitors keep the old version, and the failed commit is not retried every
  2 minutes.
- **The switch happens in one step.** A symlink is replaced in a single
  rename, so visitors never see a half-copied folder.
- **Rollback in a second.** The last releases (5 by default) stay on disk,
  and `npm-run-build rollback my-app` brings one back without a rebuild.
- **Quick builds.** Packages are reinstalled only when the lock file,
  `package.json` or the Node.js version changed. Commits that change nothing
  in the app, such as docs or the backend in a monorepo, are skipped.
- **npm, Yarn and pnpm** are detected from the lock file. Monorepos and
  workspaces are supported.
- **Output folder detection** for Vite (`dist`), Create React App (`build`),
  Angular (`dist/<project>/browser`) and static exports (`out`).
- **Build log for every build**, plus the systemd journal. An optional
  notification command runs after each success or failure.
- **Several sites per server.** Each site has its own settings file and timer.

It is meant for apps whose build output is static files (`index.html` plus
assets): React, Angular, Vue, Svelte, Solid, Astro (static), and Next.js with
`output: 'export'`. Apps that need a Node.js server at runtime (Angular SSR,
Next.js server mode) are out of scope.

## Requirements

- Linux with systemd (Ubuntu 20.04+, Debian 11+, RHEL/Rocky/Alma 8+).
- `git`, `bash`, `curl`, `flock` and `runuser` (from util-linux), `ssh`.
  These are already installed on most servers.
- **Node.js** in the version your app needs, installed for everyone (for
  example from NodeSource, or the official tarball in `/usr/local`). If your
  app uses Yarn or pnpm, also run `sudo corepack enable`.
  Using nvm or fnm instead? See `PATH` in [section 9](#9-all-settings).
- **nginx**, or any web server that can serve a folder.
- Enough memory for the build. Angular and big React apps can use 2–4 GB.
  Add swap on small servers.

## 1. Install on the server (once)

```bash
git clone https://github.com/Tariquaf/npm-run-build.git
cd npm-run-build
sudo ./install.sh
```

This installs:

| Path | What |
|---|---|
| `/usr/local/bin/npm-run-build` | the command |
| `/etc/systemd/system/npm-run-build@.service` / `.timer` | one service and timer per site (`npm-run-build@my-app.timer`) |
| `/etc/npm-run-build/` | settings: `my-app.env` and `my-app.build.env` per site |
| `/var/lib/npm-run-build/sites/my-app/` | the site's Git clone, build logs and deploy key |
| user `npm-run-build` | fetches, installs and builds; never root |

## 2. Add a site

Pick a short name for the site, using lowercase letters, digits, `-`, `.` or
`_` (for example `my-app` or `admin-panel`). The examples below use `my-app`.

**1. Create the site:**

```bash
sudo npm-run-build init my-app git@github.com:OWNER/REPOSITORY.git
```

This creates the settings files, the web folder `/var/www/my-app`, and an
SSH deploy key, and then prints the public key.

**2. Give the server read access to the repository.** Add the printed key as
a deploy key, with write access off:

- GitHub: *Repository → Settings → Deploy keys → Add deploy key*
- GitLab: *Project → Settings → Repository → Deploy keys*
- Gitea / Forgejo / Bitbucket: *Repository settings → Deploy keys*

Each site has its own key. GitHub accepts a key on only one repository, so
this is what you need anyway. For a public repository you can skip this step
and use an `https://` URL.

**3. Edit the settings** (see [section 3](#3-settings-for-your-framework) for your framework):

```bash
sudo nano /etc/npm-run-build/my-app.env           # REPO_URL, TRACK, APP_DIR, BUILD_COMMAND
sudo nano /etc/npm-run-build/my-app.build.env     # VITE_API_URL=... and other build variables
```

**4. First deploy, by hand, so you see the whole output:**

```bash
sudo npm-run-build deploy my-app
```

The first run clones the repository and installs all packages, so it can
take a few minutes. At the end it prints `deployed origin/main (abc1234) as
20261211-143000-abc1234`, and `/var/www/my-app/current` now holds the built
site.

**5. Point nginx at it** ([section 5](#5-serve-it-with-nginx)).

**6. Switch on automatic deploys:**

```bash
sudo systemctl enable --now npm-run-build@my-app.timer
systemctl list-timers 'npm-run-build@*'
```

From now on, every push to the configured branch is live about 2 minutes
later, plus the build time.

## 3. Settings for your framework

All of these go in `/etc/npm-run-build/my-app.env`. The install command and
the output folder are detected automatically, so most apps need only
`REPO_URL`, `TRACK` and maybe `APP_DIR`.

### React with Vite

```bash
REPO_URL=git@github.com:acme/web-app.git
TRACK=main
BUILD_COMMAND="npm run build"        # vite build → dist/
```

Build variables must start with `VITE_` to reach the browser code (`import.meta.env.VITE_API_URL`).

### React with Create React App

```bash
REPO_URL=git@github.com:acme/web-app.git
TRACK=main
BUILD_COMMAND="npm run build"        # react-scripts build → build/
```

Build variables must start with `REACT_APP_`. npm-run-build does **not** set
`CI=true`, so warnings do not fail the build. To make them fail it, add
`CI=true` to the build variables.

### Angular

```bash
REPO_URL=git@github.com:acme/admin-portal.git
TRACK=main
BUILD_COMMAND="npm run build -- --configuration production"
# Output is found automatically: dist/<project>/browser (Angular 17+) or dist/<project>
```

- Angular reads its settings from `src/environments/environment.prod.ts`,
  not from environment variables. Pick the file with `--configuration`.
  If you need values from the server, write a small script that generates
  the file from variables and run it in `BUILD_COMMAND`, for example
  `BUILD_COMMAND="node scripts/write-env.mjs && npm run build -- --configuration production"`.
- If the app is served from a sub-path, add `--base-href /admin/` to the build command.
- If the workspace has several projects, name one: `npm run build -- my-project --configuration production`.
  If the output folder is still ambiguous, set `OUTPUT_DIR=dist/my-project/browser`.
- Angular builds need a lot of memory. If the build is killed, add
  `NODE_OPTIONS=--max-old-space-size=4096` to the build variables.

### Vue, Svelte, Solid, Astro, Next.js static export

These work the same way as Vite. Next.js static export writes to `out/`,
which is detected. For any other folder, set `OUTPUT_DIR`.

### Monorepo: app in a subfolder, several apps in one repository

```bash
REPO_URL=git@github.com:acme/platform.git
APP_DIR=apps/web                         # folder with the app's package.json
WATCH_PATHS="apps/web packages/ui"       # rebuild only when these change
```

The lock file is looked up from `APP_DIR` upwards, so npm, Yarn and pnpm
workspaces with one lock file at the root install correctly. For a React web
app and an Angular admin panel in the same repository, create two sites
(`init web …` and `init admin …`) with the same `REPO_URL` and a different
`APP_DIR` each. Each site builds and deploys on its own.

## 4. Build variables

`/etc/npm-run-build/my-app.build.env` is the equivalent of the "environment
variables" page of a hosted build service. Its variables are set only while
the build command runs:

```bash
VITE_API_URL=https://api.example.com
VITE_SENTRY_DSN=https://abc@o1.ingest.sentry.io/2
REACT_APP_FEATURE_X=on
NODE_OPTIONS=--max-old-space-size=4096
```

> **Never put secrets here.** Everything a front-end build reads can end up
> in the JavaScript that every visitor downloads. API keys that must stay
> secret belong in a backend.

npm-run-build also gives every build these variables, which you can use to
show the version in the app:

| Variable | Example |
|---|---|
| `NRB_COMMIT` / `NRB_COMMIT_SHORT` | `3f2a1b9c…` / `3f2a1b9` |
| `NRB_REF` | `main` or `v1.4.0` |
| `NRB_BRANCH` | `main` (empty when deploying tags) |
| `NRB_RELEASE_ID` | `20261211-143000-3f2a1b9` |
| `NRB_SITE` | `my-app` |

With Vite, expose one to the app by setting it in `vite.config`, for example
`define: { __APP_VERSION__: JSON.stringify(process.env.NRB_COMMIT_SHORT ?? 'dev') }`.

When you change build variables, they take effect at the next build. To
rebuild the live commit now, without a new commit, run
`sudo npm-run-build rebuild my-app`.

## 5. Serve it with nginx

A ready-made site file is in [`examples/nginx-spa.conf`](examples/nginx-spa.conf)
(installed to `/usr/local/share/npm-run-build/nginx-spa.conf`). It does the
following:

- sets `root /var/www/my-app/current;`
- falls back to `index.html` for client-side routes (`/orders/42` works on reload);
- sends `index.html` with `Cache-Control: no-cache`, so browsers pick up a new release at once;
- caches hashed asset files for a year: Vite `/assets/`, CRA `/static/`,
  and Angular's `main-XXXXXXXX.js`;
- returns 404 for a missing asset instead of `index.html`;
- includes a commented `/api/` proxy block, for when a backend runs on the same server.

```bash
sudo cp /usr/local/share/npm-run-build/nginx-spa.conf /etc/nginx/conf.d/my-app.conf
sudo nano /etc/nginx/conf.d/my-app.conf         # replace www.example.com and my-app
sudo certbot certonly --nginx -d www.example.com
sudo nginx -t && sudo systemctl reload nginx
```

nginx does not need a reload after a deploy: it follows the `current` link
on every request.

Other web servers work the same way as long as they serve
`/var/www/my-app/current`. For Apache, use `DocumentRoot` plus
`FallbackResource /index.html`. For Caddy, use `root * /var/www/my-app/current`
together with `try_files {path} /index.html` and `file_server`.

## 6. Day-to-day commands

| Task | Command |
|---|---|
| What is live, paused or failed (all sites) | `sudo npm-run-build status` |
| Deploy now instead of waiting for the timer | `sudo npm-run-build deploy my-app` |
| Build log of the last build | `sudo npm-run-build logs my-app` |
| Log of all runs | `sudo journalctl -u npm-run-build@my-app -n 100 --no-pager` |
| Follow deploys live | `sudo journalctl -fu npm-run-build@my-app` |
| Releases on disk (`*` = live) | `sudo npm-run-build list my-app` |
| **Roll back** to the previous release | `sudo npm-run-build rollback my-app` |
| Roll back to a specific release | `sudo npm-run-build rollback my-app 20261210-091500-ab12cd3` |
| Pause automatic deploys | `sudo npm-run-build pause my-app` |
| Resume them | `sudo npm-run-build resume my-app` |
| Retry a failed commit (e.g. after fixing a build variable) | `sudo npm-run-build retry my-app` |
| Build the current commit again (e.g. after changing build variables) | `sudo npm-run-build rebuild my-app` |
| Stop the timer completely | `sudo systemctl disable --now npm-run-build@my-app.timer` |

**Rollback** makes the earlier release live at once, with no rebuild. It
also pauses automatic deploys, so the timer does not put the bad version
back, and it marks the bad commit as failed. After you push a fix, run
`resume`. The next run then deploys the fixed commit.

## 7. Deploying releases (tags) instead of every push

```bash
TRACK=tag
TAG_PATTERN='v[0-9]*'      # default
```

npm-run-build then deploys the highest version tag (`v1.10.0` sorts after
`v1.9.3`), and pushes without a new tag do nothing. A common setup:

- production server: `TRACK=tag`
- staging server: `TRACK=main` (or `TRACK=develop`)

You can create tags by hand:

```bash
git tag v1.4.0 && git push origin v1.4.0
```

or automatically from commit messages (`fix:` → patch, `feat:` → minor) with
[semantic-release](https://github.com/semantic-release/semantic-release) in a
GitHub Actions workflow that runs on every push to `main`. The server only
watches for the tag; it doesn't matter what created it.

## 8. How a deploy works

Every 2 minutes the timer runs `npm-run-build deploy my-app`. The service
starts as root, and the script switches to the `RUN_AS` user before it does
anything else.

1. **Lock.** Only one deploy per site runs at a time. A run that finds
   another one still going exits quietly.
2. **Fetch.** `git fetch` into the site's own clone,
   `/var/lib/npm-run-build/sites/my-app/repo`, which is never edited by hand.
3. **Pick the target.** This is the tip of the branch, or the highest
   matching tag. If it is already live, the run stops without logging
   anything. If it failed before, the run also stops; it waits for a newer
   commit, or for `retry`.
4. **Skip if unrelated.** If no file under `WATCH_PATHS` changed, the commit
   is recorded as deployed and the live release is kept.
5. **Install.** A clean checkout of the target (the cached `node_modules`
   is kept), then `npm ci` / `yarn` / `pnpm`, but only when the lock file,
   `package.json` or the Node.js version changed.
6. **Build** in `APP_DIR` with the build variables. The output goes to
   `releases/.incoming-<id>` and is checked for an `index.html`.
   **If anything fails up to here, the live site is untouched.**
7. **Go live.** The folder is renamed to `releases/<id>`, and the `current`
   link is replaced in a single rename.
8. **Smoke check** (optional). If `SMOKE_URL` does not answer within
   `SMOKE_TIMEOUT`, the link is switched back to the previous release.
9. **Clean up.** Only the newest `KEEP_RELEASES` releases are kept (never
   the live one). Then `NOTIFY_CMD` runs.

A release id is `YYYYMMDD-HHMMSS-<commit>`, so `ls` sorts releases by time,
and each id shows which commit it was built from.

## 9. All settings

`/etc/npm-run-build/<site>.env` (the template, with comments, is
[`examples/site.env.example`](examples/site.env.example)):

| Setting | Default | Meaning |
|---|---|---|
| `REPO_URL` | — (required) | Repository to build. Use the SSH form with the deploy key; `https://` works for public repositories. |
| `TRACK` | `main` | A branch name, or `tag` for the newest tag matching `TAG_PATTERN`. |
| `TAG_PATTERN` | `v[0-9]*` | Glob for release tags when `TRACK=tag`. |
| `APP_DIR` | `.` | Folder in the repository that contains the app's `package.json`. |
| `WATCH_PATHS` | `APP_DIR` | Space-separated paths; commits that change none of them are not built. |
| `INSTALL_COMMAND` | from the lock file | e.g. `npm ci --include=dev`, `pnpm install --frozen-lockfile`. |
| `BUILD_COMMAND` | `npm run build` | Run in `APP_DIR`. |
| `OUTPUT_DIR` | detected | Build output, relative to `APP_DIR` (e.g. `dist`, `build`, `dist/app/browser`). |
| `REQUIRE_INDEX` | `1` | Refuse output without `index.html`. |
| `WEB_ROOT` | `/var/www/<site>` | Holds `releases/` and the `current` link; serve `WEB_ROOT/current`. |
| `KEEP_RELEASES` | `5` | Releases kept for rollback (2 or more). |
| `SMOKE_URL` | — | Checked after going live; on failure the previous release is put back. |
| `SMOKE_TIMEOUT` | `30` | Seconds to wait for `SMOKE_URL`. |
| `NOTIFY_CMD` | — | Shell command run after each deploy or failure (variables below). |
| `RUN_AS` | `npm-run-build` | User that fetches and builds. Run `init` again after changing it. |
| `PATH` | system | Set it if Node.js is not in `/usr/bin` or `/usr/local/bin`. |
| `BUILD_ENV_FILE` | `/etc/npm-run-build/<site>.build.env` | Build variables. |
| `STATE_DIR` | `/var/lib/npm-run-build/sites/<site>` | Clone, logs, deploy key, state. |
| `GIT_SSH_KEY` | `STATE_DIR/deploy_key` | Private key for `git fetch`. |
| `KEEP_LOGS` | `30` | Build logs kept. |

**`NOTIFY_CMD`** gets `NRB_STATUS` (`success` / `failed`), `NRB_MESSAGE`,
`NRB_SITE`, `NRB_COMMIT`, `NRB_REF`, `NRB_RELEASE_ID` and `NRB_LOG` (the path
of the build log). Examples:

```bash
# Slack / Mattermost / Google Chat incoming webhook
NOTIFY_CMD='curl -fsS -m 10 -H "Content-Type: application/json" -d "{\"text\":\"$NRB_SITE: $NRB_STATUS ($NRB_MESSAGE) ${NRB_COMMIT:0:7}\"}" https://hooks.slack.com/services/XXX'

# Purge a CDN cache after each successful deploy
NOTIFY_CMD='[ "$NRB_STATUS" = success ] && /usr/local/bin/purge-cdn.sh'
```

**Node.js from nvm** (installed for one user): set `PATH` to that user's node
folder and make sure `RUN_AS` can read it, or set `RUN_AS` to that user:

```bash
RUN_AS=deploy
PATH=/home/deploy/.nvm/versions/node/v22.11.0/bin:/usr/local/bin:/usr/bin:/bin
```

Then run `sudo npm-run-build init my-app` again so the folders belong to the new user.

**Private npm packages:** put an `.npmrc` with the registry token in the home
folder of `RUN_AS` (for the default user, `/var/lib/npm-run-build/.npmrc`,
mode 600). Don't put it in the build variables.

## 10. Security

- **Whoever can push to the tracked branch (or create tags) deploys to this
  server.** Protect that branch at your Git host, with required reviews and
  no force pushes.
- **Builds run code from the repository** (`package.json` scripts and every
  dependency's install scripts). They run as the unprivileged `RUN_AS` user,
  never as root. That user can write only its own state folder and the web
  folders. Don't add it to `sudo` or `docker`.
- **Deploy keys are read-only and per repository.** If the server is
  compromised, an attacker can read that one repository but not push to it.
- **Nothing listens for incoming connections**, so there is no webhook
  endpoint to protect and no server credentials stored at the Git host.
- The settings files contain no secrets and the build variables must not
  either (see [section 4](#4-build-variables)).

## 11. Troubleshooting

| Symptom | Cause and fix |
|---|---|
| `git clone failed` / `git fetch failed` | The deploy key is not added to the repository, or `REPO_URL` is wrong. Test it: `sudo -u npm-run-build git ls-remote <REPO_URL>` (with `GIT_SSH_COMMAND="ssh -i /var/lib/npm-run-build/sites/my-app/deploy_key"`). |
| `node not found in PATH` | Node.js is not installed for everyone. Install it system-wide, or set `PATH` ([section 9](#9-all-settings)). |
| Build killed, `JavaScript heap out of memory`, exit code 137 | Not enough memory. Add `NODE_OPTIONS=--max-old-space-size=4096` to the build variables and add swap. |
| `no output folder with index.html found` | Set `OUTPUT_DIR` (relative to `APP_DIR`). Check with `sudo npm-run-build logs my-app` where the build wrote its files. |
| `more than one output folder` | Angular workspace with several apps: set `OUTPUT_DIR`, or build one project. |
| A commit failed, I fixed a build variable, and nothing happens | The failed commit is not retried by itself: run `sudo npm-run-build retry my-app`. |
| Pushes are not deployed | Check `sudo npm-run-build status my-app` for PAUSED, FAILED or an inactive timer. Check that `TRACK` matches the branch, and that the change is under `WATCH_PATHS`. |
| The site still shows the old version | The browser or CDN cached `index.html`. Use the nginx example (`no-cache` for `index.html`) and purge the CDN, e.g. with `NOTIFY_CMD`. |
| `Permission denied` under `/var/www/my-app` | `RUN_AS` was changed, or folders were created by hand. Run `sudo npm-run-build init my-app` again. |
| `/var/www/my-app/current is a real folder` | An older manual deploy. Move it away (`sudo mv /var/www/my-app/current /var/www/my-app/old`) and deploy. |
| `yarn: command not found` / `pnpm: command not found` | Run `sudo corepack enable`, or set `INSTALL_COMMAND`. |

## 12. Update or uninstall

**Update npm-run-build:** pull this repository again and rerun
`sudo ./install.sh`. Settings and releases are kept.

**Remove one site:**

```bash
sudo systemctl disable --now npm-run-build@my-app.timer
sudo rm /etc/npm-run-build/my-app.env /etc/npm-run-build/my-app.build.env
sudo rm -rf /var/lib/npm-run-build/sites/my-app
sudo rm -rf /var/www/my-app            # only once nginx no longer serves it
```

Also delete the deploy key at your Git host.

**Remove npm-run-build completely** (after removing every site as above):

```bash
sudo rm /usr/local/bin/npm-run-build /etc/systemd/system/npm-run-build@.service /etc/systemd/system/npm-run-build@.timer
sudo rm -rf /usr/local/share/npm-run-build /etc/npm-run-build
sudo systemctl daemon-reload
sudo userdel -r npm-run-build
```

## License

MIT, see [LICENSE](LICENSE).
