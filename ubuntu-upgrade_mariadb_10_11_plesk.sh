#!/bin/bash

set -e

BACKUP_DIR="/root/mariadb-upgrade-backup-$(date +%F-%H%M)"
MARIADB_VERSION="10.11"

echo "=== Pre-check OS ==="
if ! grep -q "Ubuntu 22.04" /etc/os-release; then
  echo "ERROR: This script is intended for Ubuntu 22.04 only."
  exit 1
fi

echo "=== Pre-check Plesk ==="
plesk version || {
  echo "ERROR: Plesk command not found."
  exit 1
}

echo "=== Current MariaDB version ==="
mariadb -V || mysql -V

echo "=== Create backup folder ==="
mkdir -p "$BACKUP_DIR"

echo "=== Backup MariaDB config ==="
cp -a /etc/mysql "$BACKUP_DIR/mysql-config.bak" 2>/dev/null || true
cp -a /etc/mysql/my.cnf "$BACKUP_DIR/my.cnf.bak" 2>/dev/null || true

echo "=== Backup APT source list ==="
cp -a /etc/apt/sources.list "$BACKUP_DIR/sources.list.bak" 2>/dev/null || true
cp -a /etc/apt/sources.list.d "$BACKUP_DIR/sources.list.d.bak" 2>/dev/null || true

echo "=== Backup all databases using Plesk admin ==="
mysqldump -uadmin -p"$(cat /etc/psa/.psa.shadow)" \
  --all-databases \
  --single-transaction \
  --routines \
  --events \
  --triggers \
  --hex-blob \
  | gzip > "$BACKUP_DIR/all-databases.sql.gz"

echo "=== Stop MariaDB ==="
systemctl stop mariadb || systemctl stop mysql || true

echo "=== Kill old MariaDB/MySQL process if exists ==="
pkill -9 mariadbd 2>/dev/null || true
pkill -9 mysqld 2>/dev/null || true
pkill -9 mysqld_safe 2>/dev/null || true

echo "=== Remove stale socket/pid files ==="
rm -f /var/lib/mysql/mysql.sock
rm -f /var/lib/mysql/mysql.pid
rm -f /run/mariadb/mariadb.pid
rm -f /run/mysqld/mysqld.pid

echo "=== Install required packages ==="
apt update
apt install -y curl ca-certificates gnupg apt-transport-https

echo "=== Setup MariaDB ${MARIADB_VERSION} official repo ==="
curl -LsS https://r.mariadb.com/downloads/mariadb_repo_setup | bash -s -- --mariadb-server-version="${MARIADB_VERSION}"

echo "=== Update APT cache ==="
apt update

echo "=== Upgrade MariaDB packages ==="
DEBIAN_FRONTEND=noninteractive apt install -y \
  mariadb-server \
  mariadb-client \
  mariadb-backup

echo "=== Start MariaDB ==="
systemctl daemon-reload
systemctl enable mariadb
systemctl start mariadb

echo "=== Run mariadb-upgrade ==="
mariadb-upgrade -uadmin -p"$(cat /etc/psa/.psa.shadow)" || mysql_upgrade -uadmin -p"$(cat /etc/psa/.psa.shadow)"

echo "=== Repair Plesk DB ==="
plesk repair db -y

echo "=== Restart related Plesk services ==="
systemctl restart sw-engine || true
systemctl restart sw-cp-server || true
systemctl restart psa || true

echo "=== Final check ==="
mariadb -V || mysql -V
systemctl status mariadb -l --no-pager

echo "=== DONE ==="
echo "Backup saved at: $BACKUP_DIR"