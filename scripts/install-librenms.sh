#!/usr/bin/env bash
# =============================================================================
#  LibreNMS installer with OS detection (nginx + PHP-FPM + MariaDB)
#
#  Supported (follows the official LibreNMS install guide):
#    Ubuntu 24.04, 26.04
#    Debian 12, 13
#    Rocky Linux / AlmaLinux / Oracle Linux / RHEL 8, 9, 10
#  Not supported (script stops):
#    Ubuntu 22.04 and older, Debian 11 and older, CentOS, Fedora, others
#    (Ubuntu 22.04 can be forced with ALLOW_UNSUPPORTED=1, best effort)
#
#  Usage:
#    sudo bash install-librenms.sh            # detect, show plan, ask, install
#    sudo bash install-librenms.sh -y         # no confirmation prompt
#    bash install-librenms.sh --check         # only detect OS and run checks
#    sudo ALLOW_UNSUPPORTED=1 bash install-librenms.sh   # try Ubuntu 22.04
# =============================================================================

set -euo pipefail

########################## EDIT THESE ##########################
DB_PASS="ChangeMe_DB_Pass"        # LibreNMS MariaDB user password
TIMEZONE="Asia/Kuala_Lumpur"
SNMP_COMMUNITY="ChangeMe_RO"      # community for this server's own snmpd
SERVER_NAME="_"                   # nginx server_name, "_" = any
################################################################

ALLOW_UNSUPPORTED="${ALLOW_UNSUPPORTED:-0}"
OS_RELEASE_FILE="${OS_RELEASE_FILE:-/etc/os-release}"
MIN_PHP="8.4.0"
INSTALL_DIR="/opt/librenms"
LOG_FILE="/var/log/librenms-install.log"

ASSUME_YES=0
CHECK_ONLY=0

# Filled in by detect_os / install_*
OS_ID=""; OS_VER=""; OS_NAME=""; OS_MAJOR=""
FAMILY=""; PHP_SRC=""; PHP_VER=""; SUPPORT=""; REASON=""
PHP_INI_FPM=""; PHP_INI_CLI=""; FPM_POOL_DIR=""; FPM_SVC=""
MARIADB_CNF=""; CRON_SVC=""

# ----------------------------- helpers ---------------------------------------
c_red=$'\e[31m'; c_grn=$'\e[32m'; c_yel=$'\e[33m'; c_cyn=$'\e[36m'; c_off=$'\e[0m'
log()  { echo "${c_cyn}==>${c_off} $*"; }
ok()   { echo "${c_grn}[OK]${c_off} $*"; }
warn() { echo "${c_yel}[WARN]${c_off} $*" >&2; }
die()  { echo "${c_red}[ERROR]${c_off} $*" >&2; exit 1; }

usage() {
  sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'
}

for arg in "$@"; do
  case "$arg" in
    -y|--yes)   ASSUME_YES=1 ;;
    --check)    CHECK_ONLY=1 ;;
    -h|--help)  usage; exit 0 ;;
    *)          die "Unknown option: $arg (use --help)" ;;
  esac
done

php_ok() {   # true if installed php >= MIN_PHP
  command -v php >/dev/null 2>&1 &&
    php -r "exit(version_compare(PHP_VERSION, '${MIN_PHP}', '>=') ? 0 : 1);"
}

php_ver_short() {
  php -r 'echo PHP_MAJOR_VERSION.".".PHP_MINOR_VERSION;'
}

