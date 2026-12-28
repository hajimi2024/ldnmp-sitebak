#!/usr/bin/env bash

set -Eeuo pipefail

VERSION="1.0.0"
APP_NAME="LDNMP WordPress 站点管理工具"

WEB_ROOT="${SITEKIT_WEB_ROOT:-${SITEBAK_WEB_ROOT:-/home/web}}"
SITE_ROOT="${SITEKIT_SITE_ROOT:-${SITEBAK_SITE_ROOT:-$WEB_ROOT/html}}"
BACKUP_DIR="${SITEKIT_BACKUP_DIR:-${SITEBAK_BACKUP_DIR:-/home}}"
INSTALL_PATH="${SITEKIT_INSTALL_PATH:-${SITEBAK_INSTALL_PATH:-/usr/local/bin/kk}}"
UPDATE_URL="${SITEKIT_UPDATE_URL:-${SITEBAK_UPDATE_URL:-https://raw.githubusercontent.com/hajimi2024/ldnmp-sitekit/main/sitekit.sh}}"
if [[ "$UPDATE_URL" == https://raw.githubusercontent.com/hajimi2024/ldnmp-sitebak/main/sitebak.sh ]]; then
  UPDATE_URL=https://raw.githubusercontent.com/hajimi2024/ldnmp-sitekit/main/sitekit.sh
fi
PROJECT_URL="https://github.com/hajimi2024/ldnmp-sitekit"
MIGRATION_LOG_DIR="${SITEKIT_MIGRATION_LOG_DIR:-${SITEBAK_MIGRATION_LOG_DIR:-/home/sitekit-logs}}"
MIGRATION_LEGACY_LOG_DIR="${SITEKIT_LEGACY_MIGRATION_LOG_DIR:-${SITEBAK_LEGACY_MIGRATION_LOG_DIR:-/var/log/sitebak}}"
MIGRATION_TMP_ROOT="${SITEKIT_MIGRATION_TMP_ROOT:-${SITEBAK_MIGRATION_TMP_ROOT:-/tmp}}"
MIGRATION_LOG_FILE=''
MIGRATION_LOG_STAMP=''
MIGRATION_LOG_OPERATION=''
MIGRATION_SOURCE_URL=''
WPCLI_IMAGE='wordpress:cli-2.12.0-php8.3@sha256:2b5e9d4d3e51909dca1aaa4732e9f5e5bf0377c2114dbd8ff39f060bff202586'
WPCLI_NETWORK='web_default'
WPCLI_WORKDIR='/var/www/html'
WPCLI_TARGET_ROOT=''
WPCLI_RUN_USER=''
MIGRATION_PROGRESS_ACTIVE=no
MIGRATION_PROGRESS_PERCENT=0
MIGRATION_PROGRESS_LINE_OPEN=no
MIGRATION_STAGE_ACTIVE=no
MIGRATION_STAGE_INDEX=0
MIGRATION_STAGE_PERCENT=0
MIGRATION_STAGE_LINE_OPEN=no
# 仅用于同域名 DNS 确认页向外层菜单传递导航结果。
MENU_BACK=200
DNS_MENU_CANCEL=201
MIGRATION_STAGE_HISTORY=()
MIGRATION_STAGE_SECONDS=()
MIGRATION_TICK_PID=''
MIGRATION_TICK_OWNER=''
MIGRATION_SAMPLE_FILE=''
MIGRATION_STAGE_START=0
declare -a MIGRATION_DEFERRED_NOTICES=()
DB_CLIENT_ANNOUNCED=''
UI_PENDING_PROMPT=''
UI_PENDING_CONFIRM=no
UI_PENDING_HIGHLIGHT=''

NGINX_CONF_DIRS=(
  "$WEB_ROOT/conf.d"
  "$WEB_ROOT/nginx/conf.d"
  "/etc/nginx/conf.d"
  "/etc/nginx/sites-enabled"
)

CERT_DIRS=(
  "$WEB_ROOT/certs"
  "$WEB_ROOT/cert"
  "/etc/letsencrypt"
)

RED=$'\033[0;31m'
GREEN=$'\033[1;92m'
PROGRESS_GREEN=$'\033[0;92m'
YELLOW=$'\033[0;33m'
PURPLE=$'\033[1;35m'
BLUE=$'\033[0;96m'
CYAN=$'\033[0;36m'
GRAY=$'\033[0;90m'
NUMBER=$'\033[1;33m'
BOLD=$'\033[1;96m'
RESET=$'\033[0m'
NO_UNDERLINE=$'\033[24m'
LINK_OPEN=''
LINK_CLOSE=''
if [[ ${TERM:-} == dumb || -n ${NO_COLOR+x} ]] || [[ ! -t 1 && ! -t 2 ]]; then
  RED='' GREEN='' PROGRESS_GREEN='' YELLOW='' PURPLE='' BLUE='' CYAN='' GRAY='' NUMBER='' BOLD='' RESET='' NO_UNDERLINE=''
else
  LINK_OPEN=$'\033]8;;'"$PROJECT_URL"$'\033\\'
  LINK_CLOSE=$'\033]8;;\033\\'
fi

migration_progress_break_line() {
  if [[ "$MIGRATION_PROGRESS_LINE_OPEN" == yes ]]; then
    migration_tick_stop
    printf '\r\033[2K'
    MIGRATION_PROGRESS_LINE_OPEN=no
  fi
}

terminal_link() {
  local label="$1" url="$2" color="${3:-$BLUE}"
  if [[ -z "$RESET" ]]; then
    printf '%s' "$label"
  else
    printf '%s%s%s%s%s%s%s' "$color" $'\033]8;;' "$url" $'\033\\' "$NO_UNDERLINE" "$label" $'\033]8;;\033\\' "$RESET"
  fi
}

info() { migration_progress_break_line; printf '%s[INFO] %s%s\n' "$BLUE" "$*" "$RESET"; }
ok() { migration_progress_break_line; printf '%s【%sOK%s】 %s%s%s\n' "$BOLD" "$GREEN" "$BOLD" "$GREEN" "$*" "$RESET"; }
warn() { migration_progress_break_line; printf '%s[WARN] %s%s\n' "$YELLOW" "$*" "$RESET"; }
err() {
  migration_progress_break_line
  printf '%s[ERROR] %s%s\n' "$RED" "$*" "$RESET" >&2
}
ui_prompt() {
  UI_PENDING_PROMPT="$1"
  UI_PENDING_CONFIRM=no
  UI_PENDING_HIGHLIGHT=''
  # 交互终端把完整提示交给 Readline，让它知道提示文本的实际宽度；
  # 否则中文提示后的退格会把已经显示的提示一起重绘掉。
  if [[ ! -t 0 ]]; then
    printf '%s%s%s' "$BOLD" "$1" "$GREEN"
  fi
}
ui_highlight_prompt() {
  local prompt="$1" highlight="$2" prefix suffix
  UI_PENDING_PROMPT="$prompt"
  UI_PENDING_CONFIRM=no
  UI_PENDING_HIGHLIGHT="$highlight"
  if [[ ! -t 0 ]]; then
    prefix="${prompt%%"$highlight"*}"
    suffix="${prompt#*"$highlight"}"
    printf '%s%s%s%s%s%s%s' "$BOLD" "$prefix" "$GREEN" "$highlight" "$BOLD" "$suffix" "$GREEN"
  fi
}
ui_confirm_prompt() {
  UI_PENDING_PROMPT="$1"
  UI_PENDING_CONFIRM=yes
  UI_PENDING_HIGHLIGHT=''
  if [[ ! -t 0 ]]; then
    local prefix="${1%%yes*}" suffix="${1#*yes}"
    printf '%s%s%s%s%s%s%s' "$BOLD" "$prefix" "$GREEN" 'yes' "$BOLD" "$suffix" "$GREEN"
  fi
}

sanitize_migration_log_text() {
  sed -E \
    -e 's/((DB_)?PASSWORD|PASSWD|TOKEN|SECRET|PRIVATE_KEY|API_KEY)([[:space:]]*[:=][[:space:]]*)[^[:space:]]+/\1\3[REDACTED]/Ig' \
    -e 's/([[:space:]]--?password=)[^[:space:]]+/\1[REDACTED]/Ig' \
    -e 's#(mysql://[^:/@[:space:]]+:)[^@[:space:]]+@#\1[REDACTED]@#Ig'
}

migration_log_init() {
  local mode="${1:-migration}" stamp old_umask created operation
  need_cmd install mktemp chmod date sed
  install -d -m 0700 "$MIGRATION_LOG_DIR"
  chmod 0700 "$MIGRATION_LOG_DIR"
  stamp="$(date +'%Y%m%d-%H%M%S')"
  operation="$(migration_log_filename_operation "$mode")"
  old_umask="$(umask)"
  umask 077
  if ! created="$(mktemp "$MIGRATION_LOG_DIR/${stamp}_${operation}_unknown-to-unknown_XXXXXX.log")"; then
    umask "$old_umask"
    err "无法创建迁移日志：$MIGRATION_LOG_DIR"
    return 1
  fi
  umask "$old_umask"
  chmod 0600 "$created"
  MIGRATION_LOG_FILE="$created"
  MIGRATION_LOG_STAMP="$stamp"
  MIGRATION_LOG_OPERATION="$operation"
  migration_log INFO "迁移任务已创建；模式=$mode"
}

migration_log_filename_operation() {
  case "${1:-}" in
    change-domain) printf 'import-change' ;;
    keep-domain) printf 'import-keep' ;;
    *) printf 'migration' ;;
  esac
}

sanitize_log_component() {
  local value="${1:-unknown}"
  value="$(printf '%s' "$value" | sed -E 's/[^A-Za-z0-9._-]+/-/g; s/^-+//; s/-+$//')"
  [[ -n "$value" ]] || value='unknown'
  printf '%s' "$value"
}

migration_log_finalize_name() {
  local mode="${1:-migration}" source_domain="${2:-unknown}" target_domain="${3:-unknown}"
  local source_name target_name old_file base suffix final_file
  [[ -n "$MIGRATION_LOG_FILE" && -f "$MIGRATION_LOG_FILE" ]] || return 1
  need_cmd mv chmod sed
  source_name="$(sanitize_log_component "$source_domain")"
  target_name="$(sanitize_log_component "$target_domain")"
  old_file="$MIGRATION_LOG_FILE"
  base="${old_file##*/}"
  base="${base%.log}"
  suffix="${base##*_}"
  final_file="$MIGRATION_LOG_DIR/${MIGRATION_LOG_STAMP}_${MIGRATION_LOG_OPERATION}_${source_name}-to-${target_name}_${suffix}.log"
  if [[ "$old_file" != "$final_file" ]]; then
    mv -- "$old_file" "$final_file"
    chmod 0600 "$final_file"
    MIGRATION_LOG_FILE="$final_file"
  fi
  migration_log INFO "操作类型：$(operation_type_label "$mode")"
  migration_log INFO "源站域名：$source_domain"
  migration_log INFO "目标域名：$target_domain"
}

migration_log() {
  local level="${1:-INFO}" safe_text
  shift || true
  [[ -n "$MIGRATION_LOG_FILE" ]] || { err '迁移日志尚未初始化。'; return 1; }
  safe_text="$(printf '%s' "$*" | sanitize_migration_log_text)"
  printf '%s [%s] %s\n' "$(date -Iseconds)" "$level" "$safe_text" >> "$MIGRATION_LOG_FILE"
}

migration_log_finish() {
  local status="${1:-0}"
  migration_log INFO "迁移任务结束；退出状态=$status"
}

# 只有迁移主进程负责启动/回收刷新器。子命令中的错误不能终止父进程的计时器。
migration_tick_stop() {
  if [[ -n "$MIGRATION_TICK_PID" && "$BASHPID" == "$MIGRATION_TICK_OWNER" ]]; then
    exec {MIGRATION_TICK_FD}>&-
    wait "$MIGRATION_TICK_PID" 2>/dev/null || :
    MIGRATION_TICK_PID=''
  fi
}

# 仅读取本次管道中 gzip 打开的 SQL 压缩文件偏移，不介入 SQL 数据流。
# 读取完毕仍需等待下游命令成功；没有 procfs 时保留耗时提示。
migration_sql_sample() {
  local pid fd key pos rest
  local -a children=()
  local child_list="/proc/$MIGRATION_TICK_OWNER/task/$MIGRATION_TICK_OWNER/children"
  if [[ -r "$child_list" ]]; then
    read -ra children < "$child_list" || :
  elif command -v ps >/dev/null; then
    mapfile -t children < <(ps -o pid= --ppid "$MIGRATION_TICK_OWNER")
  fi
  for pid in "${children[@]}"; do
    pid="${pid//[[:space:]]/}"
    [[ "$pid" =~ ^[0-9]+$ ]] || continue
    [[ "$(<"/proc/$pid/comm")" == gzip ]] || continue
    for fd in /proc/"$pid"/fd/*; do
      [[ "$fd" -ef "$MIGRATION_SAMPLE_FILE" ]] || continue
      read -r key pos rest < "/proc/$pid/fdinfo/${fd##*/}" || continue
      [[ "$key" == pos: && "$pos" =~ ^[0-9]+$ ]] || continue
      local value=$((pos * 100 / size))
      ((value < 100)) || value=99
      if ((value > percent)); then percent=$value; fi
      return 0
    done
  done
}

