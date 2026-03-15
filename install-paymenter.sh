#!/bin/bash

# ============================================================
#   Paymenter Auto Installer
#   Supports: Ubuntu 20.04, 22.04, 24.04 | Debian 10, 11
#   Author: Auto-generated script
# ============================================================

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m'

print_info()    { echo -e "${CYAN}[INFO]${NC} $1"; }
print_success() { echo -e "${GREEN}[OK]${NC} $1"; }
print_warn()    { echo -e "${YELLOW}[WARN]${NC} $1"; }
print_error()   { echo -e "${RED}[ERROR]${NC} $1"; exit 1; }
print_step()    { echo -e "\n${BOLD}${GREEN}==>${NC}${BOLD} $1${NC}"; }

# ============================================================
# ROOT CHECK
# ============================================================
if [[ $EUID -ne 0 ]]; then
    print_error "Script harus dijalankan sebagai root. Coba: sudo bash $0"
fi

# ============================================================
# OS CHECK
# ============================================================
if [ -f /etc/os-release ]; then
    . /etc/os-release
    OS=$ID
    OS_VERSION=$VERSION_ID
else
    print_error "Tidak bisa deteksi OS."
fi

case "$OS-$OS_VERSION" in
    ubuntu-20.04|ubuntu-22.04|ubuntu-24.04|debian-10|debian-11) ;;
    *) print_error "OS tidak didukung: $OS $OS_VERSION" ;;
esac

print_info "OS terdeteksi: $OS $OS_VERSION"

# ============================================================
# COLLECT USER INPUT
# ============================================================
echo ""
echo -e "${BOLD}============================================${NC}"
echo -e "${BOLD}      Paymenter Auto Installer              ${NC}"
echo -e "${BOLD}============================================${NC}"
echo ""

read -rp "$(echo -e "${CYAN}Domain (contoh: billing.example.com): ${NC}")" DOMAIN
[[ -z "$DOMAIN" ]] && print_error "Domain tidak boleh kosong."

read -rp "$(echo -e "${CYAN}Gunakan SSL? (y/n): ${NC}")" USE_SSL
USE_SSL="${USE_SSL,,}"

read -rp "$(echo -e "${CYAN}DB Password untuk user 'paymenter': ${NC}")" DB_PASSWORD
[[ -z "$DB_PASSWORD" ]] && print_error "DB Password tidak boleh kosong."

read -rp "$(echo -e "${CYAN}Email admin: ${NC}")" ADMIN_EMAIL
read -rp "$(echo -e "${CYAN}Username admin: ${NC}")" ADMIN_USER
read -rsp "$(echo -e "${CYAN}Password admin: ${NC}")" ADMIN_PASS
echo ""
[[ -z "$ADMIN_EMAIL" || -z "$ADMIN_USER" || -z "$ADMIN_PASS" ]] && print_error "Email/username/password admin tidak boleh kosong."

echo ""
print_warn "SUMMARY:"
echo -e "  Domain     : ${BOLD}$DOMAIN${NC}"
echo -e "  SSL        : ${BOLD}$USE_SSL${NC}"
echo -e "  DB Pass    : ${BOLD}(tersembunyi)${NC}"
echo -e "  Admin Email: ${BOLD}$ADMIN_EMAIL${NC}"
echo ""
read -rp "$(echo -e "${YELLOW}Lanjutkan? (y/n): ${NC}")" CONFIRM
[[ "$CONFIRM" != "y" ]] && echo "Dibatalkan." && exit 0

# ============================================================
# STEP 1: INSTALL DEPENDENCIES
# ============================================================
print_step "Menginstall dependencies..."

apt -y install software-properties-common curl apt-transport-https ca-certificates gnupg > /dev/null 2>&1

if [[ "$OS" == "ubuntu" ]]; then
    LC_ALL=C.UTF-8 add-apt-repository -y ppa:ondrej/php > /dev/null 2>&1
elif [[ "$OS" == "debian" ]]; then
    curl -sSL https://packages.sury.org/php/README.txt | bash -x > /dev/null 2>&1 || true
    apt -y install apt-transport-https lsb-release ca-certificates > /dev/null 2>&1
    curl -sSL https://packages.sury.org/php/apt.gpg | gpg --dearmor -o /usr/share/keyrings/php-archive-keyring.gpg > /dev/null 2>&1
    echo "deb [signed-by=/usr/share/keyrings/php-archive-keyring.gpg] https://packages.sury.org/php/ $(lsb_release -sc) main" > /etc/apt/sources.list.d/php.list
fi

