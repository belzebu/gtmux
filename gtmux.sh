#!/usr/bin/env bash
# gtmux — a keyboard-light tmux multi-host manager (pure tmux, no plugins).
#
# One window per host, split [ sidebar | host shell ]. The sidebar is always
# there, lists every host, highlights the current one. Nothing to memorize:
#
#   Prefix(Ctrl+B) + ↑ / ↓   previous / next host
#   Prefix + 1-9 / '         jump to a host by its number
#   Prefix + Space           menu (broadcast / ssh / log / monitor / close)
#   Prefix + b / B / Enter    broadcast+send / broadcast-no-send / send Enter all
#   Prefix + m / M           open monitor (pick hosts) / close monitor
#   Prefix + e / E           collapse sidebar (this host / all)
#
# `open` only lays out the panes (plain shells, no auto-ssh); connect via menu.
#
# Broadcast (Prefix b / menu) substitutes these per host before sending:
#   {}    the host label            (e.g. 192.168.1.101)
#   {n}   its list number           (1, 2, 3 …)
#   {nn}  number zero-padded to 2   (01, 02 …)
#   {oct} last octet of an IP label (192.168.1.101 → 101)
#   e.g.  ./download 10.0.0.{n} 100      ssh root@10.0.0.{oct}
#
# Usage:
#   gtmux open                # read ip.txt, lay out, enter
#   gtmux open -f hosts.txt   # use a specific host-list file
#   gtmux open -n 5           # N blank panes (no ip.txt), numbered 1..5
#   gtmux open -n 5 -p dut-   # N panes labelled dut-1 .. dut-5
#   gtmux open -l /tmp/logs   # log dir AND start logging (default dir: ./)
#   gtmux attach              # re-enter
#   gtmux kill                # destroy the session (restores key bindings, cleans up)
#   gtmux version             # print version
#   gtmux help                # this help
#
# Env: GTMUX_SESSION=gtmux  GTMUX_KEY=Space  IPS_FILE=./ip.txt  LOGROOT=.
#      GTMUX_SIDEBAR_W=20%   GTMUX_LANG=zh|en|auto   GTMUX_LOG=off|on
#      GTMUX_LOG_FORMAT=raw|plain|both   (saved log: original / stripped / both)
#      GTMUX_IDLE_WARN=600   (sidebar idle column turns yellow after N seconds)
set -u

GTMUX_VERSION="1.4.0"
SESSION="${GTMUX_SESSION:-gtmux}"
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SELF="$DIR/$(basename "${BASH_SOURCE[0]}")" # absolute + rename-proof
IPS_FILE="${IPS_FILE:-$DIR/ip.txt}"
LOGROOT="${LOGROOT:-.}"
MENU_KEY="${GTMUX_KEY:-Space}"
SIDEBAR_W="${GTMUX_SIDEBAR_W:-20%}" # % scales with the screen; or fixed cols e.g. 30
GTMUX_LOG="${GTMUX_LOG:-off}"       # auto-start per-host logging at open: off|on
GTMUX_LOG_FORMAT="${GTMUX_LOG_FORMAT:-raw}"   # saved log: raw | plain | both
IDLE_WARN="${GTMUX_IDLE_WARN:-600}" # sidebar idle turns yellow after N seconds
SSH_OPTS="-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null"

# ---- i18n -------------------------------------------------------------------
# All user-facing strings live in one table per language. Default is zh;
# set GTMUX_LANG=en to force English, or GTMUX_LANG=auto to detect from $LANG.
GTMUX_LANG="${GTMUX_LANG:-zh}"
if [[ "$GTMUX_LANG" == auto ]]; then
  case "${LC_ALL:-${LC_MESSAGES:-${LANG:-}}}" in
  zh* | *[._]zh* | *ZH*) GTMUX_LANG=zh ;;
  *) GTMUX_LANG=en ;;
  esac
fi

declare -A T
load_lang() {
  if [[ "$GTMUX_LANG" == zh ]]; then
    T=(
    [hosts]="台" [monitors]="監視器" [no_ipfile_short]="(無ip.txt)"
    [h_jump]="Pfx 1-9 跳台" [h_jumpn]="Pfx ' 編號跳" [h_updown]="Pfx ↑↓ 換台"
    [h_collapse]="Pfx e/E 收左欄" [h_mon]="Pfx m 監視/M 關"
    [h_bcast]="Pfx b 廣播/B 不送" [h_enter]="Pfx Enter 全送出" [h_menu]="Pfx Spc 選單"
    [mon_live]="●live" [mon_stop]="⏸停%ds" [mon_gone]="(該台視窗已關)"
    [m_bcast_send]="廣播+送出  ({} {n} {nn} {oct})" [m_bcast_nosend]="廣播不送出(待確認)"
    [m_enterall]="對全部送出 Enter(執行)" [m_ssh]="全部 ssh 連線"
    [m_collapse_one]="收合/展開左欄(此台)" [m_collapse_all]="收合/展開左欄(全部)"
    [m_monitor]="監視器:挑幾台一起看" [m_monitor_close]="關閉監視器(此/全部)"
    [m_log_start]="開始全機 log" [m_log_stop]="停止全機 log"
    [m_logpath]="改 log 路徑" [m_clean]="清 log 雜訊"
    [m_logfmt]="log 格式切換(純文字/原始/兩者)" [logfmt_set]="log 格式:%s"
    [m_prev]="上一台" [m_next]="下一台"
    [m_sbw_inc]="側欄加寬" [m_sbw_dec]="側欄變窄" [m_sbw_reset]="側欄寬度:自動"
    [sbw_set]="側欄寬度:%s" [sbw_auto]="自動"
    [m_lang]="i18n(中/英)" [lang_set]="語言:%s"
    [mode_on]="-- GTMUX 模式 --  1-9跳台 b廣播 r送Enter m監視 e收欄 </>側欄寬 l/s記錄 c連線 / Esc離開"
    [m_mode]="進入 GTMUX 模式(免 prefix 連打)"
    [mode_hint]="GTMUX 模式中(只收命令鍵)— 要打字請按 Esc 離開"
    [sb_mode]="●MODE"
    [m_detach]="離開(保留 session,可 attach 回來)" [m_kill]="關閉並刪除 session"
    [p_bcast_send]="廣播+送出:" [p_bcast_nosend]="廣播不送出:"
    [p_monitor]="監視:" [p_logpath]="log 路徑:"
    [p_ltest]="① 測試名稱:" [p_lconfig]="② config:" [p_ltemp]="③ 溫度°C(-40→N40C):"
    [p_lnote]="④ 備註(只記在 run.txt):" [p_bcastkey]="按鍵(如 C-c):"
    [m_ctrlc]="送 Ctrl-C 給全部" [m_bcastkey]="廣播按鍵(自訂…)"
    [m_keys]="快速按鍵 →" [key_sent]="已對 %d 台送按鍵:%s"
    [bcast_sent]="已廣播並送出 → %d 台"
    [bcast_typed]="已打入(未送出)→ %d 台;Prefix Enter 一起送出"
    [enter_sent]="已對 %d 台送出 Enter" [ssh_sent]="已對 %d 台送出 ssh"
    [log_started]="全機 log 開始(%d 台)→ %s" [log_stopped]="全機 log 已停止(%d 台)"
    [no_logdir]="找不到 log 目錄" [cleaned]="清好 %d 檔 → %s/*.clean.txt"
    [mon_need_open]="監視器需要已 open 的 session"
    [mon_badsel]="沒有有效選擇(1-4 / 1,3,5 / all)"
    [mon_opened]="監視器 [%s]:%d 台 — Prefix M 關閉"
    [mon_closed_one]="已關閉 %s" [mon_closed_n]="關閉 %d 個監視器"
    [mon_none]="沒有開著的監視器"
    [logpath_changed]="log 路徑改為 %s(%d 台已重指)" [mkdir_fail]="無法建立: %s"
    [err_no_ipfile]="找不到 %s" [err_empty_ipfile]="%s 沒有任何主機"
    [err_count]="-n 需要正整數: %s"
    [setup_p1]="① 數量或清單檔(空白取消):" [setup_p2]="② 標籤前綴(空白=無):"
    [setup_p3]="③ log 路徑(給路徑=開 log,空白=不開):"
    [setup_cancel]="已取消" [setup_badfile]="不是數字也不是可讀檔: %s"
    [note_prefix]="註:-p 只在 -n 模式有效,ip.txt 模式忽略"
    [err_session_exists]="session '%s' 已存在 → '%s attach' 或 '%s kill'"
    [err_mkdir_log]="無法建立 log 目錄: %s"
    [opened]="已開 %d 台(純 shell 未 ssh,log 預設關)。log 目錄 %s(選單 l 開 log)"
    [opened_hint]="進入後:Prefix ↑↓ 換台 · Prefix+%s 選單 · Prefix b 廣播"
    [no_session]="session 不存在" [rebound]="已重新綁定快捷鍵"
    [status_right]="Pfx %s 選單"
  )
else
  T=(
    [hosts]="hosts" [monitors]="Monitors" [no_ipfile_short]="(no ip.txt)"
    [h_jump]="Pfx 1-9 jump" [h_jumpn]="Pfx ' by num" [h_updown]="Pfx ↑↓ switch"
    [h_collapse]="Pfx e/E collapse" [h_mon]="Pfx m mon/M close"
    [h_bcast]="Pfx b cast/B hold" [h_enter]="Pfx Enter run all" [h_menu]="Pfx Spc menu"
    [mon_live]="●live" [mon_stop]="⏸%ds idle" [mon_gone]="(host window closed)"
    [m_bcast_send]="broadcast+send  ({} {n} {nn} {oct})" [m_bcast_nosend]="broadcast, no send (review)"
    [m_enterall]="send Enter to all (run)" [m_ssh]="ssh all hosts"
    [m_collapse_one]="collapse sidebar (this)" [m_collapse_all]="collapse sidebar (all)"
    [m_monitor]="monitor: watch several" [m_monitor_close]="close monitor (this/all)"
    [m_log_start]="start logging (all)" [m_log_stop]="stop logging (all)"
    [m_logpath]="change log path" [m_clean]="clean log ANSI"
    [m_logfmt]="cycle log format (plain/raw/both)" [logfmt_set]="log format: %s"
    [m_prev]="previous host" [m_next]="next host"
    [m_sbw_inc]="sidebar wider" [m_sbw_dec]="sidebar narrower" [m_sbw_reset]="sidebar width: auto"
    [sbw_set]="sidebar width: %s" [sbw_auto]="auto"
    [m_lang]="i18n (zh / en)" [lang_set]="language: %s"
    [mode_on]="-- GTMUX MODE --  1-9 jump  b cast  r send-Enter  m monitor  e collapse  </> sidebar  l/s log  c ssh / Esc exit"
    [m_mode]="enter GTMUX mode (no prefix per key)"
    [mode_hint]="GTMUX mode (command keys only) — press Esc to type"
    [sb_mode]="●MODE"
    [m_detach]="detach (keep session, attach later)" [m_kill]="kill session"
    [p_bcast_send]="broadcast+send:" [p_bcast_nosend]="broadcast, no send:"
    [p_monitor]="monitor:" [p_logpath]="log path:"
    [p_ltest]="① test name:" [p_lconfig]="② config:" [p_ltemp]="③ temp °C (-40 → N40C):"
    [p_lnote]="④ note (run.txt only):" [p_bcastkey]="key (e.g. C-c):"
    [m_ctrlc]="send Ctrl-C to all" [m_bcastkey]="broadcast a key (custom…)"
    [m_keys]="quick keys →" [key_sent]="sent key to %d hosts: %s"
    [bcast_sent]="broadcast + sent → %d hosts"
    [bcast_typed]="typed (not sent) → %d hosts; Prefix Enter to run"
    [enter_sent]="sent Enter to %d hosts" [ssh_sent]="sent ssh to %d hosts"
    [log_started]="logging on (%d hosts) → %s" [log_stopped]="logging off (%d hosts)"
    [no_logdir]="no log dir" [cleaned]="cleaned %d files → %s/*.clean.txt"
    [mon_need_open]="monitor needs an open session"
    [mon_badsel]="no valid selection (1-4 / 1,3,5 / all)"
    [mon_opened]="monitor [%s]: %d hosts — Prefix M to close"
    [mon_closed_one]="closed %s" [mon_closed_n]="closed %d monitors"
    [mon_none]="no open monitor"
    [logpath_changed]="log path → %s (%d hosts repointed)" [mkdir_fail]="cannot create: %s"
    [err_no_ipfile]="not found: %s" [err_empty_ipfile]="%s has no hosts"
    [err_count]="-n needs a positive integer: %s"
    [setup_p1]="① count or host-file (blank cancels):" [setup_p2]="② label prefix (blank = none):"
    [setup_p3]="③ log path (a path starts logging; blank = none):"
    [setup_cancel]="cancelled" [setup_badfile]="not a number or a readable file: %s"
    [note_prefix]="note: -p only applies with -n; ignored for ip.txt"
    [err_session_exists]="session '%s' exists → '%s attach' or '%s kill'"
    [err_mkdir_log]="cannot create log dir: %s"
    [opened]="opened %d hosts (plain shells, no ssh, logging off). log dir %s (menu 'l' to start)"
    [opened_hint]="inside: Prefix ↑↓ switch · Prefix+%s menu · Prefix b broadcast"
    [no_session]="no such session" [rebound]="keys rebound"
    [status_right]="Pfx %s menu"
  )
  fi
}
# t  KEY        → plain string (direct, no fork in hot paths use ${T[KEY]})
# tf KEY args.. → printf the template with args (for %d/%s messages)
t() { printf '%s' "${T[$1]:-$1}"; }
tf() { printf "${T[$1]:-$1}" "${@:2}"; }

