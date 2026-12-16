#!/bin/bash
# Port of charts/wordpress/templates/_init-script.tpl (runs in wordpress:cli as www-data).
# Covers: DB wait, core install, multisite (convert, sites, prune), title, core auto-update
# disable, language, permalinks, admin name, users, plugins/themes (wordpress.org, ZIP URL,
# Composer), activation (site/network/per-site), auto-updates, pruning, metrics plugin,
# redis-cache / memcached drop-ins and custom commands.
# Not covered: DB locks for concurrent pods (single container in Compose).
set -euo pipefail
if [ "${DEBUG:-false}" = "true" ]; then set -x; fi

cd /var/www/html

# *_FILE variants (equivalent of wordpress.init.existingSecret)
for v in WP_ADMIN_USER WP_ADMIN_PASSWORD WP_ADMIN_EMAIL; do
  f="${v}_FILE"
  if [ -n "${!f:-}" ]; then
    printf -v "$v" '%s' "$(cat "${!f}")"
    export "${v?}"
  fi
done

TABLE_PREFIX="${WORDPRESS_TABLE_PREFIX:-wp_}"
MODIFIED=false

WP_URL="${WP_URL:-}"
if [ -n "$WP_URL" ] && [[ "$WP_URL" != http://* ]] && [[ "$WP_URL" != https://* ]]; then
  WP_URL="http://${WP_URL}"
fi
WP_URL="${WP_URL%/}"
URL_SCHEME="${WP_URL%%://*}"
URL_HOST="${WP_URL#*://}"
URL_HOST="${URL_HOST%%/*}"
MULTISITE=false
if [ "${WP_INIT:-false}" = "true" ] && [ "${WP_MULTISITE_ENABLED:-false}" = "true" ]; then
  MULTISITE=true
fi

# ---------------------------------------------------------------------------
# Database
# ---------------------------------------------------------------------------
echo "Waiting for database..."
until php -r '
  function env_or_file($n) {
    $f = getenv($n . "_FILE");
    return ($f !== false && $f !== "") ? trim(file_get_contents($f)) : (string) getenv($n);
  }
  mysqli_report(MYSQLI_REPORT_OFF);
  $h = env_or_file("WORDPRESS_DB_HOST"); $p = 3306;
  if (strpos($h, ":") !== false) { [$h, $p] = explode(":", $h, 2); }
  $c = @new mysqli($h, env_or_file("WORDPRESS_DB_USER"), env_or_file("WORDPRESS_DB_PASSWORD"),
    env_or_file("WORDPRESS_DB_NAME"), (int) $p);
  exit($c->connect_error ? 1 : 0);' 2>/dev/null; do
  echo "Database not ready yet, waiting 5 seconds..."
  sleep 5
done
echo "Database connection established!"

table_exists() {
  wp db query "SHOW TABLES LIKE '${TABLE_PREFIX}$1';" --skip-column-names 2>/dev/null | grep -q "${TABLE_PREFIX}$1"
}

# wp-cli has no memcached extension: hide a memcached drop-in while running
DROPIN=wp-content/object-cache.php
DROPIN_DISABLED=wp-content/object-cache.php.compose-disabled
if [ "${CACHE_BACKEND:-}" = "memcached" ] && [ -f "$DROPIN" ] && ! php -m | grep -qi '^memcached$'; then
  echo "Temporarily disabling object-cache.php for wp-cli..."
  mv "$DROPIN" "$DROPIN_DISABLED"
fi
restore_dropin() {
  if [ -f "$DROPIN_DISABLED" ] && [ ! -f "$DROPIN" ]; then mv "$DROPIN_DISABLED" "$DROPIN"; fi
}
trap restore_dropin EXIT

# ---------------------------------------------------------------------------
# Installation
# ---------------------------------------------------------------------------
if [ "${WP_INIT:-false}" = "true" ]; then
  if table_exists options && wp core is-installed 2>/dev/null; then
    echo "WordPress is already installed."
  else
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
    table_exists options || { echo "ERROR: WordPress installation failed"; exit 1; }
  fi

  if [ "$MULTISITE" = "true" ] && ! table_exists sitemeta; then
    echo "Converting WordPress to multisite..."
    if [ "${WP_MULTISITE_SUBDOMAIN:-false}" = "true" ]; then
      wp core multisite-convert --subdomains
    else
      wp core multisite-convert
    fi
    table_exists sitemeta || { echo "ERROR: multisite conversion failed"; exit 1; }
  fi
elif ! table_exists options; then
  # The chart fails here; in Compose the web installer can finish the setup instead.
  echo "WordPress is not installed and WP_INIT=false."
  echo "Finish the setup with the web installer at ${WP_URL:-the configured URL}."
  exit 0
fi

if [ -n "${WP_TITLE:-}" ] && [ "$(wp option get blogname 2>/dev/null || true)" != "${WP_TITLE}" ]; then
  echo "Updating site title to: ${WP_TITLE}"
  wp option update blogname "${WP_TITLE}" >/dev/null
fi

# ---------------------------------------------------------------------------
# Multisite network and sites
# ---------------------------------------------------------------------------
site_url() {
  if [ "${WP_MULTISITE_SUBDOMAIN:-false}" = "true" ]; then
    echo "${URL_SCHEME}://$1.${URL_HOST}"
  else
    echo "${WP_URL}/$1"
  fi
}

wp_site() {
  local site="$1"; shift
  if [ "$MULTISITE" = "true" ]; then wp --url="$(site_url "$site")" "$@"; else wp "$@"; fi
}

# Prints "blog_id slug" for every site except the main site
list_sites() {
  if [ "${WP_MULTISITE_SUBDOMAIN:-false}" = "true" ]; then
    wp db query "SELECT blog_id, SUBSTRING_INDEX(domain, '.', 1) FROM ${TABLE_PREFIX}blogs WHERE blog_id <> 1;" --skip-column-names 2>/dev/null
  else
    wp db query "SELECT blog_id, TRIM(BOTH '/' FROM path) FROM ${TABLE_PREFIX}blogs WHERE blog_id <> 1;" --skip-column-names 2>/dev/null
  fi | tr '\t' ' '
}

site_id() {
  list_sites | awk -v s="$1" '$2 == s { print $1; exit }'
}

valid_slug() {
  [[ "$1" =~ ^[a-z0-9-]+$ ]] || { echo "Warning: invalid site name '$1' (use a-z, 0-9, -)"; return 1; }
}

if [ "$MULTISITE" = "true" ] && table_exists sitemeta; then
  NETWORK_TITLE="${WP_MULTISITE_TITLE:-${WP_TITLE:-}}"
  if [ -n "$NETWORK_TITLE" ] && [ "$(wp network meta get 1 site_name 2>/dev/null || true)" != "$NETWORK_TITLE" ]; then
    echo "Updating network title to: ${NETWORK_TITLE}"
    wp network meta update 1 site_name "$NETWORK_TITLE" >/dev/null
  fi

  SITE_NAMES=()
  if [ -n "${WP_MULTISITE_SITES:-}" ]; then
    SITES_DATA=$(php -r '
      $sites = json_decode(getenv("WP_MULTISITE_SITES"), true);
      if (!is_array($sites)) { fwrite(STDERR, "ERROR: WP_MULTISITE_SITES is not a JSON array\n"); exit(1); }
      $b = function ($v, $d) { return $v === null ? $d : (filter_var($v, FILTER_VALIDATE_BOOLEAN) ? "true" : "false"); };
      foreach ($sites as $s) {
        if (empty($s["name"])) continue;
        echo implode("\t", [strtolower($s["name"]), str_replace("\t", " ", $s["title"] ?? $s["name"]),
          $b($s["private"] ?? null, "false"), $b($s["active"] ?? null, "true"),
          $b($s["archived"] ?? null, "false"), strtolower($s["previousName"] ?? "")]), "\n";
      }')
    while IFS=$'\t' read -r SLUG TITLE PRIVATE ACTIVE ARCHIVED PREVIOUS; do
      [ -n "$SLUG" ] || continue
      valid_slug "$SLUG" || continue
      SITE_NAMES+=("$SLUG")
      ID=$(site_id "$SLUG")
      if [ -z "$ID" ] && [ -n "$PREVIOUS" ] && valid_slug "$PREVIOUS"; then
        ID=$(site_id "$PREVIOUS")
        if [ -n "$ID" ]; then
          echo "Renaming site '${PREVIOUS}' to '${SLUG}' (blog_id ${ID})"
          if [ "${WP_MULTISITE_SUBDOMAIN:-false}" = "true" ]; then
            wp db query "UPDATE ${TABLE_PREFIX}blogs SET domain='${SLUG}.${URL_HOST}' WHERE blog_id=${ID};"
          else
            wp db query "UPDATE ${TABLE_PREFIX}blogs SET path='/${SLUG}/' WHERE blog_id=${ID};"
          fi
          NEW_URL=$(site_url "$SLUG")
          wp db query "UPDATE ${TABLE_PREFIX}${ID}_options SET option_value='${NEW_URL}' WHERE option_name IN ('siteurl','home');"
        fi
      fi
      if [ -z "$ID" ]; then
        echo "Creating site: ${SLUG}"
        ID=$(wp site create --slug="$SLUG" --title="$TITLE" --email="${WP_ADMIN_EMAIL:-}" --porcelain) \
          || { echo "ERROR: failed to create site ${SLUG}"; continue; }
      fi
      wp_site "$SLUG" option update blogname "$TITLE" >/dev/null 2>&1 || true
      if [ "$PRIVATE" = "true" ]; then wp site private "$ID" >/dev/null 2>&1 || true; else wp site public "$ID" >/dev/null 2>&1 || true; fi
      if [ "$ARCHIVED" = "true" ]; then wp site archive "$ID" >/dev/null 2>&1 || true; else wp site unarchive "$ID" >/dev/null 2>&1 || true; fi
      if [ "$ACTIVE" = "false" ]; then wp site deactivate "$ID" >/dev/null 2>&1 || true; else wp site activate "$ID" >/dev/null 2>&1 || true; fi
    done <<< "$SITES_DATA"
  fi

  if [ "${WP_MULTISITE_PRUNE:-false}" = "true" ]; then
    while read -r ID SLUG; do
      [ -n "${ID:-}" ] || continue
      if ! printf '%s\n' "${SITE_NAMES[@]}" | grep -qx "$SLUG"; then
        echo "Pruning site ${SLUG} (blog_id ${ID})"
        wp site delete "$ID" --yes
      fi
    done <<< "$(list_sites)"
  fi
fi

# ---------------------------------------------------------------------------
# Core configuration
# ---------------------------------------------------------------------------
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

  case "${WP_PERMALINK_STRUCTURE-postName}" in
    plain) STRUCTURE="" ;;
    dayAndName) STRUCTURE="/%year%/%monthnum%/%day%/%postname%/" ;;
    monthAndName) STRUCTURE="/%year%/%monthnum%/%postname%/" ;;
    numeric) STRUCTURE="/archives/%post_id%/" ;;
    postName) STRUCTURE="/%postname%/" ;;
    *) STRUCTURE="${WP_PERMALINK_STRUCTURE}" ;;
  esac
  if [ -n "${WP_PERMALINK_STRUCTURE-postName}" ] && [ "$(wp option get permalink_structure 2>/dev/null || true)" != "$STRUCTURE" ]; then
    echo "Setting permalinks to: ${STRUCTURE:-plain}"
    wp option update permalink_structure "$STRUCTURE" >/dev/null
    wp option delete rewrite_rules >/dev/null 2>&1 || true
  fi

  set_admin_meta() {
    if [ -n "$2" ] && [ "$(wp user meta get "${WP_ADMIN_USER}" "$1" 2>/dev/null || true)" != "$2" ]; then
      wp user meta update "${WP_ADMIN_USER}" "$1" "$2" >/dev/null
    fi
  }
  set_admin_meta first_name "${WP_ADMIN_FIRSTNAME:-}"
  set_admin_meta last_name "${WP_ADMIN_LASTNAME:-}"
