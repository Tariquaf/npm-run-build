#!/usr/bin/env bash
# Installs npm-run-build on this server (run once, and again after updating
# this repository: it replaces the script and units and keeps your settings).
#
#   sudo ./install.sh
#
# Installs:
#   /usr/local/bin/npm-run-build
#   /etc/systemd/system/npm-run-build@.service and npm-run-build@.timer
#   /usr/local/share/npm-run-build/   (templates used by "npm-run-build init")
#   /etc/npm-run-build/               (one settings file per site; kept)
#   user "npm-run-build", home /var/lib/npm-run-build (builds run as this user)
set -Eeuo pipefail

[ "$(id -u)" -eq 0 ] || { echo "Run as root: sudo $0" >&2; exit 1; }
cd "$(dirname "$(readlink -f "$0")")"

missing=()
for c in git bash curl flock runuser ssh ssh-keygen sha256sum systemctl; do
  command -v "$c" >/dev/null || missing+=("$c")
done
if [ "${#missing[@]}" -gt 0 ]; then
  echo "Missing commands: ${missing[*]}" >&2
  echo "Debian/Ubuntu: sudo apt install git curl util-linux openssh-client coreutils" >&2
  exit 1
fi
command -v node >/dev/null || echo "Note: node is not in root's PATH. Install Node.js system-wide, or set PATH in each site's settings."

install -m 755 bin/npm-run-build /usr/local/bin/npm-run-build
install -d -m 755 /usr/local/share/npm-run-build
install -m 644 examples/site.env.example examples/nginx-spa.conf /usr/local/share/npm-run-build/
install -m 644 systemd/npm-run-build@.service systemd/npm-run-build@.timer /etc/systemd/system/
install -d -m 755 /etc/npm-run-build
systemctl daemon-reload

if ! id npm-run-build >/dev/null 2>&1; then
  useradd --system --create-home --home-dir /var/lib/npm-run-build \
          --shell /usr/sbin/nologin --comment "npm-run-build deploys" npm-run-build
  echo "Created user npm-run-build"
fi
install -d -o npm-run-build -g npm-run-build -m 750 /var/lib/npm-run-build
install -d -o npm-run-build -g npm-run-build -m 750 /var/lib/npm-run-build/sites

echo
echo "npm-run-build $(/usr/local/bin/npm-run-build version | awk '{print $2}') installed."
echo "Add a site:  sudo npm-run-build init my-app git@github.com:OWNER/REPOSITORY.git"