# ----------------------------- detection -------------------------------------
detect_os() {
  [[ -r "$OS_RELEASE_FILE" ]] || die "Cannot read $OS_RELEASE_FILE - unknown Linux distribution."
  # shellcheck disable=SC1090
  . "$OS_RELEASE_FILE"
  OS_ID="${ID:-unknown}"
  OS_VER="${VERSION_ID:-unknown}"
  OS_NAME="${PRETTY_NAME:-$OS_ID $OS_VER}"
  OS_MAJOR="${OS_VER%%.*}"
  SUPPORT="no"

  case "$OS_ID" in
    ubuntu)
      FAMILY="deb"
      case "$OS_VER" in
        26.04) SUPPORT="yes"; PHP_SRC="distro" ;;
        24.04) SUPPORT="yes"; PHP_SRC="sury"; PHP_VER="8.5" ;;
        22.04)
          if [[ "$ALLOW_UNSUPPORTED" == "1" ]]; then
            SUPPORT="forced"; PHP_SRC="ppa"; PHP_VER="8.5"
          else
            REASON="Ubuntu 22.04 ships PHP 8.1 and is no longer in the LibreNMS install guide (needs PHP ${MIN_PHP%.*}+).
  Upgrade first:  sudo do-release-upgrade   (to 24.04)
  Or force a best-effort install:  sudo ALLOW_UNSUPPORTED=1 bash $0"
          fi ;;
        *) REASON="Ubuntu $OS_VER is not supported. Use Ubuntu 24.04 or 26.04." ;;
      esac ;;
    debian)
      FAMILY="deb"
      case "$OS_MAJOR" in
        13) SUPPORT="yes"; PHP_SRC="distro" ;;
        12) SUPPORT="yes"; PHP_SRC="sury"; PHP_VER="8.5" ;;
        *)  REASON="Debian $OS_VER is not supported. Use Debian 12 or 13." ;;
      esac ;;
    rocky|almalinux|ol|rhel)
      FAMILY="rhel"
      case "$OS_MAJOR" in
        8|9|10) SUPPORT="yes"; PHP_SRC="remi"; PHP_VER="8.5" ;;
        *)      REASON="$OS_NAME is not supported. Use version 8, 9 or 10." ;;
      esac ;;
    centos)
      REASON="CentOS is not supported (CentOS Linux is end-of-life, Stream is not covered). Use Rocky or AlmaLinux 9/10." ;;
    *)
      REASON="$OS_NAME is not supported${ID_LIKE:+ (based on: $ID_LIKE)}.
  Supported: Ubuntu 24.04/26.04, Debian 12/13, Rocky/Alma/Oracle/RHEL 8-10." ;;
  esac
}

# ----------------------------- pre-flight ------------------------------------
preflight() {
  local fail=0

  if [[ $EUID -ne 0 ]]; then
    if [[ $CHECK_ONLY -eq 1 ]]; then warn "Not running as root (fine for --check)."
    else die "Run as root: sudo bash $0"; fi
  fi

  if [[ -d /run/systemd/system ]]; then ok "systemd present"
  else warn "systemd not detected - services and the scheduler timer need systemd."; fail=1; fi

  case "$(uname -m)" in
    x86_64|aarch64) ok "Architecture $(uname -m)" ;;
    *) warn "Architecture $(uname -m) is untested - PHP repositories may not have packages."; fail=1 ;;
  esac

  local mem_mb
  mem_mb=$(awk '/MemTotal/ {print int($2/1024)}' /proc/meminfo)
  if (( mem_mb >= 2000 )); then ok "RAM ${mem_mb} MB"
  else warn "RAM ${mem_mb} MB - at least 2 GB recommended."; fi

  local disk_gb
  disk_gb=$(df -Pk / | awk 'NR==2 {print int($4/1024/1024)}')
  if (( disk_gb >= 10 )); then ok "Free disk ${disk_gb} GB"
  else warn "Free disk ${disk_gb} GB - at least 10 GB recommended (RRD files grow)."; fi

  if getent hosts github.com >/dev/null 2>&1; then ok "DNS resolves github.com"
  else warn "Cannot resolve github.com - internet access is required."; fail=1; fi

  if [[ -d "$INSTALL_DIR" ]]; then
    warn "$INSTALL_DIR already exists - the script will reuse it (no data is deleted)."
  fi

  return $fail
}

