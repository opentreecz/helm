#!/bin/bash
# Mirrors charts/wordpress/templates/_init-base.tpl and _init-htaccess.tpl:
# copy/update WordPress core, create wp-config.php with random salts,
# copy MU-plugins and render .htaccess with WordPress rewrite rules.
set -e
if [ "${DEBUG:-false}" = "true" ]; then set -x; fi

WP_DIR=/var/www/html
SRC_DIR=/usr/src/wordpress

get_wp_version() {
  if [ -f "$1" ]; then
    grep "^\$wp_version" "$1" | sed "s/.*'\([^']*\)'.*/\1/"
  fi
}

copy_wp_core() {
  echo "Copying WordPress core files..."
  cd "$SRC_DIR"
  for item in *; do
    if [ "$item" != "wp-content" ]; then cp -rf "$item" "$WP_DIR/"; fi
  done
  cd - >/dev/null
}

IMAGE_VERSION=$(get_wp_version "$SRC_DIR/wp-includes/version.php")
VOLUME_VERSION=$(get_wp_version "$WP_DIR/wp-includes/version.php")
echo "Image version:  ${IMAGE_VERSION:-not found}"
echo "Volume version: ${VOLUME_VERSION:-not installed}"

if [ -z "$VOLUME_VERSION" ]; then
  echo "Fresh installation..."
  copy_wp_core
  if [ -f "$SRC_DIR/wp-config-docker.php" ] && [ ! -f "$WP_DIR/wp-config.php" ]; then
    awk '
      /put your unique phrase here/ {
        cmd = "head -c1m /dev/urandom | sha1sum | cut -d\\  -f1"
        cmd | getline str
        close(cmd)
        gsub("put your unique phrase here", str)
      }
      { print }
    ' "$SRC_DIR/wp-config-docker.php" > "$WP_DIR/wp-config.php"
  fi
  [ -d "$WP_DIR/wp-content" ] || cp -r "$SRC_DIR/wp-content" "$WP_DIR/wp-content"
elif [ "$IMAGE_VERSION" != "$VOLUME_VERSION" ]; then
  echo "Updating core files from $VOLUME_VERSION to $IMAGE_VERSION (wp-content preserved)..."
  copy_wp_core
  touch "$WP_DIR/.wp-core-updated"
else
  echo "WordPress version matches - no update needed."
fi

# MU-plugins (equivalent of wordpress.muPluginsConfigMaps)
if compgen -G "/mu-plugins/*.php" >/dev/null; then
  echo "Copying MU-plugins..."
  mkdir -p "$WP_DIR/wp-content/mu-plugins"
  cp -L /mu-plugins/*.php "$WP_DIR/wp-content/mu-plugins/"
  chmod 644 "$WP_DIR"/wp-content/mu-plugins/*.php
fi

# .htaccess: template from config/htaccess, WordPress block injected between markers.
# An existing WordPress block on the volume is preserved.
inject_htaccess() {
  awk -v rules_file="$3" '
    BEGIN { while ((getline line < rules_file) > 0) rules = rules line "\n"; close(rules_file) }
    /# BEGIN WordPress/ { print; printf "%s", rules; in_wp=1; wp_done=1; next }
    /# END WordPress/ { in_wp=0 }
    !in_wp || !wp_done { print }
  ' "$1" > "$2"
}

# Default rules depend on the multisite mode (wordpress.init.multiSites.*)
RULES=/configfiles/rewrite-rules/single.txt
if [ "${WP_INIT:-false}" = "true" ] && [ "${WP_MULTISITE_ENABLED:-false}" = "true" ]; then
  if [ "${WP_MULTISITE_SUBDOMAIN:-false}" = "true" ]; then
    RULES=/configfiles/rewrite-rules/multisite-subdomain.txt
  else
    RULES=/configfiles/rewrite-rules/multisite-subdirectory.txt
  fi
fi
if [ -f "$WP_DIR/.htaccess" ] && grep -q "# BEGIN WordPress" "$WP_DIR/.htaccess"; then
  awk '/# BEGIN WordPress/,/# END WordPress/{if (!/# BEGIN WordPress/ && !/# END WordPress/) print}' \
    "$WP_DIR/.htaccess" > /tmp/wp-block-content.txt
  if [ -s /tmp/wp-block-content.txt ]; then RULES=/tmp/wp-block-content.txt; fi
fi

# Keep /server-status out of the WordPress rewrites for the Apache exporter
TEMPLATE=/configfiles/htaccess
if [ "${METRICS_APACHE_ENABLED:-false}" = "true" ] && [ "${METRICS_APACHE_CREATE_CONFIG:-true}" = "true" ] \
  && ! grep -q "server-status" "$TEMPLATE"; then
  {
    printf '%s\n' "# Server-status exception" "<IfModule mod_rewrite.c>" "RewriteRule ^server-status - [L]" "</IfModule>" ""
    cat "$TEMPLATE"
  } > /tmp/htaccess-template
  TEMPLATE=/tmp/htaccess-template
fi
inject_htaccess "$TEMPLATE" /tmp/htaccess-new "$RULES"
cat /tmp/htaccess-new > "$WP_DIR/.htaccess"
chmod 664 "$WP_DIR/.htaccess"

echo "Base script completed!"
