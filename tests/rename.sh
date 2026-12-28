#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf -- "$tmp"' EXIT
(
  unset SITEKIT_WEB_ROOT SITEKIT_SITE_ROOT SITEKIT_BACKUP_DIR SITEKIT_PUBLIC_IPV4 SITEKIT_INSTALL_PATH SITEKIT_MIGRATION_LOG_DIR SITEKIT_UPDATE_URL
  export SITEBAK_WEB_ROOT="$tmp/web" SITEBAK_BACKUP_DIR="$tmp/backups" SITEBAK_INSTALL_PATH="$tmp/kk"
  export SITEBAK_PUBLIC_IPV4=203.0.113.10 SITEBAK_MIGRATION_LOG_DIR="$tmp/logs"
  export SITEBAK_UPDATE_URL=https://raw.githubusercontent.com/hajimi2024/ldnmp-sitebak/main/sitebak.sh
  source ./sitekit.sh
  [[ $WEB_ROOT == "$tmp/web" && $BACKUP_DIR == "$tmp/backups" && $INSTALL_PATH == "$tmp/kk" ]]
  [[ $UPDATE_URL == https://raw.githubusercontent.com/hajimi2024/ldnmp-sitekit/main/sitekit.sh ]]
  [[ $(get_public_ipv4) == 203.0.113.10 ]]
  mkdir -p "$tmp/logs"
  echo 'legacy record' > "$tmp/logs/legacy.log"
  show_recent_migration_log | grep -F 'legacy record' >/dev/null
  export SITEKIT_BACKUP_DIR="$tmp/new" SITEKIT_PUBLIC_IPV4=203.0.113.11
  source ./sitekit.sh
  [[ $BACKUP_DIR == "$tmp/new" && $(get_public_ipv4) == 203.0.113.11 ]]
  DB_HOST=mysql
  write_manifest "$tmp/manifest" example.com date "$tmp/web" db 0 0
  [[ $(manifest_string_once "$tmp/manifest" tool) == sitekit ]]
)
# Optional local checkout paths enable a real 0.7.74 -> 0.7.75 -> SiteKit upgrade without network access.
if [[ $# == 2 ]]; then
  prior=$(realpath "$1")
  bridge=$(realpath "$2")
  current="$PWD/sitekit.sh"
  cp "$prior" "$tmp/kk"
  export SITEBAK_INSTALL_PATH="$tmp/kk"
  unset SITEKIT_INSTALL_PATH SITEKIT_UPDATE_URL SITEBAK_UPDATE_URL
  curl() {
    local args="$*" out=''
    if [[ $args == *'/commits/main?'* ]]; then
      printf '%040d' 1
      return
    fi
    while (($#)); do
      if [[ $1 == -o ]]; then out=$2; break; fi
      shift
    done
    [[ $out == "$TMPDIR/"* ]] || return 1
    case "$args" in
      *'/ldnmp-sitebak/'*'/sitebak.sh '*) cp "$bridge" "$out" ;;
      *'/ldnmp-sitebak/contents/sitekit.sh?ref='*) cp "$current" "$out"; printf 200 ;;
      *'/ldnmp-sitekit/'*'/sitekit.sh '*) cp "$current" "$out" ;;
      *) return 22 ;;
    esac
  }
  export TMPDIR="$tmp"
  for expected in "$bridge" "$current" "$current"; do
    (source "$tmp/kk"; update_self)
    cmp "$expected" "$tmp/kk"
    [[ -x $tmp/kk ]]
  done
fi
echo 'PASS: legacy settings, precedence, logs, manifest and requested upgrade checks'