print_plan() {
  echo
  echo "------------------------------------------------------------"
  echo " Detected OS : $OS_NAME"
  echo " Family      : ${FAMILY:-unknown}"
  case "$SUPPORT" in
    yes)    echo " Status      : ${c_grn}SUPPORTED${c_off}" ;;
    forced) echo " Status      : ${c_yel}UNSUPPORTED (forced, best effort)${c_off}" ;;
    *)      echo " Status      : ${c_red}NOT SUPPORTED${c_off}" ;;
  esac
  if [[ "$SUPPORT" != "no" ]]; then
    case "$PHP_SRC" in
      distro) echo " PHP source  : distribution packages (must be >= ${MIN_PHP%.*})" ;;
      sury)   echo " PHP source  : packages.sury.org (PHP $PHP_VER)" ;;
      ppa)    echo " PHP source  : ppa:ondrej/php (PHP $PHP_VER)" ;;
      remi)   echo " PHP source  : EPEL + Remi module php:remi-$PHP_VER" ;;
    esac
    echo " Web server  : nginx + PHP-FPM"
    echo " Database    : MariaDB (db/user: librenms)"
    echo " Install dir : $INSTALL_DIR"
    echo " Timezone    : $TIMEZONE"
  else
    echo
    echo " Reason: $REASON"
  fi
  echo "------------------------------------------------------------"
  echo
}

confirm() {
  [[ $ASSUME_YES -eq 1 ]] && return 0
  local ans
  read -r -p "Proceed with installation? [y/N] " ans
  [[ "$ans" =~ ^[Yy]$ ]] || die "Aborted by user."
}

# ----------------------------- Debian / Ubuntu -------------------------------
apt_has() { apt-cache show "$1" >/dev/null 2>&1; }

setup_php_repo_deb() {
  case "$PHP_SRC" in
    sury)
      log "Adding Sury PHP repository"
      curl -sSLo /tmp/debsuryorg-archive-keyring.deb https://packages.sury.org/debsuryorg-archive-keyring.deb
      dpkg -i /tmp/debsuryorg-archive-keyring.deb
      echo "deb [signed-by=/usr/share/keyrings/debsuryorg-archive-keyring.gpg] https://packages.sury.org/php/ $(lsb_release -sc) main" \
        > /etc/apt/sources.list.d/php.list
      apt-get update || true
      if ! apt_has "php${PHP_VER}-fpm"; then
        if [[ "$OS_ID" == "ubuntu" ]]; then
          warn "php${PHP_VER} not found in Sury repo - falling back to ppa:ondrej/php"
          rm -f /etc/apt/sources.list.d/php.list
          PHP_SRC="ppa"; setup_php_repo_deb; return
        fi
        apt_has "php8.4-fpm" && PHP_VER="8.4" || die "No PHP ${MIN_PHP%.*}+ packages available from Sury."
      fi ;;
    ppa)
      log "Adding ppa:ondrej/php"
      apt-get install -y software-properties-common
      add-apt-repository -y ppa:ondrej/php
      apt-get update
      if ! apt_has "php${PHP_VER}-fpm"; then
        apt_has "php8.4-fpm" && PHP_VER="8.4" || die "No PHP ${MIN_PHP%.*}+ packages in ppa:ondrej/php for this release."
      fi ;;
    distro) : ;;
  esac
}