fi

# ---------------------------------------------------------------------------
# Users (wordpress.users)
# ---------------------------------------------------------------------------
if [ -n "${WP_USERS:-}" ]; then
  USERS_DATA=$(php -r '
    $users = json_decode(getenv("WP_USERS"), true);
    if (!is_array($users)) { fwrite(STDERR, "ERROR: WP_USERS is not a JSON array\n"); exit(1); }
    foreach ($users as $u) {
      if (empty($u["username"]) || empty($u["email"])) continue;
      $sites = [];
      foreach ($u["sites"] ?? [] as $s) { if (!empty($s["name"])) $sites[] = $s["name"] . ":" . ($s["role"] ?? "subscriber"); }
      echo implode("\t", array_map(function ($v) { return str_replace("\t", " ", (string) $v); }, [
        $u["username"], $u["email"], $u["displayname"] ?? "", $u["firstname"] ?? "", $u["lastname"] ?? "",
        $u["role"] ?? "subscriber", !empty($u["sendEmail"]) ? "true" : "false",
        !empty($u["superAdmin"]) ? "true" : "false", implode(",", $sites)])), "\n";
    }')
  EXISTING_USERS=$(wp user list --field=user_login 2>/dev/null || true)
  while IFS=$'\t' read -r U_NAME U_EMAIL U_DISPLAY U_FIRST U_LAST U_ROLE U_SEND U_SUPER U_SITES; do
    [ -n "$U_NAME" ] || continue
    if ! grep -qx "$U_NAME" <<< "$EXISTING_USERS"; then
      echo "Creating user ${U_NAME}..."
      ARGS=(--role="$U_ROLE")
      if [ -n "$U_DISPLAY" ]; then ARGS+=(--display_name="$U_DISPLAY"); fi
      if [ -n "$U_FIRST" ]; then ARGS+=(--first_name="$U_FIRST"); fi
      if [ -n "$U_LAST" ]; then ARGS+=(--last_name="$U_LAST"); fi
      if [ "$U_SEND" = "true" ]; then ARGS+=(--send-email); fi
      wp user create "$U_NAME" "$U_EMAIL" "${ARGS[@]}" --porcelain >/dev/null
    fi
    if [ "$MULTISITE" = "true" ]; then
      if [ "$U_SUPER" = "true" ] && ! wp super-admin list 2>/dev/null | grep -qx "$U_NAME"; then
        wp super-admin add "$U_NAME" || echo "Warning: could not grant super-admin to ${U_NAME}"
      fi
      IFS=',' read -r -a U_SITE_LIST <<< "$U_SITES"
      for entry in "${U_SITE_LIST[@]}"; do
        wp_site "${entry%%:*}" user set-role "$U_NAME" "${entry#*:}" >/dev/null 2>&1 \
          || echo "Warning: could not assign ${U_NAME} to site ${entry%%:*}"
      done
    fi
  done <<< "$USERS_DATA"
fi

# ---------------------------------------------------------------------------
# Package parsing (plugins/themes)
# ---------------------------------------------------------------------------
# Accepts a JSON array (same keys as wordpress.plugins / wordpress.themes) or a
# space-separated shorthand list of slug, slug@version, vendor/package[@version] or ZIP URL.
# Output (tab-separated): kind slug spec version activate autoupdate network sites
parse_packages() {
  PKGS="$1" DEF_ACTIVATE="$2" DEF_AUTOUPDATE="$3" php -r '
    $raw = trim((string) getenv("PKGS"));
    if ($raw === "") exit(0);
    if ($raw[0] === "[") {
      $list = json_decode($raw, true);
      if (!is_array($list)) { fwrite(STDERR, "ERROR: invalid JSON package list\n"); exit(1); }
    } else {
      $list = [];
      foreach (preg_split("/\s+/", $raw) as $e) {
        $v = "";
        if (!preg_match("#^https?://#", $e) && strpos($e, "@") !== false) { [$e, $v] = explode("@", $e, 2); }
        $list[] = ["name" => $e, "version" => $v, "activate" => getenv("DEF_ACTIVATE") === "true",
          "autoupdate" => getenv("DEF_AUTOUPDATE") === "true"];
      }
    }
    $flag = function ($p, $k) { return !array_key_exists($k, $p) ? "" : (filter_var($p[$k], FILTER_VALIDATE_BOOLEAN) ? "true" : "false"); };
    foreach ($list as $p) {
      if (is_string($p)) $p = ["name" => $p];
      if (empty($p["name"])) continue;
      $name = $p["name"];
      $source = $p["source"] ?? "";
      $version = (string) ($p["version"] ?? "");
      if ($version === "latest") $version = "";
      if (preg_match("#^https?://#", $source ?: $name)) {
        $kind = "url"; $spec = $source ?: $name;
        $slug = $p["slug"] ?? ($source ? $name : basename(parse_url($spec, PHP_URL_PATH), ".zip"));
      } elseif (strpos($name, "/") !== false) {
        $kind = "composer"; $spec = strtolower($name); $slug = substr($spec, strrpos($spec, "/") + 1);
      } else {
        $kind = "wporg"; $spec = $slug = strtolower($name);
      }
      $network = $flag($p, "networkActivate") ?: $flag($p, "networkEnable");
      echo implode("\t", [$kind, strtolower($slug), $spec, $version, $flag($p, "activate"),
        $flag($p, "autoupdate"), $network, implode(",", $p["sites"] ?? [])]), "\n";
    }'
}

# ---------------------------------------------------------------------------
# Composer (wordpress.composer.repositories, vendor/package entries)
# ---------------------------------------------------------------------------
export COMPOSER_HOME="${COMPOSER_HOME:-/tmp/.composer}"
export PATH="/tmp:$PATH"
ensure_composer() {
  if command -v composer >/dev/null 2>&1; then return 0; fi
  echo "Installing Composer..."
  php -r "copy('https://getcomposer.org/installer', '/tmp/composer-setup.php');"
  EXPECTED=$(php -r 'echo file_get_contents("https://composer.github.io/installer.sig");')
  ACTUAL=$(php -r "echo hash_file('sha384', '/tmp/composer-setup.php');")
  [ "$EXPECTED" = "$ACTUAL" ] || { echo "ERROR: invalid Composer installer checksum"; exit 1; }
  php /tmp/composer-setup.php --quiet --install-dir=/tmp --filename=composer
  rm -f /tmp/composer-setup.php
  mkdir -p "$COMPOSER_HOME"
}

setup_composer_json() {
  COMPOSER_REPOSITORIES="${COMPOSER_REPOSITORIES:-[]}" php -r '
    $file = "composer.json";
    $json = is_file($file) ? json_decode(file_get_contents($file), true) : null;
    if (!is_array($json)) {
      $json = ["name" => "wordpress/site", "description" => "WordPress site managed by Docker Compose",
        "type" => "project", "require" => new stdClass(),
        "extra" => ["installer-paths" => [
          "wp-content/plugins/{\$name}/" => ["type:wordpress-plugin"],
          "wp-content/themes/{\$name}/" => ["type:wordpress-theme"]]]];
    }
    $custom = json_decode(getenv("COMPOSER_REPOSITORIES"), true);
    $json["repositories"] = array_merge([["type" => "composer", "url" => "https://wpackagist.org"]],
      is_array($custom) ? $custom : []);
    $json["config"]["allow-plugins"]["composer/installers"] = true;
    file_put_contents($file, json_encode($json, JSON_PRETTY_PRINT | JSON_UNESCAPED_SLASHES) . "\n");'
  if ! composer show composer/installers >/dev/null 2>&1; then
    composer require composer/installers --no-interaction --quiet
  fi
}

COMPOSER_REQUIRES=()
COMPOSER_KEEP=()

# ---------------------------------------------------------------------------
# Plugins / themes
# ---------------------------------------------------------------------------
# install_packages <plugin|theme> <parsed data>; fills KEEP_<type> and activation lists
install_packages() {
  local type="$1" data="$2"
  local kind slug spec version activate autoupdate network sites current
  while IFS=$'\t' read -r kind slug spec version activate autoupdate network sites; do
    [ -n "${kind:-}" ] || continue
    case "$kind" in
      url)
        if [ -z "$slug" ] || ! wp "$type" is-installed "$slug" 2>/dev/null; then
          echo "Installing $type from URL: $spec"
          wp "$type" install "$spec" --force || echo "Warning: failed to install $spec"
          MODIFIED=true
        fi
        ;;
      composer)
        COMPOSER_KEEP+=("$spec")
        if ! grep -q "\"$spec\"" composer.json 2>/dev/null || ! wp "$type" is-installed "$slug" 2>/dev/null \
          || { [ -z "$version" ] && [ "$autoupdate" = "true" ]; }; then
          COMPOSER_REQUIRES+=("${spec}${version:+:$version}")
        fi
        ;;
      wporg)
        if ! wp "$type" is-installed "$slug" 2>/dev/null; then
          echo "Installing $type: $slug ${version}"
          wp "$type" install "$slug" ${version:+--version="$version"}
          MODIFIED=true
        elif [ -n "$version" ]; then
          current=$(wp "$type" get "$slug" --field=version 2>/dev/null || true)
          if [ "$current" != "$version" ]; then
            echo "Changing $type $slug from ${current:-unknown} to $version"
            wp "$type" install "$slug" --version="$version" --force
            MODIFIED=true
          fi
        fi
        ;;
    esac
  done <<< "$data"
}

