#!/usr/bin/env bash
# =============================================================================
# Full deployment script: jalishmahmud.com on a fresh Ubuntu EC2 instance
#
# Usage (run as the normal "ubuntu" user, NOT root, from a saved file):
#     bash deploy-website.sh
#
# Safe to re-run: every step checks whether it is already done.
# =============================================================================
set -eo pipefail

# ----------------------------- CONFIG ----------------------------------------
REPO_SSH="git@github.com:jalishmahmud/jalish-mahmud-website.git"
APP_NAME="jalish-mahmud-website"
APP_DIR="$HOME/apps/$APP_NAME"
NODE_VERSION="24"
APP_PORT="3000"
DOMAIN="jalishmahmud.com"
WWW_DOMAIN="www.jalishmahmud.com"
CERTBOT_EMAIL="jalish93@gmail.com"
# -----------------------------------------------------------------------------

GREEN='\033[0;32m'; YELLOW='\033[1;33m'; RED='\033[0;31m'; BLUE='\033[0;34m'; NC='\033[0m'
step() { echo -e "\n${BLUE}==> $*${NC}"; }
ok()   { echo -e "${GREEN}✔ $*${NC}"; }
warn() { echo -e "${YELLOW}! $*${NC}"; }
die()  { echo -e "${RED}✘ $*${NC}"; exit 1; }

# Show where it failed. Re-running is safe.
trap 'echo -e "\n${RED}✘ Failed at line $LINENO: $BASH_COMMAND${NC}\nFix the problem, then just re-run this script (finished steps are skipped)."' ERR

confirm() {
  # confirm "question" -> returns 0 on yes, 1 on no
  local ans
  while true; do
    read -r -p "$(echo -e "${YELLOW}$1 [y/n]: ${NC}")" ans || die "No terminal input available. Run the script from a file: bash deploy-website.sh"
    case "$ans" in
      [Yy]*) return 0 ;;
      [Nn]*) return 1 ;;
      *) echo "Please answer y or n." ;;
    esac
  done
}

pause_until_done() {
  until confirm "$1"; do
    warn "Take your time. I'll wait."
  done
}

apt_get() {
  sudo env DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a \
    apt-get -y -o Dpkg::Options::=--force-confold -o Dpkg::Options::=--force-confdef "$@"
}

if [ "$(id -u)" -eq 0 ]; then
  die "Do not run as root. Run as the 'ubuntu' user (the script uses sudo when needed)."
fi
USER_NAME="$(id -un)"

# ----------------------------- 1. SYSTEM -------------------------------------
step "1/10  Updating system & installing base packages"
apt_get update
apt_get upgrade
apt_get install git build-essential curl dnsutils vim ca-certificates

# Small instances (<2 GB RAM) often run out of memory during "npm run build".
MEM_MB=$(awk '/MemTotal/ {print int($2/1024)}' /proc/meminfo)
if [ "$MEM_MB" -lt 2000 ] && [ -z "$(swapon --show --noheadings)" ]; then
  warn "Only ${MEM_MB} MB RAM and no swap. Creating a 2 GB swap file so the build doesn't crash."
  sudo fallocate -l 2G /swapfile
  sudo chmod 600 /swapfile
  sudo mkswap /swapfile >/dev/null
  sudo swapon /swapfile
  grep -q '^/swapfile' /etc/fstab || echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab >/dev/null
fi
ok "System packages ready"

# ----------------------------- 2. NODE ---------------------------------------
step "2/10  Installing Node.js $NODE_VERSION via nvm"
export NVM_DIR="$HOME/.nvm"
if [ ! -s "$NVM_DIR/nvm.sh" ]; then
  curl -fsSL https://raw.githubusercontent.com/nvm-sh/nvm/v0.40.3/install.sh | bash