install_deb() {
  export DEBIAN_FRONTEND=noninteractive
  log "Updating package lists"
  apt-get update
  apt-get install -y ca-certificates curl lsb-release gnupg

  setup_php_repo_deb

  local php_pkgs=() m
  local mods=(cli curl fpm gd gmp mbstring mysql snmp xml zip)
  if [[ "$PHP_SRC" == "distro" ]]; then
    for m in "${mods[@]}"; do php_pkgs+=("php-$m"); done
  else
    for m in "${mods[@]}"; do php_pkgs+=("php${PHP_VER}-$m"); done
  fi

  local want=(acl curl cron fping git graphviz imagemagick mariadb-client mariadb-server
              mtr-tiny nginx-full nmap rrdtool snmp snmpd traceroute unzip whois
              python3-command-runner python3-dotenv python3-pip python3-psutil
              python3-pymysql python3-redis python3-setuptools python3-systemd)
  local pkgs=() p
  for p in "${want[@]}"; do
    if apt_has "$p"; then pkgs+=("$p"); else warn "Package not available, skipping: $p"; fi
  done

  log "Installing packages"
  apt-get install -y "${pkgs[@]}" "${php_pkgs[@]}"

  for p in mariadb-server nginx-full rrdtool snmpd fping git acl; do
    dpkg -s "$p" >/dev/null 2>&1 || die "Required package failed to install: $p"
  done

  php_ok || die "Installed PHP $(php -r 'echo PHP_VERSION;' 2>/dev/null || echo none) is older than $MIN_PHP."
  PHP_VER="$(php_ver_short)"
  update-alternatives --set php "/usr/bin/php${PHP_VER}" 2>/dev/null || true
  ok "PHP $(php -r 'echo PHP_VERSION;')"

  PHP_INI_FPM="/etc/php/${PHP_VER}/fpm/php.ini"
  PHP_INI_CLI="/etc/php/${PHP_VER}/cli/php.ini"
  FPM_POOL_DIR="/etc/php/${PHP_VER}/fpm/pool.d"
  FPM_SVC="php${PHP_VER}-fpm"
  MARIADB_CNF="/etc/mysql/mariadb.conf.d/50-server.cnf"
  CRON_SVC="cron"

  rm -f /etc/nginx/sites-enabled/default /etc/nginx/sites-available/default
}

# ----------------------------- RHEL family -----------------------------------
install_rhel() {
  log "Enabling repositories (CRB, EPEL, Remi)"
  dnf install -y dnf-plugins-core curl ca-certificates

  case "$OS_ID" in
    rhel) subscription-manager repos --enable "codeready-builder-for-rhel-${OS_MAJOR}-$(arch)-rpms" \
            || warn "Could not enable CodeReady Builder - check your subscription." ;;
    ol)   dnf config-manager --set-enabled "ol${OS_MAJOR}_codeready_builder" || true ;;
    *)    if [[ "$OS_MAJOR" == "8" ]]; then dnf config-manager --set-enabled powertools || true
          else dnf config-manager --set-enabled crb || true; fi ;;
  esac

  if [[ "$OS_ID" == "ol" ]]; then
    dnf install -y "oracle-epel-release-el${OS_MAJOR}" \
      || dnf install -y "https://dl.fedoraproject.org/pub/epel/epel-release-latest-${OS_MAJOR}.noarch.rpm"
  else
    dnf install -y epel-release \
      || dnf install -y "https://dl.fedoraproject.org/pub/epel/epel-release-latest-${OS_MAJOR}.noarch.rpm"
  fi
  rpm -q remi-release >/dev/null 2>&1 \
    || dnf install -y "https://rpms.remirepo.net/enterprise/remi-release-${OS_MAJOR}.rpm"

  log "Selecting PHP module stream"
  dnf module reset -y php
  if ! dnf module enable -y "php:remi-${PHP_VER}"; then
    PHP_VER="8.4"
    dnf module enable -y "php:remi-${PHP_VER}" || die "Could not enable a PHP ${MIN_PHP%.*}+ module stream from Remi."
  fi

  if [[ "$OS_MAJOR" == "8" ]]; then
    log "EL8: selecting a newer MariaDB stream"
    dnf module reset -y mariadb || true
    dnf module enable -y mariadb:10.11 || dnf module enable -y mariadb:10.5 \
      || warn "Using default MariaDB stream - LibreNMS may report it as too old."
  fi

  local pkgs=(acl bash-completion cronie fping git ImageMagick mariadb mariadb-server mtr
              net-snmp net-snmp-utils nginx nmap rrdtool traceroute unzip whois
              python3 python3-pip python3-PyMySQL python3-redis python3-systemd python3-psutil python3-dotenv
              php-fpm php-cli php-common php-curl php-gd php-gmp php-json php-mbstring
              php-mysqlnd php-process php-snmp php-xml php-zip)
  log "Installing packages (unavailable optional packages are skipped)"
  dnf install -y --setopt=strict=0 "${pkgs[@]}"

  local p
  for p in nginx mariadb-server php-fpm php-cli php-mysqlnd php-snmp rrdtool net-snmp fping git cronie; do
    rpm -q "$p" >/dev/null 2>&1 || die "Required package failed to install: $p"
  done

  php_ok || die "Installed PHP is older than $MIN_PHP."
  PHP_VER="$(php_ver_short)"
  ok "PHP $(php -r 'echo PHP_VERSION;')"

  PHP_INI_FPM="/etc/php.ini"
  PHP_INI_CLI="/etc/php.ini"
  FPM_POOL_DIR="/etc/php-fpm.d"
  FPM_SVC="php-fpm"
  MARIADB_CNF="/etc/my.cnf.d/mariadb-server.cnf"
  CRON_SVC="crond"
}

