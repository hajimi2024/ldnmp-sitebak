#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname "$0")/.."
source ./sitebak.sh
fixture=$(mktemp -d)
trap 'rm -rf -- "$fixture"' EXIT
INSTALL_PATH="$fixture/kk"
default=$UPDATE_URL
sha=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
cmp <(sed -n '/^download_sitebak()/,/^# 下载函数结束/p' install.sh) <(sed -n '/^download_sitebak()/,/^# 下载函数结束/p' sitebak.sh)
cmp <(sed -n '/^($/,/^)$/p' README.md) <(sed -n '/^($/,/^)$/p' docs/INSTALL.md)
sleep() { [[ $1 == 2 ]] || return 1; printf S >> "$fixture/trace"; }
curl() {
  local args="$*" out="${!#}"
  case "$args" in
    *'/commits/main?'*)
      printf M >> "$fixture/trace"
      [[ $args == *'application/vnd.github.sha'* ]] || return 1
      if [[ $scenario == badref ]]; then echo invalid; else echo "$sha"; fi
      return 0 ;;
    *"api.github.com/repos/hajimi2024/ldnmp-sitebak/contents/sitekit.sh?ref=$sha "*)
      if [[ $scenario == renamed ]]; then
        sed 's/^APP_NAME=.*/APP_NAME="LDNMP WordPress 站点管理工具"/' sitebak.sh > "$out"
        printf 200
      elif [[ $scenario == corrupt ]]; then
        printf 'invalid\n' > "$out"
        printf 200
      else
        printf 404
        return 22
      fi
      return 0 ;;
    *"raw.githubusercontent.com/hajimi2024/ldnmp-sitebak/$sha/sitebak.sh "*)
      printf R >> "$fixture/trace"
      case "$scenario" in
        direct) ;;
        retry) [[ $(<"$fixture/trace") == MRSR ]] || return 22 ;;
        partial) head -n 8 sitebak.sh > "$out"; return 0 ;;
        *) echo partial > "$out"; return 22 ;;
      esac ;;
    *"api.github.com/repos/hajimi2024/ldnmp-sitebak/contents/sitebak.sh?ref=$sha "*)
      printf A >> "$fixture/trace"
      [[ $args == *'application/vnd.github.raw+json'* && ! -s "$out" ]] || return 1
      [[ $scenario != fail ]] || return 22
      if [[ $scenario == invalid ]]; then echo '<html>' > "$out"; return 0; fi ;;
    *'https://example.invalid/kk '*) printf C >> "$fixture/trace"; return 22 ;;
    *) printf X >> "$fixture/trace"; return 1 ;;
  esac
  cp sitebak.sh "$out"
}
for scenario in direct retry fallback partial fail invalid badref custom renamed corrupt; do
  UPDATE_URL=$default
  [[ $scenario != custom ]] || UPDATE_URL=https://example.invalid/kk
  : > "$fixture/trace"
  echo original > "$INSTALL_PATH"
  rc=0
  ( set -e; update_self ) > "$fixture/log" 2>&1 || rc=$?
  case "$scenario" in
    direct) expected=MR ;;
    retry) expected=MRSR ;;
    renamed|corrupt|badref) expected=M ;;
    custom) expected=C ;;
    *) expected=MRSRA ;;
  esac
  [[ $(<"$fixture/trace") == "$expected" ]]
  case "$scenario" in
    renamed) [[ $rc == 0 ]] && grep -Fxq 'APP_NAME="LDNMP WordPress 站点管理工具"' "$INSTALL_PATH" ;;
    corrupt|fail|invalid|badref|custom) [[ $rc != 0 && $(<"$INSTALL_PATH") == original ]] ;;
    *) [[ $rc == 0 && -x $INSTALL_PATH ]]; cmp sitebak.sh "$INSTALL_PATH" ;;
  esac
done
echo 'PASS: retry timing, fixed commit, API fallback, validation and old script preservation'