fi
# nvm is not "set -e" friendly, so run it with errexit off and check the result.
set +e
# shellcheck disable=SC1091
. "$NVM_DIR/nvm.sh"
nvm install "$NODE_VERSION" && nvm use "$NODE_VERSION" && nvm alias default "$NODE_VERSION"
NVM_RC=$?
set -e
[ "$NVM_RC" -eq 0 ] || die "Node installation via nvm failed."
command -v node >/dev/null || die "node not found after nvm install."
ok "node $(node -v) / npm $(npm -v)"

# ----------------------------- 3. GITHUB SSH ---------------------------------
step "3/10  Setting up GitHub SSH access"
mkdir -p "$HOME/.ssh"
chmod 700 "$HOME/.ssh"
if [ ! -f "$HOME/.ssh/id_ed25519" ]; then
  ssh-keygen -t ed25519 -C "ec2-deployment" -f "$HOME/.ssh/id_ed25519" -N ""
fi
touch "$HOME/.ssh/known_hosts"
ssh-keyscan -t ed25519 github.com 2>/dev/null >> "$HOME/.ssh/known_hosts" || true
sort -u "$HOME/.ssh/known_hosts" -o "$HOME/.ssh/known_hosts"

GITHUB_ERR=""
github_ok() {
  # `ssh -T` always exits 1 on GitHub (no shell access), so check the output text.
  local out
  out=$(ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new -T git@github.com 2>&1 || true)
  case "$out" in
    *"successfully authenticated"*) return 0 ;;
    *) GITHUB_ERR="$out"; return 1 ;;
  esac
}

if ! github_ok; then
  echo
  echo "Add this PUBLIC KEY to GitHub:"
  echo "  • one repo only: repo → Settings → Deploy keys → Add deploy key"
  echo "  • or all repos : your account → Settings → SSH and GPG keys → New SSH key"
  echo "------------------------------------------------------------------"
  cat "$HOME/.ssh/id_ed25519.pub"
  echo "------------------------------------------------------------------"
  while true; do
    pause_until_done "Have you added the key to GitHub?"
    if github_ok; then break; fi
    warn "GitHub still rejected the key."
    echo "GitHub said: $GITHUB_ERR"
  done
fi
ok "GitHub SSH works"

# ----------------------------- 4. CLONE --------------------------------------
step "4/10  Cloning repository"
mkdir -p "$HOME/apps"
if [ -d "$APP_DIR/.git" ]; then
  warn "Repo already exists, pulling latest instead"
  git -C "$APP_DIR" pull --ff-only
else
  git clone "$REPO_SSH" "$APP_DIR"
fi
cd "$APP_DIR"
ok "Code is in $APP_DIR"

# ----------------------------- 5. .ENV ---------------------------------------
step "5/10  Environment file (.env)"