# ----------------------------- common steps ----------------------------------
setup_librenms() {
  log "Creating librenms user"
  id librenms >/dev/null 2>&1 || useradd librenms -d "$INSTALL_DIR" -M -r -s "$(command -v bash)"

  log "Cloning LibreNMS"
  if [[ ! -d "$INSTALL_DIR/.git" ]]; then
    git clone https://github.com/librenms/librenms.git "$INSTALL_DIR"
  else
    ok "Existing git checkout found, skipping clone"
  fi

  log "Setting permissions"
  chown -R librenms:librenms "$INSTALL_DIR"
  chmod 771 "$INSTALL_DIR"
  setfacl -d -m g::rwx "$INSTALL_DIR"/rrd "$INSTALL_DIR"/logs "$INSTALL_DIR"/bootstrap/cache/ "$INSTALL_DIR"/storage/
  setfacl -R -m g::rwx "$INSTALL_DIR"/rrd "$INSTALL_DIR"/logs "$INSTALL_DIR"/bootstrap/cache/ "$INSTALL_DIR"/storage/

  log "Installing PHP dependencies (composer)"
  runuser -l librenms -c "cd $INSTALL_DIR && ./scripts/composer_wrapper.php install --no-dev"

  if [[ -f "$INSTALL_DIR/requirements.txt" ]]; then
    log "Installing Python dependencies"
    runuser -l librenms -c "pip3 install --user -r $INSTALL_DIR/requirements.txt" \
      || runuser -l librenms -c "pip3 install --user --break-system-packages -r $INSTALL_DIR/requirements.txt" \
      || warn "Python requirements failed - check validate.php output afterwards."
  fi
}

setup_timezone() {
  log "Setting timezone to $TIMEZONE"
  local ini
  for ini in "$PHP_INI_FPM" "$PHP_INI_CLI"; do
    [[ -f "$ini" ]] && sed -i "s|^;\?date.timezone =.*|date.timezone = ${TIMEZONE}|" "$ini"
  done
  timedatectl set-timezone "$TIMEZONE" || warn "timedatectl failed - set the system timezone manually."
}

