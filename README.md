# gtmux

**v1.4.0** — `./gtmux.sh version`

A keyboard-light **tmux multi-host manager**. One window per host with a
persistent left sidebar, one-key menu, broadcast, per-host logging, and a
read-only monitor wall — all in pure tmux, **no plugins, no extra binaries**.

Built for driving a fleet of machines (test rigs, DUTs, servers) from one
terminal without memorizing tmux commands.

```
┌──────────────┬──────────────────────────────────────┐
│ gtmux        │  host 03 shell (full width)           │
│ 30 hosts     │                                       │
│ ───────────  │  $ _                                  │
│ 01  10.0.0.2 │                                       │
│ 02  10.0.0.3 │                                       │
│▸03  10.0.0.4 │  ← reverse-video = current            │
│ 04  10.0.0.5 │                                       │
│ ...          │                                       │
│ ───────────  │                                       │
│ Pfx 1-9 jump │                                       │
│ Pfx Spc menu │                                       │
└──────────────┴──────────────────────────────────────┘
```

## Requirements

| Need | Version | Why |
|------|---------|-----|
| **tmux** | **≥ 3.0** | `display-menu` (the pop-up menu). 3.2+ recommended. |
| **bash** | **≥ 4.0** | `mapfile`, associative-friendly arrays. macOS ships 3.2 — `brew install bash`. |
| terminal | any UTF-8 + 256/truecolor | renders `▸ ● ⏸` and colors |
| optional | `ansi2txt` (`colorized-logs`) | clean log export; falls back to `sed` |

**Terminal emulator doesn't matter.** gtmux runs *inside* tmux, which abstracts
the terminal away. Ghostty, iTerm2, Terminal.app, Alacritty, kitty, WezTerm,
Windows Terminal — all work. You only need UTF-8 + truecolor + a font with the
glyphs. (Tested: bash 5.3, tmux 3.6a, Ghostty.)

## Install

```bash
git clone <this-repo> ~/gtmux
chmod +x ~/gtmux/gtmux.sh
# optionally: ln -s ~/gtmux/gtmux.sh ~/bin/gtmux
```

## Quick start

```bash
# from a directory containing ip.txt (one host per line):
./gtmux.sh open

./gtmux.sh open -f hosts.txt     # use a specific host-list file
./gtmux.sh open -n 5             # no host file — just N blank panes
./gtmux.sh open -n 5 -p dut-     # labels dut-1 .. dut-5
./gtmux.sh open -l /tmp/logs     # set log dir AND start logging (default dir: ./)
```

(Or set `IPS_FILE=/path/hosts.txt`. With no host file and no `-n`, `open`
prompts interactively for a count/file, prefix and log path.)

`open` only lays out the panes (plain shells, **no auto-ssh**). Connect via the
menu (`c` = ssh all) or type into a host yourself.

## Keys (Prefix = `Ctrl+B`)

| Key | Action |
|-----|--------|
| `Prefix 1-9` / `Prefix '` | jump to host by number (sidebar number = window index) |
| `Prefix ↑ / ↓` | previous / next host |
| `Prefix Space` | **menu** (everything, labelled — nothing to memorize) |
| `Prefix b` | broadcast a command to **all** hosts (+ Enter) |
| `Prefix B` | broadcast **without** Enter (review, then…) |
| `Prefix Enter` | send Enter to all (run the pending broadcast) |
| `Prefix C-c` | send Ctrl-C to all hosts |
| `Prefix k` | quick key palette — pick a key (C-c, Esc, arrows, F-keys…) |
| `Prefix m` / `Prefix M` | open monitor (pick hosts) / close monitor |
| `Prefix e` / `Prefix E` | collapse sidebar (this host / all) |
| menu `<` / `>` / `=` | sidebar narrower / wider / back to auto (all hosts; also in GTMUX mode) |
| `Prefix d` | detach (session keeps running; `gtmux attach` to return) |
| `Prefix g` | **GTMUX mode** — sticky, keys work *without* prefix until `Esc`/`q` |

### GTMUX mode (less prefix-typing)

Like Vim's normal mode: press `Prefix g` once, then drive everything **without
the prefix** — `1`-`9` jump, `b` broadcast, `m` monitor, `e` collapse, `<`/`>`/`=`
sidebar width, `l`/`s`
log start/stop, `L` log path, `c` ssh-all, `C-c` Ctrl-C, `↑`/`↓` or `p`/`n` switch. The status bar shows
a `●MODE` badge. Press `Esc` or `q` to return to normal typing. Great for doing
several fleet actions in a row.

