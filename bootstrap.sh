#!/usr/bin/env bash
# bootstrap.sh: idempotent setup for the Pi dev box. Safe to re-run.
set -euo pipefail

log()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mwarn:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; exit 1; }
has()  { command -v "$1" >/dev/null 2>&1; }

# chezmoi expands this to https://github.com/<user>/<repo>.git
DOTFILES_REPO="${DOTFILES_REPO:-ztlhayden/pi-dev-box}"

# Read-only checks. Changes nothing; stops early if this isn't the machine we expect.
preflight() {
  log "Preflight checks"

  [[ $EUID -ne 0 ]] || die "run as your normal user, not root (sudo is used where needed)"

  local arch
  arch="$(dpkg --print-architecture)"
  [[ $arch == arm64 ]] || die "expected arm64, found $arch"

  # shellcheck disable=SC1091
  . /etc/os-release
  [[ $ID == ubuntu && $VERSION_ID == 26.04 ]] \
    || warn "written for Ubuntu 26.04, found $PRETTY_NAME"

  local root_dev
  root_dev="$(findmnt -no SOURCE /)"
  case $root_dev in
    /dev/nvme*)   log "root is on NVMe ($root_dev)" ;;
    /dev/mmcblk*) warn "root is on the SD card ($root_dev), not the NVMe" ;;
    *)            warn "root is on $root_dev" ;;
  esac
}

# build-essential is needed on arm64: npm packages without a prebuilt binary compile on install.
APT_PACKAGES=(git curl ca-certificates build-essential tmux unzip jq htop)

# Libraries Playwright lists for Chromium on Ubuntu 26.04, plus Latin and emoji fonts.
# Add other font packs (CJK, Thai) when a project needs them.
# home/dot_config/fontconfig/fonts.conf maps sans-serif, serif and monospace onto these.
BROWSER_PACKAGES=(
  libasound2t64 libatk-bridge2.0-0t64 libatk1.0-0t64 libatspi2.0-0t64 libcairo2 libcups2t64
  libdbus-1-3 libdrm2 libgbm1 libglib2.0-0t64 libnspr4 libnss3 libpango-1.0-0 libx11-6 libxcb1
  libxcomposite1 libxdamage1 libxext6 libxfixes3 libxkbcommon0 libxrandr2
  fonts-liberation fonts-noto-color-emoji
)

