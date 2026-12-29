#!/bin/sh
# Check the program, then walk each result with fixed answers. The pre-push
# hook runs this too.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
for tool in rein jq; do
  command -v "$tool" >/dev/null ||
    { echo "The tests need $tool. Install it, then run this again."; exit 1; }
done
rein check "$root"
fails=0
walk() { # walk <name> <want> <split result> [resolve answer]
  if [ -n "${4:-}" ]; then
    out=$(rein step "$root/main.rein" --input pr=P --input points=T \
      --input answer=A --answer "main.split={\"result\":\"$3\",\"links\":\"L\"}" \
      --answer "resolve.moved=$4" --json) || true
  else
    out=$(rein step "$root/main.rein" --input pr=P --input points=T \
      --input answer=A --answer "main.split={\"result\":\"$3\",\"links\":\"L\"}" \
      --json) || true
  fi
  got=$(printf '%s' "$out" | jq -r 'if .kind == "done"
    then .instruction | sub("^.*result: "; ""; "s") | gsub("links:"; "") | gsub("\\s+"; " ") else .key end')
  if [ "$got" = "$2" ]; then echo "ok   $1"; else
    echo "FAIL $1: want '$2', got '$got'"; fails=1; fi
}
walk "linked points go to the threads" resolve.moved linked
walk "linked" "linked L" linked linked
walk "an open thread" "thread_open L" linked thread_open
walk "an unposted reply" "reply_unposted L" linked reply_unposted
walk "an unread thread" "read_failed L" linked read_failed
walk "an unposted record stops" "reply_unposted -" reply_unposted
walk "a failed read stops" "read_failed -" read_failed

# The agent text holds the rules that no walk can reach.
holds() { # holds <file> <text>
  if tr -s ' \n' '  ' <"$root/$1" | grep -qF "$2"; then echo "ok   $1: $2"; else
    echo "FAIL $1 lost: $2"; fails=1; fi
}
holds main.rein "Never ask the owner and never wait"
holds main.rein "Under 10, run the code program"
holds main.rein "When no issue can be opened either"
holds resolve.rein "when every Critical point of that review is in old code"
exit "$fails"