setup_mariadb() {
  log "Configuring MariaDB"
  mkdir -p "$(dirname "$MARIADB_CNF")"
  [[ -f "$MARIADB_CNF" ]] || printf '[mysqld]\n' > "$MARIADB_CNF"
  grep -q '^\[mysqld\]' "$MARIADB_CNF" || printf '\n[mysqld]\n' >> "$MARIADB_CNF"
  if ! grep -q '^innodb_file_per_table' "$MARIADB_CNF"; then
    sed -i '/^\[mysqld\]/a innodb_file_per_table=1\nlower_case_table_names=0' "$MARIADB_CNF"
  fi
  systemctl enable mariadb
  systemctl restart mariadb

  mysql -u root <<SQL
CREATE DATABASE IF NOT EXISTS librenms CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE USER IF NOT EXISTS 'librenms'@'localhost' IDENTIFIED BY '${DB_PASS}';
ALTER USER 'librenms'@'localhost' IDENTIFIED BY '${DB_PASS}';
GRANT ALL PRIVILEGES ON librenms.* TO 'librenms'@'localhost';
FLUSH PRIVILEGES;
SQL
  ok "Database librenms ready"
}

setup_fpm() {
  log "Configuring PHP-FPM pool"
  local pool="$FPM_POOL_DIR/librenms.conf"
  cp "$FPM_POOL_DIR/www.conf" "$pool"
  sed -i \
    -e 's/^\[www\]/[librenms]/' \
    -e 's/^user = .*/user = librenms/' \
    -e 's/^group = .*/group = librenms/' \
    -e 's|^listen = .*|listen = /run/php-fpm-librenms.sock|' \
    "$pool"
  systemctl enable "$FPM_SVC"
}

setup_nginx() {
  log "Configuring nginx"
  cat > /etc/nginx/conf.d/librenms.conf <<'NGINX'
server {
    listen      80 default_server;
    server_name __SERVER_NAME__;
    root        /opt/librenms/html;
    index       index.php;

    charset utf-8;
    gzip on;
    gzip_types text/css application/javascript text/javascript application/x-javascript image/svg+xml text/plain text/xsd text/xsl text/xml image/x-icon;

    location / {
        try_files $uri $uri/ /index.php?$query_string;
    }
    location ~ [^/]\.php(/|$) {
        fastcgi_pass unix:/run/php-fpm-librenms.sock;
        fastcgi_split_path_info ^(.+\.php)(/.+)$;
        include fastcgi.conf;
    }
    location ~ /\.(?!well-known).* {
        deny all;
    }
}
NGINX
  sed -i "s|__SERVER_NAME__|${SERVER_NAME}|" /etc/nginx/conf.d/librenms.conf

  # RHEL's stock nginx.conf also claims default_server on port 80
  if [[ "$FAMILY" == "rhel" ]] && grep -q 'listen.*80 default_server' /etc/nginx/nginx.conf; then
    sed -i 's/\(listen.*80\) default_server/\1/' /etc/nginx/nginx.conf
  fi

  nginx -t
  systemctl enable nginx
  systemctl restart "$FPM_SVC" nginx
}

setup_selinux() {
  [[ "$FAMILY" == "rhel" ]] || return 0
  command -v getenforce >/dev/null 2>&1 || return 0
  [[ "$(getenforce)" == "Enforcing" ]] || return 0

  log "SELinux is enforcing - applying LibreNMS file contexts"
  dnf install -y policycoreutils-python-utils
  se_ctx() { semanage fcontext -a -t "$1" "$2" 2>/dev/null || semanage fcontext -m -t "$1" "$2"; }
  se_ctx httpd_sys_content_t    '/opt/librenms/html(/.*)?'
  se_ctx httpd_sys_rw_content_t '/opt/librenms/(rrd|storage|bootstrap/cache)(/.*)?'
  se_ctx httpd_log_t            '/opt/librenms/logs(/.*)?'
  se_ctx bin_t                  '/opt/librenms/librenms-service.py'
  restorecon -RF "$INSTALL_DIR"
  [[ -f "$INSTALL_DIR/.env" ]] && chcon -t httpd_sys_rw_content_t "$INSTALL_DIR/.env"
  setsebool -P httpd_can_sendmail=1
  setsebool -P httpd_execmem=1
  warn "SELinux: if validate.php or the web UI shows permission errors, check: ausearch -m avc -ts recent"
}