base_packages() {
  local missing=() pkg
  for pkg in "${APT_PACKAGES[@]}" "${BROWSER_PACKAGES[@]}"; do
    dpkg -s "$pkg" >/dev/null 2>&1 || missing+=("$pkg")
  done

  if ((${#missing[@]} == 0)); then
    log "Base packages already installed"
    return
  fi

  log "Installing: ${missing[*]}"
  sudo apt-get update
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${missing[@]}"
}

# gh from GitHub's own apt repo; Ubuntu's copy is frozen at the release version.
github_cli() {
  if has gh; then
    log "gh already installed"
    return
  fi

  log "Installing GitHub CLI"
  local keyring=/etc/apt/keyrings/githubcli-archive-keyring.gpg tmp
  tmp="$(mktemp)"
  curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg -o "$tmp"
  sudo install -D -m 644 "$tmp" "$keyring"
  rm -f "$tmp"

  echo "deb [arch=arm64 signed-by=$keyring] https://cli.github.com/packages stable main" \
    | sudo tee /etc/apt/sources.list.d/github-cli.list >/dev/null

  sudo apt-get update
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y gh
}

# 1Password has no Ubuntu package, so their apt repo is the only apt route.
onepassword_cli() {
  if has op; then
    log "op already installed"
    return
  fi

  log "Installing 1Password CLI"
  has gpg || sudo DEBIAN_FRONTEND=noninteractive apt-get install -y gpg

  local keyring=/usr/share/keyrings/1password-archive-keyring.gpg
  local debsig_id=AC2D62742012EA22 tmp
  tmp="$(mktemp)"
  curl -fsSL https://downloads.1password.com/linux/keys/1password.asc -o "$tmp"
  sudo gpg --dearmor --yes --output "$keyring" "$tmp"

  echo "deb [arch=arm64 signed-by=$keyring] https://downloads.1password.com/linux/debian/arm64 stable main" \
    | sudo tee /etc/apt/sources.list.d/1password.list >/dev/null

  # Package-signature policy from 1Password's install docs; only enforced if debsig-verify is installed.
  sudo mkdir -p "/etc/debsig/policies/$debsig_id" "/usr/share/debsig/keyrings/$debsig_id"
  curl -fsSL https://downloads.1password.com/linux/debian/debsig/1password.pol \
    | sudo tee "/etc/debsig/policies/$debsig_id/1password.pol" >/dev/null
  sudo gpg --dearmor --yes --output "/usr/share/debsig/keyrings/$debsig_id/debsig.gpg" "$tmp"
  rm -f "$tmp"

  sudo apt-get update
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y 1password-cli
}

mise_tool() {
  if has mise; then
    log "mise already installed"
    return
  fi

  log "Installing mise"
  local keyring=/etc/apt/keyrings/mise-archive-keyring.asc
  curl -fsSL https://mise.jdx.dev/gpg-key.pub | sudo tee "$keyring" >/dev/null

  echo "deb [arch=arm64 signed-by=$keyring] https://mise.jdx.dev/deb stable main" \
    | sudo tee /etc/apt/sources.list.d/mise.list >/dev/null

  sudo apt-get update
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y mise
}

# Config files come from the dotfiles repo; mise then installs the tools that config lists
# (prebuilt arm64 Node, so nothing compiles on the Pi).
dotfiles() {
  # mise exec runs chezmoi before the global mise config exists on a fresh machine.
  if [[ -d ${XDG_DATA_HOME:-$HOME/.local/share}/chezmoi/.git ]]; then
    log "Updating dotfiles"
    mise exec chezmoi@latest -- chezmoi update
  else
    log "Applying dotfiles from $DOTFILES_REPO"
    mise exec chezmoi@latest -- chezmoi init --apply "$DOTFILES_REPO"
  fi

  log "Installing tools from mise config"
  mise install
}

# Each machine gets its own GitHub key, so one can be revoked without affecting the others.
# No passphrase: unattended sessions need to push.
ssh_key() {
  local key="$HOME/.ssh/id_ed25519"
  if [[ -f $key ]]; then
    log "SSH key already exists"
    return
  fi

  log "Generating SSH key"
  mkdir -p -m 700 "$HOME/.ssh"
  ssh-keygen -q -t ed25519 -C "$(hostname)" -f "$key" -N ""

  warn "add this public key at https://github.com/settings/keys, then remove the old machine's key:"
  cat "$key.pub"
}

# The private notes repo that Claude Code's global rules point at. Cloned over SSH, so it waits
# until this machine's key is on GitHub. An existing clone is left alone: it may hold unpushed work.
NOTES_REPO="${NOTES_REPO:-git@github.com:ztlhayden/ai-notes.git}"
NOTES_DIR="$HOME/code/ai-notes"

notes_repo() {
  if [[ -d $NOTES_DIR/.git ]]; then
    log "Notes repo already cloned"
  elif [[ -e $NOTES_DIR ]]; then
    warn "$NOTES_DIR exists but is not a git clone; skipping the notes repo"
    return
  else
    log "Cloning notes into $NOTES_DIR"
    if ! GIT_SSH_COMMAND='ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new' \
      git clone -q "$NOTES_REPO" "$NOTES_DIR"; then
      warn "could not clone $NOTES_REPO; add this machine's key to GitHub, then re-run"
      return
    fi
  fi

  # The repo's old ticket-checking hook is gone; drop a clone's setting that pointed at it.
  if [[ $(git -C "$NOTES_DIR" config --get core.hooksPath) == ?(*/).githooks ]]; then
    git -C "$NOTES_DIR" config --unset core.hooksPath
  fi
}

# The public skills repo: ticket-run skills and the notes conventions. Linked into
# ~/.claude/skills from a clone rather than copied, so a retro's brief changes land in the clone
# and get pushed. Cloned over SSH for that push. An existing clone is left alone.
SKILLS_REPO="${SKILLS_REPO:-git@github.com:ztlhayden/hayden-skills.git}"
SKILLS_DIR="$HOME/code/ztlhayden/hayden-skills"

# Skills chezmoi used to install from this repo, each a lone SKILL.md, by the sha256 of every
# version it shipped. chezmoi leaves a removed file in place, so a folder holding exactly one of
# these is that old copy, and is replaced by the link. Any other folder is left alone.
RETIRED_SKILLS=(
  "run-sheet ac3f91c90e0503e17436b20fe4a8322fe671f1259fed924fd9cec71c3fbefc5d"
  "ticket-run 0d74e2b5d83b6b3e24aa594efc98dcd191b7e768b6f1110663d504a7b6b7c632"
  "run-retro 6122528d29fa472299af60ce372566cbe78887127cb89084b4a02c908f7728df"
)

# True when $1 (a folder in ~/.claude/skills named $2) is a retired chezmoi copy.
retired_copy() {
  local dir=$1 name=$2 entry sum
  [[ ! -L $dir/SKILL.md && -f $dir/SKILL.md ]] || return 1
  [[ "$(find "$dir" -mindepth 1 -maxdepth 1 | wc -l)" -eq 1 ]] || return 1
  sum=$(sha256sum "$dir/SKILL.md" | cut -d' ' -f1)
  for entry in "${RETIRED_SKILLS[@]}"; do
    [[ $entry == "$name $sum" ]] && return 0
  done
  return 1
}

skills_repo() {
  if [[ -d $SKILLS_DIR/.git ]]; then
    log "Skills repo already cloned"
  elif [[ -e $SKILLS_DIR ]]; then
    warn "$SKILLS_DIR exists but is not a git clone; skipping the skills repo"
    return
  else
    log "Cloning skills into $SKILLS_DIR"
    mkdir -p "$(dirname "$SKILLS_DIR")"
    if ! GIT_SSH_COMMAND='ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new' \
      git clone -q "$SKILLS_REPO" "$SKILLS_DIR"; then
      warn "could not clone $SKILLS_REPO; add this machine's key to GitHub, then re-run"
      return
    fi
  fi

  local skill name link
  mkdir -p "$HOME/.claude/skills"
  for skill in "$SKILLS_DIR"/skills/*/; do
    skill=${skill%/}
    name=$(basename "$skill")
    link="$HOME/.claude/skills/$name"
    if [[ ! -L $link && -d $link ]] && retired_copy "$link" "$name"; then
      log "Replacing the old chezmoi copy of $name with a link"
      rm -- "$link/SKILL.md"
      rmdir -- "$link"
    fi
    if [[ -L $link || ! -e $link ]]; then
      ln -sfn "$skill" "$link"
    elif [[ "$(readlink -f "$link")" != "$skill" ]]; then
      warn "$link is a folder, not a link to $skill; remove it, then re-run"
    fi
  done
  log "Skills linked from $SKILLS_DIR"

  # The issue helper as a command, for surveys by hand: `issues survey`, `issues chain 20`.
  local helper="$SKILLS_DIR/skills/project-notes/scripts/issues.py" bin="$HOME/.local/bin/issues"
  if [[ -f $helper ]]; then
    mkdir -p "$HOME/.local/bin"
    if [[ -L $bin || ! -e $bin ]]; then
      ln -sfn "$helper" "$bin"
      log "Linked the issue helper as $bin"
    else
      warn "$bin exists and is not a link; leaving it"
    fi
  fi
}

# A nightly record of Claude Code usage in the notes repo's usage/ folder, written by
# ~/.local/bin/claude-usage (from the dotfiles) in its own clone of the notes repo. Cron, which
# runs whether or not anyone is logged in, with or without linger (user_linger, below).
USAGE_CRON='17 3 * * * PATH=/usr/local/bin:/usr/bin:/bin $HOME/.local/bin/claude-usage update >>$HOME/.local/state/claude-usage/log 2>&1 # claude-usage'

usage_record() {
  if ! has crontab; then
    warn "crontab not found; skipping the nightly usage record"
    return
  fi
  if [[ ! -x $HOME/.local/bin/claude-usage ]]; then
    warn "claude-usage is not installed; apply the dotfiles, then re-run"
    return
  fi
  mkdir -p "$HOME/.local/state/claude-usage"

  local current
  current=$(crontab -l 2>/dev/null || true)
  if grep -qxF "$USAGE_CRON" <<<"$current"; then
    log "Nightly usage record already scheduled"
    return
  fi
  # Replace any older claude-usage line; keep every other entry as it is.
  {
    [[ -n $current ]] && grep -vF '# claude-usage' <<<"$current" || true
    printf '%s\n' "$USAGE_CRON"
  } | crontab -
  log "Scheduled the nightly usage record at 03:17"
}

# npm here skips install scripts, so husky's `prepare` never sets a clone's hooks path, and a clone
# moved since husky last ran keeps the old absolute path, which git skips without a word. Point each
# clone with a husky folder at its own, absolutely, so its worktrees share it.
repo_hooks() {
  local repo
  for repo in "$HOME"/code/*/*; do
    [[ -d $repo/.husky && -d $repo/.git ]] || continue
    if [[ ! -d $repo/.husky/_ ]]; then
      if [[ -x $repo/node_modules/.bin/husky ]]; then
        (cd "$repo" && ./node_modules/.bin/husky >/dev/null)
      else
        warn "$repo: install its packages, then re-run to set up its git hooks"
        continue
      fi
    fi
    git -C "$repo" config core.hooksPath "$repo/.husky/_"
    log "Git hooks on for $repo"
  done
}

# Native installer: a self-updating arm64 binary in ~/.local/bin, independent of the Node version.
claude_code() {
  if has claude || [[ -x $HOME/.local/bin/claude ]]; then
    log "Claude Code already installed"
    return
  fi

  log "Installing Claude Code"
  curl -fsSL https://claude.ai/install.sh | bash
  warn "run 'claude' once to log in"
}

# Headless Chromium for agents, driven through @playwright/cli. Changing the pin is deliberate:
# regenerate home/dot_claude/skills/playwright-cli from the new version at the same time.
PLAYWRIGHT_CLI_VERSION=0.1.22

playwright_cli() {
  # Matches PNPM_HOME in home/dot_bash_profile, which this run has not loaded yet.
  local pnpm_home="$HOME/.local/share/pnpm"
  local bin="$pnpm_home/bin/playwright-cli"
  if [[ -x $bin && "$(mise exec -- "$bin" --version 2>/dev/null)" == "$PLAYWRIGHT_CLI_VERSION" ]]; then
    log "playwright-cli $PLAYWRIGHT_CLI_VERSION already installed"
  else
    log "Installing @playwright/cli $PLAYWRIGHT_CLI_VERSION"
    PNPM_HOME="$pnpm_home" PATH="$pnpm_home/bin:$PATH" \
      mise exec -- pnpm add -g "@playwright/cli@$PLAYWRIGHT_CLI_VERSION"
  fi

  # The CLI's own Playwright names the Chromium build it was made with.
  local chromium_dir
  chromium_dir="$(mise exec -- "$bin" install-browser chromium --no-shell --dry-run \
    | awk '/Install location/ {print $3; exit}')"
  if [[ -n $chromium_dir && -d $chromium_dir ]]; then
    log "Chromium for playwright-cli already installed"
    return
  fi

  log "Installing Chromium for playwright-cli"
  mise exec -- "$bin" install-browser chromium --no-shell
}

# Ubuntu only lets AppArmor-listed programs create the user namespaces Chromium's sandbox needs.
# Its own profiles cover Chrome and Chromium in /opt and /usr; this one covers Playwright's copies.
APPARMOR_PROFILE=/etc/apparmor.d/playwright-chromium

chromium_sandbox() {
  local tmp
  tmp="$(mktemp)"
  printf '%s\n' \
    'abi <abi/5.0>,' \
    'include <tunables/global>' \
    '' \
    'profile playwright-chromium @{HOME}/.cache/ms-playwright/chromium{,_headless_shell}-*/chrome-*/{chrome,chrome-headless-shell} flags=(unconfined) {' \
    '  userns,' \
    '' \
    '  include if exists <local/playwright-chromium>' \
    '}' >"$tmp"

  if cmp -s "$tmp" "$APPARMOR_PROFILE"; then
    log "Chromium sandbox profile already in place"
    rm -f "$tmp"
    return
  fi

  log "Allowing Playwright's Chromium to use its sandbox"
  sudo install -m 644 -o root -g root "$tmp" "$APPARMOR_PROFILE"
  rm -f "$tmp"
  sudo apparmor_parser -r "$APPARMOR_PROFILE"
}

# Docker Engine from Docker's own apt repo, which also carries the compose and buildx plugins.
docker_engine() {
  if has docker; then
    log "Docker already installed"
    return
  fi

  log "Installing Docker Engine"
  local keyring=/etc/apt/keyrings/docker.asc tmp
  tmp="$(mktemp)"
  curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o "$tmp"
  sudo install -D -m 644 "$tmp" "$keyring"
  rm -f "$tmp"

  # shellcheck disable=SC1091
  . /etc/os-release
  printf '%s\n' \
    'Types: deb' \
    'URIs: https://download.docker.com/linux/ubuntu' \
    "Suites: ${UBUNTU_CODENAME:-$VERSION_CODENAME}" \
    'Components: stable' \
    'Architectures: arm64' \
    "Signed-By: $keyring" \
    | sudo tee /etc/apt/sources.list.d/docker.sources >/dev/null

  sudo apt-get update
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y \
    docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
}

# Lets the user, the VS Code extensions and Claude Code reach the daemon without sudo.
# Membership is root in all but name; the README covers why that is accepted here.
docker_group() {
  if id -nG "$USER" | grep -qw docker; then
    log "$USER already in the docker group"
    return
  fi

  log "Adding $USER to the docker group"
  sudo usermod -aG docker "$USER"
  warn "log out and back in (and restart the VS Code server) for the docker group to apply"
}

# Extensions run on the Pi, inside the server that Remote-SSH installs on first connect, so
# they can only be installed once a laptop has connected. The list comes from the dotfiles.
EXTENSIONS_FILE="$HOME/.config/pi-dev-box/vscode-extensions.txt"

vscode_extensions() {
  if [[ ! -s $EXTENSIONS_FILE ]]; then
    warn "no $EXTENSIONS_FILE; skipping VS Code extensions"
    return
  fi

  # One server per VS Code release the laptop has connected with; use the newest.
  local server="" candidate
  for candidate in "$HOME"/.vscode-server/cli/servers/*/server/bin/code-server; do
    [[ -x $candidate ]] || continue
    [[ -z $server || $candidate -nt $server ]] && server=$candidate
  done

  if [[ -z $server ]]; then
    warn "no VS Code server yet; connect once with Remote-SSH, then re-run to install extensions"
    return
  fi

  local installed missing=() ext
  installed="$("$server" --list-extensions)"
  while read -r ext; do
    [[ -z $ext || $ext == \#* ]] && continue
    grep -qixF "$ext" <<<"$installed" || missing+=("$ext")
  done <"$EXTENSIONS_FILE"

  if ((${#missing[@]} == 0)); then
    log "VS Code extensions already installed"
    return
  fi

  log "Installing VS Code extensions: ${missing[*]}"
  for ext in "${missing[@]}"; do
    "$server" --install-extension "$ext" >/dev/null || warn "could not install $ext"
  done
}

# Caddy for phone dev servers, built with the Cloudflare DNS plugin it needs for the wildcard
# certificate. Built with xcaddy in Caddy's own builder image, so Go stays off the host, rather
# than fetched from Caddy's download service, which serves unsigned builds. Upgrade by bumping
# both pins. CADDY_BIN moves the binary, for trying a build without touching the installed one.
CADDY_VERSION=2.11.9
CADDY_CLOUDFLARE_VERSION=v0.2.4
CADDY_BIN="${CADDY_BIN:-$HOME/.local/bin/caddy}"

caddy_build() {
  if [[ -x $CADDY_BIN ]] \
    && [[ "$("$CADDY_BIN" version 2>/dev/null)" == "v$CADDY_VERSION "* ]] \
    && "$CADDY_BIN" list-modules 2>/dev/null | grep -qx dns.providers.cloudflare; then
    log "Caddy $CADDY_VERSION with the Cloudflare plugin already installed"
    return
  fi

  if ! docker info >/dev/null 2>&1; then
    warn "Docker isn't answering; skipping the Caddy build (log in again for the docker group, then re-run)"
    return
  fi

  log "Building Caddy $CADDY_VERSION with caddy-dns/cloudflare $CADDY_CLOUDFLARE_VERSION"
  local tmp
  tmp="$(mktemp -d)"
  # The binary comes back on stdout, so file ownership is the same under rootful and rootless Docker.
  if ! docker run --rm "caddy:$CADDY_VERSION-builder" sh -c \
    "xcaddy build v$CADDY_VERSION --with github.com/caddy-dns/cloudflare@$CADDY_CLOUDFLARE_VERSION \
      --output /tmp/caddy >&2 && cat /tmp/caddy" >"$tmp/caddy"; then
    rm -rf "$tmp"
    warn "the Caddy build failed; skipping it"
    return
  fi

  chmod 755 "$tmp/caddy"
  if ! "$tmp/caddy" list-modules | grep -qx dns.providers.cloudflare; then
    rm -rf "$tmp"
    warn "the built Caddy has no Cloudflare plugin; skipping it"
    return
  fi
  mkdir -p "$(dirname "$CADDY_BIN")"
  mv -f "$tmp/caddy" "$CADDY_BIN"
  rm -rf "$tmp"
}

# Root-only parts of the dev proxy. Caddy runs as this user, so 443 has to be an unprivileged
# port; nothing else listens below 1024 here but sshd, which binds as root regardless.
UNPRIVILEGED_PORT_CONF=/etc/sysctl.d/60-unprivileged-https.conf

unprivileged_https() {
  local line='net.ipv4.ip_unprivileged_port_start=443'
  if [[ "$(cat "$UNPRIVILEGED_PORT_CONF" 2>/dev/null)" == "$line" ]] \
    && [[ "$(sysctl -n net.ipv4.ip_unprivileged_port_start)" == 443 ]]; then
    log "Port 443 already open to unprivileged processes"
    return
  fi

  log "Letting unprivileged processes listen on 443"
  echo "$line" | sudo tee "$UNPRIVILEGED_PORT_CONF" >/dev/null
  sudo sysctl -q -p "$UNPRIVILEGED_PORT_CONF"
}

# Keeps this user's systemd services (the dev proxy) running while nobody is logged in.
user_linger() {
  if [[ "$(loginctl show-user "$USER" -p Linger --value 2>/dev/null)" == yes ]]; then
    log "Linger already on for $USER"
    return
  fi

  log "Turning on linger for $USER"
  sudo loginctl enable-linger "$USER"
}

# The dev proxy's service, from the dotfiles. It reads these local files when it starts, so the
# domain, the devices and the token stay out of the public repo.
DEV_CONFIG_DIR="$HOME/.config/pi-dev-box"

dev_proxy() {
  local file
  for file in dev-domain dev-allowed-clients cloudflare-dns-token; do
    if [[ ! -s $DEV_CONFIG_DIR/$file ]]; then
      warn "no $DEV_CONFIG_DIR/$file; skipping the dev proxy (see the README, then re-run)"
      return
    fi
  done
  if [[ ! -x $CADDY_BIN || ! -f $HOME/.config/systemd/user/caddy.service ]]; then
    warn "Caddy or its service is missing; skipping the dev proxy (apply the dotfiles, then re-run)"
    return
  fi

  chmod 600 "$DEV_CONFIG_DIR/cloudflare-dns-token"
  systemctl --user daemon-reload
  if systemctl --user is-enabled --quiet caddy && systemctl --user is-active --quiet caddy; then
    log "Dev proxy already running (restart it after changing a local file or Caddy)"
    return
  fi

  log "Starting the dev proxy"
  if ! systemctl --user enable --now caddy; then
    warn "the dev proxy didn't start; see journalctl --user -u caddy"
  fi
}

# The repo's own pre-push hook refuses pushes that carry the local files' values.
PI_DEV_BOX_CLONE="$HOME/code/ztlhayden/pi-dev-box"

repo_leak_guard() {
  if [[ ! -d $PI_DEV_BOX_CLONE/.git ]]; then
    warn "no clone at $PI_DEV_BOX_CLONE; skipping its pre-push hook"
    return
  fi
  if [[ "$(git -C "$PI_DEV_BOX_CLONE" config --get core.hooksPath)" == .githooks ]]; then
    log "pi-dev-box's pre-push hook already on"
    return
  fi
  git -C "$PI_DEV_BOX_CLONE" config core.hooksPath .githooks
  log "pi-dev-box's pre-push hook on"
}

# SSH is allowed only from the subnets in this file (one CIDR per line). The file stays on
# the machine, which keeps network details out of the public repo.
SUBNETS_FILE="$HOME/.config/pi-dev-box/ssh-allowed-subnets"

firewall() {
  if [[ ! -s $SUBNETS_FILE ]]; then
    warn "no $SUBNETS_FILE; skipping firewall (add one CIDR per line, then re-run)"
    return
  fi

  has ufw || sudo DEBIAN_FRONTEND=noninteractive apt-get install -y ufw

  log "Configuring firewall"
  sudo ufw default deny incoming >/dev/null
  sudo ufw default allow outgoing >/dev/null

  local subnet
  while read -r subnet; do
    [[ -z $subnet || $subnet == \#* ]] && continue
    sudo ufw allow from "$subnet" to any port 22 proto tcp >/dev/null
    # The dev proxy. Caddy itself admits only the devices in dev-allowed-clients. UDP too, for
    # HTTP/3: Caddy offers it, and Safari, once offered, keeps trying it and hangs if it's dropped.
    sudo ufw allow from "$subnet" to any port 443 proto tcp >/dev/null
    sudo ufw allow from "$subnet" to any port 443 proto udp >/dev/null
  done <"$SUBNETS_FILE"

  # Rules go in before the firewall is switched on, so the current SSH session is never cut off.
  sudo ufw --force enable >/dev/null
}

# Key-only SSH. The 10- prefix matters: sshd keeps the first value it reads, and Ubuntu's
# 50-cloud-init.conf can set PasswordAuthentication yes.
harden_ssh() {
  local conf=/etc/ssh/sshd_config.d/10-hardening.conf
  if [[ -f $conf ]]; then
    log "SSH already hardened"
    return
  fi

  if [[ ! -s $HOME/.ssh/authorized_keys ]]; then
    warn "no authorized SSH key for $USER; skipping SSH hardening to avoid a lockout"
    return
  fi

  log "Disabling SSH password and root login"
  printf '%s\n' \
    'PasswordAuthentication no' \
    'KbdInteractiveAuthentication no' \
    'PermitRootLogin no' \
    | sudo tee "$conf" >/dev/null

  if ! sudo sshd -t; then
    sudo rm -f "$conf"
    die "sshd rejected the new config; removed it"
  fi
  sudo systemctl reload ssh
}

# Ubuntu's Pi image gives the first user passwordless sudo. Override it, but only once the
# user has a password; otherwise sudo would be locked out for good.
require_sudo_password() {
  local rule=/etc/sudoers.d/99-require-password
  if sudo test -f "$rule"; then
    log "sudo already requires a password"
    return
  fi

  if [[ "$(sudo passwd -S "$USER" | awk '{print $2}')" != P ]]; then
    warn "no password set for $USER; run 'sudo passwd $USER', then re-run this script"
    return
  fi

  log "Requiring a password for sudo"
  local tmp
  tmp="$(mktemp)"
  echo "$USER ALL=(ALL:ALL) ALL" >"$tmp"
  sudo visudo -cf "$tmp" >/dev/null
  sudo install -m 440 -o root -g root "$tmp" "$rule"
  rm -f "$tmp"
}

# The login message and apt both advertise Ubuntu Pro's ESM Apps. Almost nothing here comes from
# Universe, which is all ESM Apps covers, so the box stays unattached and the ads stay off.
# update-notifier's own switch is this flag file; it drops only the ESM lines, not the update count.
ESM_MOTD_FLAG=/var/lib/update-notifier/hide-esm-in-motd

hide_esm_ads() {
  if [[ -e $ESM_MOTD_FLAG ]] && { ! has pro || pro config show 2>/dev/null | grep -Eq '^apt_news +False'; }; then
    log "Ubuntu Pro ads already hidden"
    return
  fi

  log "Hiding Ubuntu Pro ads at login and in apt"
  sudo touch "$ESM_MOTD_FLAG"
  has pro && sudo pro config set apt_news=false >/dev/null
  # Rewrite the cached login message now rather than at the next apt update.
  sudo /usr/lib/update-notifier/update-motd-updates-available --force
}

main() {
  preflight
  base_packages
  github_cli
  onepassword_cli
  mise_tool
  dotfiles
  ssh_key
  notes_repo
  skills_repo
  usage_record
  repo_hooks
  claude_code
  playwright_cli
  chromium_sandbox
  docker_engine
  docker_group
  vscode_extensions
  caddy_build
  unprivileged_https
  user_linger
  firewall
  dev_proxy
  repo_leak_guard
  harden_ssh
  hide_esm_ads
  require_sudo_password
  log "Done"
}

# Sourced (by a check that calls one step), it only defines the steps.
[[ ${BASH_SOURCE[0]} != "$0" ]] || main "$@"
