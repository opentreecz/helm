#!/bin/bash
# Simplified port of charts/wordpress/templates/_init-script.tpl (runs in wordpress:cli).
# Covers: DB wait, core install, title, core auto-update disable, language,
# permalinks, admin name, plugins, themes, redis-cache enable, custom commands.
# Not covered: multisite, users, Composer packages, pruning, metrics plugin, DB locks.
set -euo pipefail

cd /var/www/html

for v in WORDPRESS_DB_HOST WORDPRESS_DB_USER WORDPRESS_DB_PASSWORD WORDPRESS_DB_NAME; do
  [ -n "${!v:-}" ] || { echo "ERROR: $v is not set"; exit 1; }
done

echo "Waiting for database..."
until php -r '
  mysqli_report(MYSQLI_REPORT_OFF);
  $h = getenv("WORDPRESS_DB_HOST"); $p = 3306;
  if (strpos($h, ":") !== false) { [$h, $p] = explode(":", $h, 2); }
  $c = @new mysqli($h, getenv("WORDPRESS_DB_USER"), getenv("WORDPRESS_DB_PASSWORD"), getenv("WORDPRESS_DB_NAME"), (int) $p);
  exit($c->connect_error ? 1 : 0);' 2>/dev/null; do
  echo "Database not ready yet, waiting 5 seconds..."
  sleep 5
done
echo "Database connection established!"

if wp core is-installed 2>/dev/null; then
  echo "WordPress is already installed."
elif [ "${WP_INIT:-false}" = "true" ]; then
  for v in WP_URL WP_ADMIN_USER WP_ADMIN_PASSWORD WP_ADMIN_EMAIL; do
    [ -n "${!v:-}" ] || { echo "ERROR: $v is required when WP_INIT=true"; exit 1; }
  done
  echo "Installing WordPress core..."
  wp core install \
    --url="${WP_URL}" \
    --title="${WP_TITLE:-New Blog}" \
    --admin_user="${WP_ADMIN_USER}" \
    --admin_password="${WP_ADMIN_PASSWORD}" \
    --admin_email="${WP_ADMIN_EMAIL}" \
    --skip-email \
    ${WP_LOCALE:+--locale="${WP_LOCALE}"}
else
  # The chart fails here; for Compose we fall back to the web installer.
  echo "WordPress is not installed and WP_INIT=false."
  echo "Finish the setup with the web installer at ${WP_URL:-the configured URL}."
  exit 0
fi

if [ -n "${WP_TITLE:-}" ] && [ "$(wp option get blogname 2>/dev/null || true)" != "${WP_TITLE}" ]; then
  echo "Updating site title to: ${WP_TITLE}"
  wp option update blogname "${WP_TITLE}"
fi

echo "Disabling WordPress core auto-updates (managed via image tag)..."
for opt in auto_update_core_dev auto_update_core_minor auto_update_core_major; do
  wp option update "$opt" disabled >/dev/null
done

if [ "${WP_INIT:-false}" = "true" ]; then
  if [ -n "${WP_LOCALE:-}" ]; then
    case "$(wp language core list --language="${WP_LOCALE}" --field=status 2>/dev/null || echo uninstalled)" in
      uninstalled) wp language core install "${WP_LOCALE}" --activate ;;
      installed) wp site switch-language "${WP_LOCALE}" ;;
    esac
    if [ "$(wp language core list --language="${WP_LOCALE}" --field=update 2>/dev/null || true)" = "available" ]; then
      wp language core update || true
    fi
  fi

  case "${WP_PERMALINK_STRUCTURE:-}" in
    plain) STRUCTURE="" ;;
    dayAndName) STRUCTURE="/%year%/%monthnum%/%day%/%postname%/" ;;
    monthAndName) STRUCTURE="/%year%/%monthnum%/%postname%/" ;;
    numeric) STRUCTURE="/archives/%post_id%/" ;;
    postName) STRUCTURE="/%postname%/" ;;
    *) STRUCTURE="${WP_PERMALINK_STRUCTURE:-}" ;;
  esac
  if [ "$(wp option get permalink_structure 2>/dev/null || true)" != "$STRUCTURE" ]; then
    echo "Setting permalinks to: ${STRUCTURE:-plain}"
    wp option update permalink_structure "$STRUCTURE" >/dev/null
    wp option delete rewrite_rules >/dev/null 2>&1 || true
  fi

  if [ -n "${WP_ADMIN_FIRSTNAME:-}" ]; then
    wp user meta update "${WP_ADMIN_USER}" first_name "${WP_ADMIN_FIRSTNAME}" >/dev/null
  fi
  if [ -n "${WP_ADMIN_LASTNAME:-}" ]; then
    wp user meta update "${WP_ADMIN_USER}" last_name "${WP_ADMIN_LASTNAME}" >/dev/null
  fi
fi

# Entries: slug, slug@version or a ZIP URL
MODIFIED=false
install_packages() {
  local type="$1"; shift
  local entry slug version
  for entry in "$@"; do
    if [[ "$entry" == *://* ]]; then
      echo "Installing $type from URL: $entry"
      wp "$type" install "$entry" --force
      MODIFIED=true
      continue
    fi
    slug="${entry%@*}"
    version=""
    if [[ "$entry" == *@* ]]; then version="${entry##*@}"; fi
    if ! wp "$type" is-installed "$slug" 2>/dev/null; then
      echo "Installing $type: $slug ${version}"
      wp "$type" install "$slug" ${version:+--version="$version"}
      MODIFIED=true
    elif [ -n "$version" ] && [ "$(wp "$type" get "$slug" --field=version 2>/dev/null)" != "$version" ]; then
      echo "Updating $type $slug to $version"
      wp "$type" install "$slug" --version="$version" --force
      MODIFIED=true
    fi
  done
}

read -r -a PLUGINS <<< "${WP_PLUGINS:-}"
if [ "${#PLUGINS[@]}" -gt 0 ]; then
  install_packages plugin "${PLUGINS[@]}"
  if [ "${WP_PLUGINS_ACTIVATE:-true}" = "true" ]; then
    for entry in "${PLUGINS[@]}"; do
      if [[ "$entry" == *://* ]]; then continue; fi
      slug="${entry%@*}"
      if ! wp plugin is-active "$slug" 2>/dev/null; then
        wp plugin activate "$slug"
        MODIFIED=true
      fi
    done
  fi
fi

read -r -a THEMES <<< "${WP_THEMES:-}"
if [ "${#THEMES[@]}" -gt 0 ]; then
  install_packages theme "${THEMES[@]}"
fi
if [ -n "${WP_THEME_ACTIVE:-}" ] && ! wp theme is-active "${WP_THEME_ACTIVE}" 2>/dev/null; then
  wp theme activate "${WP_THEME_ACTIVE}"
fi

if wp plugin is-active redis-cache 2>/dev/null; then
  echo "Enabling redis-cache object cache..."
  wp redis update-dropin 2>/dev/null || echo "Warning: redis-cache drop-in update failed"
  wp redis enable 2>/dev/null || echo "Warning: redis-cache enable failed"
fi

if [ -s /custom-init.sh ]; then
  echo "Running custom init commands..."
  bash /custom-init.sh
fi

if [ "$MODIFIED" = "true" ]; then
  wp rewrite flush
fi

echo "Init script completed successfully!"