setup_extras() {
  log "lnms command and bash completion"
  ln -sf "$INSTALL_DIR/lnms" /usr/bin/lnms
  mkdir -p /etc/bash_completion.d
  cp "$INSTALL_DIR/misc/lnms-completion.bash" /etc/bash_completion.d/ 2>/dev/null || true

  log "snmpd (monitor this server itself)"
  cp "$INSTALL_DIR/snmpd.conf.example" /etc/snmp/snmpd.conf
  sed -i "s/RANDOMSTRINGGOESHERE/${SNMP_COMMUNITY}/" /etc/snmp/snmpd.conf
  curl -fsSL -o /usr/bin/distro https://raw.githubusercontent.com/librenms/librenms-agent/master/snmp/distro \
    && chmod +x /usr/bin/distro || warn "Could not download the distro script."
  systemctl enable snmpd
  systemctl restart snmpd

  log "Cron, scheduler, logrotate"
  cp "$INSTALL_DIR/dist/librenms.cron" /etc/cron.d/librenms
  chmod 644 /etc/cron.d/librenms
  systemctl enable --now "$CRON_SVC" || true

  if [[ -f "$INSTALL_DIR/dist/librenms-scheduler.timer" ]]; then
    cp "$INSTALL_DIR/dist/librenms-scheduler.service" "$INSTALL_DIR/dist/librenms-scheduler.timer" /etc/systemd/system/
    systemctl daemon-reload
    systemctl enable --now librenms-scheduler.timer
  else
    warn "Scheduler timer not found in dist/ - skipping."
  fi

  cp "$INSTALL_DIR/misc/librenms.logrotate" /etc/logrotate.d/librenms
  chmod 644 /etc/logrotate.d/librenms
}

setup_firewall() {
  log "Host firewall"
  if command -v ufw >/dev/null 2>&1 && ufw status | grep -q "Status: active"; then
    ufw allow 80/tcp && ok "ufw: allowed 80/tcp"
  elif command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
    firewall-cmd --permanent --add-service=http && firewall-cmd --reload && ok "firewalld: allowed http"
  else
    ok "No active host firewall detected"
  fi
}

summary() {
  local ip
  ip=$(hostname -I 2>/dev/null | awk '{print $1}')
  cat <<DONE

==============================================================
 ${c_grn}LibreNMS installed${c_off} on $OS_NAME (PHP $PHP_VER)

 Finish setup in a browser:  http://${ip:-<server-ip>}/install
   DB host:     localhost
   DB name:     librenms
   DB user:     librenms
   DB password: ${DB_PASS}

 Then check health:
   sudo su - librenms -c "./validate.php"

 Install log: $LOG_FILE
==============================================================
DONE
}

# ----------------------------- main ------------------------------------------
main() {
  detect_os
  print_plan

  local pf=0
  log "Pre-flight checks"
  preflight || pf=1

  if [[ "$SUPPORT" == "no" ]]; then
    die "Installation stopped: this OS is not supported."
  fi
  if [[ $pf -ne 0 ]]; then
    [[ $CHECK_ONLY -eq 1 ]] && { warn "Some checks need attention (see above)."; exit 1; }
    warn "Some pre-flight checks need attention (see above)."
  fi
  if [[ $CHECK_ONLY -eq 1 ]]; then
    ok "This system can run the installer. Re-run without --check to install."
    exit 0
  fi

  if [[ "$DB_PASS" == "ChangeMe_DB_Pass" ]]; then
    warn "DB_PASS is still the default - edit the variables at the top of the script."
  fi
  confirm

  exec > >(tee -a "$LOG_FILE") 2>&1
  log "Starting installation $(date)"

  case "$FAMILY" in
    deb)  install_deb ;;
    rhel) install_rhel ;;
  esac

  setup_librenms
  setup_timezone
  setup_mariadb
  setup_fpm
  setup_nginx
  setup_selinux
  setup_extras
  setup_firewall
  summary
}

main
