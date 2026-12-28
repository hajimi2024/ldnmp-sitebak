# SiteKit

适用于科技 LION LDNMP 环境的 WordPress 单站管理工具，支持备份、快照、恢复和站点迁移。

## 安装脚本

以 root 登录服务器，在 Bash 终端复制并执行以下整段命令。跨服务器迁移时，在源服务器和目标服务器上分别安装。

```bash
(
  set -e
  repo=hajimi2024/ldnmp-sitekit
  api="https://api.github.com/repos/$repo"
  get() { curl -fsSL --connect-timeout 15 --max-time 120 --retry 1 --retry-delay 2 "$@"; }
  ref=$(get -H 'Accept: application/vnd.github.sha' "$api/commits/main?sitekit_nocache=$(date +%s)")
  [[ $ref =~ ^[0-9a-f]{40}$ ]] || { echo '无法确认 GitHub 提交' >&2; exit 1; }
  tmp=$(mktemp)
  trap 'rm -f -- "$tmp"' EXIT
  get "https://raw.githubusercontent.com/$repo/$ref/install.sh" -o "$tmp" ||
    curl -fsSL --connect-timeout 15 --max-time 120 -H 'Accept: application/vnd.github.raw+json' "$api/contents/install.sh?ref=$ref" -o "$tmp"
  grep -Fxq '# SiteKit installer end' "$tmp" && bash -n "$tmp" || { echo '安装器校验失败' >&2; exit 1; }
  bash "$tmp" "$ref"
)
```

## 使用方法

安装完成后，输入 `kk` 打开主菜单。已安装的用户可在主菜单输入 `00` 更新到 GitHub `main` 最新版本。

| 输入 | 操作 |
| --- | --- |
| `1` | 列出可供导入的空 WordPress 站点 |
| `2` | 备份单个站点 |
| `3` | 查看普通备份文件 |
| `4` | 恢复单个站点，可在恢复前创建快照 |
| `5` | 创建、查看、恢复或删除完整快照 |
| `6` | 删除旧备份 |
| `7` | 进入站点导入菜单 |
| `00` | 更新脚本 |
| `0` | 退出主菜单或返回上一级 |

**恢复原站用 `4`，迁移或克隆用 `7`。** 导入仅接受普通备份。先在源服务器选 `2` 备份站点。跨服务器时，将生成的 `.tar.gz` 完整传到目标服务器的 `/home`，无需解压。

### 7.1 导入并更换域名

适用于同服务器克隆或跨服务器迁移。以下操作在目标服务器完成。

1. 用科技 LION 为新域名创建 WordPress 空站点。**看到 WordPress 安装向导就停下**，完成安装会创建数据表，导致导入被拒绝。
2. 输入 `kk`，依次选 `7 → 1`，选择源站的普通备份。
3. 输入列表中的目标域名，或选择编号后再输入完整域名确认。预检通过后脚本自动导入并替换域名。

### 7.2 导入并保留域名

适用于跨服务器迁移，原域名不变。脚本可自动建站。

1. 在目标服务器输入 `kk`，依次选 `7 → 2`，选择原站的普通备份。
2. 按提示将原域名的 DNS A 记录指向目标服务器的 IPv4 地址。
3. 输入 `yes` 或直接回车。DNS 校验通过后，脚本自动创建或复用同域名空站点并导入。

两种导入都要求目标数据库为 **0 张表**。导入完成后，打开脚本给出的前台和后台链接检查站点。若导入失败，选 `7 → 3` 查看最近一次日志。若已写入数据，请先重新准备空站点，再从头导入。

## 默认目录

| 用途 | 路径 |
| --- | --- |
| 站点 | `/home/web/html/<域名>/` |
| 普通备份 | `/home` |
| 完整快照 | `/home`，文件名含 `snapshot` |
| 导入日志 | `/home/sitekit-logs` |

## 相关文档

[安装](docs/INSTALL.md) · [使用](docs/USAGE.md) · [恢复](docs/RESTORE.md) · [站点导入](docs/MIGRATION.md) · [数据库兼容性](docs/DATABASE.md)

[设计说明](DESIGN.md) · [终端排版规范](TERMINAL-STYLE.md) · [更新日志与旧版升级](CHANGELOG.md) · [正式版下载](https://github.com/hajimi2024/ldnmp-sitekit/releases) · [MIT 许可证](LICENSE)
