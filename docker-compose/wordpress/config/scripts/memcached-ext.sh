#!/bin/sh
# Port of the memcached bootstrap init container (charts/wordpress/templates/deployment.yaml):
# builds the memcache/memcached PHP extensions in the WordPress image (runs as root), copies
# them with their libraries into the php-ext volume and installs the object-cache.php drop-in
# from the "memcached" plugin. Skips the build when the extensions already load.
set -e
if [ "${DEBUG:-false}" = "true" ]; then set -x; fi

EXT=/opt/php-ext
check_ext() {
  PHP_INI_SCAN_DIR="/usr/local/etc/php/conf.d:${EXT}/conf.d" LD_LIBRARY_PATH="${EXT}/lib" php -m | grep -qi "^$1\$"
}

if [ -f "${EXT}/memcached.so" ] && check_ext memcache && check_ext memcached; then
  echo "Memcached bootstrap: extensions already present."
else
  echo "Memcached bootstrap: installing extensions..."
  export DEBIAN_FRONTEND=noninteractive
  echo 'APT::Sandbox::User "root";' > /etc/apt/apt.conf.d/99sandboxroot
  OUT=/dev/null
  if [ "${DEBUG:-false}" = "true" ]; then OUT=/dev/stdout; fi
  apt-get update >"$OUT"
  apt-get install -y --no-install-recommends libmemcached-dev zlib1g-dev libsasl2-dev libzstd-dev >"$OUT"
  pecl install memcached >"$OUT"
  pecl install memcache >"$OUT"
  rm -rf "${EXT:?}"/*
  mkdir -p "${EXT}/conf.d" "${EXT}/lib"
  EXT_DIR="$(php-config --extension-dir)"
  cp "${EXT_DIR}/memcache.so" "${EXT}/memcache.so"
  cp "${EXT_DIR}/memcached.so" "${EXT}/memcached.so"
  ldd "${EXT_DIR}/memcached.so" | awk '/=> \/.*/ {print $3} /^\/.*/ {print $1}' | sed 's/[[:space:]]*$//' | sort -u \
    | while read -r lib; do if [ -f "$lib" ]; then cp -L "$lib" "${EXT}/lib/"; fi; done
  echo "extension=${EXT}/memcache.so" > "${EXT}/conf.d/zz-memcache.ini"
  echo "extension=${EXT}/memcached.so" > "${EXT}/conf.d/zz-memcached.ini"
  check_ext memcache || { echo "ERROR: memcache extension failed to load"; exit 1; }
  check_ext memcached || { echo "ERROR: memcached extension failed to load"; exit 1; }
  rm -f /etc/apt/apt.conf.d/99sandboxroot
  rm -rf /var/lib/apt/lists/*
fi

if [ -f /var/www/html/wp-content/plugins/memcached/object-cache.php ]; then
  echo "Installing memcached object-cache.php drop-in..."
  cp /var/www/html/wp-content/plugins/memcached/object-cache.php /var/www/html/wp-content/object-cache.php
  chown "${RUN_AS_USER:-33}:${RUN_AS_GROUP:-33}" /var/www/html/wp-content/object-cache.php
else
  echo "Note: add the 'memcached' plugin to WP_PLUGINS to get the object-cache.php drop-in."
fi
echo "Memcached bootstrap: done."
