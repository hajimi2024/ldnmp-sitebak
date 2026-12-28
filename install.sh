#!/usr/bin/env bash
set -Eeuo pipefail

INSTALL_PATH="${SITEKIT_INSTALL_PATH:-${SITEBAK_INSTALL_PATH:-/usr/local/bin/kk}}"
DOWNLOAD_URL="${SITEKIT_UPDATE_URL:-${SITEBAK_UPDATE_URL:-https://raw.githubusercontent.com/hajimi2024/ldnmp-sitekit/main/sitekit.sh}}"
if [[ "$DOWNLOAD_URL" == https://raw.githubusercontent.com/hajimi2024/ldnmp-sitebak/main/sitebak.sh ]]; then
  DOWNLOAD_URL=https://raw.githubusercontent.com/hajimi2024/ldnmp-sitekit/main/sitekit.sh
fi
download=''
staged=''
BLUE=''
YELLOW=''
RESET=''
if [[ ${TERM:-} != dumb && -z ${NO_COLOR+x} ]] && [[ -t 1 || -t 2 ]]; then
  BLUE=$'\033[0;96m'
  YELLOW=$'\033[1;33m'
  RESET=$'\033[0m'
fi

finish() {
  local status=$?
  trap - EXIT
  [[ -z "$download" ]] || rm -f -- "$download"
  [[ -z "$staged" ]] || rm -f -- "$staged"
  if ((status == 0)); then
    printf '\n%s安装成功，输入 kk 进入菜单。%s\n' "$YELLOW" "$RESET"
  else
    printf '\n%s安装失败，请查看上方报错。%s\n' "$YELLOW" "$RESET" >&2
  fi
  exit "$status"
}
trap finish EXIT

if ((EUID != 0)); then
  printf '%s请使用 root 用户安装。%s\n' "$BLUE" "$RESET" >&2
  exit 1
fi

for dependency in curl bash grep date sleep mktemp install mv rm; do
  command -v "$dependency" >/dev/null 2>&1 || {
    printf '%s缺少安装所需命令：%s%s\n' "$BLUE" "$dependency" "$RESET" >&2
    exit 1
  }
done

# 安装器和 kk 均可独立运行。两处下载函数由 tests/update-download.sh 比对。
download_sitekit() {
  local url="$1" file="$2" commit="${3:-}" attempt detail
  local repo='hajimi2024/ldnmp-sitekit'
  local -a options=(-fsSL --connect-timeout 15 --max-time 120)
  if [[ "$url" != "https://raw.githubusercontent.com/$repo/main/sitekit.sh" ]]; then
    curl "${options[@]}" "$url" -o "$file" || return 1
    validate_sitekit "$file" || { printf '%s[ERROR] 自定义地址返回的脚本无效。%s\n' "$BLUE" "$RESET" >&2; return 1; }
    return 0
  fi

  if [[ -z "$commit" ]]; then
    commit="$(curl "${options[@]}" --retry 1 --retry-delay 2 -H 'Accept: application/vnd.github.sha' \
      "https://api.github.com/repos/$repo/commits/main?sitekit_nocache=$(date +%s)")" || commit=''
  fi
  if [[ ! "$commit" =~ ^[0-9a-f]{40}$ ]]; then
    printf '%s[ERROR] 无法确认 GitHub main 最新提交，已停止下载。%s\n' "$BLUE" "$RESET" >&2
    return 1
  fi

  url="https://raw.githubusercontent.com/$repo/$commit/sitekit.sh"
  for attempt in 1 2 3; do
    case "$attempt" in
      2)
        printf '%s[WARN] GitHub Raw 下载或校验失败，2 秒后重试。%s\n' "$BLUE" "$RESET" >&2
        sleep 2 || return 1
        ;;
      3)
        printf '%s[INFO] 正在切换至 GitHub API 备用通道。%s\n' "$BLUE" "$RESET" >&2
        url="https://api.github.com/repos/$repo/contents/sitekit.sh?ref=$commit"
        options+=(-H 'Accept: application/vnd.github.raw+json')
        ;;
    esac
    : > "$file" || return 1
    if detail="$(curl "${options[@]}" "$url" -o "$file" 2>&1)"; then
      if grep -Fxq '  main "$@"' "$file" && validate_sitekit "$file"; then
        return 0
      fi
      detail='脚本内容校验失败'
    fi
  done
  printf '%s[ERROR] 两个通道均失败，已保留原文件。GitHub API 返回 %s%s\n' "$BLUE" "${detail:-下载失败}" "$RESET" >&2
  return 1
}

validate_sitekit() {
  [[ -s "$1" ]] &&
    grep -Fxq '  main "$@"' "$1" &&
    grep -q '^APP_NAME="LDNMP WordPress 站点管理工具"$' "$1" &&
    grep -Eq '^VERSION="[0-9]+\.[0-9]+\.[0-9]+"$' "$1" &&
    bash -n "$1" 2>/dev/null
}
# 下载函数结束

download="$(mktemp)"
download_sitekit "$DOWNLOAD_URL" "$download" "${1:-}"

# Replace the installed command only after download and validation succeed.
staged="$(mktemp "${INSTALL_PATH}.XXXXXX")"
install -m 0755 "$download" "$staged"
mv -f -- "$staged" "$INSTALL_PATH"
[[ -x "$INSTALL_PATH" ]]
# SiteBak installer end
# SiteKit installer end