# configure_packages <plugin|theme> <parsed data>
configure_packages() {
  local type="$1" data="$2"
  local kind slug spec version activate autoupdate network sites site
  local -a autoupdates=() site_list=()
  while IFS=$'\t' read -r kind slug spec version activate autoupdate network sites; do
    [ -n "${kind:-}" ] && [ -n "$slug" ] || continue
    if ! wp "$type" is-installed "$slug" 2>/dev/null; then
      echo "Warning: $type $slug is not installed, skipping configuration"
      continue
    fi
    if [ "$autoupdate" = "true" ]; then
      if [ -n "$version" ]; then
        echo "Note: auto-update skipped for $slug (fixed version)"
      else
        autoupdates+=("$slug")
      fi
    fi
    if [ "$type" = "plugin" ]; then
      if [ "$slug" = "memcached" ]; then
        # Used as drop-in only (like the chart)
        wp plugin deactivate memcached >/dev/null 2>&1 || true
      elif [ "$MULTISITE" = "true" ] && [ "${network:-}" = "true" ] && [ -z "$sites" ]; then
        if ! wp plugin is-active "$slug" --network 2>/dev/null; then
          wp plugin activate "$slug" --network && MODIFIED=true
        fi
      elif [ "$activate" = "true" ]; then
        if ! wp plugin is-active "$slug" 2>/dev/null; then wp plugin activate "$slug" && MODIFIED=true; fi
      elif [ "$activate" = "false" ]; then
        if wp plugin is-active "$slug" 2>/dev/null; then wp plugin deactivate "$slug" && MODIFIED=true; fi
      fi
    else
      if [ "$MULTISITE" = "true" ] && [ "${network:-true}" != "false" ]; then
        wp theme enable "$slug" --network >/dev/null 2>&1 || true
      fi
      if [ "$activate" = "true" ]; then THEME_TO_ACTIVATE="$slug"; fi
    fi
    if [ "$MULTISITE" = "true" ] && [ -n "$sites" ]; then
      IFS=',' read -r -a site_list <<< "$sites"
      for site in "${site_list[@]}"; do
        if [ "$type" = "plugin" ]; then
          wp_site "$site" plugin is-active "$slug" 2>/dev/null || wp_site "$site" plugin activate "$slug" \
            || echo "Warning: could not activate $slug on site $site"
        else
          wp_site "$site" theme activate "$slug" >/dev/null || echo "Warning: could not activate $slug on site $site"
        fi
      done
    fi
  done <<< "$data"
  if [ "$type" = "plugin" ]; then autoupdates+=("${METRICS_AUTOUPDATE[@]}"); fi
  if [ ${#autoupdates[@]} -gt 0 ]; then
    # Full replace, like the chart: only listed packages auto-update
    wp "$type" auto-updates disable --all >/dev/null 2>&1 || true
    wp "$type" auto-updates enable "${autoupdates[@]}" >/dev/null
  fi
}

PLUGINS_DATA=$(parse_packages "${WP_PLUGINS:-}" "${WP_PLUGINS_ACTIVATE:-true}" "${WP_PLUGINS_AUTOUPDATE:-false}")
THEMES_DATA=$(parse_packages "${WP_THEMES:-}" "false" "${WP_THEMES_AUTOUPDATE:-false}")
THEME_TO_ACTIVATE=""

# Metrics plugin (metrics.wordpress.*)
METRICS_PLUGIN=""
METRICS_AUTOUPDATE=()
if [ "${METRICS_WORDPRESS_ENABLED:-false}" = "true" ] && [ "${METRICS_WORDPRESS_INSTALL_PLUGIN:-true}" = "true" ]; then
  METRICS_PLUGIN="${METRICS_WORDPRESS_PLUGIN_NAME:-slymetrics}"
  if ! wp plugin is-installed "$METRICS_PLUGIN" 2>/dev/null; then
    echo "Installing metrics plugin: $METRICS_PLUGIN"
    wp plugin install "$METRICS_PLUGIN"
    MODIFIED=true
  fi
  if [ "$MULTISITE" = "true" ] && [ "${METRICS_WORDPRESS_NETWORK_ACTIVATE:-true}" = "true" ]; then
    wp plugin is-active "$METRICS_PLUGIN" --network 2>/dev/null || wp plugin activate "$METRICS_PLUGIN" --network
  else
    wp plugin is-active "$METRICS_PLUGIN" 2>/dev/null || wp plugin activate "$METRICS_PLUGIN"
  fi
  if [ "${METRICS_WORDPRESS_AUTOUPDATE:-true}" = "true" ]; then METRICS_AUTOUPDATE=("$METRICS_PLUGIN"); fi
fi

install_packages plugin "$PLUGINS_DATA"
install_packages theme "$THEMES_DATA"

if [ ${#COMPOSER_REQUIRES[@]} -gt 0 ] || { [ -f composer.json ] && [ "${WP_PLUGINS_PRUNE:-false}" = "true" ]; }; then
  ensure_composer
  setup_composer_json
  if [ ${#COMPOSER_REQUIRES[@]} -gt 0 ]; then
    echo "Installing Composer packages: ${COMPOSER_REQUIRES[*]}"
    composer require "${COMPOSER_REQUIRES[@]}" --no-interaction
    MODIFIED=true
  fi
fi

configure_packages plugin "$PLUGINS_DATA"
configure_packages theme "$THEMES_DATA"
if [ "${#METRICS_AUTOUPDATE[@]}" -gt 0 ] && [ -z "$PLUGINS_DATA" ]; then
  wp plugin auto-updates enable "${METRICS_AUTOUPDATE[@]}" >/dev/null || true
fi

THEME_TO_ACTIVATE="${WP_THEME_ACTIVE:-$THEME_TO_ACTIVATE}"
if [ -n "$THEME_TO_ACTIVATE" ] && ! wp theme is-active "$THEME_TO_ACTIVATE" 2>/dev/null; then
  echo "Activating theme: $THEME_TO_ACTIVATE"
  wp theme activate "$THEME_TO_ACTIVATE"
fi

slugs_of() { cut -f2 <<< "$1" | sed '/^$/d'; }

if [ "${WP_PLUGINS_PRUNE:-false}" = "true" ]; then
  KEEP=$( { slugs_of "$PLUGINS_DATA"; echo "slymetrics"; if [ -n "$METRICS_PLUGIN" ]; then echo "$METRICS_PLUGIN"; fi; } | paste -sd, -)
  echo "Pruning plugins not in WP_PLUGINS (keeping: ${KEEP})..."
  wp plugin delete --all --exclude="$KEEP" || true
  if [ -f composer.json ]; then
    for pkg in $(php -r '$j = json_decode(file_get_contents("composer.json"), true); echo implode(" ", array_keys($j["require"] ?? []));'); do
      if [ "$pkg" = "composer/installers" ]; then continue; fi
      if ! printf '%s\n' "${COMPOSER_KEEP[@]}" | grep -qx "$pkg"; then
        composer remove "$pkg" --no-interaction --quiet || echo "Warning: could not remove $pkg"
      fi
    done
  fi
  MODIFIED=true
fi

if [ "${WP_THEMES_PRUNE:-false}" = "true" ]; then
  KEEP_THEMES=$(slugs_of "$THEMES_DATA")
  ACTIVE_THEME=$(wp theme list --status=active --field=name 2>/dev/null | head -n1 || true)
  if [ -n "$ACTIVE_THEME" ] && ! grep -qx "$ACTIVE_THEME" <<< "$KEEP_THEMES"; then
    for t in $KEEP_THEMES; do
      if wp theme is-installed "$t" 2>/dev/null; then
        echo "Activating fallback theme: $t"
        wp theme activate "$t" && ACTIVE_THEME="$t"
        break
      fi
    done
  fi
  for t in $(wp theme list --field=name 2>/dev/null); do
    if ! grep -qx "$t" <<< "$KEEP_THEMES" && [ "$t" != "$ACTIVE_THEME" ]; then
      echo "Pruning theme: $t"
      wp theme delete "$t" || true
    fi
  done
fi

# ---------------------------------------------------------------------------
# Object cache drop-ins
# ---------------------------------------------------------------------------
if wp plugin is-active redis-cache 2>/dev/null || wp plugin is-active redis-cache --network 2>/dev/null; then
  echo "Enabling redis-cache object cache..."
  wp redis update-dropin 2>/dev/null || echo "Warning: redis-cache drop-in update failed"
  wp redis enable 2>/dev/null || echo "Warning: redis-cache enable failed"
fi
# The memcached drop-in itself is installed by wordpress-memcached-ext (needs the PHP extension).

# ---------------------------------------------------------------------------
# Custom commands (wordpress.init.customInitScript / customInitConfigMap)
# ---------------------------------------------------------------------------
if [ -n "${WP_INIT_CUSTOM_COMMANDS:-}" ]; then
  echo "Running WP_INIT_CUSTOM_COMMANDS..."
  eval "${WP_INIT_CUSTOM_COMMANDS}"
fi
if [ -s /custom-init.sh ]; then
  echo "Running custom init script..."
  bash /custom-init.sh
fi

if [ "$MODIFIED" = "true" ]; then
  wp rewrite flush
fi

echo "Init script completed successfully!"