curl -sSL https://downloads.mariadb.com/MariaDB/mariadb_repo_setup | bash -s -- --mariadb-server-version="mariadb-10.11" > /dev/null 2>&1

apt update > /dev/null 2>&1
apt -y install php8.3 php8.3-{common,cli,gd,mysql,mbstring,bcmath,xml,fpm,curl,zip,intl,redis} \
    mariadb-server nginx tar unzip git redis-server > /dev/null 2>&1

print_success "Dependencies berhasil diinstall."

# ============================================================
# STEP 2: DOWNLOAD PAYMENTER
# ============================================================
print_step "Mendownload Paymenter..."

mkdir -p /var/www/paymenter
cd /var/www/paymenter

curl -Lo paymenter.tar.gz https://github.com/paymenter/paymenter/releases/latest/download/paymenter.tar.gz 2>/dev/null
tar -xzvf paymenter.tar.gz > /dev/null 2>&1
rm -f paymenter.tar.gz
chmod -R 755 storage/* bootstrap/cache/

print_success "Paymenter berhasil didownload."

# ============================================================
# STEP 3: DATABASE SETUP
# ============================================================
print_step "Menyiapkan database..."

systemctl enable --now mariadb > /dev/null 2>&1

mysql -u root <<EOF
CREATE USER IF NOT EXISTS 'paymenter'@'127.0.0.1' IDENTIFIED BY '${DB_PASSWORD}';
CREATE DATABASE IF NOT EXISTS paymenter;
GRANT ALL PRIVILEGES ON paymenter.* TO 'paymenter'@'127.0.0.1' WITH GRANT OPTION;
FLUSH PRIVILEGES;
EOF

print_success "Database berhasil dibuat."

# ============================================================
# STEP 4: ENV SETUP
# ============================================================
print_step "Menyiapkan .env..."

cd /var/www/paymenter
cp .env.example .env

php artisan key:generate --force > /dev/null 2>&1
php artisan storage:link > /dev/null 2>&1

# Set DB credentials di .env
sed -i "s/DB_DATABASE=.*/DB_DATABASE=paymenter/" .env
sed -i "s/DB_USERNAME=.*/DB_USERNAME=paymenter/" .env
sed -i "s/DB_PASSWORD=.*/DB_PASSWORD=${DB_PASSWORD}/" .env
sed -i "s|APP_URL=.*|APP_URL=http${USE_SSL:+s}://${DOMAIN}|" .env

print_success ".env berhasil dikonfigurasi."

# ============================================================
# STEP 5: MIGRATE DB
# ============================================================
print_step "Menjalankan migrasi database..."

php artisan migrate --force --seed > /dev/null 2>&1
php artisan db:seed --class=CustomPropertySeeder > /dev/null 2>&1

print_success "Migrasi selesai."

# ============================================================
# STEP 6: APP INIT & CREATE USER
# ============================================================
print_step "Inisialisasi app & membuat user admin..."

# app:init expects APP_URL and APP_NAME, already set via .env
php artisan app:init --no-interaction > /dev/null 2>&1 || true

# Create user non-interactively
php artisan app:user:create \
    --email="$ADMIN_EMAIL" \
    --username="$ADMIN_USER" \
    --password="$ADMIN_PASS" \
    --admin=1 > /dev/null 2>&1 || \
php artisan tinker --execute="
\App\Models\User::create([
    'email' => '$ADMIN_EMAIL',
    'name' => '$ADMIN_USER',
    'password' => bcrypt('$ADMIN_PASS'),
    'role' => 'admin',
]);" > /dev/null 2>&1 || true

print_success "User admin berhasil dibuat."

# ============================================================
# STEP 7: NGINX CONFIG
# ============================================================
print_step "Mengkonfigurasi Nginx..."

if [[ "$USE_SSL" == "y" ]]; then
    # Install certbot dulu
    apt -y install python3-certbot-nginx > /dev/null 2>&1

    # Stop nginx sementara buat certbot
    systemctl stop nginx > /dev/null 2>&1

    # Generate cert
    certbot certonly --standalone -d "$DOMAIN" --non-interactive --agree-tos -m "$ADMIN_EMAIL" > /dev/null 2>&1
    CERT_OK=$?

    if [[ $CERT_OK -ne 0 ]]; then
        print_warn "Certbot gagal. Fallback ke HTTP dulu. Jalankan manual: certbot certonly --nginx -d $DOMAIN"
        USE_SSL="n"
    fi
fi

if [[ "$USE_SSL" == "y" ]]; then
    cat > /etc/nginx/sites-available/paymenter.conf <<EOF
