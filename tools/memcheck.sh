#!/usr/bin/env bash
# memcheck — did memtester finish, and did anything fail? One line per host.
#
#   tools/memcheck.sh <run-folder | run.tar.gz | host.log ...>
#
#   HOST          RESULT       LOOPS            OK  FAIL  FIRST FAILURE
#   192.168.1.1   PASS     1410/1410   25380/25380     0
#   192.168.1.5   INCOMPLETE 812/1410  14616/14617     0  stopped in loop 812 (no "Done.")
#   192.168.1.7   FAIL     1410/1410   25379/25380     3  loop 233 Compare XOR
#
# OK = test items that printed "ok" / test items run. memtester prints "ok"
# only for an item that PASSED, so a missing "ok" is a failure even if the
# FAILURE text itself didn't make it into the log. Every loop must also run as
# many items as loop 1 (catches an item silently missing from a loop).
#
# PASS       "Done." after the last loop, every item "ok", no FAILURE
# FAIL       a FAILURE line, or an item without "ok" (wins over INCOMPLETE)
# INCOMPLETE memtester started but didn't finish (killed, Ctrl-C, reboot, …)
# NO-TEST    no memtester run found in that log
#
# Exit code: 0 = every host PASS, 1 = anything else, 2 = usage error.
# If the folder has a gtmux run.txt, its test/config/temp is shown on top.
set -u # no -e/pipefail: grep finding nothing (a non-memtester log) is normal

usage() {
  sed -n '2,22p' "$0" | sed 's/^# \{0,1\}//'
  exit 2
}
[[ $# -ge 1 ]] || usage
case "$1" in -h | --help) usage ;; esac

TMPD=""
cleanup() { if [[ -n "$TMPD" ]]; then rm -rf "$TMPD"; fi; }
trap cleanup EXIT

# Collect the .log files to check. A .tar.gz is unpacked into a temp dir.
files=()
add_dir() {
  local f
  for f in "$1"/*.log "$1"/*/*.log; do
    [[ -e "$f" ]] || continue
    [[ "$f" == *.raw.log ]] && continue # gtmux 'both' format: same data twice
    files+=("$f")
  done
}
for a in "$@"; do
  if [[ -d "$a" ]]; then
    add_dir "$a"
    [[ -f "$a/run.txt" ]] && RUNTXT="$a/run.txt"
  elif [[ "$a" == *.tar.gz || "$a" == *.tgz ]]; then
    TMPD="$(mktemp -d)"
    tar -xzf "$a" -C "$TMPD" || {
      echo "memcheck: cannot unpack: $a" >&2
      exit 2
    }
    add_dir "$TMPD"
    RUNTXT="$(ls "$TMPD"/run.txt "$TMPD"/*/run.txt 2>/dev/null | head -1 || true)"
  elif [[ -f "$a" ]]; then
    files+=("$a")
  else
    echo "memcheck: not found: $a" >&2
    exit 2
  fi
done
[[ ${#files[@]} -gt 0 ]] || {
  echo "memcheck: no .log files found" >&2
  exit 2
}

# natural order: 192.168.1.2 before 192.168.1.10 (sort -V; plain sort if absent)
sorted="$(printf '%s\n' "${files[@]}" | sort -V 2>/dev/null)" || sorted="$(printf '%s\n' "${files[@]}" | sort)"
files=()
while IFS= read -r f; do files+=("$f"); done <<<"$sorted"

if [[ -n "${RUNTXT:-}" && -f "$RUNTXT" ]]; then
  grep -E '^(test|config|temp|note|start|stop):' "$RUNTXT" || true
  echo
fi

printf '%-16s %-11s %11s %13s %5s  %s\n' HOST RESULT LOOPS OK FAIL "FIRST FAILURE"
bad=0 pass=0
for f in "${files[@]}"; do
  host="$(basename "$f" .log)"
  # perl, not grep/awk: memtester's lines are huge (its backspace progress
  # spinner) and BSD grep/awk crawl on them; anchored regexes stay fast.
  # Only the LAST memtester run in a log counts.
  line="$(perl -ne '
    # How memtester writes (memtester.c / tests.c 4.7.1, seen in a real pty run):
    #  - "  <item padded to 20>: " on stdout, then "ok\n" ONLY if the item passed.
    #  - A failed item prints no "ok" and no newline, so its name gets glued to
    #    the next one:  "  Compare XOR         :   Compare SUB         : ok"
    #  - "FAILURE: ..." goes to stderr (unbuffered), so it can show up BEFORE
    #    the failed item name, or in the middle of its progress text.
    # So: every ": " on an item line is one item; all but the last failed; the
    # last passed only if the line ends in "ok".
    sub endloop {   # every finished loop must run as many items as loop 1
      return unless $loop;
      $per = $inloop if !defined $per;
      $odd ||= "loop $loop: $inloop items (expect $per)" if $inloop != $per;
    }
    if (/^memtester version/) {
      $s = 1; $loop = $want = $done = $nf = $nt = $nok = $inloop = 0;
      $first = $odd = ""; $per = undef; $lastok = 1; next
    }
    next unless $s;
    if (/^Loop (\d+)(?:\/(\d+))?:/) {             # "Loop 3:" (no /N) = endless
      endloop(); $loop = $1; $want = $2 || 0; $inloop = 0; next
    }
    my $i = index($_, "FAILURE");
    if ($i >= 0) { $nf += () = /FAILURE/g }
    if ($loop && /^  [A-Za-z0-9]/) {
      my $t = $i >= 0 ? substr($_, 0, $i) : $_;   # item text before any FAILURE
      my @p = split /:/, $t, -1;
      my $n = @p - 1;                              # items on this line
      for my $k (0 .. $n - 1) {
        my ($name) = grep { length } reverse split /\x08|\s{2,}/, substr($p[$k], -25);
        $name =~ s/^\s+|\s+$//g;
        $nt++; $inloop++;
        my $ok = ($k == $n - 1 && $i < 0 && substr($_, -12) =~ /ok\s*$/) ? 1 : 0;
        $lastok = $ok;
        if ($ok) { $nok++ } else { $miss = $name; $first ||= "loop $loop $name" }
      }
    }
    if (/^Done\./) { endloop(); $done = 1 }
    END {
      if (!$s) { print "NO-TEST|-|-|0|no memtester run in this log"; exit }
      # a run cut off mid-item leaves its last item without "ok": not a failure
      my $cut = (!$done && !$lastok) ? 1 : 0;
      my $missing = $nt - $nok - $cut;
      $first = "" if $missing <= 0 && !$nf;
      my ($res, $note) = ("PASS", "");
      ($res, $note) = ("INCOMPLETE", $loop ? "stopped in loop $loop (no \"Done.\")"
                                           : "never started a loop") unless $done;
      ($res, $note) = ("FAIL", $odd) if $odd;
      ($res, $note) = ("FAIL", $first || "FAILURE in loop $loop") if $missing > 0 || $nf;
      print "$res|$loop/" . ($want || "inf") . "|$nok/$nt|$nf|$note";
    }' "$f")"
  IFS='|' read -r res loops oks nfail note <<<"$line"
  printf '%-16s %-11s %11s %13s %5s  %s\n' "$host" "$res" "$loops" "$oks" "$nfail" "$note"
  if [[ "$res" == PASS ]]; then pass=$((pass + 1)); else bad=$((bad + 1)); fi
done

echo
echo "${#files[@]} hosts: $pass PASS, $bad not PASS"
[[ $bad -eq 0 ]]
