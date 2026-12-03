# pi-dev-box

Setup for a disposable remote development box: a Raspberry Pi 5 running Ubuntu Server 26.04 (arm64), used from a laptop over VS Code Remote-SSH for TypeScript and SvelteKit work, and by Claude Code running unattended.

The goal is that the Pi holds nothing worth keeping. If the drive dies, a fresh install plus one script brings it back.

## Rebuild from scratch

On a fresh Ubuntu Server 26.04 install, as your normal user:

```bash
curl -fsSL https://raw.githubusercontent.com/ztlhayden/pi-dev-box/main/bootstrap.sh -o bootstrap.sh
less bootstrap.sh   # read it before running it
bash bootstrap.sh
```

The script is idempotent: every step checks whether its work is already done, so it is safe to re-run after any change.

### What the script leaves to you

A few steps involve credentials or details that are kept out of this repo, so they stay manual. The script skips the steps that depend on them and says so; do these, then run it again.

| Step | How | What waits on it |
|---|---|---|
| Authorise your laptop's SSH key | Set it when imaging the drive, so the first login already uses a key | Key-only SSH is skipped until a key is authorised |
| Set a password for your user | `sudo passwd $USER` | The sudo password step, which would otherwise lock sudo for good |
| List the networks allowed to SSH in | One CIDR per line in `~/.config/pi-dev-box/ssh-allowed-subnets` | The firewall |
| Set up phone dev servers | In `~/.config/pi-dev-box/`: `dev-domain` (the name whose subdomains reach the Pi, one line), `dev-allowed-clients` (the devices that may open dev servers, one address or CIDR per line), `cloudflare-dns-token` (a token that can edit the certificate challenge's DNS zone) and, if the challenge is delegated to another zone, `acme-challenge-domain` (its name). After changing one: `systemctl --user restart caddy` | The dev proxy |
| Add the machine's new key to GitHub | The script prints the public key; add it under Settings → SSH and GPG keys, and remove the old machine's key | Pushing to GitHub, and cloning the notes repo |
| Log in to Claude Code | Run `claude` and follow the browser login | Using Claude Code |
| Connect once from the laptop | Open the Pi in VS Code with Remote-SSH, which installs the VS Code server | Installing the editor extensions |

## What the script does

| Step | What | Why this way |
|---|---|---|
| Preflight | Checks architecture, Ubuntu release, and that root is on the NVMe | A Pi with an SD card inserted can silently boot from it instead |
| Base packages | git, curl, build tools, tmux, and the libraries and fonts Chromium needs | Some npm packages have no prebuilt arm64 binary and compile on install. The Chromium list is the one Playwright gives for Ubuntu 26.04, plus Latin and emoji fonts; other font packs wait until a project needs them |
| GitHub CLI | From GitHub's apt repository | Ubuntu's own package is frozen at the release version and falls far behind |
| 1Password CLI | From 1Password's apt repository | Ubuntu does not package it |
| mise | From mise's apt repository | One tool for Node and other CLI versions; reads each project's own version file |
| Dotfiles | chezmoi applies this repo, then mise installs the tools listed in its config | Config lives here, not on the machine |
| SSH key | Generates a GitHub key for this machine if it has none, and prints the public half | One key per machine, so any one can be revoked alone |
| Notes repo | Clones the private `ztlhayden/ai-notes` into `~/code/ai-notes`; leaves an existing clone alone | Claude Code's global rules point there for project notes and tickets; skipped until the machine's key is on GitHub |
| Skills repo | Clones the public [`ztlhayden/hayden-skills`](https://github.com/ztlhayden/hayden-skills) into `~/code/ztlhayden/hayden-skills` and links each of its skills into `~/.claude/skills`; leaves an existing clone alone. A skill folder that is not a link is replaced only when it is an untouched copy of a skill chezmoi used to install from this repo; any other is left with a warning. Also links the issue helper as `~/.local/bin/issues` (`issues survey`, `issues list <milestone>`, `issues chain <n>`, `issues check`) | The ticket-run skills and the notes conventions they use, kept public so others can install them; linked rather than copied so a retro's brief changes land in the clone and get pushed |
| Usage record | Adds a crontab line that runs `claude-usage update` at 03:17 each night; replaces an older `claude-usage` line and leaves every other entry alone | A daily record of Claude Code usage, kept in the notes repo, for judging the plan. Cron rather than a systemd user timer, because cron runs whether or not linger is on |
| Claude Code | Anthropic's native installer | A self-updating arm64 binary that does not depend on which Node version a project pins |
| Browser for agents | `@playwright/cli` at a pinned version, installed globally with pnpm, then the Chromium build its own Playwright expects | Lets agents open, click through and screenshot logged-out pages to check their own work. Chromium because Google Chrome has no Linux arm64 build. Changing the pin means regenerating the skill in `home/dot_claude/skills/playwright-cli` |
| Chromium sandbox | An AppArmor profile that lets Playwright's Chromium create user namespaces | Ubuntu allows that only for programs a profile lists; its own profiles cover Chrome and Chromium in `/opt` and `/usr`, not Playwright's copies in `~/.cache` |
| Docker Engine | From Docker's apt repository, with the compose and buildx plugins; adds the user to the `docker` group | Ubuntu's `docker.io` package lags behind and does not include the plugins |
| VS Code extensions | Installs any extension in the list that the VS Code server is missing | Extensions run on the Pi, so a rebuilt Pi would otherwise come back without them; skipped until Remote-SSH has connected once |
| Caddy | Builds Caddy with the `caddy-dns/cloudflare` plugin using `xcaddy` in Caddy's official builder image, at the versions pinned in the script, into `~/.local/bin/caddy`; skipped when the installed one matches | The dev proxy needs the plugin for its wildcard certificate. Building from pinned versions avoids Caddy's download service, which serves unsigned builds, and keeps Go off the Pi. Upgrade by bumping the pins |
| Port 443 and linger | Lets unprivileged processes listen on 443 (a file in `/etc/sysctl.d/`) and turns on linger for the user | The dev proxy runs as a systemd user service, with no `sudo`, and keeps running while nobody is logged in |
| Firewall | ufw allows SSH, and HTTPS for the dev proxy, only from subnets listed in a file kept on the machine | Network details stay out of this public repo; skipped if the file is missing |
| Dev proxy | Enables and starts the `caddy` user service | Opens dev servers from the phone at `https://<port>.<dev domain>`; skipped until the phone dev server files above exist |
| Leak guard | Points this repo's clone at its own hooks (`.githooks`) | Its `pre-push` hook refuses commits that carry the local files' values or the Pi's addresses |
| Key-only SSH | Turns off password and root login | Skipped if no SSH key is authorised, so it cannot lock the owner out |
| sudo password | Overrides the image's passwordless sudo | An unattended process cannot use `sudo`; skipped if the user has no password yet, which would otherwise lock sudo for good |

Automatic security updates are already on by default in Ubuntu Server, so the script leaves them alone.

## What is in the repo

`bootstrap.sh` sits at the root. Everything under `home/` is managed by chezmoi and copied into the home folder; the one-line `.chezmoiroot` file tells chezmoi to look only there, which leaves the rest of the repo free for scripts and documentation.

| File | Lands at | Purpose |
|---|---|---|
| `home/dot_bash_aliases` | `~/.bash_aliases` | Turns on mise in interactive shells, apart from Claude Code's, which keep the shims, and adds `dev-servers`, which lists what is listening on a port, with its pid, folder and command. Ubuntu's stock `.bashrc` already loads this file, so `.bashrc` is left alone. |
| `home/dot_bash_profile` | `~/.bash_profile` | Puts mise-managed tools on `PATH` for programs that never open an interactive shell, such as the VS Code server, along with global pnpm packages, sets `CHROMIUM_PATH` to playwright-cli's Chromium for repos' browser tests, and stops npm running install scripts |
| `home/dot_gitconfig` | `~/.gitconfig` | Commit identity, default branch name, and GitHub ssh routed through `ssh.github.com:443`, since port 22 often times out from here |
| `home/dot_local/bin/executable_claude-usage` | `~/.local/bin/claude-usage` | Totals Claude Code's session logs (`~/.claude/projects/`) into `usage/` in the notes repo: per day, project and model; per 5-hour window; each usage-limit hit; and a monthly summary with the API-equivalent cost. Counts, model names and project folder names only. Works in its own clone at `~/.local/state/claude-usage/ai-notes` and pushes to its `main`; `--no-git` writes the files only |
| `home/dot_local/bin/executable_dev-url` | `~/.local/bin/dev-url` | Phone URLs for dev servers: `dev-url <port>` prints one, `dev-url` lists every routed port with a listener and its checkout, `dev-url --free` gives a free agent port (3100–3199). Warns when the proxy is down or its certificate has under 14 days left. Read-only |
| `home/dot_local/bin/executable_dev-proxy-run` | `~/.local/bin/dev-proxy-run` | Runs Caddy for the `caddy` user service with the Caddyfile's values read from the local files; `dev-proxy-run adapt` shows the config Caddy gets |
| `home/dot_config/caddy/Caddyfile` | `~/.config/caddy/Caddyfile` | The dev proxy: a wildcard certificate, only the devices in `dev-allowed-clients` (and loopback), only the dev server ports, `Host` and the proxy's own `Origin` rewritten to `localhost:<port>`. Admin API on a unix socket. No private values: they come from the environment |
| `home/dot_config/systemd/user/caddy.service` | `~/.config/systemd/user/caddy.service` | The dev proxy's user service. `systemctl --user reload caddy` after the Caddyfile changes, `restart` after a local file does |
| `home/dot_config/mise/config.toml` | `~/.config/mise/config.toml` | Global fallback tool versions, and a repo's `.nvmrc` choosing its Node |
| `home/dot_config/pi-dev-box/vscode-extensions.txt` | `~/.config/pi-dev-box/vscode-extensions.txt` | Extensions the script installs into the VS Code server. After adding one in VS Code, add its ID here too. |
| `home/dot_claude/CLAUDE.md` | `~/.claude/CLAUDE.md` | Rules Claude Code follows on this machine: where repositories are cloned, which it may touch, how to branch, commit and push, and how to check work in the browser |
| `home/dot_claude/settings.json` | `~/.claude/settings.json` | Permissions enforced by Claude Code itself: routine commands pre-approved, `sudo`, force-pushes and reading credential files blocked; the status line below |
| `home/dot_claude/executable_statusline` | `~/.claude/statusline` | Claude Code's status line (model, folder, 5-hour and weekly usage), which also writes the account's usage limits to `~/.cache/claude-usage/limits.json` (`seen_at`, then each window's `used_percentage` and `resets_at`). Claude Code gives them only to the status line, so this is how a run's orchestrator reads them before starting an agent |
| `home/dot_claude/hooks/` | `~/.claude/hooks/` | Checks on each shell command: ask before a push to `main` (except in `~/code/ai-notes`, `~/code/ztlhayden/hayden-skills` and this repo, or a worktree of one), send file edits to the Edit tool rather than `sed -i` or a script, and refuse commands that name a credential file (`~/.ssh`, `~/.npmrc`, `~/.netrc`, `~/.git-credentials`, gh's `hosts.yml`, Claude Code's `~/.claude/.credentials.json`, the dev proxy's `cloudflare-dns-token`); `settings.json` denies the Read tool the same files |
| `home/dot_claude/skills/playwright-cli/` | `~/.claude/skills/playwright-cli/` | The skill that `playwright-cli install --skills claude` generates for the pinned version, kept unedited so it can be regenerated on upgrade; rules for using it on this machine are in `CLAUDE.md` |
| `home/dot_playwright/cli.config.json.tmpl` | `~/.playwright/cli.config.json` | Global `playwright-cli` config: Chromium with its sandbox on, and output under `~/.cache/playwright-cli/` so check screenshots stay out of repos |
| `home/code/Indy-Center/CLAUDE.md` | `~/code/Indy-Center/CLAUDE.md` | Loaded for every Indy Center repo: lists the repos cloned there, points Claude Code at the team docs at tech.flyindycenter.com, and has it use each repo's own package manager, named by its lockfile, rather than the machine-wide pnpm rule |
| `.githooks/pre-push` | (not applied) | Refuses a push whose commit messages or added lines contain a value from `dev-domain`, `acme-challenge-domain`, `dev-allowed-clients` or `ssh-allowed-subnets`, or one of the Pi's own addresses, without printing it |
| `tests/` | (not applied) | Tests for the scripts under `home/`: `python3 -m unittest discover tests` |

Project-level config (ESLint, Prettier, Vitest, Node version) is deliberately not here. It belongs in each project's repository so it travels with the code. The extension list is the machine-wide set; a project can still recommend its own in `.vscode/extensions.json`.

## Running Claude Code from the phone or another computer

`claude remote-control` makes Claude Code on the Pi available in claude.ai/code and the Claude mobile app. Running it inside tmux keeps it alive after the SSH connection closes. Start one tmux session per project folder; each can host several agents at once, so there is no need for one per agent.

A coding project, where each agent started from the app gets its own git worktree so they do not edit the same files:

```bash
tmux new -d -s some-project -c ~/code/Indy-Center/some-project \
  'claude remote-control --name some-project --spawn worktree'
```

A folder that is not a git repository, such as a to-do and notes project, where every agent works in the folder itself:

```bash
mkdir -p ~/haydens-assistant
tmux new -d -s assistant -c ~/haydens-assistant \
  'claude remote-control --name assistant'
```

| Part | Meaning |
|---|---|
| `tmux new -d` | Start the session detached, in the background |
| `-s some-project` | Name of the tmux session, used by the commands below |
| `-c <folder>` | Folder Claude works in |
| `--name` | Name shown in claude.ai/code and the mobile app |
| `--spawn worktree` | Each new agent gets its own git worktree. Needs a git repository; without the flag, agents share the folder. |

To check on them from an SSH terminal:

```bash
tmux ls                              # list running sessions
tmux attach -t some-project          # watch one; Ctrl-b then d detaches again
tmux kill-session -t some-project    # stop one
```

tmux sessions end when the Pi reboots, so start them again afterwards. Start them from a fresh SSH login: agents inherit that shell's groups, and one opened before a group change (such as `docker`) will not have it.

## Design decisions

**Remote-SSH, not a VS Code tunnel.** A tunnel relays through a third party's servers. Remote-SSH stays on the local network or VPN, and nothing on the Pi is reachable from the internet.

**No secrets in this repo, which is why it can be public.** The only credential on the Pi is an SSH key generated there, and it never leaves the machine. Anything else sensitive would be stored in 1Password and referenced by pointer (`op://vault/item/field`), which is useless without access to the vault.

**The Pi has its own GitHub key instead of mine.** Claude Code sometimes works on the Pi while I am not connected, so forwarding my SSH key from the laptop is not enough. Each machine generates its own key, which I add to my GitHub account. My personal key never leaves 1Password on the laptop, and a lost or retired Pi is cut off by deleting one key.

**An account-wide key is a deliberate tradeoff.** The alternative was a fine-grained token limited to chosen repositories. It is narrower, but it expires, needs a repository list kept up to date, and brings a secrets manager onto the Pi. I chose the simpler key and limited the risk in other ways:

- A rules file tells Claude which repositories it may touch, to branch for every change, and never to push to `main` without a specific OK.
- Claude Code's own permission settings block `sudo`, force-pushes, and reading the key through its file tools.
- pnpm replaces npm, because it does not run dependencies' install scripts unless approved. In projects that use npm, `.bash_profile` sets `npm_config_ignore_scripts` so npm skips them too. A malicious package is the most realistic way a key on a dev box gets stolen.
- Nothing on the Pi is reachable from the internet.

**The user is in the `docker` group, which is root in all but name.** Anyone who can talk to the Docker daemon can mount the whole filesystem as root, so this is a way around both the sudo password and Claude Code's `sudo` block. I accepted that because the VS Code container extensions and Claude Code are of little use if they cannot reach the daemon, and because the Pi is disposable: the one thing on it worth stealing, the GitHub key, is already readable without root. Also worth knowing: ports published by a container bypass ufw, so a published port is open to the whole local network, not only the subnets allowed to SSH in. Bind to `127.0.0.1` when that matters.

**Commits from the Pi are unsigned.** Signing through a forwarded key would fail whenever I am not connected. Leaving Pi commits unsigned keeps the "Verified" badge meaning that I made the commit myself.

**chezmoi over symlinks.** It supports per-machine templates and can read values from 1Password when applying, which leaves room to manage the laptop from the same repo later. The skills from `hayden-skills` are the exception: they are links into its clone, because agents edit and push them.

## arm64 and Raspberry Pi notes

- Vendor apt repositories are pinned with `arch=arm64` so apt does not look for package lists that do not exist.
- mise downloads the official prebuilt arm64 Node, so nothing is compiled on the Pi.
- The Pi 5 boots from whichever device its EEPROM boot order prefers. The preflight step confirms root is actually on the NVMe.
- Ubuntu's Pi image ships with passwordless `sudo` for the first user. Convenient for a bootstrap script, and worth knowing about when deciding what an unattended agent may run.
- `.gitattributes` forces LF line endings. Editing this repo on Windows would otherwise turn `bootstrap.sh` into CRLF, which fails on Linux with a confusing `bad interpreter` error.