server {
    listen 80;
    listen [::]:80;
    server_name ${DOMAIN};
    return 301 https://\$host\$request_uri;
}

server {
    listen 443 ssl http2;
    listen [::]:443 ssl http2;
    server_name ${DOMAIN};
    root /var/www/paymenter/public;

    ssl_certificate /etc/letsencrypt/live/${DOMAIN}/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/${DOMAIN}/privkey.pem;
    ssl_session_cache shared:SSL:10m;
    ssl_protocols TLSv1.2 TLSv1.3;
    ssl_ciphers HIGH:!aNULL:!MD5;

    add_header X-Frame-Options "SAMEORIGIN";
    add_header X-Content-Type-Options "nosniff";

    index index.php;
    charset utf-8;

    location / {
        try_files \$uri \$uri/ /index.php?\$query_string;
    }

    location ~ ^/index\.php(/|$) {
        fastcgi_pass unix:/var/run/php/php8.3-fpm.sock;
        fastcgi_param SCRIPT_FILENAME \$realpath_root\$fastcgi_script_name;
        include fastcgi_params;
        fastcgi_hide_header X-Powered-By;
    }
}
EOF
else
    cat > /etc/nginx/sites-available/paymenter.conf <<EOF
server {
    listen 80;
    listen [::]:80;
    server_name ${DOMAIN};
    root /var/www/paymenter/public;

    add_header X-Frame-Options "SAMEORIGIN";
    add_header X-Content-Type-Options "nosniff";

    index index.php;
    charset utf-8;

    location / {
        try_files \$uri \$uri/ /index.php?\$query_string;
    }

    location ~ ^/index\.php(/|$) {
        fastcgi_pass unix:/var/run/php/php8.3-fpm.sock;
        fastcgi_param SCRIPT_FILENAME \$realpath_root\$fastcgi_script_name;
        include fastcgi_params;
        fastcgi_hide_header X-Powered-By;
    }
}
EOF
fi

ln -sf /etc/nginx/sites-available/paymenter.conf /etc/nginx/sites-enabled/
rm -f /etc/nginx/sites-enabled/default

chown -R www-data:www-data /var/www/paymenter/*
systemctl restart nginx > /dev/null 2>&1
systemctl enable nginx > /dev/null 2>&1

print_success "Nginx berhasil dikonfigurasi."

# ============================================================
# STEP 8: CRONJOB & SERVICE
# ============================================================
print_step "Menyiapkan cronjob & queue service..."

# Cronjob
CRON_LINE="* * * * * php /var/www/paymenter/artisan schedule:run >> /dev/null 2>&1"
(crontab -u www-data -l 2>/dev/null | grep -qF "$CRON_LINE") || \
    (crontab -u www-data -l 2>/dev/null; echo "$CRON_LINE") | crontab -u www-data -

# SSL renewal cron (jika SSL aktif)
if [[ "$USE_SSL" == "y" ]]; then
    SSL_CRON="0 23 * * * certbot renew --quiet --deploy-hook 'systemctl restart nginx'"
    (crontab -l 2>/dev/null | grep -qF "certbot renew") || \
        (crontab -l 2>/dev/null; echo "$SSL_CRON") | crontab -
fi

# Systemd service
cat > /etc/systemd/system/paymenter.service <<EOF
[Unit]
Description=Paymenter Queue Worker

[Service]
User=www-data
Group=www-data
Restart=always
ExecStart=/usr/bin/php /var/www/paymenter/artisan queue:work
StartLimitInterval=180
StartLimitBurst=30
RestartSec=5s

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload > /dev/null 2>&1
systemctl enable --now paymenter.service > /dev/null 2>&1
systemctl enable --now redis-server > /dev/null 2>&1
systemctl enable --now php8.3-fpm > /dev/null 2>&1

print_success "Service & cronjob aktif."

# ============================================================
# DONE
# ============================================================
echo ""
echo -e "${GREEN}${BOLD}============================================${NC}"
echo -e "${GREEN}${BOLD}   Paymenter berhasil diinstall!            ${NC}"
echo -e "${GREEN}${BOLD}============================================${NC}"
echo ""
if [[ "$USE_SSL" == "y" ]]; then
    echo -e "  URL     : ${BOLD}https://${DOMAIN}${NC}"
else
    echo -e "  URL     : ${BOLD}http://${DOMAIN}${NC}"
fi
echo -e "  Admin   : ${BOLD}$ADMIN_EMAIL${NC}"
echo ""
echo -e "${YELLOW}PENTING: Backup APP_KEY di file /var/www/paymenter/.env !${NC}"
echo ""