get_env_file() {
  echo
  echo "Your .env is not in git, so it must be provided. Options:"
  echo "  1) Pull it from the OLD server (automatic scp)"
  echo "  2) I will push it from my laptop myself"
  echo "  3) Paste it now"
  echo "  4) Create it manually in vim"
  local envchoice
  read -r -p "Choose 1-4: " envchoice || die "No terminal input available."
  case "$envchoice" in
    1)
      local OLD_HOST OLD_USER OLD_ENV_PATH
      read -r -p "Old server IP or hostname: " OLD_HOST
      [ -n "$OLD_HOST" ] || { warn "No host given."; return 0; }
      read -r -p "Old server user [ubuntu]: " OLD_USER
      OLD_USER=${OLD_USER:-ubuntu}
      # Relative paths resolve from the remote user's home directory (no "~" needed).
      read -r -p "Path to .env on old server [apps/$APP_NAME/.env]: " OLD_ENV_PATH
      OLD_ENV_PATH=${OLD_ENV_PATH:-"apps/$APP_NAME/.env"}

      echo
      echo "The new server needs permission to read from the old one."
      echo "On the OLD server, run this command (adds this server's key):"
      echo "------------------------------------------------------------------"
      echo "mkdir -p ~/.ssh && printf '\\n%s\\n' '$(cat "$HOME/.ssh/id_ed25519.pub")' >> ~/.ssh/authorized_keys && chmod 700 ~/.ssh && chmod 600 ~/.ssh/authorized_keys"
      echo "------------------------------------------------------------------"
      echo "(The old server's Security Group must allow SSH port 22 from this server's IP.)"
      pause_until_done "Have you run that command on the old server?"

      ssh-keyscan -t ed25519 -T 10 "$OLD_HOST" 2>/dev/null >> "$HOME/.ssh/known_hosts" || true
      if scp -o BatchMode=yes -o ConnectTimeout=15 -o StrictHostKeyChecking=accept-new \
           "$OLD_USER@$OLD_HOST:$OLD_ENV_PATH" .env; then
        chmod 600 .env
        ok ".env copied from old server"
        echo "Security tip: after the migration, delete this server's key line from"
        echo "~/.ssh/authorized_keys on the OLD server."
      else
        warn "scp failed. Check the IP, user, path, file permissions and Security Group."
        rm -f .env
      fi
      ;;
    2)
      echo
      echo "Run this from your LAPTOP (replace the .pem path and NEW_SERVER_IP):"
      echo "  scp -i /path/to/key.pem /path/to/.env ${USER_NAME}@NEW_SERVER_IP:$APP_DIR/.env"
      pause_until_done "Have you copied .env to $APP_DIR/.env?"
      ;;
    3)
      echo "Paste the full .env content, then press Ctrl+D on an empty line:"
      cat > .env
      ;;
    4)
      vim .env
      ;;
    *)
      warn "Please choose 1, 2, 3 or 4."
      ;;
  esac
  if [ -f .env ]; then chmod 600 .env; fi
}

if [ -s .env ]; then
  ok ".env already exists"
else
  rm -f .env
  while [ ! -s .env ]; do
    get_env_file
    if [ ! -s .env ]; then warn ".env is still missing or empty. Let's try again."; fi
  done
  ok ".env is in place"
fi

# Remind about dev-only values (build bakes some of these into the site).
if grep -qiE "localhost|127\.0\.0\.1" .env; then
  warn ".env contains 'localhost' / 127.0.0.1 values. Fine for a local DB, wrong for a public site URL."
  if confirm "Open .env in vim to review/edit before building?"; then
    vim .env
  fi
fi

# ----------------------------- 6. BUILD --------------------------------------
step "6/10  Installing dependencies & building"

# Use the exact Node version the repo asks for (.nvmrc), so CI/CD's "nvm use" works too.
if [ -f .nvmrc ]; then
  warn "Found .nvmrc ($(tr -d '[:space:]' < .nvmrc)). Installing that Node version."
  set +e
  nvm install && nvm use && nvm alias default "$(nvm current)"
  NVMRC_RC=$?
  set -e
  [ "$NVMRC_RC" -eq 0 ] || die "Could not install the Node version from .nvmrc."
  ok "Using node $(node -v)"
fi

npm ci
npm run build
ok "Build complete"

# ----------------------------- 7. PM2 ----------------------------------------
step "7/10  Setting up PM2 process manager"
npm install -g pm2
if pm2 describe "$APP_NAME" >/dev/null 2>&1; then
  pm2 restart "$APP_NAME"
else
  pm2 start npm --name "$APP_NAME" -- start
fi
pm2 save

# Auto-start on reboot (paths detected automatically, nothing hard-coded).
sudo env PATH="$PATH:$(dirname "$(command -v node)")" "$(command -v pm2)" \
  startup systemd -u "$USER_NAME" --hp "$HOME"

# Automatic log rotation: old logs are compressed and deleted so the disk never fills up.
pm2 install pm2-logrotate
pm2 set pm2-logrotate:max_size 10M
pm2 set pm2-logrotate:retain 7
pm2 set pm2-logrotate:compress true
pm2 set pm2-logrotate:rotateInterval '0 0 * * *'
pm2 set pm2-logrotate:workerInterval 60
pm2 save
ok "PM2 log rotation enabled (10 MB per file, keep 7, compressed)"