# A running session's chosen language (set by open / the live switch) wins over
# the env, so subprocesses follow the session.
_sl="$(tmux show-option -t "$SESSION" -qv @gtmux_lang 2>/dev/null)"
[[ -n "$_sl" ]] && GTMUX_LANG="$_sl"
unset _sl
load_lang

# Re-pick the session language; reload the table if it changed. Used by the
# long-running sidebar / monitor loops so a live switch reaches them.
sync_lang() {
  local l
  l="$(tmux show-option -t "$SESSION" -qv @gtmux_lang 2>/dev/null)"
  [[ -n "$l" && "$l" != "$GTMUX_LANG" ]] || return 1
  GTMUX_LANG="$l"
  load_lang
  return 0
}

# ---- helpers ----------------------------------------------------------------

read_ips() {
  [[ -r "$IPS_FILE" ]] || {
    tf err_no_ipfile "$IPS_FILE" >&2
    echo >&2
    return 1
  }
  mapfile -t IPS < <(sed 's/#.*//' "$IPS_FILE" | tr -d '[:blank:]' | grep -vE '^$')
  ((${#IPS[@]})) || {
    tf err_empty_ipfile "$IPS_FILE" >&2
    echo >&2
    return 1
  }
}

# length of the longest host label in host-list file $1 (0 if unreadable)
_label_max() {
  local m=0 l
  [[ -r "${1:-}" ]] || {
    echo 0
    return
  }
  while IFS= read -r l; do ((${#l} > m)) && m=${#l}; done <"$1"
  echo "$m"
}

has_session() { tmux has-session -t "$SESSION" 2>/dev/null; }
log_dir() { tmux show-option -t "$SESSION" -qv @gtmux_logdir 2>/dev/null; }
set_log_dir() { tmux set-option -t "$SESSION" @gtmux_logdir "$1"; }

# status-LEFT: the name, then (in GTMUX mode) a reverse MODE badge, then (while
# logging) a reverse ● LOG + the log dir. Put state on the left so it's drawn
# from column 0 and never truncated away the way a long right-aligned string is.
_status_left() {
  # Two rules here, both learned the hard way:
  #  1) NO comma inside any #[...] within a #{?...} — a comma is read as the
  #     conditional's separator (so write #[bg=red]#[fg=white], not #[bg=red,...]).
  #  2) Use explicit #[bg=…]#[fg=…] for badges, NOT #[reverse] — on some
  #     terminals (WSL / Windows Terminal) #[default] doesn't clear reverse, so
  #     the next colour bleeds into a solid bar that eats the path.
  printf '%s%s%s' \
    "#[bold] gtmux #[default]#[fg=colour244]v${GTMUX_VERSION}#[default]  " \
    "#{?#{==:#{@gtmux_mode},1},#[bg=cyan]#[fg=black] ${T[sb_mode]} #[default] ,}" \
    "#{?#{==:#{@gtmux_logging},1},#[bg=red]#[fg=white] ● LOG #[default]#[bg=yellow]#[fg=black] #{@gtmux_logformat} #[default] #[fg=green]#{@gtmux_logdir}#[default] ,}"
}

# status-right: just the hint (LOG and MODE state live in status-left).
_status_right() {
  printf '%s' "$(tf status_right "$MENU_KEY")"
}

# Sidebar width in cells for a window of width $1 (handles % or fixed, clamped
# so it never vanishes and always leaves room for the host pane). Absolute cells
# work on every tmux version, unlike split-window -l <pct>% (needs ≥3.1).
# $2 = longest host label: in % mode the sidebar widens to fit it (number, ▸,
# label and idle column = label + 15 cells) — on a small laptop screen 20% cut
# "192.168.1.101" down to "192.168.1" — but never past 40% of the window.
# A fixed width (GTMUX_SIDEBAR_W=30) is taken as-is.
_sidebar_cols() {
  local w="$1" lab="${2:-0}" c need
  if [[ "$SIDEBAR_W" == *% ]]; then
    c=$((w * ${SIDEBAR_W%\%} / 100))
    need=$((lab + 15))
    ((need > w * 40 / 100)) && need=$((w * 40 / 100))
    ((c < need)) && c=$need
  else
    c="$SIDEBAR_W"
  fi
  ((c < 8)) && c=8
  ((c > w - 12)) && c=$((w - 12))
  ((c < 1)) && c=1
  echo "$c"
}

# Expand a selection (1-4 / 1,3,5 / 1-3,7 / all) to 1-based positions in 1..max.
expand_selection() {
  local sel="${1// /}" max="$2" part a b x
  if [[ -z "$sel" || "$sel" == "all" ]]; then
    seq 1 "$max"
    return
  fi
  local IFS=','
  for part in $sel; do
    if [[ "$part" == *-* ]]; then
      a="${part%-*}"
      b="${part#*-}"
      [[ "$a" =~ ^[0-9]+$ && "$b" =~ ^[0-9]+$ ]] || continue
      ((a > b)) && {
        x=$a
        a=$b
        b=$x
      } # 4-1 works like 1-4
      for ((x = a; x <= b; x++)); do ((x >= 1 && x <= max)) && echo "$x"; done
    elif [[ "$part" =~ ^[0-9]+$ ]] && ((part >= 1 && part <= max)); then
      echo "$part"
    fi
  done
}

# All host panes (excludes the sidebar): "pane_id|label|window_index" per line.
# The label comes from @gtmux_label (set at build, can't be touched by programs)
# — NOT pane_title, which any remote shell can overwrite via an OSC title escape
# (e.g. ssh to Ubuntu → title becomes "user@host: ~", which would corrupt {}/
# {oct} broadcast substitution and log filenames). Title kept only as fallback
# for sessions opened by older builds.
dev_panes() {
  tmux list-panes -s -t "$SESSION" -F '#{pane_id}|#{@gtmux}|#{@gtmux_label}|#{pane_title}|#{window_index}' 2>/dev/null |
    awk -F'|' '$2=="dev"{print $1 "|" ($3!=""?$3:$4) "|" $5}'
}

# foreach_dev FN — run FN(pane_id, label, window_index) for every host pane.
# Sets DEV_N to the count. (One place that knows how to iterate hosts.)
DEV_N=0
foreach_dev() {
  local fn="$1" p ip widx
  DEV_N=0
  while IFS='|' read -r p ip widx; do
    [[ -n "$p" ]] || continue
    "$fn" "$p" "$ip" "$widx"
    DEV_N=$((DEV_N + 1))
  done < <(dev_panes)
}

# ---- open (focus mode) ------------------------------------------------------

build_window() {
  local idx="$1" ip="$2" d="$3" base="$4" win dev side
  if [[ -z "${_FIRST_DONE:-}" ]]; then
    win="$(tmux list-windows -t "$SESSION" -F '#{window_id}' | head -1)"
    tmux rename-window -t "$win" "$ip"
    _FIRST_DONE=1
  else
    win="$(tmux new-window -t "$SESSION" -n "$ip" -P -F '#{window_id}')"
  fi
  dev="$(tmux list-panes -t "$win" -F '#{pane_id}' | head -1)"
  # left sidebar pane; pass idx(highlight) base(number) ipfile session(monitor list)
  side="$(tmux split-window -h -b -l "${_SBW:-$SIDEBAR_W}" -t "$dev" -P -F '#{pane_id}' \
    "exec '$SELF' _sidebar '$idx' '$base' '$IPS_FILE' '$SESSION'")"
  tmux set -p -t "$side" @gtmux side
  tmux set -p -t "$dev" @gtmux dev
  tmux set -p -t "$dev" @gtmux_label "$ip" # authoritative label (title is display-only)
  # These are WINDOW options → set them per window, or windows after the first
  # inherit the user's global. Hide the pane-border title line, and blank the
  # status-bar window list (the "1:1 2:2 …" is redundant with the sidebar and
  # would overflow the bar with many hosts).
  tmux set -w -t "$win" pane-border-status off 2>/dev/null || true
  tmux set -w -t "$win" window-status-format "" 2>/dev/null || true
  tmux set -w -t "$win" window-status-current-format "" 2>/dev/null || true
  tmux select-pane -t "$dev" -T "$ip"
  # logging is off by default (GTMUX_LOG=on to auto-start, or menu 'l' later)
  [[ "$GTMUX_LOG" == on ]] && tmux pipe-pane -t "$dev" "'$SELF' _logfilter '$d/${ip}.log' '$GTMUX_LOG_FORMAT'"
  tmux select-pane -t "$dev" # focus the host shell, not sidebar
}

action_open() {
  # -n N manual N panes   -p PREFIX label prefix (dut- → dut-1)   -l PATH log dir
  local count="" logbase="" prefix=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
    -n)
      count="${2:-}"
      shift 2
      ;;
    -p)
      prefix="${2:-}"
      shift 2
      ;;
    -l)
      logbase="${2:-}"
      GTMUX_LOG=on # giving a log path means: start logging at open
      shift 2
      ;;
    -f)
      [[ -n "${2:-}" ]] && IPS_FILE="$2"
      shift 2
      ;;
    *)
      # unknown arg: error out rather than silently treating it as a log path
      # (a typo used to switch logging on into a weird directory)
      echo "unknown arg: $1" >&2
      echo "usage: $0 open [-f HOSTFILE] [-n N] [-p PREFIX] [-l LOGPATH]" >&2
      return 2
      ;;
    esac
  done
  [[ -n "$logbase" ]] && LOGROOT="$logbase"

  # Decide the host list: -n N (manual) / ip.txt / interactive setup if neither.
  if [[ -n "$count" ]]; then
    : # validated + generated below
  elif read_ips 2>/dev/null; then
    [[ -n "$prefix" ]] && {
      t note_prefix >&2
      echo >&2
    }
  elif [[ -t 0 ]]; then
    # no usable ip.txt and no -n, but we have a terminal → guided 3-step setup
    tf err_no_ipfile "$IPS_FILE" >&2
    echo >&2
    local a1 a2 a3
    # ① count or host-file (blank cancels)
    read -rp "$(t setup_p1) " a1
    [[ -n "$a1" ]] || {
      t setup_cancel >&2
      echo >&2
      return 1
    }
    if [[ "$a1" =~ ^[0-9]+$ ]]; then
      count="$a1"
      # ② label prefix (only meaningful in count mode; blank = none)
      read -rp "$(t setup_p2) " a2
      [[ -n "$a2" ]] && prefix="$a2"
    elif [[ -r "$a1" ]]; then
      IPS_FILE="$a1"
      read_ips || return 1
    else
      tf setup_badfile "$a1" >&2
      echo >&2
      return 1
    fi
    # ③ log path — giving a path enables logging there; blank = no logging
    read -rp "$(t setup_p3) " a3
    [[ -n "$a3" ]] && {
      LOGROOT="$a3"
      GTMUX_LOG=on
    }
  else
    read_ips || return 1 # non-interactive: surface the real error
  fi

  # Generate labels from a count (set by -n or by interactive setup).
  if [[ -n "$count" ]]; then
    if ! [[ "$count" =~ ^[0-9]+$ ]] || ((count < 1)); then
      tf err_count "$count" >&2
      echo >&2
      return 1
    fi
    IPS=()
    local k
    for ((k = 1; k <= count; k++)); do IPS+=("${prefix}${k}"); done
  fi

  if has_session; then
    tf err_session_exists "$SESSION" "$0" "$0" >&2
    echo >&2
    return 1
  fi
  local ts d ip wd
  case "$LOGROOT" in /*) ;; *) LOGROOT="$PWD/$LOGROOT" ;; esac # absolute → cwd-independent
  LOGROOT="${LOGROOT//\/.\//\/}"                      # tidy 'a/./b' → 'a/b' (e.g. -l ./)
  while [[ "$LOGROOT" == *//* ]]; do LOGROOT="${LOGROOT//\/\//\/}"; done # 'a//b' → 'a/b'
  LOGROOT="${LOGROOT%/}"
  [[ -n "$LOGROOT" ]] || LOGROOT=/
  ts="$(date +%Y%m%d_%H%M%S)"
  d="$LOGROOT/$ts" # intended log dir — created lazily only when logging starts
  # Freeze the host list into a temp work dir (not cwd) so logging-off leaves no
  # directory behind. The sidebar/monitor read this one copy.
  wd="${TMPDIR:-/tmp}/gtmux-${SESSION}-${ts}"
  mkdir -p "$wd" || {
    tf err_mkdir_log "$wd" >&2
    echo >&2
    return 1
  }
  printf '%s\n' "${IPS[@]}" >"$wd/.devices"
  IPS_FILE="$wd/.devices"
  # if logging is on at open, the log dir must exist for build_window's pipe
  [[ "$GTMUX_LOG" == on ]] && mkdir -p "$d"

  # Build the session at the width it will actually be VIEWED at, so the window
  # never has to resize when shown — a resize drifts the sidebar pane wide (tmux
  # doesn't keep its ratio). The catch: when we run inside another tmux, this
  # session is reached via switch-client and shown at the OUTER CLIENT's full
  # width — but `tput`/`$COLUMNS` here report this (possibly split) pane's width,
  # which is smaller. So inside tmux, take the client width from tmux itself.
  local cols="" lines=""
  if [[ -n "${TMUX:-}" ]]; then
    cols="$(tmux display -p '#{client_width}' 2>/dev/null)"
    lines="$(tmux display -p '#{client_height}' 2>/dev/null)"
  fi
  [[ "$cols" =~ ^[0-9]+$ ]] && ((cols >= 40)) || cols="$(tput cols 2>/dev/null)"
  [[ "$cols" =~ ^[0-9]+$ ]] && ((cols >= 40)) || cols="${COLUMNS:-}"
  [[ "$cols" =~ ^[0-9]+$ ]] && ((cols >= 40)) || cols="$(stty size </dev/tty 2>/dev/null | awk '{print $2}')"
  [[ "$cols" =~ ^[0-9]+$ ]] && ((cols >= 40)) || cols=120
  [[ "$lines" =~ ^[0-9]+$ ]] && ((lines >= 10)) || lines="$(tput lines 2>/dev/null)"
  [[ "$lines" =~ ^[0-9]+$ ]] && ((lines >= 10)) || lines="$(stty size </dev/tty 2>/dev/null | awk '{print $1}')"
  [[ "$lines" =~ ^[0-9]+$ ]] && ((lines >= 10)) || lines=50
  local _SBW
  _SBW="$(_sidebar_cols "$cols" "$(_label_max "$IPS_FILE")")"

  tmux new-session -d -s "$SESSION" -x "$cols" -y "$lines"
  set_log_dir "$d"
  tmux set-option -t "$SESSION" @gtmux_logging "$([[ "$GTMUX_LOG" == on ]] && echo 1 || echo 0)"
  tmux set-option -t "$SESSION" @gtmux_logformat "$GTMUX_LOG_FORMAT" # plain|raw|both
  tmux set-option -t "$SESSION" @gtmux_mode 0
  tmux set-option -t "$SESSION" @gtmux_devices "$wd/.devices" # host list (independent of log dir)
  tmux set-environment -t "$SESSION" GTMUX_LANG "$GTMUX_LANG" # children inherit language
  # sidebar width lives on the session: relayout runs from tmux hooks, which
  # don't see this shell's GTMUX_SIDEBAR_W (it used to snap back to 20%).
  # _w0 = what '=' (reset) goes back to.
  tmux set-option -t "$SESSION" @gtmux_sidebar_w "$SIDEBAR_W"
  tmux set-option -t "$SESSION" @gtmux_sidebar_w0 "$SIDEBAR_W"
  # Normalize all windows to the client size whenever we enter the session
  # (attach OR switch-client from an outer tmux) and on real resize. _relayout
  # pins every window to the client size and sets window-size manual, so nothing
  # auto-resizes afterwards (which would drift the sidebar). Don't use
  # window-size latest/aggressive-resize — they resize windows independently and
  # at different times, which is exactly what causes the drift.
  tmux set-hook -t "$SESSION" client-resized "run-shell -b '$SELF _relayout'" 2>/dev/null || true
  tmux set-hook -t "$SESSION" client-attached "run-shell -b '$SELF _relayout'" 2>/dev/null || true
  tmux set-hook -t "$SESSION" client-session-changed "run-shell -b '$SELF _relayout'" 2>/dev/null || true
  # On window switch: repaint the sidebar and (inside _sidebar_poke) redraw the
  # status line — some terminals (WSL/Windows Terminal) don't repaint the status
  # bar on switch, so the ● LOG path can vanish until the next status-interval.
  tmux set-hook -t "$SESSION" session-window-changed "run-shell -b '$SELF _sidebar_poke'" 2>/dev/null || true
  # 1-based windows so Prefix+1 = first host
  tmux set -t "$SESSION" base-index 1 2>/dev/null || true
  tmux set -t "$SESSION" pane-base-index 1 2>/dev/null || true
  tmux move-window -r -t "$SESSION" 2>/dev/null || true
  tmux set -t "$SESSION" mouse on 2>/dev/null || true
  # No focus events: on window switch they make a local shell (zsh/p10k)
  # redraw its prompt — pane output right after you leave, which the idle
  # tracker would mistake for host activity.
  tmux set -t "$SESSION" focus-events off 2>/dev/null || true
  # (pane-border-status is per-window — build_window sets it off on each window)

  local i base
  base="$(tmux list-windows -t "$SESSION" -F '#{window_index}' | head -1)"
  for i in "${!IPS[@]}"; do build_window "$i" "${IPS[$i]}" "$d" "$base"; done
  # Seed the idle tracker: every host's "last real output" = build time. Doing
  # it here (one write, all hosts) — the sidebars must NOT seed lazily: at
  # activation tmux has already stamped window_activity with the switch itself,
  # so a lazy seed would read "just now" and fake a fresh-output green dot.
  local _acts="" _ts
  _ts="$(date +%s)"
  for i in "${!IPS[@]}"; do _acts+="$((base + i))=$_ts "; done
  tmux set-option -t "$SESSION" @gtmux_acts "${_acts% }"
  [[ "$GTMUX_LOG" == on ]] && _run_meta_write "$d" "" "" "" ""

  bind_keys
  tmux select-window -t "${SESSION}:${base}"
  # Own the status bar's base colours so a user's tmux theme (e.g. a green
  # status-bg) can't clash — without this the green log path was drawn on a
  # green status background and vanished on WSL. Neutral bg = terminal default.
  tmux set -t "$SESSION" status-style "bg=default fg=default" 2>/dev/null || true
  tmux set -t "$SESSION" status-left-length 200 2>/dev/null || true # room for the log path
  tmux set -t "$SESSION" status-left "$(_status_left)"
  tmux set -t "$SESSION" status-right "$(_status_right)"

  tf opened "${#IPS[@]}" "$d"
  echo
  tf opened_hint "$MENU_KEY"
  echo
  # Jump straight in. Inside tmux use switch-client (same client we sized for, so
  # build width == view width → no resize, no sidebar drift); else attach.
  if [[ -z "${TMUX:-}" ]]; then
    tmux attach -t "$SESSION"
  else
    tmux switch-client -t "$SESSION"
  fi
}

# ---- sidebar (runs as the left pane's own process) --------------------------

action_sidebar() {
  local cur="$1" base="${2:-0}" ipf="${3:-}" sess="${4:-}"
  [[ -n "$ipf" ]] && IPS_FILE="$ipf"
  [[ -n "$sess" ]] && SESSION="$sess"
  sync_lang || true # follow the session language now that SESSION is known
  read_ips 2>/dev/null || IPS=("${T[no_ipfile_short]}")
  # idle string+colour for a host row: "" if unknown; green ● when output ≤10s
  # ago; then 45s / 3m / 1h05 / 2d, dim — yellow once idle ≥ IDLE_WARN.
  _idle_of() { # $1 = seconds since last output → sets IDLE (padded, coloured)
    local d="$1" s
    if ((d <= 10)); then
      IDLE=$'    \033[32m●\033[0m'
      return
    fi
    if ((d < 60)); then s="${d}s"
    elif ((d < 3600)); then s="$((d / 60))m"
    elif ((d < 86400)); then printf -v s '%dh%02d' $((d / 3600)) $(((d % 3600) / 60))
    else s="$((d / 86400))d"; fi
    printf -v IDLE '%5s' "$s"
    if ((d >= IDLE_WARN)); then IDLE=$'\033[33m'"$IDLE"$'\033[0m'; else IDLE=$'\033[2m'"$IDLE"$'\033[0m'; fi
  }

  # ---- true last-output tracking ----
  # #{window_activity} has two catches (verified): (1) it is NOT stamped for
  # the CURRENT window — host output while you watch is invisible there; (2) a
  # single stamp lands right after a window becomes current (our sidebar's
  # first repaint), which lingers after you leave and looks like fresh output.
  # So: the current host is tracked by HASHING its pane content each refresh
  # (one capture), and background hosts use window_activity gated by a leave-
  # marker (@gtmux_lefts, written by the switch hook) that discounts stamps
  # from the visit. Corrected times live in @gtmux_acts (idx=epoch …).
  _track_activity() { # fills WACT/ACTS, sets NOW; persists ACTS when changed
    local widx ts lastf kv a left idx h changed=0 hold
    local -A WLAST=()
    NOW="${EPOCHSECONDS:-$(date +%s)}"
    # relayout in progress? Its resizes WINCH every pane into prompt redraws —
    # skip this whole round (and re-baseline the probe) rather than eat them.
    # A hold older than 15s is stale (relayout died) and is ignored.
    hold="$(tmux show-option -t "$SESSION" -qv @gtmux_hold 2>/dev/null)"
    if [[ "$hold" =~ ^[0-9]+$ ]] && ((hold > 0 && NOW - hold < 15)); then
      MYHASH=""
      return 0
    fi
    WACT=()
    while IFS='|' read -r widx ts lastf; do
      WACT[$widx]="$ts"
      WLAST[$widx]="$lastf"
    done < <(
      tmux list-windows -t "$SESSION" -F '#{window_index}|#{window_activity}|#{window_last_flag}' 2>/dev/null
    )
    ACTS=()
    for kv in $(tmux show-option -t "$SESSION" -qv @gtmux_acts 2>/dev/null); do
      ACTS[${kv%%=*}]="${kv#*=}"
    done
    local -A LEFTS=()
    for kv in $(tmux show-option -t "$SESSION" -qv @gtmux_lefts 2>/dev/null); do
      LEFTS[${kv%%=*}]="${kv#*=}"
    done
    # own host (window_activity is frozen for the current window): real output
    # grows the pane's history or moves its cursor — an in-place prompt redraw
    # (e.g. a clock in the prompt) does neither, so it doesn't false-positive.
    [[ -n "$MYDEV" ]] || MYDEV="$(tmux list-panes -t "$MYWIN" -F '#{pane_id}|#{@gtmux}' 2>/dev/null |
      awk -F'|' '$2=="dev"{print $1}')"
    if [[ -n "$MYDEV" ]]; then
      h="$(tmux display -p -t "$MYDEV" '#{history_size}:#{cursor_x}:#{cursor_y}' 2>/dev/null)"
      if [[ -n "$h" && "$h" != "$MYHASH" ]]; then
        # first probe after (re)activation is a baseline (absorbs resize reflow)
        [[ -n "$MYHASH" ]] && {
          ACTS[$MYIDX]="$NOW"
          changed=1
        }
        MYHASH="$h"
      fi
    fi
    # (No lazy seeding: open pre-seeds @gtmux_acts for every host. A missing
    # entry stays blank until real evidence — window_activity at activation is
    # the switch stamp, not host output, so seeding from it would lie.)
    for idx in "${!WACT[@]}"; do
      ((idx == MYIDX)) && continue
      a="${WACT[$idx]}"
      [[ "$a" =~ ^[0-9]+$ ]] || continue
      left="${LEFTS[$idx]:-}"
      if [[ -z "$left" ]]; then
        # No leave-marker yet. If this is the window we JUST came from, its
        # activity may be its visit-time stamp and the marker (written by the
        # switch hook) may not have landed — don't trust it.
        if [[ "${WLAST[$idx]:-0}" != 1 && "${ACTS[$idx]:-}" != "$a" ]]; then
          ACTS[$idx]="$a"
          changed=1
        fi
      elif ((a > left + 2)) && [[ "${ACTS[$idx]:-}" != "$a" ]]; then
        # +2s guard band after a visit: swallows the focus-out prompt redraw
        # a local shell may emit right as you leave (belt for focus-events off)
        ACTS[$idx]="$a"
        changed=1
      fi
    done
    if ((changed)); then
      # The window may have been switched away while we computed (we passed the
      # active check at wake-up). An in-flight write evaluated with a stale
      # leave-marker is exactly how a visit corrupted idle values — re-check
      # we're still the active window before persisting, else drop this round.
      [[ "$(tmux display -p -t "$self" '#{window_active}' 2>/dev/null)" == 1 ]] || return 0
      local out="" k
      for k in "${!ACTS[@]}"; do out+="$k=${ACTS[$k]} "; done
      tmux set-option -t "$SESSION" @gtmux_acts "${out% }" 2>/dev/null
    fi
  }
  render_sidebar() {
    # In-place repaint: home the cursor, erase each line to EOL as we go, and
    # erase below at the end — no full-screen clear, so no flicker even though
    # the idle column now changes every refresh.
    printf '\033[H'
    printf ' \033[1mgtmux\033[0m\033[K\n'
    printf ' \033[2m%s %s\033[0m\033[K\n' "${#IPS[@]}" "${T[hosts]}"
    # (LOG and MODE state live in the bottom status bar, not in the sidebar.)
    printf ' ────────────────\033[K\n'
    # width of this sidebar pane → truncate labels so each host is one line
    local sw avail i num lbl pad
    sw="$(tmux display -p -t "${TMUX_PANE:-}" '#{pane_width}' 2>/dev/null)"
    [[ "$sw" =~ ^[0-9]+$ ]] || sw=20
    # Idle column (hidden on narrow sidebars) — values come from ACTS/NOW,
    # maintained by _track_activity in the refresh loop (true last-output
    # times, corrected for our own repaints).
    local idlecol=0 ts maxl=0 l
    for l in "${IPS[@]}"; do ((${#l} > maxl)) && maxl=${#l}; done
    ((sw >= 18)) && idlecol=1
    avail=$((sw - 9 - (idlecol ? 6 : 0)))
    # the host name matters more than its idle time: if a label doesn't fit,
    # give the idle column's room to the labels
    ((idlecol && maxl > avail)) && idlecol=0 && avail=$((avail + 6))
    ((avail < 0)) && avail=0
    # Viewport: if there are more hosts than fit the pane, show a window around
    # the CURRENT host so its ▸ is always visible, with ↑/↓ counts for the rest.
    local ph total rows start end
    ph="$(tmux display -p -t "${TMUX_PANE:-}" '#{pane_height}' 2>/dev/null)"
    [[ "$ph" =~ ^[0-9]+$ ]] || ph=40
    total=${#IPS[@]}
    rows=$((ph - 16)) # leave room for header + footer + the ↑/↓ markers
    ((rows < 3)) && rows=3
    start=0
    end=$total
    if ((total > rows)); then
      start=$((cur - rows / 2))
      ((start < 0)) && start=0
      ((start > total - rows)) && start=$((total - rows))
      end=$((start + rows))
    fi
    ((start > 0)) && printf ' \033[2m   ↑ %d\033[0m\033[K\n' "$start"
    local IDLE
    for ((i = start; i < end; i++)); do
      num=$((base + i)) # = tmux window number = the Prefix+N to press
      lbl="${IPS[$i]}"
      # too long anyway: keep the END ("…1.101") — hosts usually share the
      # front (192.168.1.) and differ at the end
      # (pad by hand: printf %-*s counts BYTES, and "…" is 3 bytes / 1 cell)
      pad=""
      if ((${#lbl} > avail)); then
        if ((avail >= 2)); then lbl="…${lbl: -$((avail - 1))}"; else lbl="${lbl:0:avail}"; fi
      else
        printf -v pad '%*s' $((avail - ${#lbl})) ''
      fi
      IDLE=""
      if ((idlecol)); then
        ts="${ACTS[$num]:-}"
        [[ "$ts" =~ ^[0-9]+$ ]] && _idle_of "$((NOW > ts ? NOW - ts : 0))"
      fi
      if ((i == cur)); then
        printf ' \033[7m %02d ▸ %s%s \033[0m%s\033[K\n' "$num" "$lbl" "$pad" "$IDLE"
      else
        printf ' \033[36m%02d\033[0m   \033[2m%s%s\033[0m%s\033[K\n' "$num" "$lbl" "$pad" "$IDLE"
      fi
    done
    ((end < total)) && printf ' \033[2m   ↓ %d\033[0m\033[K\n' "$((total - end))"
    # monitors (dynamic): windows named mon-*, jump with Prefix+their number
    local mons widx wname
    mons="$(tmux list-windows -t "$SESSION" -F '#{window_index}|#{window_name}' 2>/dev/null |
      awk -F'|' '$2 ~ /^mon-/')"
    if [[ -n "$mons" ]]; then
      printf ' ────────────────\033[K\n'
      printf ' \033[1m%s\033[0m\033[K\n' "${T[monitors]}"
      while IFS='|' read -r widx wname; do
        [[ -n "$widx" ]] || continue
        printf ' \033[33m%02d\033[0m \033[2m%s\033[0m\033[K\n' "$widx" "${wname#mon-}"
      done <<<"$mons"
    fi
    # Only show the key hints if the sidebar is wide enough; on a narrow pane
    # they would wrap one char per line, so drop them and keep the host list.
    if ((sw >= 15)); then
      printf ' ────────────────\033[K\n'
      printf ' \033[2m%s\033[0m\033[K\n' "${T[h_jump]}"
      printf ' \033[2m%s\033[0m\033[K\n' "${T[h_jumpn]}"
      printf ' \033[2m%s\033[0m\033[K\n' "${T[h_updown]}"
      printf ' \033[2m%s\033[0m\033[K\n' "${T[h_collapse]}"
      printf ' \033[2m%s\033[0m\033[K\n' "${T[h_mon]}"
      printf ' \033[2m%s\033[0m\033[K\n' "${T[h_bcast]}"
      printf ' \033[2m%s\033[0m\033[K\n' "${T[h_enter]}"
      printf ' \033[2m%s\033[0m\033[K\n' "${T[h_menu]}"
    fi
    printf '\033[J' # erase anything left below (we no longer clear the screen)
  }
  # Repaint every 2s only when content changed (no flicker) — AND skip entirely
  # when this window isn't on screen, so 29 of 30 sidebars stay idle. Render once
  # up front so a not-yet-viewed window's sidebar isn't blank. USR1 (sent on
  # window switch by _sidebar_poke) forces an immediate repaint so status badges
  # don't lag/flicker when you switch to a window.
  local _last="" self="${TMUX_PANE:-}" c
  local -A ACTS=() WACT=()
  local NOW=0 MYIDX=$((base + cur)) MYDEV="" MYHASH="" MYWIN=""
  MYWIN="$(tmux display -p -t "$self" '#{window_id}' 2>/dev/null)"
  # WINCH (poke on switch / a real resize) forces a repaint AND re-baselines the
  # output probe — a resize reflows the pane (history/cursor change without any
  # host output), which would otherwise read as fresh activity.
  trap '_last=""; MYHASH=""' WINCH
  _track_activity
  _last="$(render_sidebar)"
  printf '%s' "$_last"
  while :; do
    sleep 2 & wait $! 2>/dev/null # interruptible by WINCH
    if [[ "$(tmux display -p -t "$self" '#{window_active}' 2>/dev/null)" != 1 ]]; then
      MYHASH="" # re-baseline the output probe on the next activation
      continue
    fi
    sync_lang && _last="" # language switched live → force a repaint
    _track_activity
    c="$(render_sidebar)"
    if [[ "$c" != "$_last" ]]; then
      printf '%s' "$c"
      _last="$c"
    fi
  done
}

# ---- actions over all host panes (foreach_dev callbacks) --------------------

# Broadcast one command to all hosts. Placeholders substituted per host:
#   {}    that host's full label (e.g. 192.168.1.101)
#   {oct} last octet of the label, for IP labels (192.168.1.101 → 101)
#   {n}   that host's list number (1, 2, 3, …)
#   {nn}  the number zero-padded to 2 digits (01, 02, …)
_BC_ENTER=1
_BC_TMPL=""
_cb_bcast() {
  local cmd="$_BC_TMPL" oct nn
  oct="${2##*.}" # last octet of an IP label (no dot → whole label)
  printf -v nn '%02d' "$3" 2>/dev/null || nn="$3"
  cmd="${cmd//\{oct\}/$oct}"
  cmd="${cmd//\{nn\}/$nn}"
  cmd="${cmd//\{n\}/$3}"
  cmd="${cmd//\{\}/$2}"
  if [[ "$_BC_ENTER" == 1 ]]; then
    tmux send-keys -t "$1" "$cmd" Enter
  else
    tmux send-keys -t "$1" "$cmd"
  fi
}
action_bcast() {
  _BC_ENTER="$1"
  shift
  _BC_TMPL="$*"
  [[ -n "$_BC_TMPL" ]] || return 0
  foreach_dev _cb_bcast
  if [[ "$_BC_ENTER" == 1 ]]; then
    tmux display-message "$(tf bcast_sent "$DEV_N")"
  else
    tmux display-message "$(tf bcast_typed "$DEV_N")"
  fi
}

_cb_enter() { tmux send-keys -t "$1" Enter; }
action_enterall() {
  foreach_dev _cb_enter
  tmux display-message "$(tf enter_sent "$DEV_N")"
}

# Normalize a key name to tmux's case (so users can type c-c, escape, f5, up…).
# Modifier prefix C-/M-/S- is uppercased; the char/key after keeps its meaning.
_norm_key() {
  local k="$1" mod="" lk
  if [[ "$k" =~ ^([cCmMsS])-(.+)$ ]]; then
    mod="${BASH_REMATCH[1]^^}-"
    k="${BASH_REMATCH[2]}"
  fi
  lk="${k,,}"
  case "$lk" in
  esc | escape) k=Escape ;;
  enter | return | cr) k=Enter ;;
  space | spc) k=Space ;;
  bspace | backspace | bs) k=BSpace ;;
  tab) k=Tab ;;
  up) k=Up ;;
  down) k=Down ;;
  left) k=Left ;;
  right) k=Right ;;
  home) k=Home ;;
  end) k=End ;;
  pageup | pgup | ppage) k=PageUp ;;
  pagedown | pgdn | pgdown | npage) k=PageDown ;;
  delete | del) k=Delete ;;
  insert | ins) k=Insert ;;
  f[1-9] | f1[0-2]) k="F${lk#f}" ;;
  *) : ;; # single chars / unknown left as typed (case is significant there)
  esac
  echo "${mod}${k}"
}

# Broadcast a key (not literal text) to all hosts, e.g. C-c, C-d, Escape, Up, F5.
# Space-separated keys are sent in order; case-insensitive (normalized above).
_BK_KEYS=()
_cb_bkey() { tmux send-keys -t "$1" "${_BK_KEYS[@]}"; }
action_bcastkey() {
  local raw
  _BK_KEYS=()
  for raw in $*; do _BK_KEYS+=("$(_norm_key "$raw")"); done
  ((${#_BK_KEYS[@]})) || return 0
  foreach_dev _cb_bkey
  tmux display-message "$(tf key_sent "$DEV_N" "${_BK_KEYS[*]}")"
}

_cb_ssh() { tmux send-keys -t "$1" "ssh $SSH_OPTS $2" Enter; }
action_ssh_all() {
  foreach_dev _cb_ssh
  tmux display-message "$(tf ssh_sent "$DEV_N")"
}

_LOGD=""
# pipe-pane target: append the pane's output to a log file as PLAIN TEXT —
# strip ANSI colour/CSI escapes so saved logs aren't full of ^[[32m … ^[[0m.
# Prefers ansi2txt, else perl, else sed (line-buffered where supported).
# $1 = plain log path (foo.log)   $2 = format: plain | raw | both
#   plain → strip ANSI, write foo.log              (default)
#   raw   → write the original stream to foo.log    (colours kept)
#   both  → foo.log = plain, foo.raw.log = original
action_logfilter() {
  local file="${1:-}" fmt="${2:-raw}"
  local raw="${file%.log}.raw.log"
  # stdin → stdout with ANSI stripped (CSI colour/cursor + OSC + charset + Fe)
  _strip() {
    if command -v ansi2txt >/dev/null 2>&1; then
      ansi2txt
    elif command -v perl >/dev/null 2>&1; then
      perl -pe 'BEGIN{$|=1} s/\e\[[0-9;?]*[ -\/]*[@-~]//g; s/\e\][^\a\e]*(?:\a|\e\\)//g; s/\e[()][A-Za-z0-9]//g; s/\e[@-Z\\-_=>]//g'
    else
      sed "s/$(printf '\033')\[[0-9;?]*[a-zA-Z]//g"
    fi
  }
  case "$fmt" in
  raw) exec cat >>"$file" ;;                  # original session output, untouched
  both) tee -a "$raw" | _strip >>"$file" ;;   # raw → foo.raw.log, plain → foo.log
  *) _strip >>"$file" ;;                       # plain (default)
  esac
}
_cb_logon() {
  local fmt
  fmt="$(tmux show-option -t "$SESSION" -qv @gtmux_logformat 2>/dev/null)"
  tmux pipe-pane -t "$1" "'$SELF' _logfilter '$_LOGD/${2}.log' '${fmt:-raw}'"
}
_cb_logoff() { tmux pipe-pane -t "$1"; }
# ---- run naming: test / config / temperature / note -------------------------
# A log run's folder is <ts>[_test][_config][_temp], e.g.
#   20261208_103000_burnin_cfgA_N40C
# and the folder gets a run.txt carrying all fields (+ note, hosts, start/stop).

# Make a value safe for a folder name: whitespace → '-', drop path/shell/quote
# characters. ',' and '#' go too: values are re-fed to command-prompt -I, which
# splits on commas.
_run_clean() {
  local s="$*"
  s="$(printf '%s' "$s" | tr '\t\r\n' '   ' | tr -d '/\\:*?"<>|`$,;#~'"'")"
  s="${s#"${s%%[! ]*}"}" # trim leading
  s="${s%"${s##*[! ]}"}" # trim trailing
  while [[ "$s" == *"  "* ]]; do s="${s//  / }"; done
  printf '%s' "${s// /-}"
}

# Temperature → folder token: 85 / 85C / 85°C → 85C ; -40 / N40 → N40C (a
# leading '-' becomes 'N' so names never look like flags or ranges). Anything
# non-numeric (e.g. RT) is kept as typed (cleaned), without a C.
_run_temp() {
  local s="$*"
  s="$(_run_clean "${s//[[:space:]]/}")" # '-40 C' → -40C
  s="${s%[cC]}"
  s="${s%°}"
  [[ -n "$s" ]] || return 0
  if [[ "$s" =~ ^([-+]|[Nn])?[0-9]+(\.[0-9]+)?$ ]]; then
    s="${s#+}"
    case "$s" in -* | [Nn]*) s="N${s:1}" ;; esac
    s+=C
  fi
  printf '%s' "$s"
}

# $1 = root, $2.. = name parts (empty ones skipped). Never reuses an existing
# folder: a same-second clash gets a -2, -3 … suffix.
_run_dir() {
  local root="$1" name p d n=2
  shift
  name="$(date +%Y%m%d_%H%M%S)"
  for p in "$@"; do [[ -n "$p" ]] && name+="_$p"; done
  d="$root/$name"
  while [[ -e "$d" ]]; do d="$root/$name-$((n++))"; done
  printf '%s' "$d"
}

_RUN_HOSTS=""
_cb_runhost() { _RUN_HOSTS+="  $3  $2"$'\n'; } # window index, host label

# Write <dir>/run.txt. $1 dir, $2 test, $3 config, $4 temp token, $5 note.
_run_meta_write() {
  local d="$1" fmt note="${5:-}"
  note="$(printf '%s' "$note" | tr '\r\n' '  ')"
  fmt="$(tmux show-option -t "$SESSION" -qv @gtmux_logformat 2>/dev/null)"
  _RUN_HOSTS=""
  foreach_dev _cb_runhost
  {
    printf 'test:    %s\n' "${2:-}"
    printf 'config:  %s\n' "${3:-}"
    printf 'temp:    %s\n' "${4:-}"
    printf 'note:    %s\n' "$note"
    printf 'hosts:   %d\n' "$DEV_N"
    printf 'start:   %s\n' "$(date '+%Y-%m-%d %H:%M:%S')"
    printf 'format:  %s\n' "${fmt:-raw}"
    printf 'gtmux:   %s\n' "$GTMUX_VERSION"
    printf '\n[hosts]\n%s' "$_RUN_HOSTS"
  } >"$d/run.txt" 2>/dev/null || true
}

# Stamp 'stop:' (right under 'start:') into the current run's run.txt.
_run_meta_stop() {
  local f
  f="$(log_dir)/run.txt"
  [[ -f "$f" ]] || return 0
  grep -q '^stop:' "$f" && return 0
  awk -v s="$(date '+%Y-%m-%d %H:%M:%S')" '{print} /^start:/{print "stop:    " s}' \
    "$f" >"$f.tmp" && mv "$f.tmp" "$f"
}

_opt() { tmux show-option -t "$SESSION" -qv "$1" 2>/dev/null; }

# Remember the last answers so the next prompt is pre-filled (a temperature
# sweep is then just Enter, Enter, <new temp>, Enter).
_run_remember() {
  tmux set-option -t "$SESSION" @gtmux_last_test "$1"
  tmux set-option -t "$SESSION" @gtmux_last_config "$2"
  tmux set-option -t "$SESSION" @gtmux_last_temp "$3"
}

# Show the run prompts. $1 = start | path, $2 = client to prompt on.
# Answers go into @gtmux_in* options (one tmux parse, %N% = escaped form) and
# are read back by _log_start_in / _logpath_in — no shell quoting of input.
action_log_prompt() {
  local mode="$1" cl="${2:-}" tgt=() pre prompts tpl fn i n=4
  [[ -n "$cl" ]] && tgt=(-t "$cl")
  if [[ "$mode" == start && "$(_opt @gtmux_logging)" == 1 ]]; then
    action_log_start # already logging: keep the current run (re-pipe only)
    return
  fi
  pre="$(_opt @gtmux_last_test),$(_opt @gtmux_last_config),$(_opt @gtmux_last_temp),"
  prompts="$(t p_ltest),$(t p_lconfig),$(t p_ltemp),$(t p_lnote)"
  if [[ "$mode" == path ]]; then
    local cur
    cur="$(log_dir)"
    cur="$(_run_clean_path "${cur%/*}")"
    pre="$cur,$pre"
    prompts="$(t p_logpath),$prompts"
    n=5
  fi
  tpl=""
  for ((i = 1; i <= n; i++)); do tpl+="set -t $SESSION @gtmux_in$i \"%$i%\" ; "; done
  fn=_log_start_in
  [[ "$mode" == path ]] && fn=_logpath_in
  tpl+="run-shell -b \"'$SELF' $fn\""
  # -b: return now (tmux ≥3.3 otherwise blocks the caller until answered);
  # older tmux has no -b but doesn't block either → plain retry.
  tmux command-prompt -b "${tgt[@]}" -I "$pre" -p "$prompts" "$tpl" 2>/dev/null ||
    tmux command-prompt "${tgt[@]}" -I "$pre" -p "$prompts" "$tpl"
}
# a path for -I: commas would split it into the next prompt
_run_clean_path() { printf '%s' "${1//,/}"; }

# read + clear the prompt answers @gtmux_in1..N into _IN[1..N]
_read_in() {
  local i
  _IN=()
  for ((i = 1; i <= $1; i++)); do
    _IN[i]="$(_opt "@gtmux_in$i")"
    tmux set-option -t "$SESSION" -u "@gtmux_in$i" 2>/dev/null || true
  done
}
action_log_start_in() {
  _read_in 4
  action_log_start "${_IN[1]}" "${_IN[2]}" "${_IN[3]}" "${_IN[4]}"
}
action_logpath_in() {
  _read_in 5
  action_logpath "${_IN[1]}" "${_IN[2]}" "${_IN[3]}" "${_IN[4]}" "${_IN[5]}"
}

# $1 test  $2 config  $3 temperature (as typed)  $4 note — all optional.
# Already logging → keep the current run. Otherwise a NEW run folder (never
# appends to an old one) under the same root as the last/intended dir.
action_log_start() {
  local test cfg temp root
  _LOGD="$(log_dir)" # intended log dir, set at open — root is its parent
  if [[ "$(_opt @gtmux_logging)" != 1 || -z "$_LOGD" ]]; then
    test="$(_run_clean "${1:-}")"
    cfg="$(_run_clean "${2:-}")"
    temp="$(_run_temp "${3:-}")"
    root="$LOGROOT"
    [[ -n "$_LOGD" ]] && root="${_LOGD%/*}"
    _LOGD="$(_run_dir "$root" "$test" "$cfg" "$temp")"
    mkdir -p "$_LOGD" || {
      tmux display-message "$(tf mkdir_fail "$_LOGD")"
      return
    }
    set_log_dir "$_LOGD"
    _run_meta_write "$_LOGD" "$test" "$cfg" "$temp" "${4:-}"
    _run_remember "$test" "$cfg" "$(_run_clean "${3:-}")"
  fi
  foreach_dev _cb_logon
  tmux set-option -t "$SESSION" @gtmux_logging 1 # status-bar indicator on
  # refresh status style/length/left so '● LOG <path>' shows now — re-asserted
  # here so it works even on a session opened by an older build (no reopen).
  tmux set -t "$SESSION" status-style "bg=default fg=default" 2>/dev/null || true
  tmux set -t "$SESSION" status-left-length 200 2>/dev/null || true
  tmux set -t "$SESSION" status-left "$(_status_left)"
  tmux display-message "$(tf log_started "$DEV_N" "$_LOGD")"
}
action_log_stop() {
  [[ "$(_opt @gtmux_logging)" == 1 ]] && _run_meta_stop
  foreach_dev _cb_logoff
  tmux set-option -t "$SESSION" @gtmux_logging 0 # status-bar indicator off
  tmux set -t "$SESSION" status-left "$(_status_left)" # refresh (hides the LOG part)
  tmux display-message "$(tf log_stopped "$DEV_N")"
}
# Cycle the saved-log format: plain → raw → both → plain. If logging is on,
# re-pipe every host so the change takes effect now; refresh the status badge.
action_logformat() {
  local cur next
  cur="$(tmux show-option -t "$SESSION" -qv @gtmux_logformat 2>/dev/null)"
  case "${cur:-raw}" in
  plain) next=raw ;;
  raw) next=both ;;
  *) next=plain ;;
  esac
  tmux set-option -t "$SESSION" @gtmux_logformat "$next"
  if [[ "$(tmux show-option -t "$SESSION" -qv @gtmux_logging 2>/dev/null)" == 1 ]]; then
    _LOGD="$(log_dir)"
    foreach_dev _cb_logon # re-pipe with the new format
  fi
  tmux set -t "$SESSION" status-left "$(_status_left)"
  tmux display-message "$(tf logfmt_set "$next")"
}

action_clean() {
  local d f out n=0
  d="$(log_dir)"
  [[ -d "$d" ]] || {
    tmux display-message "$(t no_logdir)"
    return
  }
  for f in "$d"/*.log; do
    [[ -e "$f" ]] || continue
    [[ "$f" == *.raw.log ]] && continue # raw copies are meant to keep escapes
    out="${f%.log}.clean.txt"
    if command -v ansi2txt >/dev/null 2>&1; then
      ansi2txt <"$f" | col -b >"$out"
    else
      sed -r $'s/\e\\[[0-9;?]*[a-zA-Z]//g; s/\r//g' "$f" | col -b >"$out"
    fi
    n=$((n + 1))
  done
  tmux display-message "$(tf cleaned "$n" "$d")"
}

# ---- monitor ----------------------------------------------------------------

# device pane id for window number $1 (selection number = device window index)
_dev_pane_of() {
  tmux list-panes -t "$SESSION:$1" -F '#{pane_id}|#{@gtmux}' 2>/dev/null |
    awk -F'|' '$2=="dev"{print $1; exit}'
}

# One monitor tile: poll the LIVE content of a device pane straight from tmux's
# in-memory buffer (no log file, no disk I/O). Repaint only when it changes.
# Cheap when idle: a tile whose monitor window ISN'T on screen does no capture
# at all — so 3 monitors of 10 only spend cycles on the one you're viewing.
action_moncap() {
  local num="$1" title="$2" sess="${3:-}" self="${TMUX_PANE:-}" last="" cur idle=0 i=0 dev
  [[ -n "$sess" ]] && SESSION="$sess"
  trap 'exit 0' INT TERM
  while :; do
    # not the visible monitor → skip all work, just idle
    if [[ "$(tmux display -p -t "$self" '#{window_active}' 2>/dev/null)" != 1 ]]; then
      sleep 2
      continue
    fi
    ((i++ % 15 == 0)) && { sync_lang || true; } # language rarely changes
    # re-resolve the host pane each round — if the host window was killed and
    # re-created, the tile picks the new pane up instead of freezing on a dead id
    dev="$(_dev_pane_of "$num")"
    if [[ -z "$dev" ]] || ! cur="$(tmux capture-pane -p -t "$dev" 2>/dev/null)"; then
      if [[ "$last" != "__GONE__" ]]; then
        printf '\033[H\033[2J %s\n' "${T[mon_gone]}"
        tmux select-pane -t "$self" -T "$title  ${T[mon_gone]}" 2>/dev/null
        last="__GONE__"
      fi
      sleep 2
      continue
    fi
    if [[ "$cur" != "$last" ]]; then
      last="$cur"
      idle=0
      printf '\033[H\033[2J%s\n' "$cur"
      tmux select-pane -t "$self" -T "$title  ${T[mon_live]}" 2>/dev/null
    else
      idle=$((idle + 1))
      ((idle % 3 == 0)) && tmux select-pane -t "$self" -T "$title  $(tf mon_stop "$idle")" 2>/dev/null
    fi
    sleep 1
  done
}

# Pick several hosts, tile them in one 'mon-<sel>' window, each tile mirroring a
# host pane live via capture-pane (no log files, no disk I/O — works whether or
# not logging is on). Non-destructive: the real host windows are untouched.
action_monitor() {
  local sel="$*" devf label num win title first p
  devf="$(tmux show-option -t "$SESSION" -qv @gtmux_devices 2>/dev/null)"
  [[ -f "$devf" ]] || {
    tmux display-message "$(t mon_need_open)"
    return
  }
  local DEVS=()
  mapfile -t DEVS <"$devf"
  local max=${#DEVS[@]} pos=()
  mapfile -t pos < <(expand_selection "$sel" "$max")
  ((${#pos[@]})) || {
    tmux display-message "$(t mon_badsel)"
    return
  }
  local mname="mon-${sel// /}"                      # name carries the selection
  tmux kill-window -t "$SESSION:$mname" 2>/dev/null # same selection replaces, others coexist
  first="${pos[0]}"
  label="${DEVS[first - 1]}"
  printf -v title '%02d  %s' "$first" "$label"
  win="$(tmux new-window -t "$SESSION" -n "$mname" -P -F '#{window_id}' \
    "exec '$SELF' _moncap '$first' '$title' '$SESSION'")"
  tmux set-option -w -t "$win" pane-border-status top
  tmux set-option -w -t "$win" pane-border-format ' #{pane_title} '
  for num in "${pos[@]:1}"; do
    label="${DEVS[num - 1]}"
    printf -v title '%02d  %s' "$num" "$label"
    p="$(tmux split-window -t "$win" -P -F '#{pane_id}' \
      "exec '$SELF' _moncap '$num' '$title' '$SESSION'")"
    tmux select-layout -t "$win" tiled >/dev/null
  done
  tmux select-layout -t "$win" tiled >/dev/null
  tmux select-window -t "$win"
  tmux display-message "$(tf mon_opened "$mname" "${#pos[@]}")"
}

# In a monitor → close just it; in a host window → close every monitor.
action_monitor_close() {
  local winid="$1" winname="${2:-}"
  if [[ "$winname" == mon-* ]]; then
    tmux kill-window -t "$winid" 2>/dev/null && tmux display-message "$(tf mon_closed_one "$winname")"
    return
  fi
  local id name n=0
  while IFS='|' read -r id name; do
    [[ "$name" == mon-* ]] || continue
    tmux kill-window -t "$id" 2>/dev/null && n=$((n + 1))
  done < <(tmux list-windows -t "$SESSION" -F '#{window_id}|#{window_name}')
  ((n)) && tmux display-message "$(tf mon_closed_n "$n")" || tmux display-message "$(t mon_none)"
}

# ---- sidebar collapse -------------------------------------------------------

# Collapse/expand the sidebar by zooming this window's host pane.
action_toggle_side() {
  local win="$1" dev
  dev="$(tmux list-panes -t "$win" -F '#{pane_id}|#{@gtmux}' 2>/dev/null |
    awk -F'|' '$2=="dev"{print $1}')"
  [[ -n "$dev" ]] && tmux resize-pane -Z -t "$dev"
}

# All windows together: any expanded → collapse all; else expand all.
action_toggle_side_all() {
  local win dev z want=0
  while read -r win; do
    z="$(tmux display -t "$win" -p '#{window_zoomed_flag}' 2>/dev/null)"
    [[ "$z" == 1 ]] || want=1
  done < <(tmux list-windows -t "$SESSION" -F '#{window_id}')
  while read -r win; do
    z="$(tmux display -t "$win" -p '#{window_zoomed_flag}' 2>/dev/null)"
    dev="$(tmux list-panes -t "$win" -F '#{pane_id}|#{@gtmux}' | awk -F'|' '$2=="dev"{print $1}')"
    [[ -n "$dev" ]] || continue
    { [[ "$want" == 1 && "$z" != 1 ]] || [[ "$want" == 0 && "$z" == 1 ]]; } &&
      tmux resize-pane -Z -t "$dev"
  done < <(tmux list-windows -t "$SESSION" -F '#{window_id}')
}

# ---- change log path --------------------------------------------------------

# $1 path (root)  $2 test  $3 config  $4 temperature  $5 note
action_logpath() {
  local base="${1:-}" d test cfg temp
  [[ -n "$base" ]] || return 0
  base="${base/#\~/$HOME}"
  base="${base%/}"
  test="$(_run_clean "${2:-}")"
  cfg="$(_run_clean "${3:-}")"
  temp="$(_run_temp "${4:-}")"
  d="$(_run_dir "$base" "$test" "$cfg" "$temp")"
  mkdir -p "$d" || {
    tmux display-message "$(tf mkdir_fail "$d")"
    return
  }
  [[ "$(_opt @gtmux_logging)" == 1 ]] && _run_meta_stop # close the old run
  set_log_dir "$d"
  _LOGD="$d"
  _run_meta_write "$d" "$test" "$cfg" "$temp" "${5:-}"
  _run_remember "$test" "$cfg" "$(_run_clean "${4:-}")"
  foreach_dev _cb_logon
  tmux set-option -t "$SESSION" @gtmux_logging 1 # changing path (re)starts logging
  tmux display-message "$(tf logpath_changed "$d" "$DEV_N")"
}

# ---- key bindings -----------------------------------------------------------

# Re-fit every window's sidebar to the current terminal width (resize hook).
# Poke the active window's sidebar to re-render now — used on window switch so
# status badges (LOG/MODE) appear immediately instead of after the next 2s poll.
# Uses SIGWINCH (the sidebar traps it); WINCH's default disposition is "ignore",
# so it can never kill a sidebar that hasn't installed its trap yet.
# Redraw the status line for the client viewing this session, if any. Targets
# the client explicitly (bare `refresh-client` errors "no current client" when
# run with no attached client, e.g. from a background hook at open time).
_refresh_status() {
  local cl
  cl="$(tmux list-clients -t "$SESSION" -F '#{client_name}' 2>/dev/null | head -1)"
  [[ -n "$cl" ]] && tmux refresh-client -S -t "$cl" 2>/dev/null || true
}

action_sidebar_poke() {
  local win pid lastw kv out="" k
  win="$(tmux display -p -t "$SESSION" '#{window_id}' 2>/dev/null)"
  [[ -n "$win" ]] || return 0
  # Leave-marker for the window we just came from: its sidebar's final repaint
  # is baked into its window_activity; record "left at now" in @gtmux_lefts so
  # idle evaluators discount it (only LATER activity counts as host output).
  # Written BEFORE the WINCH so the woken sidebar sees it.
  lastw="$(tmux list-windows -t "$SESSION" -F '#{window_last_flag}|#{window_index}' 2>/dev/null |
    awk -F'|' '$1==1{print $2; exit}')"
  if [[ -n "$lastw" ]]; then
    local -A LEFTS=()
    for kv in $(tmux show-option -t "$SESSION" -qv @gtmux_lefts 2>/dev/null); do
      LEFTS[${kv%%=*}]="${kv#*=}"
    done
    LEFTS[$lastw]="${EPOCHSECONDS:-$(date +%s)}"
    for k in "${!LEFTS[@]}"; do out+="$k=${LEFTS[$k]} "; done
    tmux set-option -t "$SESSION" @gtmux_lefts "${out% }" 2>/dev/null
  fi
  pid="$(tmux list-panes -t "$win" -F '#{@gtmux}|#{pane_pid}' 2>/dev/null |
    awk -F'|' '$1=="side"{print $2}')"
  [[ "$pid" =~ ^[0-9]+$ ]] && kill -WINCH "$pid" 2>/dev/null || true
  _refresh_status # repaint status bar too (WSL doesn't on switch)
}

# Normalize EVERY window to the current client size, then set its sidebar width.
# tmux drifts a pane's width whenever the window resizes (it doesn't keep the
# ratio), and a window resizes to the client the moment it's shown — so building
# at one width and viewing at another balloons the sidebar. The robust fix:
# pin every window to the client size up front and switch to window-size MANUAL
# so nothing auto-resizes (hence nothing drifts) afterwards. Runs when entering
# the session (attach / switch-client) and on real terminal resize. Verified to
# give a stable, correct sidebar even when the build width was wrong.
# Load the session's sidebar width (set at open / by < > =) into SIDEBAR_W.
_load_sidebar_w() {
  local v
  v="$(tmux show-option -t "$SESSION" -qv @gtmux_sidebar_w 2>/dev/null)"
  [[ "$v" =~ ^[0-9]+%?$ ]] && SIDEBAR_W="$v"
  return 0
}

# Live sidebar width for ALL host windows: inc / dec (±2 cells, becomes a fixed
# width) or reset (back to the open-time setting, normally auto %). Stored on
# the session so attach / resize keep it; applied through relayout (which also
# holds the idle tracker so the resize doesn't read as host output).
action_sidebar_w() {
  local cw cur new
  _load_sidebar_w
  cw="$(tmux display -p -t "$SESSION" '#{client_width}' 2>/dev/null)"
  [[ "$cw" =~ ^[0-9]+$ ]] && ((cw >= 20)) || return 0
  case "${1:-}" in
  reset)
    new="$(tmux show-option -t "$SESSION" -qv @gtmux_sidebar_w0 2>/dev/null)"
    [[ "$new" =~ ^[0-9]+%?$ ]] || new=20%
    ;;
  inc | dec)
    cur="$(_sidebar_cols "$cw" "$(_label_max "$(tmux show-option -t "$SESSION" -qv @gtmux_devices 2>/dev/null)")")"
    if [[ "$1" == inc ]]; then new=$((cur + 2)); else new=$((cur - 2)); fi
    ((new < 8)) && new=8
    ((new > cw - 12)) && new=$((cw - 12))
    ;;
  *) return 0 ;;
  esac
  tmux set-option -t "$SESSION" @gtmux_sidebar_w "$new"
  SIDEBAR_W="$new"
  action_relayout
  if [[ "$new" == *% ]]; then
    tmux display-message "$(tf sbw_set "$(t sbw_auto) ($new)")"
  else
    tmux display-message "$(tf sbw_set "$new")"
  fi
}

action_relayout() {
  local cw ch sb win side dev z
  _load_sidebar_w
  cw="$(tmux display -p -t "$SESSION" '#{client_width}' 2>/dev/null)"
  ch="$(tmux display -p -t "$SESSION" '#{client_height}' 2>/dev/null)"
  [[ "$cw" =~ ^[0-9]+$ ]] && ((cw >= 20)) || return 0
  [[ "$ch" =~ ^[0-9]+$ ]] && ((ch >= 4)) || ch=24
  sb="$(_sidebar_cols "$cw" "$(_label_max "$(tmux show-option -t "$SESSION" -qv @gtmux_devices 2>/dev/null)")")"
  # HOLD the idle tracker while we resize: with many windows this loop takes
  # seconds, each resize WINCHes the pane's shell into a prompt redraw, and a
  # sidebar tick landing mid-loop would eat those stamps as host activity
  # (seen as: a resize resetting most hosts' idle to ●, except the last few).
  tmux set-option -t "$SESSION" @gtmux_hold "${EPOCHSECONDS:-$(date +%s)}" 2>/dev/null
  tmux set-option -t "$SESSION" window-size manual 2>/dev/null || true
  while read -r win; do
    z="$(tmux display -t "$win" -p '#{window_zoomed_flag}' 2>/dev/null)" # remember collapse
    tmux resize-window -t "$win" -x "$cw" -y "$ch" 2>/dev/null || true
    side="$(tmux list-panes -t "$win" -F '#{pane_id}|#{@gtmux}' 2>/dev/null |
      awk -F'|' '$2=="side"{print $1}')"
    [[ -n "$side" ]] && tmux resize-pane -t "$side" -x "$sb" 2>/dev/null || true
    # resize-window un-zooms; if this window's sidebar was collapsed, re-collapse
    if [[ "$z" == 1 && "$(tmux display -t "$win" -p '#{window_zoomed_flag}' 2>/dev/null)" != 1 ]]; then
      dev="$(tmux list-panes -t "$win" -F '#{pane_id}|#{@gtmux}' 2>/dev/null |
        awk -F'|' '$2=="dev"{print $1}')"
      [[ -n "$dev" ]] && tmux resize-pane -Z -t "$dev" 2>/dev/null || true
    fi
  done < <(tmux list-windows -t "$SESSION" -F '#{window_id}')
  # Kick every host shell with a WINCH so it re-reads the FINAL pane size.
  # Older shells/terminals (seen on older WSL laptops) can keep a stale width
  # through the resize storm — typed input then wraps to the next line with a
  # weird indent. Done before the hold lifts, so the prompt redraws this causes
  # are discounted by the blanket leave-markers below.
  local _p _pid
  while IFS='|' read -r _p _pid; do
    [[ "$_pid" =~ ^[0-9]+$ ]] && kill -WINCH "$_pid" 2>/dev/null
  done < <(tmux list-panes -s -t "$SESSION" -F '#{pane_id}|#{pane_pid}|#{@gtmux}' 2>/dev/null |
    awk -F'|' '$3=="dev"{print $1"|"$2}')
  # Blanket leave-markers stamped at loop END: every prompt-redraw stamp from
  # the resizes above is ≤ now, so the +2s guard discounts them all. Then lift
  # the hold.
  local _lf="" _w _ts
  _ts="${EPOCHSECONDS:-$(date +%s)}"
  while read -r _w; do _lf+="$_w=$_ts "; done < <(tmux list-windows -t "$SESSION" -F '#{window_index}')
  [[ -n "$_lf" ]] && tmux set-option -t "$SESSION" @gtmux_lefts "${_lf% }" 2>/dev/null
  tmux set-option -t "$SESSION" @gtmux_hold 0 2>/dev/null
  _refresh_status # redraw status (● LOG path) on re-focus
}

# Live language switch from the menu. Stores the choice on the session so the
# sidebar/monitor loops pick it up, rebinds the menu, refreshes the status line.
action_setlang() {
  local mode="${1:-toggle}" sess="${2:-}" cur new
  [[ -n "$sess" ]] && SESSION="$sess"
  cur="$(tmux show-option -t "$SESSION" -qv @gtmux_lang 2>/dev/null)"
  [[ -n "$cur" ]] || cur="$GTMUX_LANG"
  case "$mode" in
  zh | en) new="$mode" ;;
  *) [[ "$cur" == zh ]] && new=en || new=zh ;;
  esac
  GTMUX_LANG="$new"
  load_lang
  tmux set-option -t "$SESSION" @gtmux_lang "$new"
  tmux set-environment -t "$SESSION" GTMUX_LANG "$new"
  bind_keys
  tmux set -t "$SESSION" status-right "$(_status_right)"
  tmux display-message "$(tf lang_set "$new")"
}

# Common keys for the quick palette ("label|tmux-key").
_KEYPAL=(
  "Ctrl-C|C-c" "Ctrl-D|C-d" "Ctrl-Z|C-z" "Escape|Escape" "Enter|Enter"
  "Tab|Tab" "Space|Space" "BSpace|BSpace"
  "Up|Up" "Down|Down" "Left|Left" "Right|Right"
  "q|q" "y|y" "n|n" "F2|F2" "F5|F5" "F10|F10"
)

bind_keys() {
  # quick key palette: build a display-menu of common keys, reused by Prefix k
  # and the main-menu submenu item.
  local _kp_args=() _kp_cmd e label key
  _kp_cmd="display-menu -T \"$(t m_keys)\""
  for e in "${_KEYPAL[@]}"; do
    label="${e%%|*}"
    key="${e#*|}"
    _kp_args+=("$label" "" "run-shell -b '$SELF _bcastkey $key'")
    _kp_cmd+=" '$label' '' 'run-shell -b \"$SELF _bcastkey $key\"'"
  done
  tmux bind-key -T prefix k display-menu -T "$(t m_keys)" "${_kp_args[@]}"

  # Prefix g → enter sticky GTMUX mode (Vim-normal-like: keys without prefix).
  # display-message -- so the leading "--" in the hint isn't taken as a flag.
  tmux bind-key -T prefix g \
    "set -t $SESSION key-table gtmux ; set -t $SESSION @gtmux_mode 1 ; display-message -- \"$(t mode_on)\""

  tmux bind-key -T prefix Up previous-window
  tmux bind-key -T prefix Down next-window
  # broadcast ({}=host {n}=num): b send, B type-only, Enter send-all
  tmux bind-key -T prefix b command-prompt -p "$(t p_bcast_send)" \
    "run-shell -b '$SELF _bcast 1 \"%%\"'"
  tmux bind-key -T prefix B command-prompt -p "$(t p_bcast_nosend)" \
    "run-shell -b '$SELF _bcast 0 \"%%\"'"
  tmux bind-key -T prefix Enter run-shell -b "$SELF _enterall"
  # quick: Prefix C-c sends Ctrl-C to all hosts
  tmux bind-key -T prefix C-c run-shell -b "$SELF _bcastkey C-c"
  # collapse sidebar: e this window, E all
  tmux bind-key -T prefix e run-shell "$SELF _toggle_side '#{window_id}'"
  tmux bind-key -T prefix E run-shell -b "$SELF _toggle_side_all"
  # monitor: m open, M close
  tmux bind-key -T prefix m command-prompt -p "$(t p_monitor)" \
    "run-shell -b '$SELF _monitor \"%%\"'"
  tmux bind-key -T prefix M run-shell "$SELF _monitor_close '#{window_id}' '#{window_name}'"
  # menu
  tmux bind-key "$MENU_KEY" display-menu -T "#[align=centre] gtmux " \
    "$(t m_mode)" g "set -t $SESSION key-table gtmux ; set -t $SESSION @gtmux_mode 1 ; display-message -- '$(t mode_on)'" \
    "" \
    "$(t m_bcast_send)" b "command-prompt -p '$(t p_bcast_send)' \"run-shell -b '$SELF _bcast 1 \\\"%%\\\"'\"" \
    "$(t m_bcast_nosend)" B "command-prompt -p '$(t p_bcast_nosend)' \"run-shell -b '$SELF _bcast 0 \\\"%%\\\"'\"" \
    "$(t m_enterall)" r "run-shell -b '$SELF _enterall'" \
    "$(t m_ctrlc)" "^" "run-shell -b '$SELF _bcastkey C-c'" \
    "$(t m_keys)" k "$_kp_cmd" \
    "$(t m_bcastkey)" K "command-prompt -p '$(t p_bcastkey)' \"run-shell -b '$SELF _bcastkey \\\"%%\\\"'\"" \
    "$(t m_ssh)" c "run-shell -b '$SELF _ssh_all'" \
    "$(t m_collapse_one)" e "run-shell '$SELF _toggle_side \"#{window_id}\"'" \
    "$(t m_collapse_all)" E "run-shell -b '$SELF _toggle_side_all'" \
    "$(t m_sbw_inc)" ">" "run-shell '$SELF _sidebar_w inc'" \
    "$(t m_sbw_dec)" "<" "run-shell '$SELF _sidebar_w dec'" \
    "$(t m_sbw_reset)" "=" "run-shell '$SELF _sidebar_w reset'" \
    "$(t m_monitor)" m "command-prompt -p '$(t p_monitor)' \"run-shell -b '$SELF _monitor \\\"%%\\\"'\"" \
    "$(t m_monitor_close)" M "run-shell '$SELF _monitor_close \"#{window_id}\" \"#{window_name}\"'" \
    "" \
    "$(t m_log_start)" l "run-shell -b '$SELF _log_prompt start #{client_name}'" \
    "$(t m_log_stop)" s "run-shell -b '$SELF _log_stop'" \
    "$(t m_logpath)" L "run-shell -b '$SELF _log_prompt path #{client_name}'" \
    "$(t m_logfmt)" f "run-shell -b '$SELF _logformat'" \
    "$(t m_clean)" C "run-shell -b '$SELF _clean'" \
    "$(t m_lang)" i "run-shell -b '$SELF _setlang toggle \"#{session_name}\"'" \
    "" \
    "$(t m_prev)" p "previous-window" \
    "$(t m_next)" n "next-window" \
    "" \
    "$(t m_detach)" d "detach-client" \
    "$(t m_kill)" x "run-shell -b '$SELF _kill'"

  bind_mode
}

# gtmux's prefix-table bindings are SERVER-global (they leak into other sessions
# and would survive the session). Undo them: drop what has no stock default and
# restore the stock binding where we displaced one. Called by `kill` / menu x.
action_unbind() {
  local k
  for k in b B Enter C-c e g k; do tmux unbind-key -T prefix "$k" 2>/dev/null || true; done
  tmux bind-key -T prefix Up select-pane -U 2>/dev/null || true
  tmux bind-key -T prefix Down select-pane -D 2>/dev/null || true
  tmux bind-key -T prefix m select-pane -m 2>/dev/null || true
  tmux bind-key -T prefix M select-pane -M 2>/dev/null || true
  tmux bind-key -T prefix E select-layout -E 2>/dev/null || true
  if [[ "$MENU_KEY" == Space ]]; then
    tmux bind-key -T prefix Space next-layout 2>/dev/null || true
  else
    tmux unbind-key -T prefix "$MENU_KEY" 2>/dev/null || true
  fi
  tmux unbind-key -a -q -T gtmux 2>/dev/null || true # drop the mode key-table
}

# Full teardown: restore bindings, remove the temp host-list dir, kill the session.
action_kill() {
  local devf wd
  devf="$(tmux show-option -t "$SESSION" -qv @gtmux_devices 2>/dev/null)"
  action_unbind
  if [[ -n "$devf" ]]; then
    wd="${devf%/.devices}"
    case "$wd" in
    "${TMPDIR:-/tmp}"/gtmux-*) rm -rf "$wd" ;; # only our own temp dir
    esac
  fi
  tmux kill-session -t "$SESSION" 2>/dev/null && echo killed || t no_session
}

# Sticky "GTMUX mode" (Vim-normal-like): after Prefix g, keys work WITHOUT prefix
# until Esc/q. Implemented as a custom key-table whose every binding re-selects
# itself (stay), so it doesn't fall back to root after one key.
bind_mode() {
  local stay="set -t $SESSION key-table gtmux" tbl=gtmux d
  tmux unbind-key -a -q -T $tbl 2>/dev/null || true # clear stale bindings (table is global)
  # leave mode: Esc / q only. Enter does NOTHING (stays in mode) so it can't
  # blast Enter to hosts nor surprise-exit — handled by the Any catch-all below.
  tmux bind-key -T $tbl Escape "set -t $SESSION key-table root ; set -t $SESSION @gtmux_mode 0 ; refresh-client -S"
  tmux bind-key -T $tbl q "set -t $SESSION key-table root ; set -t $SESSION @gtmux_mode 0 ; refresh-client -S"
  # jump to host by number: 1-9 directly, ' for >=10 (then stay)
  for d in 1 2 3 4 5 6 7 8 9; do
    tmux bind-key -T $tbl "$d" "select-window -t $SESSION:$d ; $stay"
  done
  tmux bind-key -T $tbl "'" \
    "command-prompt -p '#' \"select-window -t $SESSION:%% ; $stay\""
  tmux bind-key -T $tbl Up "previous-window ; $stay"
  tmux bind-key -T $tbl Down "next-window ; $stay"
  tmux bind-key -T $tbl p "previous-window ; $stay"
  tmux bind-key -T $tbl n "next-window ; $stay"
  # broadcast / keys
  tmux bind-key -T $tbl b \
    "command-prompt -p '$(t p_bcast_send)' \"run-shell -b '$SELF _bcast 1 \\\"%%\\\"'\" ; $stay"
  tmux bind-key -T $tbl B \
    "command-prompt -p '$(t p_bcast_nosend)' \"run-shell -b '$SELF _bcast 0 \\\"%%\\\"'\" ; $stay"
  tmux bind-key -T $tbl r "run-shell -b '$SELF _enterall' ; $stay" # run pending broadcast
  tmux bind-key -T $tbl C-c "run-shell -b '$SELF _bcastkey C-c' ; $stay"
  tmux bind-key -T $tbl c "run-shell -b '$SELF _ssh_all' ; $stay"
  # collapse / monitor / log
  tmux bind-key -T $tbl e "run-shell '$SELF _toggle_side \"#{window_id}\"' ; $stay"
  tmux bind-key -T $tbl E "run-shell -b '$SELF _toggle_side_all' ; $stay"
  # sidebar width, all hosts at once: < narrower, > wider, = back to auto
  tmux bind-key -T $tbl "<" "run-shell '$SELF _sidebar_w dec' ; $stay"
  tmux bind-key -T $tbl ">" "run-shell '$SELF _sidebar_w inc' ; $stay"
  tmux bind-key -T $tbl "=" "run-shell '$SELF _sidebar_w reset' ; $stay"
  tmux bind-key -T $tbl m \
    "command-prompt -p '$(t p_monitor)' \"run-shell -b '$SELF _monitor \\\"%%\\\"'\" ; $stay"
  tmux bind-key -T $tbl M \
    "run-shell '$SELF _monitor_close \"#{window_id}\" \"#{window_name}\"' ; $stay"
  tmux bind-key -T $tbl l "run-shell -b '$SELF _log_prompt start #{client_name}' ; $stay"
  tmux bind-key -T $tbl L "run-shell -b '$SELF _log_prompt path #{client_name}' ; $stay"
  tmux bind-key -T $tbl s "run-shell -b '$SELF _log_stop' ; $stay"
  tmux bind-key -T $tbl k "run-shell -b '$SELF _bcastkey C-c' ; $stay" # quick Ctrl-C
  # Catch-all: any other key is swallowed (NOT leaked to the shell) and stays in
  # mode, so you can't accidentally half-type a command. Hint how to leave/type.
  tmux bind-key -T $tbl Any "display-message -- '$(t mode_hint)' ; $stay"
}

# ---- dispatch ---------------------------------------------------------------

case "${1:-open}" in
open)
  shift
  action_open "$@"
  ;;
attach) tmux attach -t "$SESSION" ;;
kill) action_kill ;;
version | -V | --version) echo "gtmux $GTMUX_VERSION" ;;
rebind) bind_keys && t rebound && echo ;;
help | -h | --help) sed -n '2,37p' "$SELF" | sed 's/^#\{0,1\} \{0,1\}//' ;;
_sidebar)
  shift
  action_sidebar "$@"
  ;;
_bcast)
  shift
  action_bcast "$@"
  ;;
_enterall) action_enterall ;;
_bcastkey)
  shift
  action_bcastkey "$@"
  ;;
_ssh_all) action_ssh_all ;;
_log_start)
  shift
  action_log_start "$@"
  ;;
_log_prompt)
  shift
  action_log_prompt "$@"
  ;;
_log_start_in) action_log_start_in ;;
_logpath_in) action_logpath_in ;;
_logformat) action_logformat ;;
_logfilter)
  shift
  action_logfilter "$@"
  ;;
_log_stop) action_log_stop ;;
_clean) action_clean ;;
_toggle_side)
  shift
  action_toggle_side "$@"
  ;;
_toggle_side_all) action_toggle_side_all ;;
_kill) action_kill ;;
_relayout) action_relayout ;;
_sidebar_w)
  shift
  action_sidebar_w "$@"
  ;;
_sidebar_poke) action_sidebar_poke ;;
_monitor)
  shift
  action_monitor "$@"
  ;;
_moncap)
  shift
  action_moncap "$@"
  ;;
_monitor_close)
  shift
  action_monitor_close "$@"
  ;;
_logpath)
  shift
  action_logpath "$@"
  ;;
_setlang)
  shift
  action_setlang "$@"
  ;;
*)
  echo "usage: $0 [open [-f HOSTFILE] [-n N] [-p PREFIX] [-l LOGPATH] | attach | kill | help]" >&2
  exit 2
  ;;
esac