### Broadcast placeholders

In any broadcast, these are substituted **per host** before sending:

| Token | Becomes | Example (host `192.168.1.101`, #5) |
|-------|---------|-------------------------------------|
| `{}` | the host's label (IP or name) | `192.168.1.101` |
| `{n}` | its list number | `5` |
| `{nn}` | the number zero-padded to 2 digits | `05` |
| `{oct}` | last octet of an IP label | `101` |

```
./download {} 100           → ./download 192.168.1.101 100   (per host)
./download 10.0.0.{n} 100   → ./download 10.0.0.5 100        (per host)
ssh root@10.0.0.{oct}       → ssh root@10.0.0.101            (per host)
```

To broadcast a **key** instead of text (Ctrl-C, Escape, arrows, F-keys): pick
from the quick palette (`Prefix k`), send Ctrl-C directly (`Prefix C-c`), or type
any key in the menu's *broadcast a key*. Key names are case-insensitive
(`c-c`, `escape`, `f5` all work). Monitor panes are never targeted by a broadcast.

### Monitor

`Prefix m` → enter a selection (`1-4`, `1,3,5`, `1-3,7`, `all`) → opens a tiled
window where each tile **mirrors a host pane live** via `capture-pane` — read
straight from tmux's memory, **no log files, no disk I/O** (so it's fast even
for many hosts, and works whether or not logging is on). Multiple monitors can
coexist; they're listed in the sidebar. Each tile's border shows freshness
(`●live` / `⏸idle Ns`). Monitors are **read-only** — to type, jump to the host's
own window or broadcast.

(Logging to files is separate and **off by default** — `GTMUX_LOG=on` or menu
*start logging* — for keeping a record/for `memparse`-style analysis. Logs are
saved **raw** by default (the original session output, colours and all); set
`GTMUX_LOG_FORMAT=plain` to strip ANSI colour codes on the way to disk, or
`both` to write a stripped `<host>.log` **and** an untouched `<host>.raw.log`.
You can also **cycle the format live** from the menu (`Prefix Space` → `f`).
Stripping only removes escape sequences (which start with the ESC byte), so it
never touches real text. While logging is on, the bottom status bar shows
` ● LOG `, the current **format**, and the log directory path.)

### Named log runs

*Start logging* (menu `l`, or `l` in GTMUX mode) asks four quick questions:

| # | Prompt | Goes into |
|---|--------|-----------|
| ① | test name | folder name |
| ② | config | folder name |
| ③ | temperature °C | folder name — `85`/`85C` → `85C`, `-40` → `N40C` |
| ④ | note | `run.txt` only |

```
<LOGROOT>/20261208_103000_burnin_cfgA_N40C/
    1.log  2.log  …  run.txt
```

- Any field may be left blank and is then left out of the name (all blank →
  just the timestamp). `Esc` cancels — logging doesn't start.
- Test / config / temperature are **pre-filled with the last run's answers**,
  so a temperature sweep is `Enter`, `Enter`, *new temp*, `Enter`, `Enter`.
- Spaces become `-`; characters that can't go in a folder name are dropped.
- Every start makes a **new** folder; nothing is appended to an old run.
  If logging is already on, `l` keeps the current run (no prompt).
- `run.txt` records test, config, temp, note, host count, `start:` / `stop:`
  times, log format, gtmux version and the host list — so you can search old
  runs later, e.g. `grep -l 'temp:    N40C' */run.txt`.
- *Change log path* (`L`) asks for the root path first, then the same four
  questions; the run that was logging gets its `stop:` stamped.

## Configuration (env vars)

| Var | Default | Meaning |
|-----|---------|---------|
| `GTMUX_SESSION` | `gtmux` | tmux session name |
| `GTMUX_KEY` | `Space` | key that opens the menu |
| `IPS_FILE` | `./ip.txt` | host list |
| `LOGROOT` | `.` | log root (each run gets a `<timestamp>[_test][_config][_temp]` subdir) |
| `GTMUX_SIDEBAR_W` | `20%` | sidebar width (`%` or fixed cols). With `%`, it widens to fit the longest host label (up to 40% of the screen); if a label still doesn't fit, the idle column gives up its room, then the label is cut from the front (`…1.101`). Change it live with `<` / `>` (±2 cells, all hosts) and `=` (back to this setting); the width is kept on the session across attach/resize |
| `GTMUX_LANG` | `zh` | UI language: `zh`, `en`, or `auto` (detect from `$LANG`) |
| `GTMUX_LOG` | `off` | auto-start per-host logging at `open` (`off`/`on`); `-l <path>` also starts it |
| `GTMUX_LOG_FORMAT` | `raw` | saved log format: `raw` (original), `plain` (ANSI stripped), or `both` (writes `<host>.log` + `<host>.raw.log`) |
| `GTMUX_IDLE_WARN` | `600` | sidebar idle column turns yellow after this many seconds |