app_is_up() {
  # True once something answers on the app port (any HTTP status counts).
  local i
  for i in $(seq 1 30); do
    if curl -s -o /dev/null --max-time 5 "http://localhost:$APP_PORT"; then return 0; fi
    sleep 2
  done
  return 1
}

if app_is_up; then
  ok "App is running on port $APP_PORT"
else
  warn "App did not answer on port $APP_PORT after 60s. Recent logs:"
  pm2 logs "$APP_NAME" --lines 25 --nostream || true
  confirm "Continue anyway?" || exit 1
fi

# ----------------------------- 8. NGINX --------------------------------------
step "8/10  Installing & configuring Nginx"
apt_get install nginx

NGINX_CONF="/etc/nginx/sites-available/$APP_NAME"
if grep -q "ssl_certificate" "$NGINX_CONF" 2>/dev/null; then
  ok "Nginx config already has SSL set up by certbot. Leaving it untouched."
else
  sudo tee "$NGINX_CONF" >/dev/null <<EOF
server {
    listen 80;
    listen [::]:80;
    server_name $DOMAIN $WWW_DOMAIN;

    client_max_body_size 20M;

    location / {
        proxy_pass http://localhost:$APP_PORT;
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection 'upgrade';
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
        proxy_cache_bypass \$http_upgrade;
    }
}
EOF
fi
sudo ln -sf "$NGINX_CONF" "/etc/nginx/sites-enabled/$APP_NAME"
sudo rm -f /etc/nginx/sites-enabled/default
sudo nginx -t
sudo systemctl enable nginx
sudo systemctl restart nginx

NGINX_CODE=$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 http://localhost || true)
case "$NGINX_CODE" in
  2*|3*) ok "Nginx is proxying to the app (HTTP $NGINX_CODE)" ;;
  *)     warn "Nginx returned HTTP $NGINX_CODE from http://localhost. Check: pm2 logs $APP_NAME" ;;
esac

# ----------------------------- 9. DNS ----------------------------------------
step "9/10  DNS update"