migration_tick_loop() {
  local percent="$1" message="$2" size=0 frame=0 spin='⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏'
  local encoding="${LC_ALL:-${LC_CTYPE:-${LANG:-C}}}" last_sample=$SECONDS
  if [[ ! $encoding =~ [Uu][Tt][Ff]-?8 || ${#spin} != 10 ]]; then
    spin='|/-\'
  fi
  trap - EXIT
  if [[ -n "$MIGRATION_SAMPLE_FILE" ]]; then
    size="$(stat -c %s -- "$MIGRATION_SAMPLE_FILE" 2>/dev/null || echo 0)"
  fi
  # 控制管道关闭即退出；仅超时触发刷新，无需 kill，也不留下 sleep 子进程。
  while kill -0 "$MIGRATION_TICK_OWNER" 2>/dev/null; do
    if IFS= read -r -t 0.1; then break; else (($? > 128)) || break; fi
    # 动画每 100 ms 刷新，SQL 读取量仍按秒采样。
    if ((size > 0 && SECONDS > last_sample)); then
      last_sample=$SECONDS
      migration_sql_sample 2>/dev/null || :
      if ((percent > 0)); then message="阶段${MIGRATION_STAGE_INDEX}/8：SQL 压缩包读取进度"; fi
    fi
    migration_progress_render "$percent" "$message" "${spin:frame:1}"
    frame=$(((frame + 1) % ${#spin}))
  done
}

# 交互终端只渲染一条物理行。动态文本限于脚本短语，文件名、域名等保留在日志中。
migration_progress_render() {
  local percent="$1" message="$2" spinner="${3:-}" columns bar_width completed pending done_part pending_part
  local LC_ALL=C.UTF-8
  local size_info='' suffix='' label width=0 i ch cost budget
  columns="$(terminal_columns)"
  bar_width=$((columns - 34))
  ((bar_width < 12)) && bar_width=12
  ((bar_width > 40)) && bar_width=40
  printf -v label '%3d%%' "$percent"
  if [[ -t 1 && ${TERM:-} != dumb ]]; then
    { size_info="$(stty size <&3 2>/dev/null || :)"; } 3>&1
    if [[ "$size_info" =~ [[:space:]]([1-9][0-9]{0,3})$ ]]; then columns="${BASH_REMATCH[1]}"; fi
    if [[ "$message" == 阶段*/*：* ]]; then
      local action="${message#*：}"
      action="${action%%：*}"
      action="${action%%，*}"
      message="${message%%：*}：$action"
      local elapsed="${4:-$((SECONDS - MIGRATION_STAGE_START))}"
      suffix=" ${spinner:+$spinner }${elapsed}s"
      if ((percent == 0)); then label=' --%'; fi
    fi
    # ASCII 占一列，中文按两列预算。预留最后一列，防止终端自动折行。
    budget=$((columns - 9 - ${#suffix}))
    bar_width=$((columns - 56))
    ((bar_width >= 6)) || bar_width=6
    ((bar_width <= 40)) || bar_width=40
    ((bar_width <= budget)) || bar_width=$budget
    for ((i=0; i<${#message}; i++)); do
      ch="${message:i:1}"
      cost=2
      [[ "$ch" == [\ -~] ]] && cost=1
      ((width + cost <= budget - bar_width)) || break
      width=$((width + cost))
    done
    message="${message:0:i}"
    if ((bar_width < 4)); then
      printf '\r\033[2K%s%.*s%s' "$BLUE" "$((columns - 1))" "$label" "$RESET"
      MIGRATION_PROGRESS_LINE_OPEN=yes
      return 0
    fi
  fi
  completed=$((percent * bar_width / 100))
  pending=$((bar_width - completed))
  printf -v done_part '%*s' "$completed" ''
  printf -v pending_part '%*s' "$pending" ''
  done_part="${done_part// />}"
  pending_part="${pending_part// /.}"
  if [[ -t 1 && ${TERM:-} != dumb ]]; then
    printf '\r\033[2K%s[%s%s%s%s%s] %s %s%s%s' "$BLUE" "$PROGRESS_GREEN" "$done_part" "$GRAY" "$pending_part" "$BLUE" "$label" "$message" "$suffix" "$RESET"
    MIGRATION_PROGRESS_LINE_OPEN=yes
  else
    printf '[%s%s] %3d%% %s\n' "$done_part" "$pending_part" "$percent" "$message"
  fi
}

migration_progress_begin() {
  MIGRATION_PROGRESS_ACTIVE=yes
  MIGRATION_PROGRESS_PERCENT=0
  migration_progress_render 0 "$1"
  [[ -z "$MIGRATION_LOG_FILE" ]] || migration_log INFO "进度=0%；$1"
}

# 同时写入终端和本次操作日志的无敏感信息进度提示。
migration_progress() {
  local message="$1"
  if [[ "$MIGRATION_STAGE_ACTIVE" == yes ]]; then
    migration_stage_status "$message"
    return 0
  fi
  if [[ "$MIGRATION_PROGRESS_ACTIVE" == yes ]]; then
    migration_progress_render "$MIGRATION_PROGRESS_PERCENT" "$message"
    [[ -z "$MIGRATION_LOG_FILE" ]] || migration_log INFO "进度=${MIGRATION_PROGRESS_PERCENT}%；$message"
  else
    info "$message"
    [[ -z "$MIGRATION_LOG_FILE" ]] || migration_log INFO "$message"
  fi
}

migration_progress_set() {
  local percent="$1" message="$2"
  [[ "$percent" =~ ^[0-9]{1,3}$ ]] || return 1
  if [[ "$MIGRATION_STAGE_ACTIVE" == yes ]]; then
    ((percent >= MIGRATION_STAGE_PERCENT && percent <= 100)) || return 1
    MIGRATION_STAGE_PERCENT="$percent"
    migration_stage_status "$message"
    return 0
  fi
  if [[ "$MIGRATION_PROGRESS_ACTIVE" != yes ]]; then
    migration_progress "$message"
    return 0
  fi
  ((percent >= MIGRATION_PROGRESS_PERCENT && percent <= 100)) || return 1
  MIGRATION_PROGRESS_PERCENT="$percent"
  migration_progress "$message"
}

migration_progress_end() {
  migration_tick_stop
  if [[ "$MIGRATION_STAGE_ACTIVE" == yes && -t 1 && ${TERM:-} != dumb ]]; then
    printf '\r\033[2K%s阶段%s/8 未完成  %ss%s\n' "$BLUE" "$MIGRATION_STAGE_INDEX" "$((SECONDS - MIGRATION_STAGE_START))" "$RESET"
    MIGRATION_PROGRESS_LINE_OPEN=no
  fi
  if [[ "$MIGRATION_PROGRESS_LINE_OPEN" == yes ]]; then
    printf '\n'
  fi
  MIGRATION_PROGRESS_LINE_OPEN=no
  MIGRATION_PROGRESS_ACTIVE=no
}

migration_stage_begin() {
  local message="$1"
  if [[ "$MIGRATION_STAGE_ACTIVE" == yes ]]; then
    err "阶段${MIGRATION_STAGE_INDEX}/8 尚未完成 100%，禁止开始下一阶段。"
    return 1
  fi
  migration_progress_break_line
  MIGRATION_STAGE_START=$SECONDS
  MIGRATION_STAGE_ACTIVE=yes
  MIGRATION_STAGE_INDEX=$((MIGRATION_STAGE_INDEX + 1))
  MIGRATION_STAGE_PERCENT=0
  MIGRATION_STAGE_LINE_OPEN=no
  migration_stage_status "$message"
  [[ -z "$MIGRATION_LOG_FILE" ]] || migration_log INFO "阶段${MIGRATION_STAGE_INDEX}/8 开始：$message"
}

migration_stage_status() {
  local message="$1"
  [[ "$MIGRATION_STAGE_ACTIVE" == yes ]] || { migration_progress "$message"; return; }
  migration_tick_stop
  local title="阶段${MIGRATION_STAGE_INDEX}/8：$message"
  migration_progress_render "$MIGRATION_STAGE_PERCENT" "$title"
  if [[ -t 1 && ${TERM:-} != dumb ]]; then
    MIGRATION_TICK_OWNER=$BASHPID
    MIGRATION_SAMPLE_FILE="${2:-}"
    exec {MIGRATION_TICK_FD}> >(migration_tick_loop "$MIGRATION_STAGE_PERCENT" "$title")
    MIGRATION_TICK_PID=$!
  fi
}

migration_checkpoint() {
  if [[ "$MIGRATION_STAGE_ACTIVE" == yes ]]; then
    migration_progress_set "$1" "$2"
  fi
}

migration_stage_complete() {
  local message="$1"
  [[ "$MIGRATION_STAGE_ACTIVE" == yes ]] || return 1
  migration_tick_stop
  MIGRATION_STAGE_PERCENT=100
  MIGRATION_STAGE_SECONDS[MIGRATION_STAGE_INDEX]=$((SECONDS - MIGRATION_STAGE_START))
  migration_progress_render 100 "阶段${MIGRATION_STAGE_INDEX}/8：$message" '' "${MIGRATION_STAGE_SECONDS[MIGRATION_STAGE_INDEX]}"
  if [[ -t 1 && ${TERM:-} != dumb ]]; then
    printf '\n'
  fi
  MIGRATION_PROGRESS_LINE_OPEN=no
  MIGRATION_STAGE_LINE_OPEN=no
  MIGRATION_STAGE_HISTORY+=("${MIGRATION_STAGE_INDEX}|${message}")
  [[ -z "$MIGRATION_LOG_FILE" ]] || migration_log INFO "阶段${MIGRATION_STAGE_INDEX}/8 完成：$message"
  MIGRATION_STAGE_ACTIVE=no
}

# 在最终确认单之后重放已经完成的预检阶段，使确认单成为执行页面的固定 Header。
# 交互终端只在确认单出现前受控重绘一次；非交互输出保持普通逐行顺序。
migration_render_stage_history() {
  local entry stage message
  for entry in "${MIGRATION_STAGE_HISTORY[@]}"; do
    stage="${entry%%|*}"
    message="${entry#*|}"
    migration_progress_render 100 "阶段${stage}/8：${message}" '' "${MIGRATION_STAGE_SECONDS[stage]:-0}"
    if [[ -t 1 && ${TERM:-} != dumb ]]; then
      printf '\n'
      MIGRATION_PROGRESS_LINE_OPEN=no
    fi
  done
}

migration_prepare_confirmation_layout() {
  migration_progress_break_line
  if [[ -t 1 && ${TERM:-} != dumb ]]; then
    clear_screen
  fi
}

migration_defer_notice() {
  local message="$1"
  MIGRATION_DEFERRED_NOTICES+=("$message")
  migration_log WARN "$message"
}

migration_show_deferred_notices() {
  local message
  for message in "${MIGRATION_DEFERRED_NOTICES[@]}"; do
    warn "$message"
  done
  MIGRATION_DEFERRED_NOTICES=()
}

show_recent_migration_log() {
  local file latest='' modified latest_modified='' log_dir
  local log_dirs=("$MIGRATION_LOG_DIR")
  need_cmd find stat cat
  if [[ "$MIGRATION_LEGACY_LOG_DIR" != "$MIGRATION_LOG_DIR" && -d "$MIGRATION_LEGACY_LOG_DIR" ]]; then
    log_dirs+=("$MIGRATION_LEGACY_LOG_DIR")
  fi
  if [[ "$MIGRATION_LOG_DIR" == /home/sitekit-logs && "$MIGRATION_LEGACY_LOG_DIR" != /home/sitebak-logs ]]; then
    log_dirs+=(/home/sitebak-logs)
  fi
  for log_dir in "${log_dirs[@]}"; do
    [[ -d "$log_dir" ]] || continue
    while IFS= read -r -d '' file; do
      modified="$(stat -c '%y' "$file")" || continue
      if [[ -z "$latest_modified" || "$modified" > "$latest_modified" ]]; then
        latest="$file"
        latest_modified="$modified"
      fi
    done < <(find "$log_dir" -maxdepth 1 -type f -name '*.log' -print0 2>/dev/null)
  done
  if [[ -z "$latest" ]]; then
    warn '尚无操作日志。'
    return 0
  fi
  info "最近一次操作日志：$latest"
  printf '\n'
  if [[ -t 1 && -n "$BLUE" ]]; then
    local status=0
    printf '%s' "$BLUE"
    cat -- "$latest" || status=$?
    printf '%s' "$RESET"
    return "$status"
  fi
  cat -- "$latest"
}

ui_read() {
  local variable="$1" output_fd="${2:-1}" status
  local prompt="${UI_PENDING_PROMPT:-}" input_color="$GREEN"
  local is_confirm="${UI_PENDING_CONFIRM:-no}"
  local highlight="${UI_PENDING_HIGHLIGHT:-}"
  UI_PENDING_PROMPT=''
  UI_PENDING_CONFIRM=no
  UI_PENDING_HIGHLIGHT=''
  # 交互终端使用 Readline 处理 UTF-8 宽字符，并把提示作为 -p 参数传入；
  # 这样 Readline 能正确计算中文提示宽度，退格只会删除用户输入。
  if [[ -t 0 ]]; then
    local readline_prompt
    if [[ -n "$RESET" ]]; then
      # \001/\002 标记 ANSI 控制序列为不可见字符，避免光标定位偏移。
      if [[ -n "$highlight" && "$prompt" == *"$highlight"* ]]; then
        local prefix="${prompt%%"$highlight"*}" suffix="${prompt#*"$highlight"}"
        readline_prompt=$'\001'"$BOLD"$'\002'"$prefix"$'\001'"$GREEN"$'\002'"$highlight"$'\001'"$BOLD"$'\002'"$suffix"$'\001'"$input_color"$'\002'
      elif [[ "$is_confirm" == yes && "$prompt" == *yes* ]]; then
        local prefix="${prompt%%yes*}" suffix="${prompt#*yes}"
        readline_prompt=$'\001'"$BOLD"$'\002'"$prefix"$'\001'"$GREEN"$'\002'yes$'\001'"$BOLD"$'\002'"$suffix"$'\001'"$input_color"$'\002'
      else
        readline_prompt=$'\001'"$BOLD"$'\002'"$prompt"$'\001'"$input_color"$'\002'
      fi
    else
      readline_prompt="$prompt"
    fi
    if IFS= read -r -e -p "$readline_prompt" "$variable"; then
      status=0
    else
      status=$?
    fi
  elif IFS= read -r "$variable"; then
    status=0
  else
    status=$?
  fi
  printf '%s' "$RESET" >&"$output_fd"
  return "$status"
}

# 只在交互终端等待一个按键，菜单循环负责清屏并重绘。
menu_invalid_input() {
  local key
  warn "${1:-无效的输入！}"
  [[ -t 0 && -t 1 ]] || return 0
  printf '%s按任意键继续...%s' "$BLUE" "$RESET"
  IFS= read -r -s -n 1 key || :
  printf '\n'
}

clear_screen() {
  if [[ -t 1 && -n ${TERM:-} && $TERM != dumb ]]; then
    # Start each page with a fresh viewport and scrollback in the primary screen.
    printf '\033[H\033[2J\033[3J' || true
  fi
}

install_menu_exit_cleanup() {
  [[ -t 0 && -t 1 && -t 2 && -n ${TERM:-} && $TERM != dumb ]] || return 0
  trap 'finish_menu_screen' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
}

finish_menu_screen() {
  printf '\033[0m\033[?25h' || true
  clear_screen
}

need_root() {
  if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
    err "请使用 root 用户运行此脚本。"
    exit 1
  fi
}

need_cmd() {
  local missing=()
  for cmd in "$@"; do
    command -v "$cmd" >/dev/null 2>&1 || missing+=("$cmd")
  done
  if ((${#missing[@]} > 0)); then
    err "缺少必要命令：${missing[*]}"
    exit 1
  fi
}

terminal_columns() {
  local columns="${COLUMNS:-}"
  if [[ ! "$columns" =~ ^[0-9]{1,4}$ ]]; then
    columns="$(tput cols 2>/dev/null || true)"
  fi
  if [[ "$columns" =~ ^[0-9]{1,4}$ ]] && ((10#$columns > 0)); then
    printf '%d' "$((10#$columns))"
  else
    printf '80'
  fi
}

menu_separator() {
  printf '%s%s%s\n' "$CYAN" '------------------------' "$RESET"
}

wide_separator() {
  printf '%s%.*s%s\n' "$CYAN" "${1:-51}" '---------------------------------------------------' "$RESET"
}

menu_item() {
  local text="$1" number="${1%% *}"
  printf '%s%s%s%s%s' "$NUMBER" "$number" "$BLUE" "${text#"$number"}" "$RESET"
}

menu_pair() {
  local left="$1" right="$2" left_cells="$3"
  menu_item "$left"
  # ANSI color codes do not occupy cells; pad using the plain-text width.
  if [[ -n "$right" ]]; then
    if (( $(terminal_columns) >= 58 )); then
      printf '%*s' "$((40 - left_cells))" ''
    else
      printf '\n'
    fi
    menu_item "$right"
  fi
  printf '\n'
}

menu_row_gap() {
  printf '\n'
}

menu_title() {
  printf '%s    %s%s\n' "$BOLD" "$1" "$RESET"
}

section_separator() {
  case "${1:-menu}" in
    wide) wide_separator ;;
    migration) migration_menu_separator ;;
    adaptive)
      local columns
      columns="$(terminal_columns)"
      wide_separator "$((10#$columns - 1))"
      ;;
    *) menu_separator ;;
  esac
}

render_return_section() {
  menu_row_gap
  section_separator "${1:-menu}"
  menu_row_gap
  menu_item '0.  返回上一级'; printf '\n'
  menu_row_gap
  # 编号与空格占 4 格，5 个汉字占 10 格。
  wide_separator 14
}

main_menu_separator() {
  # 双列最长一行为 40 + 16 格，窄终端预留最后一列。
  local width
  width=$(( $(terminal_columns) - 1 ))
  if ((width > 56)); then width=56; fi
  printf '%s%.*s%s\n' "$CYAN" "$width" '--------------------------------------------------------' "$RESET"
}

render_main_menu() {
  menu_title '操作'
  main_menu_separator
  menu_pair '1.  列出 WordPress 站点' '2.  备份单个站点' 23
  menu_row_gap
  menu_pair '3.  查看备份文件' '4.  恢复单个站点' 16
  menu_row_gap
  menu_pair '5.  快照管理' '6.  删除旧备份' 12
  menu_row_gap
  main_menu_separator
  menu_row_gap
  menu_item '7.  站点导入 📁'; printf '\n'
  menu_row_gap
  wide_separator 15
  menu_row_gap
  menu_item '00. 更新脚本 ♻️'; printf '\n'
  menu_row_gap
  wide_separator 15
  menu_item '0.  退出'; printf '\n'
  wide_separator 15
  menu_row_gap
}

render_snapshot_menu() {
  printf '%s快照管理%s\n' "$BOLD" "$RESET"
  menu_separator
  menu_pair '1.  创建完整快照' '2.  查看快照' 16
  menu_row_gap
  menu_pair '3.  恢复完整快照' '4.  删除快照' 16
  render_return_section
}

migration_menu_width() {
  local cols
  cols="$(terminal_columns)"
  # 右栏从第 41 列开始，占 18 格。
  printf '%d' "$((cols >= 58 ? 58 : cols - 1))"
}

migration_menu_separator() {
  printf '%s%.*s%s\n' "$CYAN" "$(migration_menu_width)" '----------------------------------------------------------' "$RESET"
}

render_migration_menu() {
  menu_row_gap
  local width
  width="$(migration_menu_width)"
  printf '%s%*s站点导入%s\n' "$BOLD" "$((width > 8 ? (width - 8) / 2 : 0))" '' "$RESET"
  menu_row_gap
  migration_menu_separator
  menu_row_gap
  menu_pair '1.  导入并更换域名' '2.  导入并保留域名' 18
  menu_row_gap
  menu_item '3.  查看最近一次操作日志'; printf '\n'
  render_return_section migration
}

header() {
  clear_screen
  local homepage_ipv4
  homepage_ipv4="$(get_public_ipv4 2>/dev/null || true)"
  printf '\n%s' "$BOLD"
  if (( $(terminal_columns) >= 38 )); then
    cat <<'EOF'
 _      ____   _   _   __  __   ____
| |    |  _ \ | \ | | |  \/  | |  _ \
| |    | | | ||  \| | | |\/| | | |_) |
| |___ | |_| || |\  | | |  | | |  __/
|_____||____/ |_| \_| |_|  |_| |_|
EOF
    printf '%s%s%s\n' "$BOLD" '--------------------------------------' "$RESET"
    printf '%s        单站备份恢复工具%s\n' "$BOLD" "$RESET"
    printf '%s%s%s\n' "$BOLD" '--------------------------------------' "$RESET"
  else
    printf 'LDNMP\n%s----------------\n单站备份恢复工具\n----------------%s\n' "$BOLD" "$RESET"
  fi
  printf '\n%s版本：%sv %s%s\n' "$NUMBER" "$GREEN" "$VERSION" "$RESET"
  printf '%s备份目录：%s%s%s\n' "$NUMBER" "$GREEN" "$BACKUP_DIR" "$RESET"
  printf '%s快照目录：%s%s%s  -  %s备注：%ssnapshot%s\n' "$NUMBER" "$GREEN" "$BACKUP_DIR" "$BLUE" "$NUMBER" "$GREEN" "$RESET"
  printf '%s日志目录：%s%s%s\n' "$NUMBER" "$GREEN" "$MIGRATION_LOG_DIR" "$RESET"
  if [[ -n "$homepage_ipv4" ]]; then
    printf '%s当前服务器：%s%s%s  %sIPv4：%s%s%s\n' "$NUMBER" "$PURPLE" "$(get_current_server_label)" "$RESET" "$NUMBER" "$PURPLE" "$homepage_ipv4" "$RESET"
  else
    printf '%s当前服务器：%s%s%s\n' "$NUMBER" "$PURPLE" "$(get_current_server_label)" "$RESET"
  fi
  printf '%sGitHub：%s%s%s%s%s%s\n\n' "$NUMBER" "$BLUE" "$NO_UNDERLINE" "$LINK_OPEN" "$PROJECT_URL" "$LINK_CLOSE" "$RESET"
  if [[ ${1:-} == main ]]; then
    main_menu_separator
  elif [[ ${1:-} == migration ]]; then
    migration_menu_separator
  else
    section_separator adaptive
  fi
}

valid_domain() {
  local domain="${1:-}"
  [[ "$domain" =~ ^([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,}$ ]]
}

sanitize_domain() {
  local domain="$1"
  domain="${domain#http://}"
  domain="${domain#https://}"
  domain="${domain%%/*}"
  printf "%s" "$domain"
}

domain_to_db_name() {
  printf "%s" "$1" | sed 's/[^A-Za-z0-9]/_/g'
}

find_wp_config() {
  local dir="$1"
  local configs=() file
  # LDNMP installs WordPress below the domain directory.
  for file in "$dir/wp-config.php" "$dir/wordpress/wp-config.php"; do
    [[ ! -f "$file" ]] || configs+=("$file")
  done
  ((${#configs[@]} == 1)) || return 1
  printf '%s\n' "${configs[0]}"
}

wp_define_count() {
  local file="$1" key="$2"
  awk -v key="$key" '
    $0 ~ "^[[:space:]]*define[[:space:]]*\\([[:space:]]*[\"\047]" key "[\"\047][[:space:]]*," { count++ }
    END { print count + 0 }
  ' "$file"
}

wp_define_line() {
  local file="$1" key="$2"
  awk -v key="$key" '
    $0 ~ "^[[:space:]]*define[[:space:]]*\\([[:space:]]*[\"\047]" key "[\"\047][[:space:]]*," { print; exit }
  ' "$file"
}

parse_migration_wp_define() {
  local file="$1" key="$2"
  awk -v key="$key" '
    $0 ~ "^[[:space:]]*define[[:space:]]*\\([[:space:]]*[\"\047]" key "[\"\047][[:space:]]*," {
      line=$0
      sub(/^[^,]*,[[:space:]]*/, "", line)
      sub(/["\047][[:space:]]*\)[[:space:]]*;.*/, "", line)
      sub(/^[[:space:]]*["\047]/, "", line)
      print line
      exit
    }
  ' "$file"
}

parse_wp_table_prefix() {
  local file="$1"
  awk '
    /^[[:space:]]*\$table_prefix[[:space:]]*=/ {
      line=$0
      sub(/^[^=]*=[[:space:]]*/, "", line)
      sub(/["\047][[:space:]]*;.*$/, "", line)
      sub(/^[[:space:]]*["\047]/, "", line)
      print line
      exit
    }
  ' "$file"
}

validate_wp_table_prefix() {
  local file="$1" label="$2" count prefix
  count="$(awk '/^[[:space:]]*\$table_prefix[[:space:]]*=/ { count++ } END { print count + 0 }' "$file")"
  [[ "$count" == 1 ]] || { err "${label}的 table_prefix 必须存在且只能定义一次。"; return 1; }
  prefix="$(parse_wp_table_prefix "$file")"
  [[ "$prefix" =~ ^[A-Za-z0-9_]+$ ]] || { err "${label}的 table_prefix 不合法。"; return 1; }
  printf '%s' "$prefix"
}

validate_migration_wp_config() {
  local file="$1" label="$2" key count
  [[ -f "$file" ]] || { err "${label}缺少 wp-config.php。"; return 1; }
  for key in DB_NAME DB_USER DB_PASSWORD DB_HOST; do
    count="$(wp_define_count "$file" "$key")"
    if [[ "$count" != 1 ]]; then
      err "${label}的 ${key} 必须存在且只能定义一次。"
      return 1
    fi
  done
}

read_migration_db_config_file() {
  local wp_config="$1"
  validate_migration_wp_config "$wp_config" '目标 WordPress 配置' || return 1
  DB_NAME="$(parse_migration_wp_define "$wp_config" DB_NAME)"
  DB_USER="$(parse_migration_wp_define "$wp_config" DB_USER)"
  DB_PASSWORD="$(parse_migration_wp_define "$wp_config" DB_PASSWORD)"
  DB_HOST="$(parse_migration_wp_define "$wp_config" DB_HOST)"
  [[ -n "$DB_NAME" && -n "$DB_USER" && -n "$DB_HOST" ]] || { err '目标 WordPress 数据库配置不完整。'; return 1; }
}

list_sites_array() {
  local sites=()
  if [[ -d "$SITE_ROOT" ]]; then
    while IFS= read -r -d '' dir; do
      local name
      name="$(basename "$dir")"
      if find_wp_config "$dir" >/dev/null; then
        sites+=("$name")
      fi
    done < <(find "$SITE_ROOT" -mindepth 1 -maxdepth 1 -type d -print0 2>/dev/null | sort -z)
  fi
  if ((${#sites[@]} > 0)); then
    printf "%s\n" "${sites[@]}"
  fi
}

site_creation_timestamp() {
  local dir="$1" created modified
  created="$(stat -c %W -- "$dir" 2>/dev/null || true)"
  if [[ "$created" =~ ^[0-9]+$ ]] && ((created > 0)); then
    printf '%s' "$created"
    return 0
  fi
  modified="$(stat -c %Y -- "$dir" 2>/dev/null || true)"
  [[ "$modified" =~ ^[0-9]+$ ]] || modified=0
  printf '%s' "$modified"
}

list_sites_by_creation_array() {
  local records=() dir name timestamp
  if [[ -d "$SITE_ROOT" ]]; then
    while IFS= read -r -d '' dir; do
      name="$(basename "$dir")"
      if find_wp_config "$dir" >/dev/null; then
        timestamp="$(site_creation_timestamp "$dir")"
        records+=("$timestamp"$'\t'"$name")
      fi
    done < <(find "$SITE_ROOT" -mindepth 1 -maxdepth 1 -type d -print0 2>/dev/null)
  fi
  if ((${#records[@]} > 0)); then
    printf '%s\n' "${records[@]}" |
      LC_ALL=C sort -t $'\t' -k1,1nr -k2,2 |
      cut -f2-
  fi
}

site_database_is_empty() {
  local domain="$1" wp_config tables
  wp_config="$(find_wp_config "$(site_path "$domain")")" || return 2
  read_db_config_file "$wp_config" || return 2
  prepare_db_client mysql >/dev/null 2>&1 || return 2
  tables="$(run_mysql --batch --skip-column-names -e 'SHOW TABLES' "$DB_NAME" 2>/dev/null)" || return 2
  [[ -z "${tables//[[:space:]]/}" ]]
}

list_empty_sites_array() {
  local sites=() domain
  # 与“列出 WordPress 站点”使用同一份实时发现结果，避免两个列表因
  # 不同枚举路径或排序管道出现站点遗漏；数据库状态仍逐站实时检查。
  mapfile -t sites < <(list_sites_by_creation_array)
  for domain in "${sites[@]}"; do
    if site_database_is_empty "$domain" >/dev/null 2>&1; then
      printf '%s\n' "$domain"
    fi
  done
}

select_domain() {
  local title="${1:-请选择站点}" intro="${2:-}"
  local sites=() domain suffix i

  while true; do
    # 备份、还原和快照入口与主菜单统一：新创建的站点在前，旧站点在后。
    mapfile -t sites < <(list_sites_by_creation_array)
    header >&2
    if [[ -n "$intro" ]]; then
      printf '\n' >&2
      printf '%s%s%s\n' "$BOLD" "$intro" "$RESET" >&2
      printf '\n' >&2
      menu_separator >&2
    fi
    printf '%s%s：%s\n' "$BOLD" "$title" "$RESET" >&2
    menu_separator >&2
    if ((${#sites[@]} == 0)); then
      warn "未在 $SITE_ROOT 下找到 WordPress 站点。检查域名目录或其 wordpress 子目录中的 wp-config.php；同时存在两份配置时不自动选择。" >&2
    else
      for i in "${!sites[@]}"; do
        domain="${sites[$i]}"
        suffix=''
        if site_database_is_empty "$domain" >/dev/null 2>&1; then
          suffix="${GREEN}（空站点）${RESET}"
        fi
        printf '%s%d.%s %s%s%s\n' "$NUMBER" "$((i + 1))" "$BLUE" "$domain" "$suffix" "$RESET" >&2
        ((i + 1 < ${#sites[@]})) && printf '\n' >&2
      done
    fi
    render_return_section >&2

    ui_prompt '请输入编号，或直接输入域名：' >&2
    ui_read choice 2 || return 1
    choice="${choice//[[:space:]]/}"

    [[ "$choice" == "0" ]] && return 1

    if [[ "$choice" =~ ^[0-9]+$ ]]; then
      if (( ${#choice} <= 9 )) && (( 10#$choice >= 1 && 10#$choice <= ${#sites[@]} )); then
        printf "%s" "${sites[$((10#$choice - 1))]}"
        return 0
      fi
      menu_invalid_input "无效的编号，请重新选择。" >&2
      continue
    fi

    local domain
    domain="$(sanitize_domain "$choice")"
    if valid_domain "$domain"; then
      printf "%s" "$domain"
      return 0
    fi

    menu_invalid_input "域名格式不正确。" >&2
  done
}

select_existing_domain() {
  local title="${1:-请选择目标站点}" output_var="${2:-}" choice number domain selected
  local sites=()
  SELECTED_DOMAIN_INPUT_KIND=''

  while true; do
    mapfile -t sites < <(list_empty_sites_array)
    header >&2
    printf '%s%s：%s\n' "$BOLD" "$title" "$RESET" >&2
    section_separator adaptive >&2
    if ((${#sites[@]} == 0)); then
      warn "未在 $SITE_ROOT 下找到可用的空 WordPress 目标站点。" >&2
    else
      local i
      for i in "${!sites[@]}"; do
        printf '%s%d.%s %s%s\n' "$NUMBER" "$((i + 1))" "$BLUE" "${sites[$i]}" "$RESET" >&2
        ((i + 1 < ${#sites[@]})) && printf '\n' >&2
      done
    fi
    render_return_section adaptive >&2

    ui_prompt '请输入目标站点编号或域名：' >&2
    ui_read choice 2 || return 1
    [[ "$choice" == 0 ]] && return 1
    if [[ "$choice" =~ ^[0-9]{1,9}$ ]]; then
      number=$((10#$choice))
      if ((number >= 1 && number <= ${#sites[@]})); then
        SELECTED_DOMAIN_INPUT_KIND=number
        selected="${sites[$((number - 1))]}"
        if [[ -n "$output_var" ]]; then
          printf -v "$output_var" '%s' "$selected"
        else
          printf '%s' "$selected"
        fi
        return 0
      fi
    fi
    for domain in "${sites[@]}"; do
      if [[ "$choice" == "$domain" ]]; then
        SELECTED_DOMAIN_INPUT_KIND=domain
        if [[ -n "$output_var" ]]; then
          printf -v "$output_var" '%s' "$domain"
        else
          printf '%s' "$domain"
        fi
        return 0
      fi
    done
    if [[ "$choice" =~ ^[0-9]{1,9}$ ]]; then
      menu_invalid_input '无效的编号，请从当前站点列表中选择。' >&2
    else
      menu_invalid_input '目标域名不在当前站点列表中，请重新选择。' >&2
    fi
  done
}

migration_empty_site_ok() {
  local domain="$1"
  ok "✅ 已验证目标站点 < ${domain} > 为空站点，允许继续导入。"
}

confirm_numeric_target_domain() {
  local expected_domain="$1" confirmation
  while true; do
    ui_highlight_prompt $'\n已选择目标站点 < '"${expected_domain}"$' > 请输入完整域名确认：' "< ${expected_domain} >"
    ui_read confirmation 2 || return 1
    case "$confirmation" in
      "$expected_domain") return 0 ;;
      ''|0) warn '已取消目标站点确认。'; return 1 ;;
      *) menu_invalid_input "输入不匹配，请完整输入 ${expected_domain}；直接回车取消。"; clear_screen ;;
    esac
  done
}

site_path() {
  printf "%s/%s" "$SITE_ROOT" "$1"
}

parse_wp_define() {
  local file="$1"
  local key="$2"
  awk -v key="$key" '
    $0 ~ "define[[:space:]]*\\([[:space:]]*[\"\047]" key "[\"\047]" {
      line=$0
      sub(/^[^,]*,[[:space:]]*/, "", line)
      sub(/["\047][[:space:]]*\)[[:space:]]*;.*/, "", line)
      sub(/^[[:space:]]*["\047]/, "", line)
      print line
      exit
    }
  ' "$file"
}

read_db_config() {
  local domain="$1"
  local wp_config
  wp_config="$(find_wp_config "$(site_path "$domain")")" || {
    err "无法唯一确定 WordPress 配置：$(site_path "$domain")"
    return 1
  }

  read_db_config_file "$wp_config"
}

read_db_config_file() {
  local wp_config="$1"

  DB_NAME="$(parse_wp_define "$wp_config" "DB_NAME")"
  DB_USER="$(parse_wp_define "$wp_config" "DB_USER")"
  DB_PASSWORD="$(parse_wp_define "$wp_config" "DB_PASSWORD")"
  DB_HOST="$(parse_wp_define "$wp_config" "DB_HOST")"

  if [[ -z "$DB_NAME" || -z "$DB_USER" ]]; then
    err "无法从 wp-config.php 读取数据库名称或用户名。"
    return 1
  fi
  [[ -z "${DB_HOST:-}" ]] && DB_HOST="localhost"
  return 0
}

prepare_db_client() {
  local operation="$1" host="$DB_HOST" port='' binary state
  local candidates=()
  DB_CONTAINER="${SITEKIT_DB_CONTAINER:-${SITEBAK_DB_CONTAINER:-}}"
  DB_CLIENT=''
  DB_CONNECT_ARGS=()
  case "$operation" in
    dump) candidates=(mysqldump mariadb-dump) ;;
    mysql) candidates=(mysql mariadb) ;;
    *) err "未知数据库操作。"; return 1 ;;
  esac

  if [[ "$host" =~ ^([^:]+):([0-9]+)$ ]]; then
    host="${BASH_REMATCH[1]}"
    port="${BASH_REMATCH[2]}"
    if ((${#port} > 5)) || ((10#$port < 1 || 10#$port > 65535)); then
      err "数据库端口不合法。"
      return 1
    fi
  elif [[ "$host" == *:* ]]; then
    err "当前版本不支持此 DB_HOST 格式：$host"
    return 1
  fi

  # LDNMP uses DB_HOST=mysql and a container named mysql.
  if [[ -z "$DB_CONTAINER" && "$host" != localhost && "$host" != 127.0.0.1 ]] && command -v docker >/dev/null 2>&1; then
    if state="$(docker inspect --type container --format '{{.State.Running}}' "$host" 2>/dev/null)"; then
      DB_CONTAINER="$host"
    fi
  fi
  if [[ -n "$DB_CONTAINER" ]]; then
    if ! command -v docker >/dev/null 2>&1; then
      err "已指定数据库容器，但找不到 docker 命令。"
      return 1
    fi
    if ! state="$(docker inspect --type container --format '{{.State.Running}}' "$DB_CONTAINER" 2>/dev/null)" || [[ "$state" != true ]]; then
      err "数据库容器不存在或未运行：$DB_CONTAINER"
      return 1
    fi
    for binary in "${candidates[@]}"; do
      if docker exec "$DB_CONTAINER" sh -c 'command -v "$1" >/dev/null 2>&1' sh "$binary"; then
        DB_CLIENT="$binary"
        break
      fi
    done
    DB_CONNECT_ARGS=(-h 127.0.0.1 --protocol=TCP -P "${port:-3306}")
  else
    for binary in "${candidates[@]}"; do
      if command -v "$binary" >/dev/null 2>&1; then
        DB_CLIENT="$binary"
        break
      fi
    done
    DB_CONNECT_ARGS=(-h "$host")
    [[ -z "$port" ]] || DB_CONNECT_ARGS+=(--protocol=TCP -P "$port")
  fi
  if [[ -z "$DB_CLIENT" ]]; then
    err "未找到可用的数据库工具：${candidates[*]}。"
    err "数据库位置：${DB_CONTAINER:-$host}。LDNMP 请确认 mysql 容器已运行；自定义容器可设置 SITEKIT_DB_CONTAINER。"
    return 1
  fi
  local backend="${DB_CONTAINER:-本机}|$DB_CLIENT"
  if [[ "$DB_CLIENT_ANNOUNCED" != "$backend" ]]; then
    if [[ "$MIGRATION_STAGE_ACTIVE" == yes ]]; then
      [[ -z "${MIGRATION_LOG_FILE:-}" ]] || migration_log INFO "已连接数据库服务：${DB_CONTAINER:-本机}"
    else
      info "已连接数据库服务：${DB_CONTAINER:-本机}" >&2
    fi
    DB_CLIENT_ANNOUNCED="$backend"
  fi
}

run_db_client() {
  if [[ -n "$DB_CONTAINER" ]]; then
    local flags=()
    [[ "$DB_CLIENT" != mysql && "$DB_CLIENT" != mariadb ]] || flags+=(-i)
    MYSQL_PWD="${DB_PASSWORD:-}" docker exec "${flags[@]}" -e MYSQL_PWD "$DB_CONTAINER" \
      "$DB_CLIENT" "${DB_CONNECT_ARGS[@]}" -u "$DB_USER" "$@"
  else
    MYSQL_PWD="${DB_PASSWORD:-}" "$DB_CLIENT" "${DB_CONNECT_ARGS[@]}" -u "$DB_USER" "$@"
  fi
}

run_mysqldump() {
  local client_version client_help
  local options=(--single-transaction --quick --default-character-set=utf8mb4 --no-tablespaces)
  client_version="$(run_db_client --version)" || return 1
  if [[ "$DB_CLIENT" == mysqldump && "$client_version" != *MariaDB* ]]; then
    options+=(--set-gtid-purged=OFF)
    client_help="$(run_db_client --help)" || return 1
    # Single-site archives do not include server-wide masking policies.
    if grep -Eq -- '(^|[[:space:]])--masking[-_]policies([=[:space:]\[]|$)' <<< "$client_help"; then
      options+=(--masking_policies=OFF)
    fi
  fi
  run_db_client "${options[@]}" "$@"
}

run_mysql() {
  run_db_client "$@"
}

find_nginx_files() {
  local domain="$1"
  local results=()
  local dir
  for dir in "${NGINX_CONF_DIRS[@]}"; do
    [[ -d "$dir" ]] || continue
    while IFS= read -r -d '' file; do
      if grep -qE "(^|[[:space:]])${domain//./\\.}([[:space:];]|$)" "$file" 2>/dev/null; then
        results+=("$file")
      fi
    done < <(find "$dir" -maxdepth 2 -type f \( -name "*.conf" -o -name "*$domain*" \) -print0 2>/dev/null)
  done
  printf "%s\n" "${results[@]}" | awk 'NF && !seen[$0]++'
}

find_cert_dirs() {
  local domain="$1"
  local results=()
  local dir
  for dir in "${CERT_DIRS[@]}"; do
    [[ -d "$dir" ]] || continue
    while IFS= read -r -d '' item; do
      results+=("$item")
    done < <(find "$dir" -maxdepth 4 \( -type d -o -type f \) -name "*$domain*" -print0 2>/dev/null)
  done
  printf "%s\n" "${results[@]}" | awk 'NF && !seen[$0]++'
}

json_escape() {
  printf "%s" "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'
}

write_manifest() {
  local file="$1"
  local domain="$2"
  local created_at="$3"
  local site_dir="$4"
  local db_name="$5"
  local nginx_count="$6"
  local cert_count="$7"
  local archive_type="${8:-backup}" snapshot_reason="${9:-manual}"

  cat >"$file" <<EOF
{
  "tool": "sitekit",
  "version": "$(json_escape "$VERSION")",
  "archive_type": "$archive_type",
  "snapshot_reason": "$snapshot_reason",
  "created_at": "$(json_escape "$created_at")",
  "domain": "$(json_escape "$domain")",
  "site_dir": "$(json_escape "$site_dir")",
  "db_name": "$(json_escape "$db_name")",
  "db_host": "$(json_escape "$DB_HOST")",
  "web_root": "$(json_escape "$WEB_ROOT")",
  "site_root": "$(json_escape "$SITE_ROOT")",
  "nginx_files": $nginx_count,
  "cert_items": $cert_count
}
EOF
}

backup_site() (
  umask 077
  local domain="$1"
  local archive_type="${2:-backup}" snapshot_reason="${3:-manual}" label='备份'
  case "$archive_type" in
    backup) ;;
    snapshot) label='完整快照' ;;
    *) err "不支持的备份类型。"; return 1 ;;
  esac
  domain="$(sanitize_domain "$domain")"

  if ! valid_domain "$domain"; then
    err "域名格式不正确：$domain"
    return 1
  fi

  local dir
  dir="$(site_path "$domain")"
  if [[ ! -d "$dir" ]] || ! find_wp_config "$dir" >/dev/null; then
    err "未找到 WordPress 站点：$dir"
    return 1
  fi

  need_cmd tar gzip awk sed find grep date
  mkdir -p "$BACKUP_DIR"
  read_db_config "$domain"

  if [[ -z "${DB_USER:-}" || -z "${DB_NAME:-}" ]]; then
    err "无法从 wp-config.php 读取数据库信息。"
    return 1
  fi
  if [[ ! "$DB_NAME" =~ ^[A-Za-z0-9_-]+$ ]]; then
    err "数据库名称包含不支持的字符。"
    return 1
  fi
  prepare_db_client dump

  local timestamp archive tmp created_at nginx_count cert_count partial=''
  timestamp="$(date +"%Y%m%d_%H%M%S")"
  created_at="$(date -Iseconds)"
  archive="$BACKUP_DIR/${domain}_${timestamp}.tar.gz"
  [[ "$archive_type" != snapshot ]] || archive="$BACKUP_DIR/${domain}_snapshot_${timestamp}.tar.gz"
  [[ ! -e "$archive" ]] || { err "同名备份已存在，请稍后重试。"; return 1; }
  tmp="$(mktemp -d "/tmp/sitekit.${domain}.XXXXXX")"

  trap 'rm -rf -- "$tmp"; [[ -z "$partial" ]] || rm -f -- "$partial"' EXIT

  info "正在备份站点文件..."
  mkdir -p "$tmp/files" "$tmp/database" "$tmp/nginx" "$tmp/certs" "$tmp/meta"
  tar -C "$dir" -czf "$tmp/files/site-files.tar.gz" .

  info "正在导出数据库：$DB_NAME"
  if ! run_mysqldump "$DB_NAME" 2>"$tmp/meta/database-stderr.log" | gzip >"$tmp/database/${DB_NAME}.sql.gz"; then
    cat "$tmp/meta/database-stderr.log" >&2
    err "数据库导出失败，未生成备份包。"
    return 1
  fi
  if [[ -s "$tmp/meta/database-stderr.log" ]]; then
    cat "$tmp/meta/database-stderr.log" >&2
    if grep -Eiq '(^|[^[:alnum:]_])(error|fatal)([^[:alnum:]_]|$)|couldn.t execute' "$tmp/meta/database-stderr.log"; then
      err "数据库工具报告错误，未生成备份包。"
      return 1
    fi
  fi

  info "正在收集 Nginx 配置..."
  mapfile -t nginx_files < <(find_nginx_files "$domain")
  nginx_count="${#nginx_files[@]}"
  if [[ "$archive_type" == snapshot ]] && ((nginx_count == 0)); then
    err "未找到站点 Nginx 配置，无法创建完整快照。"
    return 1
  fi
  if ((nginx_count > 0)); then
    printf "%s\n" "${nginx_files[@]}" >"$tmp/meta/nginx-files.txt"
    tar -czf "$tmp/nginx/nginx-files.tar.gz" -T "$tmp/meta/nginx-files.txt"
  fi

  info "正在收集 SSL 证书..."
  mapfile -t cert_items < <(find_cert_dirs "$domain")
  cert_count="${#cert_items[@]}"
  if [[ "$archive_type" == snapshot ]] && ((cert_count == 0)) && grep -Eq '^[[:space:]]*ssl_certificate(_key)?[[:space:]]' "${nginx_files[@]}"; then
    err "站点配置了 HTTPS，但未找到证书，无法创建完整快照。"
    return 1
  fi
  if ((cert_count > 0)); then
    printf "%s\n" "${cert_items[@]}" >"$tmp/meta/cert-items.txt"
    tar -czf "$tmp/certs/cert-items.tar.gz" -T "$tmp/meta/cert-items.txt"
  fi

  write_manifest "$tmp/manifest.json" "$domain" "$created_at" "$dir" "$DB_NAME" "$nginx_count" "$cert_count" "$archive_type" "$snapshot_reason"
  cat >"$tmp/restore-notes.txt" <<EOF
此备份由 SiteKit 生成。

恢复建议：
1. 优先在同样的 LDNMP 环境中恢复。
2. 同域名恢复通常不需要修改 WordPress 设置。
3. 商业插件授权是否保持激活取决于插件厂商。
4. 恢复前 SiteKit 会询问是否创建当前站点快照。
EOF

  info "正在生成压缩包：$archive"
  partial="$(mktemp "$BACKUP_DIR/.sitekit.${domain}.XXXXXX")"
  tar -C "$tmp" -czf "$partial" .
  ln "$partial" "$archive"
  ok "${label}完成：$archive"
)

archive_kind() {
  local name="${1##*/}" domain
  if [[ "$name" =~ ^(.+)_snapshot_[0-9]{8}_[0-9]{6}\.tar\.gz$ ]]; then
    domain="${BASH_REMATCH[1]}"; valid_domain "$domain" || return 1
    printf 'snapshot'
  elif [[ "$name" =~ ^(.+)_before_restore_[0-9]{8}_[0-9]{6}\.tar\.gz$ ]]; then
    domain="${BASH_REMATCH[1]}"; valid_domain "$domain" || return 1
    printf 'legacy'
  elif [[ "$name" =~ ^(.+)_[0-9]{8}_[0-9]{6}\.tar\.gz$ ]]; then
    domain="${BASH_REMATCH[1]}"; valid_domain "$domain" || return 1
    printf 'backup'
  else
    return 1
  fi
}

archive_label() {
  case "$(archive_kind "$1")" in
    snapshot) printf '完整快照' ;;
    legacy) printf '旧版文件快照（不可完整恢复）' ;;
    *) printf '普通备份' ;;
  esac
}

terminal_text_width() {
  local text="$1" width
  width="$(printf '%s' "$text" | wc -L 2>/dev/null || true)"
  [[ "$width" =~ ^[0-9]+$ ]] || width="${#text}"
  printf '%s' "$width"
}

pad_terminal_text() {
  local text="$1" width="$2" current padding
  current="$(terminal_text_width "$text")"
  padding=$((width - current))
  printf '%s' "$text"
  if ((padding > 0)); then
    printf '%*s' "$padding" ''
  fi
}

render_archive_list() {
  local output_fd="$1"
  shift
  local show_number="$1"
  shift
  local files=("$@") labels=() names=() sizes=() mtimes=()
  local file label name size mtime i label_width=0 name_width=0 size_width=0 width
  for file in "${files[@]}"; do
    label="[$(archive_label "$file")]"
    name="${file##*/}"
    size="$(du -h "$file" | awk '{print $1}')"
    mtime="$(date -r "$file" +"%Y-%m-%d %H:%M:%S")"
    labels+=("$label")
    names+=("$name")
    sizes+=("$size")
    mtimes+=("$mtime")
    width="$(terminal_text_width "$label")"; ((width > label_width)) && label_width=$width
    width="$(terminal_text_width "$name")"; ((width > name_width)) && name_width=$width
    width="$(terminal_text_width "$size")"; ((width > size_width)) && size_width=$width
  done

  for i in "${!files[@]}"; do
    if [[ "$show_number" == yes ]]; then
      printf '%s%d.%s ' "$NUMBER" "$((i + 1))" "$BLUE" >&"$output_fd"
    else
      printf '%s' "$BLUE" >&"$output_fd"
    fi
    pad_terminal_text "${labels[$i]}" "$label_width" >&"$output_fd"
    printf '  ' >&"$output_fd"
    pad_terminal_text "${names[$i]}" "$name_width" >&"$output_fd"
    printf '  ' >&"$output_fd"
    pad_terminal_text "${sizes[$i]}" "$size_width" >&"$output_fd"
    printf '  %s%s\n' "${mtimes[$i]}" "$RESET" >&"$output_fd"
  done
}

list_backups_for_domain() {
  local domain="${1:-}" filter="${2:-backup}" file kind name
  [[ -d "$BACKUP_DIR" ]] || return 0
  while IFS= read -r file; do
    kind="$(archive_kind "$file")" || continue
    name="${file##*/}"
    [[ -z "$domain" || "$name" == "${domain}_"* ]] || continue
    case "$filter:$kind" in
      all:*|backup:backup|snapshot:snapshot|snapshots:snapshot|snapshots:legacy) printf '%s\n' "$file" ;;
    esac
  done < <(find "$BACKUP_DIR" -maxdepth 1 -type f -name '*.tar.gz' -printf '%T@ %p\n' | sort -rn | cut -d' ' -f2-)
}

select_backup() {
  local domain="${1:-}"
  local filter="${2:-backup}" action="${3:-恢复}" mode="${4:-}" choice number title separator=menu intro="" tip=""
  case "$filter" in
    backup) title='普通备份' ;;
    snapshot|snapshots) title='快照' ;;
    *) title='备份' ;;
  esac
  local backups=()
  mapfile -t backups < <(list_backups_for_domain "$domain" "$filter")

  case "$mode" in
    change-domain)
      intro='适用于同服务器或跨服务器导入并更换域名'
      tip='请提前创建 WordPress 空站点，无需完成安装向导。'
      ;;
    keep-domain)
      intro='适用于跨服务器导入并保留域名'
      tip='请将原域名解析到目标服务器，脚本会自动创建或复用空站点。'
      ;;
  esac

  while true; do
    header >&2
    if [[ -n "$intro" ]]; then
      separator=adaptive
      printf '%s%s%s\n\n' "$BLUE" "$intro" "$RESET" >&2
      printf '%sTips：%s%s\n' "$YELLOW" "$tip" "$RESET" >&2
      section_separator "$separator" >&2
    fi
    if [[ -n "$domain" ]]; then
      printf '%s%s 可用%s：%s\n' "$BOLD" "$domain" "$title" "$RESET" >&2
    else
      printf '%s可用%s：%s\n' "$BOLD" "$title" "$RESET" >&2
    fi
    section_separator "$separator" >&2

    if ((${#backups[@]} == 0)); then
      if [[ -n "$domain" && "$filter" == backup ]]; then
        warn "当前域名无可用备份：$domain" >&2
      elif [[ -n "$domain" ]]; then
        warn "当前域名无可用${title}：$domain" >&2
      else
        warn "未找到${title}文件。" >&2
      fi
      render_return_section "$separator" >&2
      ui_prompt '请选择：' >&2
      ui_read choice 2 || return 1
      [[ "$choice" == "0" ]] || menu_invalid_input >&2
      return 1
    fi

    render_archive_list 2 yes "${backups[@]}"
    render_return_section "$separator" >&2
    ui_prompt "请选择要${action}的文件：" >&2
    ui_read choice 2 || return 1

    [[ "$choice" == "0" ]] && return 1
    if [[ "$choice" =~ ^[0-9]{1,9}$ ]]; then
      number=$((10#$choice))
      if ((number >= 1 && number <= ${#backups[@]})); then
        printf "%s" "${backups[$((number - 1))]}"
        return 0
      fi
    fi
    menu_invalid_input "无效的选择，请输入正确编号或 0 返回。" >&2
  done
}

extract_manifest_value() {
  local file="$1"
  local key="$2"
  sed -n "s/.*\"$key\"[[:space:]]*:[[:space:]]*\"\\([^\"]*\\)\".*/\\1/p" "$file" | head -n 1
}

manifest_string_once() {
  local file="$1" key="$2" occurrences
  local values=()
  occurrences="$(grep -o "\"$key\"[[:space:]]*:" "$file" | wc -l || true)"
  [[ "$occurrences" == 1 ]] || { err "manifest.json 中的 $key 必须存在且只能出现一次。"; return 1; }
  mapfile -t values < <(sed -n "s/.*\"$key\"[[:space:]]*:[[:space:]]*\"\\([^\"]*\\)\".*/\\1/p" "$file")
  if ((${#values[@]} != 1)); then
    err "manifest.json 中的 $key 必须存在且只能出现一次。"
    return 1
  fi
  printf '%s' "${values[0]}"
}

manifest_number_once() {
  local file="$1" key="$2" occurrences
  local values=()
  occurrences="$(grep -o "\"$key\"[[:space:]]*:" "$file" | wc -l || true)"
  [[ "$occurrences" == 1 ]] || { err "manifest.json 中的 $key 必须存在且只能出现一次。"; return 1; }
  mapfile -t values < <(sed -n "s/.*\"$key\"[[:space:]]*:[[:space:]]*\\([0-9][0-9]*\\).*/\\1/p" "$file")
  if ((${#values[@]} != 1)); then
    err "manifest.json 中的 $key 必须存在且只能出现一次。"
    return 1
  fi
  printf '%s' "${values[0]}"
}

canonical_archive_member_path() {
  local path="$1" component canonical=''
  local components=()
  while [[ "$path" == ./* ]]; do path="${path#./}"; done
  IFS='/' read -r -a components <<< "$path"
  for component in "${components[@]}"; do
    case "$component" in
      ''|.) continue ;;
      ..) return 1 ;;
      *) canonical+="${canonical:+/}$component" ;;
    esac
  done
  printf '%s' "${canonical:-.}"
}

validate_tar_archive() {
  local archive="$1" label="$2" allow_symlinks="${3:-no}" listing verbose member canonical type line target
  local index part parent
  local members=() verbose_lines=() parts=()
  declare -A seen=() member_types=() required_parents=()
  if ! listing="$(tar --quoting-style=escape -tzf "$archive")"; then
    err "${label}无法读取。"
    return 1
  fi
  if ! verbose="$(tar --quoting-style=escape -tzvf "$archive")"; then
    err "${label}类型检查失败。"
    return 1
  fi
  mapfile -t members <<< "$listing"
  mapfile -t verbose_lines <<< "$verbose"
  ((${#members[@]} == ${#verbose_lines[@]})) || { err "${label}成员列表无法可靠解析。"; return 1; }

  for index in "${!members[@]}"; do
    member="${members[$index]}"
    line="${verbose_lines[$index]}"
    type="${line:0:1}"
    [[ -n "$member" ]] || { err "${label}包含空文件名。"; return 1; }
    if [[ "$member" == /* || "$member" == *$'\r'* ]] || ! canonical="$(canonical_archive_member_path "$member")"; then
      err "${label}包含越界路径：$member"
      return 1
    fi
    [[ -z "${seen[$canonical]+x}" ]] || { err "${label}包含重复成员路径：$member"; return 1; }
    case "$type" in
      -|d) ;;
      l)
        [[ "$allow_symlinks" == yes ]] || { err "${label}不允许包含符号链接。"; return 1; }
        ;;
      h) err "${label}包含不支持的硬链接。"; return 1 ;;
      *) err "${label}包含设备、管道或其他不支持的特殊文件。"; return 1 ;;
    esac

    if [[ "$canonical" != . ]]; then
      IFS='/' read -r -a parts <<< "$canonical"
      parent=''
      for ((part=0; part<${#parts[@]}-1; part++)); do
        parent+="${parent:+/}${parts[$part]}"
        case "${member_types[$parent]:-}" in
          l|-) err "${label}包含经由链接或文件父路径写入的成员：$member"; return 1 ;;
        esac
        required_parents[$parent]=1
      done
      if [[ "$type" != d && -n "${required_parents[$canonical]+x}" ]]; then
        err "${label}包含会覆盖既有父路径的成员：$member"
        return 1
      fi
    fi

    if [[ "$type" == l ]]; then
      [[ "$line" == *' -> '* ]] || { err "${label}包含无法识别的符号链接。"; return 1; }
      target="${line##* -> }"
      if [[ -z "$target" || "$target" == /* ]] || ! canonical_archive_member_path "$target" >/dev/null; then
        err "${label}包含指向目录外部的符号链接。"
        return 1
      fi
    fi
    seen[$canonical]=1
    member_types[$canonical]="$type"
  done
}

validate_extracted_tree() {
  local root="$1" label="$2" root_real link target resolved special
  root_real="$(realpath -e -- "$root")" || return 1
  special="$(find "$root" -mindepth 1 ! -type f ! -type d ! -type l -print -quit)"
  if [[ -n "$special" ]]; then
    err "${label}包含不支持的特殊文件：$special"
    return 1
  fi
  while IFS= read -r -d '' link; do
    target="$(readlink -- "$link")" || return 1
    [[ "$target" != /* ]] || { err "${label}包含绝对符号链接：$link"; return 1; }
    resolved="$(realpath -m -- "$(dirname -- "$link")/$target")" || return 1
    case "$resolved" in
      "$root_real"|"$root_real"/*) ;;
      *) err "${label}包含指向目录外部的符号链接：$link"; return 1 ;;
    esac
  done < <(find "$root" -type l -print0)
}

extract_safe_tar() {
  local archive="$1" destination="$2" label="$3" allow_symlinks="${4:-no}"
  validate_tar_archive "$archive" "$label" "$allow_symlinks" || return 1
  if [[ -e "$destination" ]]; then
    [[ -d "$destination" && -z "$(find "$destination" -mindepth 1 -print -quit)" ]] || {
      err "${label}的解压目标不是空目录。"
      return 1
    }
  else
    mkdir -p "$destination"
  fi
  tar --no-same-owner --delay-directory-restore -C "$destination" -xzf "$archive" || {
    err "${label}解压失败。"
    return 1
  }
  validate_extracted_tree "$destination" "$label"
}

inspect_migration_archive() {
  local archive="$1" package_dir="$2" source_site_dir="$3"
  local manifest tool archive_type version created_at source_site_dir_record source_db_host filename_domain db_name wp_config source_db_name component count payload source_scheme
  [[ -f "$archive" ]] || { err "备份文件不存在：$archive"; return 1; }
  [[ "$(archive_kind "$archive" || true)" == backup ]] || { err '站点导入只接受普通备份。'; return 1; }

  migration_progress '正在检查并解压外层备份包，大文件可能需要数分钟，请耐心等待。'
  extract_safe_tar "$archive" "$package_dir" '外层备份包' no || return 1
  migration_progress_set 25 '正在核验清单和数据库压缩包'
  manifest="$package_dir/manifest.json"
  [[ -f "$manifest" ]] || { err '备份包缺少 manifest.json。'; return 1; }
  [[ -f "$package_dir/files/site-files.tar.gz" ]] || { err '备份包缺少站点文件。'; return 1; }
  [[ -f "$package_dir/restore-notes.txt" && -d "$package_dir/meta" ]] || { err '备份包结构不完整。'; return 1; }

  tool="$(manifest_string_once "$manifest" tool)" || return 1
  version="$(manifest_string_once "$manifest" version)" || return 1
  archive_type="$(manifest_string_once "$manifest" archive_type)" || return 1
  created_at="$(manifest_string_once "$manifest" created_at)" || return 1
  MIGRATION_SOURCE_DOMAIN="$(manifest_string_once "$manifest" domain)" || return 1
  MIGRATION_SOURCE_URL="$MIGRATION_SOURCE_DOMAIN"
  source_site_dir_record="$(manifest_string_once "$manifest" site_dir)" || return 1
  db_name="$(manifest_string_once "$manifest" db_name)" || return 1
  source_db_host="$(manifest_string_once "$manifest" db_host)" || return 1
  [[ ( "$tool" == sitekit || "$tool" == sitebak ) && -n "$version" && -n "$created_at" && -n "$source_site_dir_record" && -n "$source_db_host" && "$archive_type" == backup ]] || { err '所选文件不是 SiteKit 普通备份。'; return 1; }
  valid_domain "$MIGRATION_SOURCE_DOMAIN" || { err "备份包源域名不合法：$MIGRATION_SOURCE_DOMAIN"; return 1; }
  [[ "$db_name" =~ ^[A-Za-z0-9_-]+$ ]] || { err '备份包数据库名称不合法。'; return 1; }
  if [[ "${archive##*/}" =~ ^(.+)_[0-9]{8}_[0-9]{6}\.tar\.gz$ ]]; then
    filename_domain="${BASH_REMATCH[1]}"
  else
    err '普通备份文件名不合法。'
    return 1
  fi
  [[ "$filename_domain" == "$MIGRATION_SOURCE_DOMAIN" ]] || { err '备份文件名与 manifest 源域名不一致。'; return 1; }

  [[ -f "$package_dir/database/${db_name}.sql.gz" ]] || { err '备份包缺少清单指定的数据库文件。'; return 1; }
  gzip -t "$package_dir/database/${db_name}.sql.gz" || { err '数据库压缩文件校验失败。'; return 1; }
  MIGRATION_SOURCE_DB="$db_name"
  migration_progress_set 50 '正在核验备份组件'

  for component in nginx certs; do
    case "$component" in
      nginx) count="$(manifest_number_once "$manifest" nginx_files)" || return 1; payload="$package_dir/nginx/nginx-files.tar.gz" ;;
      certs) count="$(manifest_number_once "$manifest" cert_items)" || return 1; payload="$package_dir/certs/cert-items.tar.gz" ;;
    esac
    if ((count > 0)); then
      [[ -f "$payload" ]] || { err "备份清单声明了 $component 载荷，但文件不存在。"; return 1; }
    fi
    [[ ! -f "$payload" ]] || tar -tzf "$payload" >/dev/null || { err "备份中的 $component 载荷无法读取。"; return 1; }
  done

  if [[ -f "$package_dir/nginx/nginx-files.tar.gz" ]]; then
    extract_safe_tar "$package_dir/nginx/nginx-files.tar.gz" "$package_dir/source-nginx" '源站 Nginx 配置' no || return 1
    source_scheme="$(detect_archived_source_scheme "$package_dir/source-nginx" "$MIGRATION_SOURCE_DOMAIN" || true)"
    [[ -z "$source_scheme" ]] || MIGRATION_SOURCE_URL="${source_scheme}://${MIGRATION_SOURCE_DOMAIN}"
  fi

  migration_progress '正在解压并检查站点文件，请耐心等待。'
  extract_safe_tar "$package_dir/files/site-files.tar.gz" "$source_site_dir" '站点文件包' yes || return 1
  migration_progress_set 75 '正在核验源站配置与备份指纹'
  wp_config="$(find_wp_config "$source_site_dir")" || { err '备份包中无法唯一确定 WordPress Root。'; return 1; }
  validate_migration_wp_config "$wp_config" '源站 WordPress 配置' || return 1
  source_db_name="$(parse_migration_wp_define "$wp_config" DB_NAME)"
  [[ "$source_db_name" == "$db_name" ]] || { err 'manifest 与源站 WordPress 数据库名称不一致。'; return 1; }
  MIGRATION_SOURCE_TABLE_PREFIX="$(validate_wp_table_prefix "$wp_config" '源站 WordPress 配置')" || return 1
  MIGRATION_SOURCE_WP_ROOT="$(dirname -- "$wp_config")"
}

replace_migration_wp_define() {
  local config="$1" key="$2" replacement_file="$3" output mode
  mode="$(stat -c '%a' "$config")" || return 1
  output="$(mktemp "$(dirname -- "$config")/.wp-config.${key}.XXXXXX")" || return 1
  if ! awk -v key="$key" -v replacement_file="$replacement_file" '
    BEGIN {
      if ((getline replacement < replacement_file) <= 0) exit 40
      close(replacement_file)
    }
    $0 ~ "^[[:space:]]*define[[:space:]]*\\([[:space:]]*[\"\047]" key "[\"\047][[:space:]]*," {
      print replacement
      replaced++
      next
    }
    { print }
    END { if (replaced != 1) exit 41 }
  ' "$config" > "$output"; then
    rm -f -- "$output"
    err "暂存 wp-config.php 时无法替换 $key。"
    return 1
  fi
  chmod "$mode" "$output"
  mv -f -- "$output" "$config"
}

adapt_migration_url_constants() {
  local config="$1" source_domain="$2" target_url="$3" output mode
  mode="$(stat -c '%a' "$config")" || return 1
  output="$(mktemp "$(dirname -- "$config")/.wp-config.url.XXXXXX")" || return 1
  if ! awk -v source_domain="$source_domain" -v target_url="$target_url" '
    /WP_HOME|WP_SITEURL/ {
      if ($0 ~ /^[[:space:]]*(\/\/|#|\/\*|\*)/) { print; next }
      if ($0 !~ /^[[:space:]]*define[[:space:]]*\([[:space:]]*["\047]WP_(HOME|SITEURL)["\047][[:space:]]*,[[:space:]]*["\047]https?:\/\/[A-Za-z0-9.-]+["\047][[:space:]]*\)[[:space:]]*;[[:space:]]*(\/\/.*)?$/) exit 41
      key = ($0 ~ /^[[:space:]]*define[[:space:]]*\([[:space:]]*["\047]WP_HOME["\047]/) ? "WP_HOME" : "WP_SITEURL"
      value = $0
      sub(/^[^,]*,[[:space:]]*["\047]/, "", value)
      sub(/["\047][[:space:]]*\).*/, "", value)
      if (value != "http://" source_domain && value != "https://" source_domain && value != target_url) exit 42
      if (++seen[key] != 1) exit 43
      print "define(\047" key "\047, \047" target_url "\047);"
      next
    }
    { print }
  ' "$config" > "$output"; then
    rm -f -- "$output"
    err '源站 wp-config.php 的 WP_HOME/WP_SITEURL 不能唯一安全适配目标网址，尚未写入目标站点。'
    return 1
  fi
  chmod "$mode" "$output" || { rm -f -- "$output"; return 1; }
  mv -f -- "$output" "$config" || { rm -f -- "$output"; return 1; }
}

prepare_migration_stage() {
  local source_wp_root="$1" target_wp_config="$2" stage_root="$3" source_domain="$4" target_url="$5" key replacement_file staged_config source_prefix staged_prefix
  source_prefix="$(validate_wp_table_prefix "$source_wp_root/wp-config.php" '源站 WordPress 配置')" || return 1
  mkdir -p "$stage_root"
  cp -a -- "$source_wp_root/." "$stage_root/" || return 1
  migration_checkpoint 50 '正在适配暂存配置'
  staged_config="$stage_root/wp-config.php"
  [[ -f "$staged_config" ]] || { err '暂存 WordPress Root 缺少 wp-config.php。'; return 1; }
  for key in DB_NAME DB_USER DB_PASSWORD DB_HOST; do
    replacement_file="$(mktemp "$stage_root/.target-${key}.XXXXXX")" || return 1
    chmod 0600 "$replacement_file"
    wp_define_line "$target_wp_config" "$key" > "$replacement_file"
    replace_migration_wp_define "$staged_config" "$key" "$replacement_file" || { rm -f -- "$replacement_file"; return 1; }
    rm -f -- "$replacement_file"
  done
  adapt_migration_url_constants "$staged_config" "$source_domain" "$target_url" || return 1
  migration_checkpoint 75 '正在复核暂存配置'
  validate_migration_wp_config "$staged_config" '暂存 WordPress 配置' || return 1
  for key in DB_NAME DB_USER DB_PASSWORD DB_HOST; do
    if [[ "$(parse_migration_wp_define "$staged_config" "$key")" != "$(parse_migration_wp_define "$target_wp_config" "$key")" ]]; then
      err "暂存 WordPress 配置中的 $key 与目标站点不一致。"
      return 1
    fi
  done
  staged_prefix="$(validate_wp_table_prefix "$staged_config" '暂存 WordPress 配置')" || return 1
  [[ "$staged_prefix" == "$source_prefix" ]] || { err '暂存 WordPress 配置的 table_prefix 发生变化。'; return 1; }
}

validate_migration_target_scope() {
  local domain="$1" wp_config="$2" site_root_real target_dir_real wp_config_real wp_root_real expected
  site_root_real="$(realpath -e -- "$SITE_ROOT")" || { err "无法解析站点目录：$SITE_ROOT"; return 1; }
  target_dir_real="$(realpath -e -- "$(site_path "$domain")")" || { err '无法解析目标域名目录。'; return 1; }
  expected="$site_root_real/$domain"
  [[ "$target_dir_real" == "$expected" ]] || { err '目标域名目录解析结果超出站点目录。'; return 1; }
  wp_config_real="$(realpath -e -- "$wp_config")" || { err '无法解析目标 wp-config.php。'; return 1; }
  wp_root_real="$(dirname -- "$wp_config_real")"
  case "$wp_root_real" in
    "$target_dir_real"|"$target_dir_real"/*) ;;
    *) err '目标 WordPress Root 解析结果超出所选域名目录。'; return 1 ;;
  esac
  MIGRATION_TARGET_WP_ROOT="$wp_root_real"
}

verify_empty_target_database() {
  local tables tcp_args=() quiet="${1:-no}"
  [[ "$DB_NAME" =~ ^[A-Za-z0-9_-]+$ ]] || { err '目标数据库名称包含不支持的字符。'; return 1; }
  prepare_db_client mysql || return 1
  tcp_args=("${DB_CONNECT_ARGS[@]}")
  if ! tables="$(run_mysql --batch --skip-column-names -e 'SHOW TABLES' "$DB_NAME" 2>/dev/null)"; then
    if [[ -n "$DB_CONTAINER" && "$DB_HOST" != localhost && "$DB_HOST" != 127.0.0.1 ]]; then
      DB_CONNECT_ARGS=()
      migration_log INFO "数据库 TCP 检查失败，回退使用容器本地 Socket；容器=$DB_CONTAINER"
      if ! tables="$(run_mysql --batch --skip-column-names -e 'SHOW TABLES' "$DB_NAME" 2>/dev/null)"; then
        DB_CONNECT_ARGS=("${tcp_args[@]}")
        [[ "$quiet" == yes ]] || err '无法连接并检查目标数据库。'
        return 1
      fi
    else
      [[ "$quiet" == yes ]] || err '无法连接并检查目标数据库。'
      return 1
    fi
  fi
  if [[ -n "${tables//[[:space:]]/}" ]]; then
    err "目标数据库不是空库，检测到数据表：$DB_NAME"
    return 1
  fi
}

wait_for_empty_target_database() {
  local initial_wait="${SITEKIT_DB_READY_INITIAL_WAIT:-${SITEBAK_DB_READY_INITIAL_WAIT:-5}}" interval="${SITEKIT_DB_READY_INTERVAL:-${SITEBAK_DB_READY_INTERVAL:-3}}" max_retries="${SITEKIT_DB_READY_RETRIES:-${SITEBAK_DB_READY_RETRIES:-10}}" retry=0
  local domain_label="${GREEN}< ${MIGRATION_SOURCE_DOMAIN:-目标站点} >${RESET}"
  migration_stage_status "正在等待同域名目标数据库就绪：${domain_label}"
  sleep "$initial_wait"
  while true; do
    if verify_empty_target_database yes; then
      return 0
    fi
    if (( retry >= max_retries )); then
      err "目标数据库在首次等待 ${initial_wait} 秒并重试 ${max_retries} 次后仍未就绪。"
      return 1
    fi
    ((retry += 1))
    migration_stage_status "目标数据库尚未就绪，${interval} 秒后第 ${retry}/${max_retries} 次重试：${domain_label}"
    sleep "$interval"
  done
}

classify_nginx_domain_blocks() {
  local file="$1" domain="$2"
  awk -v domain="$domain" '
    function brace_delta(text, copy, opens, closes) {
      copy=text
      opens=gsub(/\{/, "{", copy)
      copy=text
      closes=gsub(/\}/, "}", copy)
      return opens - closes
    }
    function classify_block(text, directives, directive_count, directive_index, normalized, fields, field_count, field_index, endpoint, scan_index) {
      matched=has_443=has_443_ssl=has_http=has_cert=has_key=has_any_ssl=0
      directive_count=split(text, directives, /;/)
      for (directive_index=1; directive_index<=directive_count; directive_index++) {
        normalized=directives[directive_index]
        gsub(/[{}\t\r]/, " ", normalized)
        field_count=split(normalized, fields, /[[:space:]]+/)
        for (field_index=1; field_index<=field_count; field_index++) {
          if (fields[field_index] == "server_name") {
            for (scan_index=field_index+1; scan_index<=field_count; scan_index++) {
              if (fields[scan_index] == domain) matched=1
            }
          } else if (fields[field_index] == "listen") {
            endpoint=fields[field_index+1]
            if (endpoint ~ /(^|:)443$/) {
              has_443=1
              for (scan_index=field_index+2; scan_index<=field_count; scan_index++) {
                if (fields[scan_index] == "ssl") has_443_ssl=1
              }
            }
            if (endpoint ~ /(^|:)80$/) has_http=1
            for (scan_index=field_index+2; scan_index<=field_count; scan_index++) {
              if (fields[scan_index] == "ssl") has_any_ssl=1
            }
          } else if (fields[field_index] == "ssl_certificate") {
            has_cert=1
          } else if (fields[field_index] == "ssl_certificate_key") {
            has_key=1
          }
        }
      }
      if (!matched) return
      if (has_443 || has_any_ssl || has_cert || has_key) {
        if (has_443 && has_443_ssl && has_cert && has_key) print "HTTPS"
        else print "TLS_INCOMPLETE"
      } else if (has_http) {
        print "HTTP"
      } else {
        print "NO_LISTEN"
      }
    }
    {
      line=$0
      sub(/#.*/, "", line)
      if (!inside && line ~ /^[[:space:]]*server[[:space:]]*\{/) {
        inside=1
        block=line
        depth=brace_delta(line)
        if (depth == 0) { classify_block(block); block=""; inside=0 }
        next
      }
      if (inside) {
        block=block "\n" line
        depth+=brace_delta(line)
        if (depth == 0) { classify_block(block); block=""; inside=0 }
      }
    }
    END { if (inside) exit 42 }
  ' "$file"
}

detect_target_scheme() {
  local domain="$1" file statuses block_status
  local has_https=0 has_http=0 has_incomplete=0 matching_blocks=0
  local nginx_files=()
  mapfile -t nginx_files < <(find_nginx_files "$domain")
  ((${#nginx_files[@]} > 0)) || { err "未找到目标域名 Nginx 配置：$domain"; return 1; }
  for file in "${nginx_files[@]}"; do
    if ! statuses="$(classify_nginx_domain_blocks "$file" "$domain")"; then
      err "目标域名的 Nginx server 块无法解析：$file"
      return 1
    fi
    while IFS= read -r block_status; do
      [[ -n "$block_status" ]] || continue
      ((matching_blocks+=1))
      case "$block_status" in
        HTTPS) has_https=1 ;;
        HTTP) has_http=1 ;;
        TLS_INCOMPLETE) has_incomplete=1 ;;
        NO_LISTEN) ;;
        *) err 'Nginx server 块分类结果异常。'; return 1 ;;
      esac
    done <<< "$statuses"
  done
  ((matching_blocks > 0)) || { err "未找到目标域名的有效 Nginx server 块：$domain"; return 1; }
  if ((has_incomplete)); then
    err "目标域名的 HTTPS 配置不完整或存在冲突：$domain"
    return 1
  fi
  if ((has_https)); then
    printf 'https'
    return 0
  fi
  if ((has_http)); then
    printf 'http'
    return 0
  fi
  err "无法从 Nginx 配置确定目标协议：$domain"
  return 1
}

# 两种导入模式共用。内容搜索无法命中零字节的同名配置。
preflight_target_nginx() {
  local domain="$1" dir file
  for dir in "${NGINX_CONF_DIRS[@]}"; do
    file="$dir/$domain.conf"
    if [[ -f "$file" && ! -s "$file" ]]; then
      err "目标 Nginx 配置文件为空（0 字节）：$file"
      return 1
    fi
  done
  detect_target_scheme "$domain"
}

migration_check_nginx() {
  local domain="$1" result_var="$2" result reason
  # 主进程清除进度行并打印错误，日志中不写入终端控制符。
  if ! result="$(MIGRATION_PROGRESS_LINE_OPEN=no RED='' RESET='' preflight_target_nginx "$domain" 2>&1)"; then
    reason="${result#\[ERROR\] }"
    err "$reason"
    migration_log ERROR "阶段${MIGRATION_STAGE_INDEX}/8 目标 Nginx 预检失败；$reason"
    return 1
  fi
  printf -v "$result_var" '%s' "$result"
  migration_log INFO "目标 Nginx 预检通过；目标域名=$domain；协议=$result"
}

detect_archived_source_scheme() {
  local root="$1" domain="$2" file statuses block_status
  local has_https=0 has_http=0 has_incomplete=0
  while IFS= read -r -d '' file; do
    grep -qE "(^|[[:space:]])${domain//./\\.}([[:space:];]|$)" "$file" 2>/dev/null || continue
    statuses="$(classify_nginx_domain_blocks "$file" "$domain" 2>/dev/null)" || return 1
    while IFS= read -r block_status; do
      case "$block_status" in
        HTTPS) has_https=1 ;;
        HTTP) has_http=1 ;;
        TLS_INCOMPLETE) has_incomplete=1 ;;
      esac
    done <<< "$statuses"
  done < <(find "$root" -type f -print0)
  ((has_incomplete == 0)) || return 1
  if ((has_https)); then
    printf 'https'
  elif ((has_http)); then
    printf 'http'
  else
    return 1
  fi
}

get_target_server_identity() {
  local host machine_id_file='' machine_fingerprint
  host="$(hostname -f 2>/dev/null || hostname 2>/dev/null || true)"
  [[ -n "$host" ]] || { err '无法读取目标服务器主机名。'; return 1; }
  if [[ -s /etc/machine-id ]]; then
    machine_id_file=/etc/machine-id
  elif [[ -s /var/lib/dbus/machine-id ]]; then
    machine_id_file=/var/lib/dbus/machine-id
  else
    err '无法读取目标服务器 machine-id，拒绝建立迁移目标身份。'
    return 1
  fi
  machine_fingerprint="$(sha256sum "$machine_id_file" | awk '{print substr($1, 1, 16)}')"
  [[ "$machine_fingerprint" =~ ^[0-9a-f]{16}$ ]] || { err '目标服务器 machine-id 指纹生成失败。'; return 1; }
  printf '%s / machine:%s' "$host" "$machine_fingerprint"
}

get_target_server_username() {
  local username
  username="$(id -un 2>/dev/null || true)"
  [[ -n "$username" ]] || { err '无法读取当前服务器用户名。'; return 1; }
  printf '%s' "$username"
}

get_target_server_display() {
  local host cores memory_kb memory_gb
  host="$(hostname 2>/dev/null || true)"
  [[ -n "$host" ]] || { err '无法读取目标服务器主机名。'; return 1; }
  cores="$(getconf _NPROCESSORS_ONLN 2>/dev/null || nproc 2>/dev/null || true)"
  [[ "$cores" =~ ^[1-9][0-9]*$ ]] || { err '无法读取目标服务器 CPU 核数。'; return 1; }
  memory_kb="$(awk '/^MemTotal:[[:space:]]+/ { print $2; exit }' /proc/meminfo 2>/dev/null || true)"
  [[ "$memory_kb" =~ ^[1-9][0-9]*$ ]] || { err '无法读取目标服务器内存容量。'; return 1; }
  memory_gb=$(((memory_kb + 1048575) / 1048576))
  printf '@%s %sc%sg' "$host" "$cores" "$memory_gb"
}

get_current_server_label() {
  local host cores memory_kb memory_gb
  host="$(hostname 2>/dev/null || true)"
  [[ -n "$host" ]] || { err '无法读取当前服务器主机名。'; return 1; }
  cores="$(getconf _NPROCESSORS_ONLN 2>/dev/null || nproc 2>/dev/null || true)"
  [[ "$cores" =~ ^[1-9][0-9]*$ ]] || { err '无法读取当前服务器 CPU 核数。'; return 1; }
  memory_kb="$(awk '/^MemTotal:[[:space:]]+/ { print $2; exit }' /proc/meminfo 2>/dev/null || true)"
  [[ "$memory_kb" =~ ^[1-9][0-9]*$ ]] || { err '无法读取当前服务器内存容量。'; return 1; }
  memory_gb=$(((memory_kb + 1048575) / 1048576))
  printf '@%s %sc%sg' "$host" "$cores" "$memory_gb"
}

valid_ipv4() {
  local value="${1:-}" octet
  local octets=()
  [[ "$value" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || return 1
  IFS='.' read -r -a octets <<< "$value"
  ((${#octets[@]} == 4)) || return 1
  for octet in "${octets[@]}"; do
    ((10#$octet >= 0 && 10#$octet <= 255)) || return 1
  done
  [[ "$value" != 0.* && "$value" != 10.* && "$value" != 127.* && "$value" != 169.254.* && "$value" != 192.168.* && "$value" != 224.* && "$value" != 255.* ]] || return 1
  ((10#${octets[0]} != 172 || 10#${octets[1]} < 16 || 10#${octets[1]} > 31)) || return 1
  ((10#${octets[0]} != 100 || 10#${octets[1]} < 64 || 10#${octets[1]} > 127))
}

get_public_ipv4() {
  local value endpoint
  local override="${SITEKIT_PUBLIC_IPV4:-${SITEBAK_PUBLIC_IPV4:-}}"
  if [[ -n "$override" ]]; then
    value="${override//[[:space:]]/}"
    valid_ipv4 "$value" || { err 'SITEKIT_PUBLIC_IPV4 不是合法的 IPv4 地址。'; return 1; }
    printf '%s' "$value"
    return 0
  fi
  if command -v ip >/dev/null 2>&1; then
    value="$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{ for (i = 1; i <= NF; i++) if ($i == "src") { print $(i + 1); exit } }' || true)"
    value="${value//[[:space:]]/}"
    if valid_ipv4 "$value"; then
      printf '%s' "$value"
      return 0
    fi
  fi
  command -v curl >/dev/null 2>&1 || { err '无法查询当前服务器公网 IPv4：缺少 curl。'; return 1; }
  for endpoint in 'https://api.ipify.org' 'https://ipv4.icanhazip.com'; do
    value="$(curl -4 -fsS --connect-timeout 3 --max-time 5 "$endpoint" 2>/dev/null || true)"
    value="${value//[[:space:]]/}"
    if valid_ipv4 "$value"; then
      printf '%s' "$value"
      return 0
    fi
  done
  err '无法取得当前服务器的合法公网 IPv4，尚未执行科技 Lion 建站命令。'
  return 1
}

confirm_keep_domain_dns() {
  local domain="$1" public_ipv4="$2" server_label confirmation
  server_label="$(get_current_server_label)" || return 1
  if (( MIGRATION_STAGE_INDEX == 0 )); then
    header
  else
    migration_prepare_confirmation_layout
    section_separator adaptive
  fi
  printf '%s请将 %s< %s >%s 的 DNS 解析到当前服务器。%s\n\n' "$BOLD" "$GREEN" "$domain" "$BOLD" "$RESET"
  printf '%s当前服务器：%s%s%s  %sIPv4：%s%s%s\n' "$NUMBER" "$PURPLE" "$server_label" "$RESET" "$NUMBER" "$PURPLE" "$public_ipv4" "$RESET"
  render_return_section adaptive
  ui_confirm_prompt '确认解析已完成，继续导入 【 yes 】： '
  ui_read confirmation || return "$DNS_MENU_CANCEL"
  case "$confirmation" in
    yes|'') return 0 ;;
    0) return "$MENU_BACK" ;;
    *) return "$DNS_MENU_CANCEL" ;;
  esac
}

verify_domain_dns_ipv4() {
  local domain="$1" expected_ipv4="$2" resolved
  if command -v getent >/dev/null 2>&1; then
    resolved="$(getent ahostsv4 "$domain" 2>/dev/null | awk '{print $1}' | sort -u)"
  elif command -v dig >/dev/null 2>&1; then
    resolved="$(dig +short A "$domain" 2>/dev/null | awk '/^[0-9]+(\.[0-9]+){3}$/ {print}' | sort -u)"
  else
    err '缺少 DNS 查询工具（getent 或 dig），无法验证域名解析。'
    return 1
  fi
  [[ -n "$resolved" ]] || { err "域名 $domain 没有解析到 IPv4 地址。"; return 1; }
  if [[ "$resolved" != "$expected_ipv4" ]]; then
    err "域名 $domain 的 IPv4 解析结果不是当前服务器：期望=$expected_ipv4；实际=$(tr '\n' ',' <<<"$resolved" | sed 's/,$//')。"
    return 1
  fi
  migration_log INFO "DNS A 记录校验通过；域名=$domain；IPv4=$expected_ipv4"
}

kejilion_database_exists() {
  local domain="$1" database output query
  database="$(domain_to_db_name "$domain")"
  command -v docker >/dev/null 2>&1 || return 2
  docker inspect mysql >/dev/null 2>&1 || return 2
  query="SELECT SCHEMA_NAME FROM INFORMATION_SCHEMA.SCHEMATA WHERE SCHEMA_NAME = '${database}';"
  output="$(docker exec mysql sh -c 'export MYSQL_PWD="$MYSQL_ROOT_PASSWORD"; exec mysql -uroot --batch --skip-column-names -e "$1"' sh "$query" 2>/dev/null)" || return 2
  [[ "$output" == "$database" ]]
}

resolve_kejilion_command() {
  local candidate real owner mode
  candidate="$(command -v k 2>/dev/null || true)"
  [[ -n "$candidate" ]] || { err '未找到科技 Lion 命令 k，尚未创建目标站点。'; return 1; }
  real="$(realpath -e -- "$candidate" 2>/dev/null || true)"
  [[ -n "$real" && -f "$real" && -x "$real" ]] || { err '科技 Lion 命令 k 不是可安全执行的文件。'; return 1; }
  owner="$(stat -c '%u' -- "$real" 2>/dev/null || true)"
  mode="$(stat -c '%a' -- "$real" 2>/dev/null || true)"
  [[ "$owner" == 0 && "$mode" =~ ^[0-7]{3,4}$ ]] || { err '科技 Lion 命令 k 的属主或权限无法安全确认。'; return 1; }
  (( (8#$mode & 0022) == 0 )) || { err '科技 Lion 命令 k 可被组或其他用户写入，拒绝执行。'; return 1; }
  printf '%s' "$real"
}

run_kejilion_wordpress_create() {
  local command_path="$1" domain="$2" output_file="$3" line status
  : > "$output_file"
  chmod 0600 "$output_file"
  set +e
  KJ_WEB_NONINTERACTIVE=1 "$command_path" wp "$domain" 2>&1 |
    while IFS= read -r line || [[ -n "$line" ]]; do
      printf '%s\n' "$line" >> "$output_file"
      # 科技 Lion 的原生进度只写入受限临时文件；阶段 2 由 SiteKit 单独维护一条进度行。
    done
  status="${PIPESTATUS[0]}"
  set -e
  return "$status"
}

ensure_keep_domain_target() {
  local domain="$1" command_output="$2" target_dir wp_config dir nginx_items=() cert_items=() database_status command_path command_status domain_label
  domain_label="${GREEN}< ${domain} >${RESET}"
  target_dir="$(site_path "$domain")"
  mapfile -t cert_items < <(find_cert_dirs "$domain")
  wp_config="$(find_wp_config "$target_dir" 2>/dev/null || true)"

  if [[ -n "$wp_config" ]]; then
    ((${#cert_items[@]} > 0)) || {
      err '同域名站点仅存在部分目录、Nginx 或证书资源，请先使用科技 Lion 清理后重试。'
      return 1
    }
    migration_stage_status "已发现同域名空站点候选，正在复核：$domain"
    migration_log INFO "发现同域名站点，复用前执行完整空站点验证；域名=$domain"
    return 0
  fi

  # 同名空文件不会被按内容匹配的 find_nginx_files 找到，不能让建站命令覆盖。
  for dir in "${NGINX_CONF_DIRS[@]}"; do
    if [[ -e "$dir/$domain.conf" || -L "$dir/$domain.conf" ]]; then
      err "检测到同域名 Nginx 配置残留，已停止自动建站：$dir/$domain.conf"
      return 1
    fi
  done
  mapfile -t nginx_items < <(find_nginx_files "$domain")
  if [[ -e "$target_dir" || ${#nginx_items[@]} -gt 0 || ${#cert_items[@]} -gt 0 ]]; then
    err '检测到同域名的残留目录、Nginx 或证书资源，请先使用科技 Lion 清理后重试。'
    return 1
  fi
  set +e
  kejilion_database_exists "$domain"
  database_status=$?
  set -e
  case "$database_status" in
    0) err "检测到同域名数据库残留：$(domain_to_db_name "$domain")，请先使用科技 Lion 清理后重试。"; return 1 ;;
    1) ;;
    *) err '无法确认同域名数据库是否存在，拒绝自动创建站点。'; return 1 ;;
  esac

  command_path="$(resolve_kejilion_command)" || return 1
  migration_log INFO "准备调用科技 Lion；命令路径=$command_path；域名=$domain"
  migration_stage_status "正在创建同域名 WordPress 站点：${domain_label}"
  KEJILION_CREATE_STARTED=yes
  set +e
  run_kejilion_wordpress_create "$command_path" "$domain" "$command_output"
  command_status=$?
  set -e
  migration_log INFO "科技 Lion 建站命令结束；退出状态=$command_status；域名=$domain"
  rm -f -- "$command_output"
  if ((command_status != 0)); then
    KEJILION_CREATE_FAILURE_REPORTED=yes
    err "科技 Lion 创建站点失败（退出码：$command_status），可能已留下部分站点资源；请使用科技 Lion 检查并清理。"
    return 1
  fi
  KEJILION_CREATE_FINISHED=yes
  migration_progress_set 90 "同域名 WordPress 站点创建完成，正在核验：${domain_label}" || true
  wp_config="$(find_wp_config "$target_dir" 2>/dev/null || true)"
  mapfile -t cert_items < <(find_cert_dirs "$domain")
  [[ -n "$wp_config" && ${#cert_items[@]} -gt 0 ]] || {
    err '科技 Lion 返回成功，但 WordPress、Nginx 或证书产物不完整；请使用科技 Lion 检查并清理。'
    return 1
  }
}

nginx_target_config_fingerprint() {
  local domain="$1" file
  local files=()
  mapfile -t files < <(find_nginx_files "$domain" | sort)
  ((${#files[@]} > 0)) || return 1
  {
    for file in "${files[@]}"; do
      printf '%s\n' "$file"
      sha256sum "$file"
    done
  } | sha256sum | awk '{print $1}'
}

capture_migration_target_identity() {
  local domain="$1" wp_config="$2" scheme="$3" migration_prefix="$4"
  local server_identity server_username target_prefix config_real root_state config_hash nginx_hash db_endpoint identity_record
  validate_migration_target_scope "$domain" "$wp_config" || return 1
  target_prefix="$(validate_wp_table_prefix "$wp_config" '目标 WordPress 配置')" || return 1
  [[ "$migration_prefix" =~ ^[A-Za-z0-9_]+$ ]] || { err '迁移表前缀不合法。'; return 1; }
  server_identity="$(get_target_server_identity)" || return 1
  server_username="$(get_target_server_username)" || return 1
  config_real="$(realpath -e -- "$wp_config")" || return 1
  root_state="$(stat -c '%d:%i:%u:%g' "$MIGRATION_TARGET_WP_ROOT")" || return 1
  config_hash="$(sha256sum "$config_real" | awk '{print $1}')" || return 1
  nginx_hash="$(nginx_target_config_fingerprint "$domain")" || { err '目标 Nginx 配置指纹生成失败。'; return 1; }
  db_endpoint="${DB_CONTAINER:+docker:$DB_CONTAINER|}${DB_HOST}|${DB_CONNECT_ARGS[*]}"
  identity_record="$(printf '%s\n' \
    "server=$server_identity" \
    "server_username=$server_username" \
    "domain=$domain" \
    "scheme=$scheme" \
    "wordpress_root=$MIGRATION_TARGET_WP_ROOT" \
    "root_state=$root_state" \
    "wp_config=$config_real" \
    "wp_config_sha256=$config_hash" \
    "db_endpoint=$db_endpoint" \
    "db_user=$DB_USER" \
    "db_name=$DB_NAME" \
    "target_table_prefix=$target_prefix" \
    "migration_table_prefix=$migration_prefix" \
    "nginx_sha256=$nginx_hash")"
  MIGRATION_TARGET_IDENTITY="$(printf '%s' "$identity_record" | sha256sum | awk '{print $1}')"
  MIGRATION_TARGET_SERVER="$server_identity"
  MIGRATION_TARGET_SERVER_USERNAME="$server_username"
  MIGRATION_TARGET_DOMAIN="$domain"
  MIGRATION_TARGET_SCHEME="$scheme"
  MIGRATION_TARGET_DB_ENDPOINT="$db_endpoint"
  MIGRATION_TARGET_DB_NAME="$DB_NAME"
  MIGRATION_TARGET_DB_USER="$DB_USER"
  MIGRATION_TARGET_ORIGINAL_PREFIX="$target_prefix"
  MIGRATION_TARGET_MIGRATION_PREFIX="$migration_prefix"
  MIGRATION_TARGET_CONFIG_REAL="$config_real"
}

revalidate_target_identity() {
  local domain="$1" expected_identity="$2" migration_prefix="$3" require_empty_database="${4:-no}"
  local wp_config scheme
  wp_config="$(find_wp_config "$(site_path "$domain")")" || { err '重新验证时无法唯一确定目标 WordPress Root。'; return 1; }
  validate_migration_target_scope "$domain" "$wp_config" || return 1
  read_migration_db_config_file "$wp_config" || return 1
  if [[ "$require_empty_database" == yes ]]; then
    verify_empty_target_database || return 1
  else
    prepare_db_client mysql || return 1
    run_mysql --batch --skip-column-names -e 'SELECT 1' "$DB_NAME" >/dev/null || { err '无法重新验证目标数据库连接。'; return 1; }
  fi
  scheme="$(detect_target_scheme "$domain")" || return 1
  capture_migration_target_identity "$domain" "$wp_config" "$scheme" "$migration_prefix" || return 1
  if [[ "$MIGRATION_TARGET_IDENTITY" != "$expected_identity" ]]; then
    err '目标身份或操作范围在预检期间发生变化，已停止。'
    return 1
  fi
}

revalidate_migration_target_identity() {
  revalidate_target_identity "$1" "$2" "$3" yes
}

revalidate_migration_target_scope() {
  revalidate_target_identity "$1" "$2" "$3" no
}

revalidate_restore_target_identity() {
  revalidate_target_identity "$1" "$2" "$3" no
}

operation_type_label() {
  case "$1" in
    restore) printf '站点还原' ;;
    snapshot-restore) printf '完整快照还原' ;;
    change-domain) printf '8.1 导入并更换域名' ;;
    keep-domain) printf '8.2 导入并保留域名' ;;
    *) return 1 ;;
  esac
}

confirm_target_operation() {
  local operation="$1" source_domain="$2" source_url="$3" target_domain="$4" target_url="$5" server_identity="$6" server_username="$7"
  local target_root="$8" database_name="$9" archive="${10}" confirm server_display server_ipv4
  server_display="$(get_target_server_display)" || return 1
  server_ipv4="$(get_public_ipv4 2>/dev/null || true)"
  while true; do
    if (( MIGRATION_STAGE_INDEX == 0 )); then
      header
    else
      migration_prepare_confirmation_layout
      wide_separator
    fi
    printf '%s即将执行站点操作，请核对：%s\n\n' "$BOLD" "$RESET"
    printf '%s操作类型：%s%s%s\n' "$NUMBER" "$BLUE" "$(operation_type_label "$operation")" "$RESET"
    printf '%s源站域名：%s%s%s\n' "$NUMBER" "$BLUE" "$source_url" "$RESET"
    printf '%s目标域名：%s%s%s\n' "$NUMBER" "$BLUE" "$target_url" "$RESET"
    if [[ -n "$server_ipv4" ]]; then
      printf '%s目标服务器：%s%s%s  %sIPv4：%s%s%s\n' "$NUMBER" "$PURPLE" "$server_display" "$RESET" "$NUMBER" "$PURPLE" "$server_ipv4" "$RESET"
    else
      printf '%s目标服务器：%s%s%s\n' "$NUMBER" "$PURPLE" "$server_display" "$RESET"
    fi
    printf '%s目标 WordPress 路径：%s%s%s\n' "$NUMBER" "$BLUE" "$target_root" "$RESET"
    printf '%s目标数据库：%s%s%s\n' "$NUMBER" "$BLUE" "$database_name" "$RESET"
    printf '%s备份文件：%s%s%s\n\n' "$NUMBER" "$BLUE" "${archive##*/}" "$RESET"
    case "$operation" in
      change-domain|keep-domain)
        printf '%s🚨 警告：即将为 %s< %s >%s 注入站点文件 & 数据库。%s\n\n' "$RED" "$GREEN" "$target_domain" "$RED" "$RESET"
        ;;
      *)
        printf '%s🚨 警告：即将写入目标网站文件及数据库。%s\n\n' "$RED" "$RESET"
        ;;
    esac
    ui_confirm_prompt '请输入 yes 确认：'
    ui_read confirm || { warn '已取消操作。'; return 1; }
    case "$confirm" in
      yes)
        if (( MIGRATION_STAGE_INDEX > 0 )) && [[ -t 1 && ${TERM:-} != dumb ]]; then
          migration_render_stage_history
        fi
        return 0
        ;;
      '') warn '已取消操作。'; return 1 ;;
      0) return "${menu_back_status:-1}" ;;
      *) menu_invalid_input '输入错误，请输入完整小写 yes；直接回车取消，或输入 0 返回上一级。' ;;
    esac
  done
}

final_migration_write_gate() {
  local target_domain="$1" locked_identity="$2" migration_prefix="$3" archive="$4" archive_sha256="$5" current_sha256
  current_sha256="$(sha256sum "$archive" | awk '{print $1}')" || {
    err '无法重新读取备份文件指纹，已停止写入。'
    migration_log ERROR '写入前无法读取备份文件指纹。'
    return 1
  }
  [[ "$current_sha256" == "$archive_sha256" ]] || {
    err '写入前备份文件指纹发生变化，已停止写入。'
    migration_log ERROR '写入前备份指纹变化。'
    return 1
  }
  revalidate_migration_target_identity "$target_domain" "$locked_identity" "$migration_prefix" || {
    err '写入前目标站点安全复核失败，已停止写入。'
    migration_log ERROR '写入前目标身份、范围或空数据库复核失败。'
    return 1
  }
  migration_log INFO "写入前自动安全复核通过；目标域名=$target_domain；数据库=$MIGRATION_TARGET_DB_NAME；备份指纹未变化；目标数据库仍为空。"
}

validate_migration_sql_payload() {
  local sql_file="$1"
  [[ -f "$sql_file" ]] || { err '缺少待导入的 SQL 文件。'; return 1; }
  # 已由 inspect_migration_archive 对同一归档成员完成 gzip 完整性校验；此处仅扫描危险 SQL，避免重复完整解压。
  if gzip -dc -- "$sql_file" | grep -Eiq '^[[:space:]]*(CREATE|DROP)[[:space:]]+(DATABASE|SCHEMA)|^[[:space:]]*USE[[:space:]]+'; then
    err 'SQL 包含创建、删除或切换数据库语句，已拒绝导入。'
    return 1
  fi
}

replace_migration_target_files() {
  local stage_root="$1" target_root="$2" owner="$3"
  [[ -d "$stage_root" && -d "$target_root" ]] || { err '暂存目录或目标 WordPress Root 不存在。'; return 1; }
  [[ "$owner" =~ ^[0-9]+:[0-9]+$ ]] || { err '目标 WordPress Root 属主不合法。'; return 1; }
  find "$target_root" -mindepth 1 -maxdepth 1 -exec rm -rf -- {} + || return 1
  migration_checkpoint 25 '正在复制暂存文件'
  cp -a -- "$stage_root/." "$target_root/" || return 1
  migration_checkpoint 50 '正在修正文件属主'
  find "$target_root" -mindepth 1 -exec chown -h "$owner" {} + || return 1
  migration_checkpoint 75 '正在进行导入后校验'
}

wp_cli_docker() {
  local target_root="$WPCLI_TARGET_ROOT"
  [[ -n "$target_root" && -d "$target_root" && "$target_root" == "$(realpath -e -- "$target_root")" ]] || {
    err 'WP-CLI 目标 WordPress Root 无法验证。'
    return 1
  }
  [[ "$WPCLI_RUN_USER" =~ ^[0-9]+:[0-9]+$ && "${WPCLI_RUN_USER%%:*}" != 0 ]] || { err 'WP-CLI 必须使用目标站点的非 root 属主。'; return 1; }
  docker run --rm \
    --network "$WPCLI_NETWORK" \
    --user "$WPCLI_RUN_USER" \
    --cap-drop ALL \
    --security-opt no-new-privileges \
    --read-only \
    --tmpfs /tmp:rw,noexec,nosuid,size=64m \
    -e HOME=/tmp \
    --mount "type=bind,source=${target_root},target=${WPCLI_WORKDIR}" \
    --workdir "$WPCLI_WORKDIR" \
    "$WPCLI_IMAGE" wp "$@"
}

wp_cli_database_probe() {
  [[ "$WPCLI_RUN_USER" =~ ^[0-9]+:[0-9]+$ && "${WPCLI_RUN_USER%%:*}" != 0 ]] || return 1
  SITEKIT_CHECK_DB_HOST="$DB_HOST" SITEKIT_CHECK_DB_USER="$DB_USER" \
    SITEKIT_CHECK_DB_PASSWORD="$DB_PASSWORD" SITEKIT_CHECK_DB_NAME="$DB_NAME" \
    docker run --rm \
      --network "$WPCLI_NETWORK" \
      --user "$WPCLI_RUN_USER" \
      --cap-drop ALL \
      --security-opt no-new-privileges \
      --read-only \
      --tmpfs /tmp:rw,noexec,nosuid,size=64m \
      -e HOME=/tmp \
      -e SITEKIT_CHECK_DB_HOST -e SITEKIT_CHECK_DB_USER \
      -e SITEKIT_CHECK_DB_PASSWORD -e SITEKIT_CHECK_DB_NAME \
      --mount "type=bind,source=${WPCLI_TARGET_ROOT},target=${WPCLI_WORKDIR}" \
      --workdir "$WPCLI_WORKDIR" \
      --entrypoint php "$WPCLI_IMAGE" -r '
        $host = getenv("SITEKIT_CHECK_DB_HOST"); $port = 3306;
        if (preg_match("/^(.*):([0-9]+)$/", $host, $m)) { $host = $m[1]; $port = (int) $m[2]; }
        mysqli_report(MYSQLI_REPORT_OFF);
        $db = @new mysqli($host, getenv("SITEKIT_CHECK_DB_USER"), getenv("SITEKIT_CHECK_DB_PASSWORD"), "", $port);
        if ($db->connect_errno || !$db->select_db(getenv("SITEKIT_CHECK_DB_NAME")) || !$db->query("SELECT 1")) exit(1);
      '
}

prepare_wp_cli_environment() {
  local target_root="$1" owner wp_cli_actual php_version
  command -v docker >/dev/null 2>&1 || { err '未找到 docker，无法运行 WP-CLI 镜像。'; return 1; }
  docker network inspect "$WPCLI_NETWORK" >/dev/null 2>&1 || {
    err "Docker 网络不存在：$WPCLI_NETWORK"
    return 1
  }
  WPCLI_TARGET_ROOT="$(realpath -e -- "$target_root")" || return 1
  [[ "$WPCLI_TARGET_ROOT" == "$target_root" && -d "$WPCLI_TARGET_ROOT" ]] || {
    err '目标 WordPress Root 路径变化，拒绝挂载。'
    return 1
  }
  owner="$(stat -c '%u:%g' "$target_root")" || return 1
  [[ "$owner" =~ ^[0-9]+:[0-9]+$ && "${owner%%:*}" != 0 ]] || { err '目标 WordPress Root 属主必须是非 root 用户。'; return 1; }
  WPCLI_RUN_USER="$owner"
  if docker image inspect "$WPCLI_IMAGE" >/dev/null 2>&1; then
    migration_progress '检测到已缓存的 WP Box WP-CLI 镜像，正在复用。'
  else
    migration_progress '本机没有 WP Box WP-CLI 镜像，正在拉取并缓存。'
    if ! docker pull "$WPCLI_IMAGE" >/dev/null; then
      err 'WP-CLI 镜像拉取失败，尚未写入目标站点。'
      migration_log ERROR 'WP-CLI 镜像拉取失败。'
      return 1
    fi
    docker image inspect "$WPCLI_IMAGE" >/dev/null 2>&1 || { err '拉取后无法验证 WP-CLI 镜像摘要。'; return 1; }
    migration_progress 'WP-CLI 镜像已拉取并缓存。'
  fi
  migration_checkpoint 33 '正在检查 WP-CLI 版本'
  wp_cli_actual="$(wp_cli_docker cli version)" || { err 'WP-CLI 一次性容器无法启动。'; return 1; }
  [[ "$wp_cli_actual" == 'WP-CLI 2.12.0' ]] || { err "WP-CLI 版本不符：$wp_cli_actual"; return 1; }
  php_version="$(wp_cli_docker --info | sed -n 's/^PHP version:[[:space:]]*//p' | head -n 1)" || return 1
  [[ -n "$php_version" ]] || { err '无法读取 WP-CLI 容器 PHP 版本。'; return 1; }
  migration_checkpoint 66 '正在检查容器数据库连接'
  if ! wp_cli_database_probe >/dev/null 2>&1; then
    err 'WP-CLI 容器无法通过目标凭据连接目标数据库，尚未写入目标站点。'
    migration_log ERROR 'WP-CLI 容器目标数据库只读连接检查失败。'
    return 1
  fi
  migration_log INFO "WP-CLI 镜像环境检查通过；镜像=$WPCLI_IMAGE；网络=$WPCLI_NETWORK；PHP版本=$php_version；执行用户=$WPCLI_RUN_USER；目标Root=$WPCLI_TARGET_ROOT"
  migration_progress 'WP-CLI 一次性容器环境检查通过，镜像已保留。'
}

run_wp_cli() {
  [[ -n "$WPCLI_TARGET_ROOT" ]] || { err 'WP-CLI 环境尚未初始化。'; return 1; }
  wp_cli_docker --path="$WPCLI_WORKDIR" "$@"
}

wp_url_host() {
  local url="$1" host
  host="${url#http://}"
  host="${host#https://}"
  host="${host#//}"
  host="${host%%/*}"
  host="${host%%:*}"
  printf '%s' "$host"
}

normalize_wp_url() {
  local url="$1"
  while [[ "$url" == */ ]]; do url="${url%/}"; done
  printf '%s' "$url"
}

run_wp_search_replace() {
  local old="$1" new="$2" regex_mode="${3:-no}" stderr_file status line unknown_stderr=no
  local common=(--skip-plugins --skip-themes search-replace "$old" "$new" --all-tables-with-prefix --skip-columns=guid --precise)
  [[ "$regex_mode" != yes ]] || common+=(--regex --regex-delimiter='#')
  mkdir -p -- "$MIGRATION_TMP_ROOT" || return 1
  stderr_file="$(mktemp "$MIGRATION_TMP_ROOT/sitekit-wpcli.XXXXXX")" || return 1
  migration_log INFO "域名替换 dry-run；旧值=$old；新值=$new；正则=$regex_mode；固定跳过列=guid"
  if run_wp_cli "${common[@]}" --dry-run >/dev/null 2>"$stderr_file"; then
    status=0
  else
    status=$?
  fi
  while IFS= read -r line; do
    if [[ "$line" == Warning:\ Skipping\ an\ uninitialized\ class\ *replacements\ might\ not\ be\ complete. ]]; then
      continue
    elif [[ -n "$line" ]]; then
      migration_progress_break_line
      printf '%s\n' "$line" >&2
      migration_log ERROR "WP-CLI 域名替换出现未知 stderr；阶段=dry-run；内容=$line"
      unknown_stderr=yes
    fi
  done < "$stderr_file"
  rm -f -- "$stderr_file"
  [[ "$unknown_stderr" == no ]] || return 1
  ((status == 0)) || return "$status"
  migration_log INFO "域名替换 dry-run 通过；旧值=$old；新值=$new"
  migration_log INFO "域名替换正式执行；旧值=$old；新值=$new；正则=$regex_mode；固定跳过列=guid"
  stderr_file="$(mktemp "$MIGRATION_TMP_ROOT/sitekit-wpcli.XXXXXX")" || return 1
  if run_wp_cli "${common[@]}" >/dev/null 2>"$stderr_file"; then
    status=0
  else
    status=$?
  fi
  unknown_stderr=no
  while IFS= read -r line; do
    if [[ "$line" == Warning:\ Skipping\ an\ uninitialized\ class\ *replacements\ might\ not\ be\ complete. ]]; then
      continue
    elif [[ -n "$line" ]]; then
      migration_progress_break_line
      printf '%s\n' "$line" >&2
      migration_log ERROR "WP-CLI 域名替换出现未知 stderr；阶段=正式执行；内容=$line"
      unknown_stderr=yes
    fi
  done < "$stderr_file"
  rm -f -- "$stderr_file"
  [[ "$unknown_stderr" == no ]] || return 1
  ((status == 0)) || return "$status"
  migration_log INFO "域名替换正式执行完成；旧值=$old；新值=$new"
}

elementor_finalize() {
  local mode="$1" source_domain="$2" target_url="$3" active_plugins plugin skip_plugins='' version old_url
  if ! run_wp_cli --skip-plugins --skip-themes plugin is-installed elementor >/dev/null 2>&1; then
    migration_log INFO '未安装 Elementor，已跳过 Elementor 修复。'
    migration_progress '未安装 Elementor，已跳过 Elementor 修复。'
    return 0
  fi
  if ! run_wp_cli --skip-plugins --skip-themes plugin is-active elementor >/dev/null 2>&1; then
    migration_defer_notice 'Elementor 已安装但未启用，未擅自启用，已跳过 Elementor 修复。'
    migration_progress 'Elementor 未启用，已跳过 Elementor 修复。'
    return 0
  fi
  version="$(run_wp_cli --skip-plugins --skip-themes plugin get elementor --field=version 2>/dev/null)" || {
    err '无法读取 Elementor 版本。'
    return 1
  }
  active_plugins="$(run_wp_cli --skip-plugins --skip-themes plugin list --status=active --field=name)" || return 1
  while IFS= read -r plugin; do
    [[ -n "$plugin" || "$plugin" == elementor || "$plugin" == elementor-pro ]] || continue
    case "$plugin" in elementor|elementor-pro) ;; *) skip_plugins+="${skip_plugins:+,}$plugin" ;; esac
  done <<< "$active_plugins"
  local safe_flags=(--skip-themes)
  [[ -z "$skip_plugins" ]] || safe_flags+=("--skip-plugins=$skip_plugins")
  migration_log INFO "检测到 Elementor；版本=$version；已限制加载其他启用插件。"
  if ! run_wp_cli "${safe_flags[@]}" help elementor flush_css >/dev/null 2>&1; then
    err "Elementor $version 未注册已验证的 flush_css 命令。"
    return 1
  fi
  if [[ "$mode" == change-domain ]]; then
    if ! run_wp_cli "${safe_flags[@]}" help elementor replace_urls >/dev/null 2>&1; then
      err "Elementor $version 未注册已验证的 replace_urls 命令。"
      return 1
    fi
    migration_progress '正在处理 Elementor 页面 URL。'
    for old_url in "https://$source_domain" "http://$source_domain"; do
      run_wp_cli "${safe_flags[@]}" elementor replace_urls "$old_url" "$target_url" >/dev/null || return 1
    done
  fi
  migration_progress '正在清理 Elementor 文件和数据。'
  # 对齐后台“清除文件和数据”：先执行官方清理，再删除 Elementor 专属
  # 生成 CSS 文件，最后在清理后的目录上重新生成 CSS。只触及 Elementor
  # 自己的生成目录，不删除媒体库或其他插件文件。
  run_wp_cli "${safe_flags[@]}" elementor flush_css >/dev/null || return 1
  local elementor_css_dir="${WPCLI_TARGET_ROOT:-}/wp-content/uploads/elementor/css"
  if [[ -n "${WPCLI_TARGET_ROOT:-}" && -d "$elementor_css_dir" ]]; then
    find "$elementor_css_dir" -type f -delete || return 1
  fi
  if run_wp_cli "${safe_flags[@]}" help cache flush >/dev/null 2>&1; then
    run_wp_cli "${safe_flags[@]}" cache flush >/dev/null || return 1
  fi
  migration_progress '正在重新生成 Elementor CSS。'
  run_wp_cli "${safe_flags[@]}" elementor flush_css --regenerate >/dev/null || return 1
  migration_log INFO "Elementor 文件和数据缓存已清理并重新生成 CSS；版本=$version"
}

elementor_clear_files_and_data() {
  local active_plugins plugin skip_plugins='' elementor_css_dir
  run_wp_cli --skip-plugins --skip-themes plugin is-active elementor >/dev/null 2>&1 || return 0
  active_plugins="$(run_wp_cli --skip-plugins --skip-themes plugin list --status=active --field=name)" || return 1
  while IFS= read -r plugin; do
    [[ -n "$plugin" ]] || continue
    case "$plugin" in elementor|elementor-pro) ;; *) skip_plugins+="${skip_plugins:+,}$plugin" ;; esac
  done <<< "$active_plugins"
  local safe_flags=(--skip-themes)
  [[ -z "$skip_plugins" ]] || safe_flags+=("--skip-plugins=$skip_plugins")
  run_wp_cli "${safe_flags[@]}" elementor flush_css >/dev/null || return 1
  elementor_css_dir="${WPCLI_TARGET_ROOT:-}/wp-content/uploads/elementor/css"
  if [[ -n "${WPCLI_TARGET_ROOT:-}" && -d "$elementor_css_dir" ]]; then
    find "$elementor_css_dir" -type f -delete || return 1
  fi
  if run_wp_cli "${safe_flags[@]}" help cache flush >/dev/null 2>&1; then
    run_wp_cli "${safe_flags[@]}" cache flush >/dev/null || return 1
  fi
  run_wp_cli "${safe_flags[@]}" elementor flush_css --regenerate >/dev/null || return 1
}

finalize_wordpress_migration() {
  local mode="$1" source_domain="$2" target_domain="$3" target_url="$4" locked_identity="$5" prefix="$6"
  local old_home old_siteurl current_home current_siteurl effective_home effective_siteurl normalized_target normalized_home normalized_siteurl normalized_effective_home normalized_effective_siteurl escaped_source bare_pattern home_host siteurl_host
  migration_progress '正在检查 WordPress 与数据库连接。'
  revalidate_migration_target_scope "$target_domain" "$locked_identity" "$prefix" || return 1
  run_wp_cli --skip-plugins --skip-themes core is-installed >/dev/null || { err '目标 WordPress 数据库尚未正确安装。'; return 1; }
  run_wp_cli --skip-plugins --skip-themes eval 'global $wpdb; exit($wpdb->get_var("SELECT 1") === "1" ? 0 : 1);' >/dev/null || {
    err 'WP-CLI 无法通过目标 WordPress 配置连接数据库。'
    return 1
  }
  migration_progress_set 10 '目标身份、WordPress 与数据库连接检查完成。'
  old_home="$(run_wp_cli --skip-plugins --skip-themes option get home)" || return 1
  old_siteurl="$(run_wp_cli --skip-plugins --skip-themes option get siteurl)" || return 1
  home_host="$(wp_url_host "$old_home")"
  siteurl_host="$(wp_url_host "$old_siteurl")"

  if [[ "$mode" == change-domain ]]; then
    [[ "$home_host" == "$source_domain" || "$home_host" == "$target_domain" ]] &&
      [[ "$siteurl_host" == "$source_domain" || "$siteurl_host" == "$target_domain" ]] || {
      err '数据库中的 home/siteurl 与本次导入的源、目标域名均不一致，拒绝自动替换。'
      return 1
    }
    [[ "$home_host" != "$target_domain" || "$old_home" == "$target_url" ]] &&
      [[ "$siteurl_host" != "$target_domain" || "$old_siteurl" == "$target_url" ]] || {
      err '数据库中的目标 home/siteurl 协议或路径异常，拒绝继续。'
      return 1
    }
    migration_progress_set 20 '当前网址状态检查完成。'
    migration_progress "正在替换旧域名：$source_domain → $target_domain"
    revalidate_migration_target_scope "$target_domain" "$locked_identity" "$prefix" || return 1
    run_wp_search_replace "https://$source_domain" "$target_url" || return 1
    migration_progress_set 30 '正在替换 HTTP 网址'
    run_wp_search_replace "http://$source_domain" "$target_url" || return 1
    migration_progress_set 40 '正在替换协议相对网址'
    run_wp_search_replace "//$source_domain" "//$target_domain" || return 1
    migration_progress_set 50 '正在替换裸域名'
    escaped_source="$(printf '%s' "$source_domain" | sed 's/[][(){}.^$*+?|\\]/\\&/g')"
    bare_pattern="(?<![A-Za-z0-9.-])${escaped_source}(?![A-Za-z0-9.-])"
    run_wp_search_replace "$bare_pattern" "$target_domain" yes || return 1
    migration_progress_set 65 '裸域名替换及域名处理完成。'
  else
    [[ "$home_host" == "$source_domain" && "$siteurl_host" == "$source_domain" ]] || {
      err '数据库中的 home/siteurl 与保留域名记录不一致，拒绝继续。'
      return 1
    }
    migration_progress_set 20 '当前网址状态检查完成。'
    migration_log INFO '保留域名模式：跳过全库域名替换。'
  fi

  revalidate_migration_target_scope "$target_domain" "$locked_identity" "$prefix" || return 1
  ensure_wp_option_target() {
    local option="$1" target="$2" current refreshed status stderr_file line
    current="$(run_wp_cli --skip-plugins --skip-themes option get "$option")" || return 1
    if [[ "$current" == "$target" ]]; then
      migration_log INFO "WordPress $option 已是目标网址，跳过重复修改。"
      return 0
    fi
    stderr_file="$(mktemp "$MIGRATION_TMP_ROOT/sitekit-wpcli.XXXXXX")" || return 1
    if run_wp_cli --skip-plugins --skip-themes option update "$option" "$target" >/dev/null 2>"$stderr_file"; then
      rm -f -- "$stderr_file"
      return 0
    else
      status=$?
    fi
    refreshed="$(run_wp_cli --skip-plugins --skip-themes option get "$option" 2>/dev/null || true)"
    if [[ "$refreshed" == "$target" ]]; then
      while IFS= read -r line; do
        [[ -n "$line" ]] && migration_log WARN "WordPress $option 更新提示：$line"
      done < "$stderr_file"
      migration_log WARN "WordPress $option 更新命令返回失败，但复核值已经是目标网址，继续收尾。"
      rm -f -- "$stderr_file"
      return 0
    fi
    cat -- "$stderr_file" >&2
    rm -f -- "$stderr_file"
    return "$status"
  }
  if [[ "$mode" == keep-domain ]]; then
    ensure_wp_option_target home "$target_url" || return 1
    ensure_wp_option_target siteurl "$target_url" || return 1
    migration_progress_set 65 '保留域名与目标网址确认完成。'
  else
    migration_log INFO '更换域名模式：域名替换已处理 home/siteurl，跳过重复更新。'
  fi
  migration_progress '正在处理 Elementor。'
  if ! elementor_finalize "$mode" "$source_domain" "$target_url"; then
    migration_log WARN 'Elementor 收尾未完成；MU 插件和站点文件已完整保留，不阻断整站导入成功判定。'
    migration_defer_notice 'Elementor 收尾未完成，建议进入后台手动清理缓存并重新生成 CSS。'
  fi
  migration_progress_set 75 'Elementor 检查和修复完成。'

  revalidate_migration_target_scope "$target_domain" "$locked_identity" "$prefix" || return 1
  migration_progress '正在清理站点瞬态缓存。'
  run_wp_cli --skip-plugins --skip-themes transient delete --all >/dev/null || return 1
  migration_progress_set 85 '站点瞬态缓存清理完成。'

  migration_progress '正在检查站点配置。'
  current_home="$(run_wp_cli --skip-plugins --skip-themes option get home)" || return 1
  current_siteurl="$(run_wp_cli --skip-plugins --skip-themes option get siteurl)" || return 1
  effective_home="$(run_wp_cli --skip-plugins --skip-themes eval 'echo home_url();')" || return 1
  effective_siteurl="$(run_wp_cli --skip-plugins --skip-themes eval 'echo site_url();')" || return 1
  normalized_target="$(normalize_wp_url "$target_url")"
  normalized_home="$(normalize_wp_url "$current_home")"
  normalized_siteurl="$(normalize_wp_url "$current_siteurl")"
  normalized_effective_home="$(normalize_wp_url "$effective_home")"
  normalized_effective_siteurl="$(normalize_wp_url "$effective_siteurl")"
  migration_log INFO "最终网址校验；期望=$normalized_target；WordPress读取home=$normalized_home；WordPress读取siteurl=$normalized_siteurl；有效home=$normalized_effective_home；有效siteurl=$normalized_effective_siteurl"
  if [[ "$normalized_effective_home" != "$normalized_target" || "$normalized_effective_siteurl" != "$normalized_target" ]]; then
    migration_log ERROR "最终网址校验失败；有效home=$normalized_effective_home；有效siteurl=$normalized_effective_siteurl；期望=$normalized_target"
    err "❌ 站点 $target_domain 导入失败。"
    err "失败环节：WordPress 最终网址校验；期望=$normalized_target；实际有效home=$normalized_effective_home；实际有效siteurl=$normalized_effective_siteurl。"
    return 1
  fi
  migration_progress_set 92 'WordPress 实际运行网址校验完成。'
  if [[ "$normalized_home" != "$normalized_target" || "$normalized_siteurl" != "$normalized_target" ]]; then
    migration_defer_notice '有效运行网址已经正确，但 WordPress 选项读取值与其不一致，请后续人工检查。'
  fi
  [[ "$(run_wp_cli --skip-plugins --skip-themes config get table_prefix --type=variable)" == "$prefix" ]] || {
    err '最终 WordPress 表前缀校验失败。'
    return 1
  }
  run_wp_cli --skip-plugins --skip-themes core is-installed >/dev/null || return 1
  revalidate_migration_target_scope "$target_domain" "$locked_identity" "$prefix" || return 1
  migration_progress_set 97 '表前缀、安装状态和目标身份最终复核完成。'
  migration_progress '正在执行 Elementor 最终文件和数据清理。'
  if ! elementor_clear_files_and_data; then
    migration_log WARN 'Elementor 最终文件和数据清理未完成；核心导入校验仍已通过。'
    migration_defer_notice 'Elementor 最终缓存清理未完成，建议进入后台手动点击“清除文件和数据”。'
  fi
  if [[ "$MIGRATION_STAGE_ACTIVE" != yes ]]; then migration_progress_set 100 'WordPress 收尾与最终验证完成。'; fi
  migration_log INFO "WordPress 收尾完成；源域名=$source_domain；目标域名=$target_domain；目标网址=$target_url；数据库=$MIGRATION_TARGET_DB_NAME；表前缀=$prefix；GUID始终跳过"
}

restore_site() (
  umask 077
  local archive="$1"
  local expected_type="${2:-}"
  local requested_domain="${3:-}"
  if [[ "$(archive_kind "$archive" || true)" == legacy ]]; then
    err "这是旧版文件快照，不含数据库，不能用于完整站点恢复。"
    return 1
  fi
  if [[ ! -f "$archive" ]]; then
    err "备份文件不存在：$archive"
    return 1
  fi

  need_cmd tar gzip awk sed find date realpath readlink stat sha256sum id

  local tmp manifest domain db_name target_dir component count snapshot_choice payload wp_config target_wp_config target_wp_root
  local archive_type archive_kind_value archive_domain source_db_name source_prefix target_scheme target_url
  local source_db_user source_db_password source_db_host target_exists=no locked_identity='' post_file_identity='' server_identity server_username archive_sha256
  tmp="$(mktemp -d "/tmp/sitekit.restore.XXXXXX")"
  trap 'rm -rf -- "$tmp"' EXIT

  extract_safe_tar "$archive" "$tmp" '备份包' no || return 1
  manifest="$tmp/manifest.json"
  if [[ ! -f "$manifest" ]]; then
    err "备份包缺少 manifest.json，无法安全恢复。"
    return 1
  fi
  archive_type="$(manifest_string_once "$manifest" archive_type)" || return 1
  domain="$(manifest_string_once "$manifest" domain)" || return 1
  db_name="$(manifest_string_once "$manifest" db_name)" || return 1
  [[ "$(manifest_string_once "$manifest" tool)" =~ ^(sitekit|sitebak)$ ]] || { err '所选文件不是 SiteKit 备份。'; return 1; }
  if [[ "$expected_type" == snapshot ]]; then
    [[ "$archive_type" == snapshot ]] || { err '所选文件不是新版完整快照。'; return 1; }
  else
    [[ "$archive_type" == backup ]] || { err '站点还原只能使用普通备份。'; return 1; }
  fi
  archive_kind_value="$(archive_kind "$archive" || true)"
  [[ "$archive_kind_value" == "$archive_type" ]] || { err '备份文件名类型与 manifest 不一致。'; return 1; }
  if [[ "$archive_type" == snapshot && "${archive##*/}" =~ ^(.+)_snapshot_[0-9]{8}_[0-9]{6}\.tar\.gz$ ]]; then
    archive_domain="${BASH_REMATCH[1]}"
  elif [[ "$archive_type" == backup && "${archive##*/}" =~ ^(.+)_[0-9]{8}_[0-9]{6}\.tar\.gz$ ]]; then
    archive_domain="${BASH_REMATCH[1]}"
  else
    err '备份文件名不合法。'
    return 1
  fi
  valid_domain "$domain" || { err "备份包中的域名不合法：$domain"; return 1; }
  [[ "$archive_domain" == "$domain" ]] || { err '备份文件名与 manifest 域名不一致。'; return 1; }
  [[ -z "$requested_domain" || "$requested_domain" == "$domain" ]] || { err '用户选定域名与备份 manifest 域名不一致。'; return 1; }
  for component in nginx certs; do
    case "$component" in
      nginx) count="$(sed -n 's/.*"nginx_files": *\([0-9][0-9]*\).*/\1/p' "$manifest")"; payload="$tmp/nginx/nginx-files.tar.gz" ;;
      certs) count="$(sed -n 's/.*"cert_items": *\([0-9][0-9]*\).*/\1/p' "$manifest")"; payload="$tmp/certs/cert-items.tar.gz" ;;
    esac
    if [[ "$count" =~ ^[0-9]+$ ]] && ((count > 0)); then
      [[ -f "$payload" ]] || { err "备份缺少 $component 文件，已停止恢复。"; return 1; }
    fi
    [[ ! -f "$payload" ]] || tar -tzf "$payload" >/dev/null
  done

  target_dir="$(site_path "$domain")"

  if [[ ! "$db_name" =~ ^[A-Za-z0-9_-]+$ ]] || [[ ! -f "$tmp/database/${db_name}.sql.gz" ]]; then
    err "备份包数据库名称不合法或缺少 SQL 文件。"
    return 1
  fi
  gzip -t "$tmp/database/${db_name}.sql.gz"
  extract_safe_tar "$tmp/files/site-files.tar.gz" "$tmp/staged-site" '站点文件包' yes || return 1
  wp_config="$(find_wp_config "$tmp/staged-site")" || { err "备份包中无法唯一确定 WordPress 配置。"; return 1; }
  validate_migration_wp_config "$wp_config" '备份 WordPress 配置' || return 1
  source_db_name="$(parse_migration_wp_define "$wp_config" DB_NAME)"
  source_db_user="$(parse_migration_wp_define "$wp_config" DB_USER)"
  source_db_password="$(parse_migration_wp_define "$wp_config" DB_PASSWORD)"
  source_db_host="$(parse_migration_wp_define "$wp_config" DB_HOST)"
  source_prefix="$(validate_wp_table_prefix "$wp_config" '备份 WordPress 配置')" || return 1
  [[ "$source_db_name" == "$db_name" ]] || { err "备份清单与 WordPress 数据库名称不一致。"; return 1; }

  if [[ -d "$target_dir" ]]; then
    target_exists=yes
    target_wp_config="$(find_wp_config "$target_dir")" || { err '无法唯一确定目标 WordPress Root。'; return 1; }
    validate_migration_target_scope "$domain" "$target_wp_config" || return 1
    target_wp_root="$MIGRATION_TARGET_WP_ROOT"
    validate_migration_wp_config "$target_wp_config" '目标 WordPress 配置' || return 1
    for component in DB_NAME DB_USER DB_PASSWORD DB_HOST; do
      [[ "$(parse_migration_wp_define "$target_wp_config" "$component")" == "$(parse_migration_wp_define "$wp_config" "$component")" ]] || {
        err "目标 WordPress 配置的 $component 与备份不一致。"
        return 1
      }
    done
    [[ "$(validate_wp_table_prefix "$target_wp_config" '目标 WordPress 配置')" == "$source_prefix" ]] || { err '目标 WordPress 配置的 table_prefix 与备份不一致。'; return 1; }
    read_migration_db_config_file "$target_wp_config" || return 1
  else
    local site_root_real target_parent source_root_relative
    site_root_real="$(realpath -e -- "$SITE_ROOT")" || { err '无法解析站点目录。'; return 1; }
    target_parent="$(realpath -e -- "$(dirname -- "$target_dir")")" || { err '无法解析目标域名父目录。'; return 1; }
    [[ "$target_parent" == "$site_root_real" ]] || { err '目标域名目录超出站点目录。'; return 1; }
    source_root_relative="$(dirname -- "${wp_config#"$tmp/staged-site/"}")"
    target_wp_root="$target_dir"
    [[ "$source_root_relative" == . ]] || target_wp_root="$target_dir/$source_root_relative"
    DB_NAME="$source_db_name"
    DB_USER="$source_db_user"
    DB_PASSWORD="$source_db_password"
    DB_HOST="$source_db_host"
  fi

  prepare_db_client mysql
  run_mysql --batch --skip-column-names -e 'SELECT 1' >/dev/null
  target_scheme="$(detect_target_scheme "$domain")" || { err '无法确定目标网址协议，已停止恢复。'; return 1; }
  target_url="${target_scheme}://${domain}"
  archive_sha256="$(sha256sum "$archive" | awk '{print $1}')"
  if [[ "$target_exists" == yes ]]; then
    capture_migration_target_identity "$domain" "$target_wp_config" "$target_scheme" "$source_prefix" || return 1
    locked_identity="$MIGRATION_TARGET_IDENTITY"
    server_identity="$MIGRATION_TARGET_SERVER"
    server_username="$MIGRATION_TARGET_SERVER_USERNAME"
  else
    server_identity="$(get_target_server_identity)" || return 1
    server_username="$(get_target_server_username)" || return 1
  fi

  confirm_target_operation "${expected_type:+snapshot-}restore" "$domain" "$target_url" "$domain" "$target_url" "$server_identity" "$server_username" "$target_wp_root" "$db_name" "$archive" || return $?

  [[ "$(sha256sum "$archive" | awk '{print $1}')" == "$archive_sha256" ]] || { err '确认后备份文件发生变化，已停止恢复。'; return 1; }
  if [[ "$target_exists" == yes ]]; then
    revalidate_restore_target_identity "$domain" "$locked_identity" "$source_prefix" || return 1
  else
    [[ ! -e "$target_dir" ]] || { err '确认后目标域名目录发生变化，已停止恢复。'; return 1; }
    [[ "$(get_target_server_identity)" == "$server_identity" && "$(get_target_server_username)" == "$server_username" ]] || { err '确认后目标服务器身份发生变化，已停止恢复。'; return 1; }
  fi

  if [[ -d "$target_dir" ]]; then
    while true; do
      ui_prompt '恢复前是否创建完整快照（包含数据库）？[Y/n，0 返回] '
      ui_read snapshot_choice || return 1
      case "$snapshot_choice" in
        ''|Y|y)
          info "正在保存当前站点完整快照，失败将停止恢复。"
          backup_site "$domain" snapshot before_restore
          break ;;
        N|n) break ;;
        0) return "${menu_back_status:-0}" ;;
        *) menu_invalid_input "请输入 Y、n 或 0。"; header; printf '%s恢复目标：%s%s\n' "$BLUE" "$domain" "$RESET" ;;
      esac
    done
  fi

  [[ "$(sha256sum "$archive" | awk '{print $1}')" == "$archive_sha256" ]] || { err '写入前备份文件发生变化，已停止恢复。'; return 1; }
  if [[ "$target_exists" == yes ]]; then
    revalidate_restore_target_identity "$domain" "$locked_identity" "$source_prefix" || return 1
  else
    [[ ! -e "$target_dir" ]] || { err '写入前目标域名目录发生变化，已停止恢复。'; return 1; }
  fi
  mkdir -p "$target_dir"
  info "正在恢复站点文件及原始权限..."
  find "$target_dir" -mindepth 1 -maxdepth 1 -exec rm -rf -- {} +
  tar --numeric-owner --same-owner --same-permissions -C "$target_dir" -xzf "$tmp/files/site-files.tar.gz"

  target_wp_config="$(find_wp_config "$target_dir")" || { err '恢复后无法唯一确定目标 WordPress Root。'; return 1; }
  validate_migration_target_scope "$domain" "$target_wp_config" || return 1
  [[ "$MIGRATION_TARGET_WP_ROOT" == "$target_wp_root" ]] || { err '恢复后目标 WordPress Root 与确认结果不一致。'; return 1; }
  read_migration_db_config_file "$target_wp_config" || return 1
  [[ "$DB_NAME" == "$db_name" && "$(validate_wp_table_prefix "$target_wp_config" '恢复后目标 WordPress 配置')" == "$source_prefix" ]] || { err '恢复后目标数据库或表前缀与确认结果不一致。'; return 1; }
  prepare_db_client mysql
  run_mysql --batch --skip-column-names -e 'SELECT 1' "$DB_NAME" >/dev/null || { err '导入前无法重新验证目标数据库连接。'; return 1; }
  capture_migration_target_identity "$domain" "$target_wp_config" "$target_scheme" "$source_prefix" || return 1
  post_file_identity="$MIGRATION_TARGET_IDENTITY"

  if [[ -f "$tmp/database/${db_name}.sql.gz" ]]; then
    revalidate_restore_target_identity "$domain" "$post_file_identity" "$source_prefix" || return 1
    info "正在导入数据库：$db_name"
    run_mysql -e "CREATE DATABASE IF NOT EXISTS \`$db_name\` DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;"
    gzip -dc "$tmp/database/${db_name}.sql.gz" | run_mysql "$db_name"
  else
    warn "未找到数据库导出文件，跳过数据库导入。"
  fi

  revalidate_restore_target_identity "$domain" "$post_file_identity" "$source_prefix" || return 1
  if [[ -f "$tmp/nginx/nginx-files.tar.gz" ]]; then
    info "正在恢复 Nginx 配置..."
    tar -xzf "$tmp/nginx/nginx-files.tar.gz" -C /
  fi

  if [[ -f "$tmp/certs/cert-items.tar.gz" ]]; then
    info "正在恢复 SSL 证书..."
    tar -xzf "$tmp/certs/cert-items.tar.gz" -C /
  fi

  reload_services
  ok "恢复完成：$domain"
)

reload_services() {
  info "正在重载相关服务..."
  if command -v docker >/dev/null 2>&1; then
    docker ps --format '{{.Names}}' | grep -E 'nginx|php|mysql|mariadb' | xargs -r -n1 docker restart >/dev/null 2>&1 || true
  fi
  systemctl reload nginx >/dev/null 2>&1 || systemctl restart nginx >/dev/null 2>&1 || true
}

show_sites() {
  header
  local sites=() domain status unknown_count=0 suffix i
  mapfile -t sites < <(list_sites_by_creation_array)
  if ((${#sites[@]} == 0)); then
    warn "未在站点目录中找到 WordPress 站点。"
    printf '%s检查路径：域名/wp-config.php 或 域名/wordpress/wp-config.php%s\n' "$BLUE" "$RESET"
  else
    printf '%s当前 WordPress 站点：%s\n\n' "$BOLD" "$RESET"
    for i in "${!sites[@]}"; do
      domain="${sites[$i]}"
      suffix=''
      if site_database_is_empty "$domain" >/dev/null 2>&1; then
        suffix="${GREEN}（空站点）${RESET}"
      else
        status=$?
        ((status == 2)) && ((unknown_count += 1))
      fi
      printf '%s%d.%s %s%s%s\n' "$NUMBER" "$((i + 1))" "$BLUE" "$domain" "$suffix" "$RESET"
      ((i + 1 < ${#sites[@]})) && printf '\n'
    done
  fi
  if ((unknown_count > 0)); then
    warn "有 $unknown_count 个站点无法完成数据库检查，已显示但未标注为空站点。"
  fi
}

list_sites_with_status() {
  local domain suffix previous=''
  while IFS= read -r domain; do
    [[ -n "$previous" ]] && printf '\n'
    suffix=''
    if site_database_is_empty "$domain" >/dev/null 2>&1; then
      suffix='（空站点）'
    fi
    if [[ -t 1 ]]; then
      printf '%s%s%s%s\n' "$BLUE" "$domain" "$suffix" "$RESET"
    else
      printf '%s%s\n' "$domain" "$suffix"
    fi
    previous="$domain"
  done < <(list_sites_by_creation_array)
}

show_backups() {
  header
  local backups=() filter="${1:-backup}" title
  case "$filter" in
    backup) title='普通备份' ;;
    snapshot|snapshots) title='快照' ;;
    *) title='备份' ;;
  esac
  printf '%s%s文件：%s\n\n' "$BOLD" "$title" "$RESET"
  mapfile -t backups < <(list_backups_for_domain "" "$filter")
  if ((${#backups[@]} == 0)); then
    warn "未找到${title}文件。"
  else
    render_archive_list 1 no "${backups[@]}"
  fi
}

delete_backup_menu() {
  local file
  file="$(select_backup "" "${1:-backup}" 删除)" || return "${menu_back_status:-0}"
  header
  warn "即将删除$(archive_label "$file")：$file"
  ui_confirm_prompt '请输入 yes 确认删除：'
  ui_read confirm || return 1
  if [[ "$confirm" == "yes" ]]; then
    rm -f "$file"
    ok "已删除：$file"
  else
    [[ "$confirm" == 0 ]] || menu_invalid_input "已取消删除。"
    return "${menu_back_status:-0}"
  fi
}

return_to_menu() {
  local separator_style="${1:-menu}" choice
  render_return_section "$separator_style"
  ui_prompt '请输入：'
  ui_read choice || return 0
  [[ "$choice" == 0 ]] || menu_invalid_input
}

run_menu_action() {
  # 仅菜单调用时传递返回状态，独立调用保留原退出码。
  local status menu_back_status="$MENU_BACK"
  # Keep errexit inside the task; conditional calls would disable it in Bash.
  set +e
  ( set -Eeuo pipefail; "$@" )
  status=$?
  set -e
  if ((status == MENU_BACK)); then return 0; fi
  if ((status != 0)) && [[ "${1:-}" != migration_preflight ]]; then
    err "操作未完成（退出码：$status），请查看上方错误信息。"
  fi
  if [[ "${1:-}" == migration_preflight ]]; then
    if [[ "${2:-}" == keep-domain ]]; then
      case "$status" in
        "$DNS_MENU_CANCEL") migration_notice='已取消本次导入。'; return 0 ;;
      esac
    fi
    return_to_menu adaptive
  else
    return_to_menu
  fi
}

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

update_self() {
  need_cmd curl date sed grep bash install mv mktemp rm sleep
  info "正在从 GitHub 更新脚本..."
  local tmp downloaded_version
  tmp="$(mktemp)" || return 1
  if ! download_sitekit "$UPDATE_URL" "$tmp"; then
    rm -f "$tmp"
    return 1
  fi
  downloaded_version="$(sed -n 's/^VERSION="\([^"]*\)"/\1/p' "$tmp")"
  local staged
  staged="$(mktemp "${INSTALL_PATH}.XXXXXX")" || { rm -f "$tmp"; return 1; }
  if ! install -m 0755 "$tmp" "$staged" || ! mv -f "$staged" "$INSTALL_PATH"; then
    rm -f "$tmp" "$staged"
    err "安装更新失败。"
    return 1
  fi
  rm -f "$tmp"
  ok "更新完成：$INSTALL_PATH（版本 $downloaded_version）"
}

update_and_reload() {
  local status execfail_was_enabled=no
  set +e
  ( set -Eeuo pipefail; update_self )
  status=$?
  set -e
  if ((status != 0)); then
    return_to_menu
    return 0
  fi

  info "正在自动载入新版菜单..."
  if shopt -q execfail; then
    execfail_was_enabled=yes
  fi
  shopt -s execfail
  if exec "$INSTALL_PATH"; then
    return 0
  fi
  [[ "$execfail_was_enabled" == yes ]] || shopt -u execfail
  err "新版脚本已安装，但自动载入失败。请退出后重新输入 kk。"
  return_to_menu
}

backup_menu() {
  local domain
  domain="$(select_domain "请选择要备份的站点")" || return "${menu_back_status:-0}"
  header
  backup_site "$domain"
}

restore_menu() {
  local domain archive
  # Scan current sites first, then limit the restore list to the chosen domain.
  domain="$(select_domain "请选择要恢复的站点" "适用于在当前服务器恢复已有站点的普通备份。")" || return "${menu_back_status:-0}"
  archive="$(select_backup "$domain" backup)" || return "${menu_back_status:-0}"
  restore_site "$archive" '' "$domain"
}

create_snapshot_menu() {
  local domain
  domain="$(select_domain "请选择要创建完整快照的站点")" || return "${menu_back_status:-0}"
  header
  backup_site "$domain" snapshot
}

restore_snapshot_menu() {
  local archive
  archive="$(select_backup "" snapshot)" || return "${menu_back_status:-0}"
  restore_site "$archive" snapshot
}

snapshots_menu() {
  local choice
  while true; do
    header
    render_snapshot_menu
    ui_prompt '请输入你的选择：'
    ui_read choice || return 0
    case "$choice" in
      1) run_menu_action create_snapshot_menu ;;
      2) run_menu_action show_backups snapshots ;;
      3) run_menu_action restore_snapshot_menu ;;
      4) run_menu_action delete_backup_menu snapshots ;;
      0) return 0 ;;
      *) menu_invalid_input ;;
    esac
  done
}

migration_preflight() (
  umask 077
  local migration_start=0 initial_scheme=''
  local mode="$1" archive target_domain target_dir target_wp_config target_wp_root target_scheme target_url target_sql admin_url public_ipv4
  local tmp='' status=0 target_owner locked_identity archive_sha256 database_imported=no files_replaced=no
  local target_db_user target_db_password target_db_host
  local KEJILION_CREATE_STARTED=no KEJILION_CREATE_FINISHED=no KEJILION_CREATE_FAILURE_REPORTED=no
  case "$mode" in
    change-domain|keep-domain) ;;
    *) err '未知迁移模式。'; return 1 ;;
  esac

  migration_log_init "$mode"
  trap '
    status=$?
    set +e
    migration_progress_end
    if ((status != 0)) && [[ "$KEJILION_CREATE_STARTED" == yes && "$KEJILION_CREATE_FINISHED" != yes && "$KEJILION_CREATE_FAILURE_REPORTED" != yes ]]; then
      warn "科技 Lion 建站过程被中断，可能已留下部分站点资源；请使用科技 Lion 检查并清理。"
      migration_log WARN "科技 Lion 建站过程异常中断，可能存在部分站点资源。"
    fi
    if [[ -n "$tmp" && -d "$tmp" ]]; then
      rm -rf -- "$tmp"
      migration_log INFO "已清理本次迁移临时目录。"
    fi
    migration_log INFO "站点导入写入状态；数据库已导入=$database_imported；文件已替换=$files_replaced"
    migration_log_finish "$status"
  ' EXIT

  migration_log INFO '开始站点导入：先执行安全预检和暂存，写入前自动复核通过后才写入目标数据库和 WordPress Root。'
  need_cmd tar gzip awk sed grep find cut realpath readlink dirname stat cp mv chmod mktemp hostname sha256sum sort id chown
  archive="$(select_backup '' backup 迁移 "$mode")" || {
    migration_log INFO '用户取消了备份选择。'
    return "${menu_back_status:-0}"
  }
  migration_log INFO "已选择普通备份：${archive##*/}"
  MIGRATION_STAGE_INDEX=0
  MIGRATION_STAGE_HISTORY=()
  DB_CLIENT_ANNOUNCED=''

  if [[ "$mode" == change-domain ]]; then
    target_domain=''
    select_existing_domain '请选择已预建的空 WordPress 目标站点' target_domain || {
      migration_log INFO '用户取消了目标站点选择。'
      return "${menu_back_status:-0}"
    }
    if [[ "${SELECTED_DOMAIN_INPUT_KIND:-}" == number ]]; then
      confirm_numeric_target_domain "$target_domain" || {
        migration_log INFO '用户未完成数字选择后的目标域名复核。'
        return "${menu_back_status:-0}"
      }
    fi
    migration_start=$SECONDS
    migration_stage_begin '目标站点与空数据库验证'
    target_dir="$(site_path "$target_domain")"
    target_wp_config="$(find_wp_config "$target_dir")" || { err '无法唯一确定目标 WordPress Root。'; migration_log ERROR '目标 WordPress Root 不唯一。'; return 1; }
    validate_migration_target_scope "$target_domain" "$target_wp_config" || { migration_log ERROR '目标 WordPress Root 路径范围检查失败。'; return 1; }
    target_wp_root="$MIGRATION_TARGET_WP_ROOT"
    read_migration_db_config_file "$target_wp_config" || { migration_log ERROR '无法读取目标数据库配置。'; return 1; }
    target_db_user="$DB_USER"
    target_db_password="$DB_PASSWORD"
    target_db_host="$DB_HOST"
    migration_checkpoint 50 "正在检查目标数据库是否为空：$DB_NAME"
    verify_empty_target_database || { migration_log ERROR "目标数据库空库检查失败；目标数据库=$DB_NAME"; return 1; }
    migration_checkpoint 75 '正在检查目标 Nginx 配置与协议'
    migration_check_nginx "$target_domain" initial_scheme || return 1
    migration_empty_site_ok "$target_domain"
    migration_log INFO "已验证目标站点为空站点；目标域名=$target_domain；数据库=$DB_NAME"
    migration_stage_complete '目标站点、空数据库与 Nginx 验证完成'
  fi

  [[ -d "$MIGRATION_TMP_ROOT" ]] || { err "迁移临时目录根路径不存在：$MIGRATION_TMP_ROOT"; migration_log ERROR '迁移临时目录根路径不存在。'; return 1; }
  tmp="$(mktemp -d "$MIGRATION_TMP_ROOT/sitekit.migrate.XXXXXX")"
  chmod 0700 "$tmp"
  if [[ "$mode" == keep-domain ]]; then migration_start=$SECONDS; fi
  migration_stage_begin '备份包检查与安全解压'
  migration_stage_status "正在检查备份包：${archive##*/}"
  if ! inspect_migration_archive "$archive" "$tmp/package" "$tmp/source-site"; then
    migration_log ERROR '普通备份结构或内容预检失败。'
    migration_stage_status '备份包检查失败。'
    return 1
  fi
  archive_sha256="$(sha256sum "$archive" | awk '{print $1}')"
  migration_stage_complete "备份包检查完成：${archive##*/}"
  migration_log INFO "备份预检通过；源域名=$MIGRATION_SOURCE_DOMAIN；源数据库=$MIGRATION_SOURCE_DB；迁移表前缀=$MIGRATION_SOURCE_TABLE_PREFIX；备份指纹=$archive_sha256"

  if [[ "$mode" == keep-domain ]]; then
    target_domain="$MIGRATION_SOURCE_DOMAIN"
    migration_log_finalize_name "$mode" "$MIGRATION_SOURCE_DOMAIN" "$target_domain" || {
      err '无法整理迁移日志文件名。'
      migration_log ERROR '无法将迁移日志重命名为包含源域名和目标域名的名称。'
      return 1
    }
    public_ipv4="$(get_public_ipv4)" || { migration_log ERROR '无法取得当前服务器公网 IPv4，未执行科技 Lion 建站。'; return 1; }
    migration_log INFO "等待用户确认 DNS；源域名=$MIGRATION_SOURCE_DOMAIN；服务器=$(get_current_server_label)；IPv4=$public_ipv4"
    confirm_keep_domain_dns "$target_domain" "$public_ipv4" || {
      status=$?
      case "$status" in
        "$MENU_BACK") migration_log INFO '用户从 DNS 确认页返回上一级。' ;;
        "$DNS_MENU_CANCEL") migration_log INFO '用户取消本次导入，未执行 DNS 校验或建站。' ;;
        *) migration_log ERROR '无法显示 DNS 确认页。' ;;
      esac
      return "$status"
    }
    verify_domain_dns_ipv4 "$target_domain" "$public_ipv4" || {
      migration_log ERROR 'DNS A 记录未解析到当前服务器，未执行科技 Lion 建站。'
      return 1
    }
    ok '✅ 目标站点 DNS 已解析到当前服务器。'
    migration_log INFO "用户确认 DNS 已完成；域名=$target_domain；IPv4=$public_ipv4"
    # DNS 确认清屏后恢复已完成的第一阶段，再开始第二阶段。
    if [[ -t 1 && ${TERM:-} != dumb ]]; then
      migration_render_stage_history
    fi
    migration_stage_begin '同域名站点、空数据库与 Nginx 验证'
    ensure_keep_domain_target "$target_domain" "$tmp/kejilion-create.log" || {
      migration_log ERROR '同域名目标站点创建或资源冲突检查失败。'
      return 1
    }
    migration_stage_status '正在检查目标 Nginx 配置与协议'
    migration_check_nginx "$target_domain" initial_scheme || return 1
    target_dir="$(site_path "$target_domain")"
    target_wp_config="$(find_wp_config "$target_dir")" || { err '科技 Lion 建站后无法唯一确定目标 WordPress Root。'; migration_log ERROR '建站后目标 WordPress Root 不唯一。'; return 1; }
    validate_migration_target_scope "$target_domain" "$target_wp_config" || { migration_log ERROR '建站后目标 WordPress Root 路径范围检查失败。'; return 1; }
    target_wp_root="$MIGRATION_TARGET_WP_ROOT"
    read_migration_db_config_file "$target_wp_config" || { migration_log ERROR '建站后无法读取目标数据库配置。'; return 1; }
    target_db_user="$DB_USER"
    target_db_password="$DB_PASSWORD"
    target_db_host="$DB_HOST"
    if (( MIGRATION_STAGE_PERCENT < 50 )); then
      migration_checkpoint 50 "正在检查同域名目标数据库是否为空：$DB_NAME"
    else
      migration_stage_status "正在检查同域名目标数据库是否为空：$DB_NAME"
    fi
    wait_for_empty_target_database || { migration_log ERROR "建站后目标数据库空库检查失败；目标数据库=$DB_NAME"; return 1; }
    # 交互终端直接由第二阶段完成行报告验证结果，避免在进度行间插入消息。
    if [[ ! -t 1 || ${TERM:-} == dumb ]]; then migration_empty_site_ok "$target_domain"; fi
    migration_log INFO "同域名目标站点验证通过；域名=$target_domain；WordPress Root=$target_wp_root；数据库=$DB_NAME；Nginx与证书配置存在；数据库零表=yes"
    migration_stage_complete '同域名站点、空数据库与 Nginx 验证完成'
  fi

  case "$mode" in
    change-domain)
      [[ "$target_domain" != "$MIGRATION_SOURCE_DOMAIN" ]] || { err '导入并更换域名要求源域名与目标域名不同。'; migration_log ERROR '源域名与目标域名相同。'; return 1; }
      ;;
    keep-domain)
      [[ "$target_domain" == "$MIGRATION_SOURCE_DOMAIN" ]] || { err '导入并保留域名要求源域名与目标域名完全一致。'; migration_log ERROR '源域名与目标域名不一致。'; return 1; }
      ;;
  esac

  if [[ "$mode" == change-domain ]]; then
    migration_log_finalize_name "$mode" "$MIGRATION_SOURCE_DOMAIN" "$target_domain" || {
      err '无法整理迁移日志文件名。'
      migration_log ERROR '无法将迁移日志重命名为包含源域名和目标域名的名称。'
      return 1
    }
  fi

  target_scheme="$(detect_target_scheme "$target_domain")" || { migration_log ERROR '目标 Nginx 协议检查失败。'; return 1; }
  if [[ "$target_scheme" != "$initial_scheme" ]]; then
    err '预检后目标 Nginx 协议发生变化，已停止导入。'
    migration_log ERROR "目标 Nginx 协议发生变化；预检=$initial_scheme；复核=$target_scheme"
    return 1
  fi
  target_url="${target_scheme}://${target_domain}"
  target_owner="$(stat -c '%u:%g' "$target_wp_root")" || { err '无法读取目标 WordPress Root 属主。'; migration_log ERROR '目标属主检查失败。'; return 1; }
  capture_migration_target_identity "$target_domain" "$target_wp_config" "$target_scheme" "$MIGRATION_SOURCE_TABLE_PREFIX" || {
    migration_log ERROR '无法建立完整的迁移目标身份。'
    return 1
  }
  locked_identity="$MIGRATION_TARGET_IDENTITY"

  migration_stage_begin 'WordPress 文件暂存'
  migration_stage_status '正在构建 WordPress 文件暂存区，请耐心等待。'
  prepare_migration_stage "$MIGRATION_SOURCE_WP_ROOT" "$target_wp_config" "$tmp/staged-wordpress" "$MIGRATION_SOURCE_DOMAIN" "$target_url" || {
    migration_log ERROR 'WordPress Root 暂存构建失败。'
    migration_stage_status 'WordPress 文件暂存失败。'
    return 1
  }
  migration_log INFO "暂存 WordPress 网址常量检查通过；目标网址=$target_url"
  [[ "$(parse_migration_wp_define "$tmp/staged-wordpress/wp-config.php" DB_NAME)" == "$DB_NAME" ]] || {
    err '暂存 WordPress 配置未正确使用目标数据库。'
    migration_log ERROR '暂存配置目标数据库复核失败。'
    return 1
  }
  migration_stage_complete 'WordPress 文件暂存完成'
  target_sql="$tmp/package/database/${MIGRATION_SOURCE_DB}.sql.gz"
  migration_stage_begin 'SQL 安全检查'
  migration_stage_status '正在扫描 SQL 压缩包' "$target_sql"
  validate_migration_sql_payload "$target_sql" || {
    migration_log ERROR 'SQL 安全检查失败。'
    migration_stage_status '待导入 SQL 安全检查失败。'
    return 1
  }
  migration_checkpoint 99 '正在复核目标身份'
  revalidate_migration_target_identity "$target_domain" "$locked_identity" "$MIGRATION_SOURCE_TABLE_PREFIX" || {
    migration_log ERROR '暂存完成后的目标身份重新验证失败。'
    return 1
  }
  migration_stage_complete '待导入 SQL 安全检查完成'
  migration_stage_begin 'WP-CLI 环境检查'
  migration_stage_status '正在检查 WP-CLI 环境。'
  prepare_wp_cli_environment "$target_wp_root" || {
    migration_log ERROR 'WP-CLI 环境检查失败，尚未写入目标站点。'
    return 1
  }
  migration_checkpoint 90 '正在执行写入前复核'

  migration_log INFO "目标数据库连接与空库检查通过；目标数据库=$MIGRATION_TARGET_DB_NAME"
  migration_log INFO "目标预检通过；服务器=$MIGRATION_TARGET_SERVER；用户=$MIGRATION_TARGET_SERVER_USERNAME；目标域名=$target_domain；目标协议=$target_scheme；目标属主=$target_owner；数据库=$MIGRATION_TARGET_DB_NAME；目标身份=$locked_identity"
  final_migration_write_gate "$target_domain" "$locked_identity" "$MIGRATION_SOURCE_TABLE_PREFIX" "$archive" "$archive_sha256" || return 1
  migration_stage_complete 'WP-CLI 环境检查完成'
  migration_stage_begin '数据库导入'
  migration_stage_status "正在导入目标数据库：$MIGRATION_TARGET_DB_NAME" "$target_sql"
  if ! gzip -dc -- "$target_sql" | run_mysql "$MIGRATION_TARGET_DB_NAME"; then
    migration_log ERROR "数据库导入失败；目标数据库=$MIGRATION_TARGET_DB_NAME；可能已写入部分数据。"
    err '数据库导入失败，目标数据库可能已部分写入；请重建空站点后再试。'
    return 1
  fi
  database_imported=yes
  migration_stage_complete "目标数据库导入完成：$MIGRATION_TARGET_DB_NAME"
  migration_stage_begin '正在复核备份与目标文件范围'

  [[ "$(sha256sum "$archive" | awk '{print $1}')" == "$archive_sha256" ]] || { err '文件写入前备份文件发生变化，已停止导入。'; migration_log ERROR '文件写入前备份指纹变化。'; return 1; }
  revalidate_migration_target_scope "$target_domain" "$locked_identity" "$MIGRATION_SOURCE_TABLE_PREFIX" || {
    migration_log ERROR '文件写入前目标范围重新验证失败；数据库已导入，未替换目标文件。'
    err '目标范围发生变化，数据库已导入但未替换目标文件；请重建空站点后再试。'
    return 1
  }
  migration_stage_status '正在替换目标 WordPress 路径'
  if ! replace_migration_target_files "$tmp/staged-wordpress" "$target_wp_root" "$target_owner"; then
    migration_log ERROR '目标 WordPress Root 替换失败；数据库已导入，文件可能部分写入。'
    err '目标文件替换失败，数据库已导入且文件可能部分写入；请重建空站点后再试。'
    return 1
  fi
  files_replaced=yes
  target_wp_config="$(find_wp_config "$target_dir")" || { err '导入后无法唯一确定目标 WordPress Root。'; migration_log ERROR '导入后目标 WordPress Root 无法确认。'; return 1; }
  validate_migration_target_scope "$target_domain" "$target_wp_config" || { migration_log ERROR '导入后目标 WordPress Root 超出范围。'; return 1; }
  [[ "$MIGRATION_TARGET_WP_ROOT" == "$target_wp_root" ]] || { err '导入后 WordPress Root 与确认目标不一致。'; migration_log ERROR '导入后 WordPress Root 变化。'; return 1; }
  read_migration_db_config_file "$target_wp_config" || { migration_log ERROR '导入后无法读取目标数据库配置。'; return 1; }
  [[ "$DB_NAME" == "$MIGRATION_TARGET_DB_NAME" && "$DB_USER" == "$target_db_user" && "$DB_PASSWORD" == "$target_db_password" && "$DB_HOST" == "$target_db_host" && "$(validate_wp_table_prefix "$target_wp_config" '导入后 WordPress 配置')" == "$MIGRATION_SOURCE_TABLE_PREFIX" ]] || {
    err '导入后数据库连接或表前缀与确认目标不一致。'
    migration_log ERROR '导入后数据库连接或表前缀不一致。'
    return 1
  }
  migration_stage_complete '目标 WordPress 路径导入完成'
  migration_stage_begin '正在复核收尾目标身份'
  migration_log INFO "目标 WordPress 路径导入完成：$target_wp_root"
  prepare_db_client mysql || { migration_log ERROR '导入后数据库客户端重新检查失败。'; return 1; }
  target_scheme="$(detect_target_scheme "$target_domain")" || return 1
  capture_migration_target_identity "$target_domain" "$target_wp_config" "$target_scheme" "$MIGRATION_SOURCE_TABLE_PREFIX" || {
    migration_log ERROR '无法建立 WordPress 收尾目标身份。'
    return 1
  }
  locked_identity="$MIGRATION_TARGET_IDENTITY"
  MIGRATION_DEFERRED_NOTICES=()
  migration_stage_status '正在执行 WordPress 收尾与最终验证。'
  finalize_wordpress_migration "$mode" "$MIGRATION_SOURCE_DOMAIN" "$target_domain" "$target_url" "$locked_identity" "$MIGRATION_SOURCE_TABLE_PREFIX" || {
    migration_log ERROR '文件和数据库已导入，但 WordPress 收尾失败；目标站点可能已部分写入。'
    err "❌ 站点 ${target_domain:-目标站点} 导入失败；WordPress 收尾未完成。目标站点可能已部分写入，请重新准备空白目标站点后从头导入。"
    return 1
  }
  migration_stage_complete '站点配置与目标网址校验完成'
  migration_show_deferred_notices
  ok "✅ 站点 $target_domain 已成功导入。"
  printf '%s源站域名：%s\n目标域名：%s\n总计耗时：%s 秒%s\n' "$BLUE" "$MIGRATION_SOURCE_DOMAIN" "$target_domain" "$((SECONDS - migration_start))" "$RESET"
  ok "操作日志已保存：$MIGRATION_LOG_FILE"
  section_separator adaptive
  printf '\n'
  admin_url="${target_url%/}/wp-admin"
  printf '%sWordPress 前台：%s\n' "$BLUE" "$(terminal_link "$target_url" "$target_url")"
  printf '%sWordPress 后台：%s\n' "$BLUE" "$(terminal_link "$admin_url" "$admin_url")"
)

migration_menu() {
  local choice migration_notice=''
  while true; do
    header migration
    render_migration_menu
    if [[ -n "$migration_notice" ]]; then
      warn "$migration_notice"
      migration_notice=''
    fi
    ui_prompt '请输入你的选择：'
    ui_read choice || return 0
    case "$choice" in
      1) run_menu_action migration_preflight change-domain ;;
      2) run_menu_action migration_preflight keep-domain ;;
      3) run_menu_action show_recent_migration_log ;;
      0) return 0 ;;
      *) menu_invalid_input ;;
    esac
  done
}

main_menu() {
  need_root
  while true; do
    header main
    render_main_menu
    ui_prompt '请输入你的选择：'
    ui_read choice || exit 0
    case "$choice" in
      1) run_menu_action show_sites ;;
      2) run_menu_action backup_menu ;;
      3) run_menu_action show_backups backup ;;
      4) run_menu_action restore_menu ;;
      5) snapshots_menu ;;
      6) run_menu_action delete_backup_menu backup ;;
      7) migration_menu ;;
      00) update_and_reload ;;
      0) exit 0 ;;
      *) menu_invalid_input ;;
    esac
  done
}

usage() {
  if [[ -t 1 ]]; then printf '%s' "$BLUE"; fi
  cat <<EOF
$APP_NAME v$VERSION

用法：
  kk
  kk list
  kk backup example.com
  kk restore example.com
  kk restore /home/example.com_20260912_153000.tar.gz
  kk list-backups [example.com]
  kk snapshot example.com
  kk list-snapshots [example.com]
  kk restore-snapshot example.com
  kk migrate
  kk update

环境变量：
  SITEKIT_WEB_ROOT       默认 /home/web
  SITEKIT_SITE_ROOT      默认 /home/web/html
  SITEKIT_BACKUP_DIR     默认 /home
  SITEKIT_UPDATE_URL     默认 GitHub raw 地址
  SITEKIT_DB_CONTAINER   可选，指定数据库容器名称
  SITEKIT_MIGRATION_LOG_DIR  默认 /home/sitekit-logs
  SITEKIT_MIGRATION_TMP_ROOT 默认 /tmp
  NO_COLOR              设置后关闭彩色输出
  旧版 SITEBAK_ 变量仍可使用，同名非空 SITEKIT_ 变量优先。
EOF
  if [[ -t 1 ]]; then printf '%s' "$RESET"; fi
}

main() {
  case "${1:-}" in
    "")
      need_root
      install_menu_exit_cleanup
      main_menu
      ;;
    list)
      list_sites_with_status
      ;;
    backup)
      need_root
      [[ -n "${2:-}" ]] || { err "请提供域名。"; exit 1; }
      backup_site "$2"
      ;;
    restore)
      need_root
      [[ -n "${2:-}" ]] || { err "请提供域名或备份文件路径。"; exit 1; }
      if [[ -f "$2" ]]; then
        restore_site "$2"
      else
        domain="$(sanitize_domain "$2")"
        valid_domain "$domain" || { err "域名格式不正确：$2"; exit 1; }
        archive="$(select_backup "$domain")" || exit 1
        restore_site "$archive" '' "$domain"
      fi
      ;;
    list-backups)
      list_backups_for_domain "${2:-}"
      ;;
    snapshot)
      need_root
      [[ -n "${2:-}" ]] || { err "请提供域名。"; exit 1; }
      backup_site "$2" snapshot
      ;;
    list-snapshots)
      list_backups_for_domain "${2:-}" snapshots
      ;;
    restore-snapshot)
      need_root
      [[ -n "${2:-}" ]] || { err "请提供域名或快照文件路径。"; exit 1; }
      if [[ -f "$2" ]]; then
        archive="$2"
      else
        domain="$(sanitize_domain "$2")"
        valid_domain "$domain" || { err "域名格式不正确：$2"; exit 1; }
        archive="$(select_backup "$domain" snapshot)" || exit 1
      fi
      restore_site "$archive" snapshot "${domain:-}"
      ;;
    migrate)
      need_root
      install_menu_exit_cleanup
      migration_menu
      ;;
    update)
      need_root
      update_self
      ;;
    -h|--help|help)
      usage
      ;;
    *)
      err "未知命令：$1"
      usage
      exit 1
      ;;
  esac
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
