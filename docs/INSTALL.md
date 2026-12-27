# 安装说明

## 从旧命令迁移

v0.1.2 起，快捷命令为 `kk`。已安装旧版的用户也请执行下方安装命令一次，
将新版安装到 `/usr/local/bin/kk`，之后使用 `kk` 进入菜单、`kk update` 更新。
旧版的 `sitebak update` 会写入旧路径，不能直接完成首次命令迁移。
备份文件的位置和格式不变，无需移动或重新备份。

## 首次安装

```bash
(
  set -e
  repo=hajimi2024/ldnmp-sitebak
  api="https://api.github.com/repos/$repo"
  get() { curl -fsSL --connect-timeout 15 --max-time 120 --retry 1 --retry-delay 2 "$@"; }
  ref=$(get -H 'Accept: application/vnd.github.sha' "$api/commits/main?sitebak_nocache=$(date +%s)")
  [[ $ref =~ ^[0-9a-f]{40}$ ]] || { echo '无法确认 GitHub 提交' >&2; exit 1; }
  tmp=$(mktemp)
  trap 'rm -f -- "$tmp"' EXIT
  get "https://raw.githubusercontent.com/$repo/$ref/install.sh" -o "$tmp" ||
    curl -fsSL --connect-timeout 15 --max-time 120 -H 'Accept: application/vnd.github.raw+json' "$api/contents/install.sh?ref=$ref" -o "$tmp"
  grep -Fxq '# SiteBak installer end' "$tmp" && bash -n "$tmp" || { echo '安装器校验失败' >&2; exit 1; }
  bash "$tmp" "$ref"
)
```

在 Linux VPS 的 root 终端中执行（Bash）。安装成功输出“安装成功，输入 kk 进入菜单。”；
安装器运行后的权限、下载内容校验或写入失败会输出“安装失败，请查看上方报错。”并返回非零退出码。
安装命令先确认 main 提交，安装器与主脚本使用同一提交。Raw 返回 503 时等待 2 秒重试一次，仍失败则切换至 GitHub API。请整段复制到 Bash 执行。
成功或失败结果使用加粗黄色，并在结果前留出一行，避免和上方命令输出粘连。
下载和校验在临时文件中进行，完成后才替换本地命令，临时文件自动清理。
换电脑连接同一台 VPS 时，无需重复安装；换新 VPS 或重装系统后才需要重新安装。

安装后运行：

```bash
kk
```

## 更新

```bash
kk update
```

或者在交互菜单中选择：

```text
00. 更新脚本 ♻️
```

菜单 `00` 和 `kk update` 先通过 GitHub API 确认 main 提交。Raw 下载或校验失败时等待 2 秒重试一次，再失败则切换到 GitHub API 获取同一提交。无法确认提交或所有下载均失败时保留原脚本。菜单更新成功后自动重新载入。自定义下载地址只访问指定来源。

## 卸载

```bash
rm -f /usr/local/bin/kk
```

## 环境变量

可以通过环境变量覆盖默认路径：

```bash
SITEBAK_WEB_ROOT=/home/web kk
SITEBAK_SITE_ROOT=/home/web/html kk
SITEBAK_BACKUP_DIR=/home kk
NO_COLOR=1 kk
```

默认 GitHub 更新地址：

```bash
SITEBAK_UPDATE_URL=https://raw.githubusercontent.com/hajimi2024/ldnmp-sitebak/main/sitebak.sh
```