Set at `open` and stored on the session (survives detach/attach). Switch it
**live** from the menu (`Prefix Space` → *Language*) — the menu relabels and the
sidebar repaints within ~2s. To make a non-default permanent, `export
GTMUX_LANG=en` in your shell rc.

## Tools

### `tools/memcheck.sh` — did memtester pass on every host?

Point it at a log run (folder, `.tar.gz`, or single `.log` files):

```
$ tools/memcheck.sh 20261207_102915_ALT_Config1_Memory_test_25N.tar.gz
HOST             RESULT            LOOPS            OK  FAIL  FIRST FAILURE
192.168.1.1      PASS          1410/1410   25380/25380     0
192.168.1.2      FAIL          1410/1410   25379/25380     2  loop 233 Compare XOR
192.168.1.3      FAIL          1410/1410   25379/25380     0  loop 500 Bit Flip: no ok
192.168.1.4      INCOMPLETE     812/1410   14616/14616     0  stopped in loop 812 (no "Done.")
…
10 hosts: 8 PASS, 2 not PASS
```

| Result | Meaning |
|--------|---------|
| `PASS` | `Done.` after the last loop, every test item printed `ok`, no `FAILURE` |
| `FAIL` | a `FAILURE` line, **or** a test item without `ok` (shows the first: loop + test) |
| `INCOMPLETE` | memtester started but never printed `Done.` (killed, Ctrl-C, reboot…) |
| `NO-TEST` | no memtester run in that log |

`OK` = items that printed `ok` / items run (memtester prints `ok` only for an
item that **passed**), so a failure is caught even if its `FAILURE` text never
reached the log, and every loop must run as many items as loop 1. A run cut
off mid-item isn't counted as a failure for that last item — it's `INCOMPLETE`.

Checked against memtester 4.7.1's source and a fault-injected build run in a
terminal: a failed item prints no `ok` and no newline, so its name is glued to
the next item (`  Compare XOR : Compare SUB : ok`), and its `FAILURE` lines
(stderr) can appear *before* the item name. memcheck counts every `: ` on an
item line as one item, so these are still counted and named correctly.

Exit code `0` only if every host is `PASS` (`1` otherwise, `2` = bad
arguments), so it can gate a script. If the run folder has a gtmux `run.txt`,
its test / config / temp are printed on top. Needs only bash and perl (stock
on macOS and Linux); ~2 s for a 10-host, 900 MB run.

## How it works

- Each host = a tmux **window**, split `[ sidebar | host shell ]`. The host
  label lives in a pane option programs can't touch, so a remote shell
  rewriting the terminal title can't corrupt broadcasts or log filenames.
- `gtmux kill` (or menu `x`) restores the key bindings it installed and removes
  its temp host-list dir — other sessions on the same tmux server are untouched.
- The sidebar is a tiny `gtmux _sidebar` process per window; it highlights its
  own position (so duplicate IPs stay distinguishable), scrolls to keep the
  current host visible with many hosts, and lists live monitors. The status bar
  carries the run state: the log path while logging, and a `●MODE` badge.
- Each host row shows an **idle column**: a green `●` while the host produced
  output in the last 10 s, then `45s / 3m / 1h05 / 2d` since its last output
  (yellow once past `GTMUX_IDLE_WARN`). Great for spotting a DUT that went
  quiet mid-test. It reads `#{window_activity}` (one call per refresh) and the
  sidebar repaints in place — no clear-screen, so no flicker. The current
  window's own row shows no idle (you're looking at it, and our own repaints
  would skew it); hidden on very narrow sidebars.
- Broadcast / ssh-all / logging iterate the host panes via `send-keys` /
  `pipe-pane` across all windows — no `synchronize-panes` needed.
- Monitors are non-destructive: separate windows whose tiles mirror host panes
  live via `capture-pane` (tmux memory, no files); the real host panes are
  never moved.
- The session is built at the viewing client's width (inside tmux that's
  `#{client_width}`, not `tput` — which would report a split pane's width), so
  windows never resize when shown and the sidebar keeps a stable width.

## License

MIT — see [LICENSE](LICENSE).