get_public_ip() {
  local token ip=""
  token=$(curl -sf -m 3 -X PUT "http://169.254.169.254/latest/api/token" \
          -H "X-aws-ec2-metadata-token-ttl-seconds: 60" || true)
  if [ -n "$token" ]; then
    ip=$(curl -sf -m 3 -H "X-aws-ec2-metadata-token: $token" \
         http://169.254.169.254/latest/meta-data/public-ipv4 || true)
  else
    ip=$(curl -sf -m 3 http://169.254.169.254/latest/meta-data/public-ipv4 || true)
  fi
  if ! [[ "$ip" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    ip=$(curl -sf -m 5 https://checkip.amazonaws.com | tr -d '[:space:]' || true)
  fi
  echo "$ip"
}

PUBLIC_IP="$(get_public_ip)"
[[ "$PUBLIC_IP" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "Could not detect this server's public IP. Does the instance have a public IPv4 address?"

if sudo test -d "/etc/letsencrypt/live/$DOMAIN"; then
  ok "SSL certificate for $DOMAIN already exists. Skipping DNS and SSL steps."
  SKIP_SSL=1
  SSL_DONE=1
else
  SKIP_SSL=0
  SSL_DONE=0

  echo
  echo -e "This server's public IP is:  ${GREEN}${PUBLIC_IP}${NC}"
  echo
  echo "Go to your domain registrar / DNS admin and set:"
  echo "   A     @      →  $PUBLIC_IP     ($DOMAIN)"
  echo "   A     www    →  $PUBLIC_IP     ($WWW_DOMAIN)   (or CNAME www → $DOMAIN)"
  echo "   Remove any old AAAA (IPv6) records for these names."
  echo
  echo "Also make sure this EC2's Security Group allows inbound ports 22, 80 and 443."
  echo "Note: the IP changes if you ever STOP and START the instance (a normal reboot is fine)."
  echo

  dns_check() {
    local d ip aaaa bad=0
    for d in "$DOMAIN" "$WWW_DOMAIN"; do
      ip=$(dig +short A "$d" @8.8.8.8 | tail -n1 || true)
      aaaa=$(dig +short AAAA "$d" @8.8.8.8 | grep ':' | head -n1 || true)
      if [ "$ip" = "$PUBLIC_IP" ]; then
        ok "$d → $ip"
      else
        warn "$d → ${ip:-<no record>} (expected $PUBLIC_IP)"
        bad=1
      fi
      if [ -n "$aaaa" ]; then
        warn "$d also has an IPv6 (AAAA) record: $aaaa. Let's Encrypt will try IPv6 first. Remove it."
        bad=1
      fi
    done
    return $bad
  }

  pause_until_done "Have you updated the DNS records to $PUBLIC_IP?"

  until dns_check; do
    echo
    echo "DNS is not ready yet (can take a few minutes, sometimes hours)."
    echo "  r) re-check now"
    echo "  w) wait 60 seconds, then re-check"
    echo "  c) continue to SSL anyway (e.g. you use a proxy like Cloudflare)"
    echo "  s) skip SSL (run certbot yourself later)"
    read -r -p "Choose r/w/c/s [r]: " dnschoice || die "No terminal input available."
    case "$dnschoice" in
      w|W) sleep 60 ;;
      c|C) break ;;
      s|S) SKIP_SSL=1; break ;;
      *) : ;;
    esac
  done
fi

# ----------------------------- 10. SSL ---------------------------------------
step "10/10  SSL certificate (Let's Encrypt)"
if [ "$SSL_DONE" = "1" ]; then
  ok "Already done."
elif [ "$SKIP_SSL" = "1" ]; then
  warn "Skipping SSL. Later run:"
  echo "  sudo certbot --nginx -d $DOMAIN -d $WWW_DOMAIN -m $CERTBOT_EMAIL --agree-tos --redirect"
else
  if ! command -v certbot >/dev/null 2>&1; then
    command -v snap >/dev/null 2>&1 || apt_get install snapd
    sudo snap install core || true
    sudo snap refresh core || true
    sudo snap install --classic certbot
    sudo ln -sf /snap/bin/certbot /usr/local/bin/certbot
  fi

  if sudo certbot --nginx -d "$DOMAIN" -d "$WWW_DOMAIN" \
       --non-interactive --agree-tos --no-eff-email -m "$CERTBOT_EMAIL" --redirect; then
    ok "HTTPS enabled"
    sudo certbot renew --dry-run && ok "Auto-renewal verified" || warn "Renewal dry-run failed. Check: sudo certbot renew --dry-run"
  else
    warn "Certbot failed. Common causes:"
    echo "   • DNS doesn't point to $PUBLIC_IP yet (or an old AAAA record exists)"
    echo "   • Security Group does not allow inbound port 80 from anywhere"
    echo "   • Let's Encrypt rate limit hit after many attempts"
    echo "Fix it, then run:"
    echo "   sudo certbot --nginx -d $DOMAIN -d $WWW_DOMAIN -m $CERTBOT_EMAIL --agree-tos --redirect"
  fi
fi

# ----------------------------- DONE ------------------------------------------
HTTPS_CODE=$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 "https://$DOMAIN" || true)

echo
echo -e "${GREEN}=====================================================${NC}"
echo -e "${GREEN} Deployment finished!${NC}"
echo -e "${GREEN}=====================================================${NC}"
echo "Site:         https://$DOMAIN   (HTTPS check from this server: HTTP $HTTPS_CODE)"
echo "App status:   pm2 status"
echo "App logs:     pm2 logs $APP_NAME"
echo "Update code:  cd $APP_DIR && git pull && npm ci && npm run build && pm2 restart $APP_NAME"
echo
echo "Reminders:"
echo "  • Remove this server's key from the OLD server's ~/.ssh/authorized_keys (if you used option 1)."
echo "  • Keep the old server running until you've confirmed the new one works, then terminate it."
echo

if confirm "Reboot now to verify the site auto-starts? (recommended; reconnect in ~1 minute)"; then
  sudo reboot
fi