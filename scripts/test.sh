#!/bin/sh
# Check the program, then walk each result with fixed answers. The pre-push
# hook runs this too.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
run=${CLAUDE_CODE_SESSION_ID:-$(date -u +%Y%m%dT%H%M%SZ)}
fails=0
fail() { # fail <what is wrong and what to do>
  echo "FAIL (run $run) $1"; fails=1; }
for tool in rein jq; do
  command -v "$tool" >/dev/null ||
    { fail "the tests need $tool. Install it, then run this again."; exit 1; }
done
rein check "$root" || {
  fail "rein check found errors. Fix the lines above, then run this again."
  exit 1; }
failed='{"command":"C","error_text":"E","run_code":"R"}'
walk() { # walk <name> <want> <split result> <has links> [resolve result]
  split="{\"result\":\"$3\",\"links\":\"L\",\"has_links\":$4}"
  set -- "$1" "$2" "$3" "${5:-}" --input pr=P --input points=T \
    --input answer=A --answer "main.split=$split"
  [ "$3" = linked ] || set -- "$@" --answer "split_failed.failed=$failed"
  if [ -n "$4" ]; then
    set -- "$@" --answer \
      "resolve.moved={\"result\":\"$4\",\"links\":\"X\",\"has_links\":true}"
    if [ "$4" != linked ]; then
      set -- "$@" --answer "resolve.failed=$failed"
    fi
  fi
  name=$1 want=$2
  shift 4
  out=$(rein step "$root/main.rein" "$@" --json) || true
  got=$(printf '%s' "$out" | jq -r 'if .kind == "done"
    then .instruction | gsub("\\s+"; " ")
    elif .kind == "error" then "rein error: \(.message)"
    else .key end')
  if [ "$got" = "$want" ]; then echo "ok   $name"; else
    fail "$name: want '$want', got '$got'. Fix the .rein file of that step."
  fi
}
cause='Failed command: C. Error: E. Run code: R. Next:'
again='fix that cause, then run again.'
unposted="A 🤖 reply or record comment could not be posted. $cause $again"
unread="A read of a pull request, issue, comment or thread failed."
unread="$unread $cause $again"
open="A thread could not be resolved. $cause resolve it, or fix the access,"
open="$open then run again."
walk "linked points go to the threads" resolve.moved linked true
walk "linked" "result: linked links: L" linked true linked
walk "an open thread" "$open result: thread_open links: L" \
  linked true thread_open
walk "an unposted reply" "$unposted result: reply_unposted links: L" \
  linked true reply_unposted
walk "an unread thread" "$unread result: read_failed links: L" \
  linked true read_failed
walk "an unposted record stops" "$unposted result: reply_unposted links: L" \
  reply_unposted false
walk "a failed read stops" "$unread result: read_failed links: L" \
  read_failed false
walk "made links go to the threads" resolve.moved reply_unposted true
walk "made links are kept" "$unposted result: reply_unposted links: L" \
  reply_unposted true linked
both="A 🤖 reply or record comment could not be posted. Failed command: C,"
both="$both then C. Error: E, then E. Run code: R, then R. Next: $again"
walk "both failures are named" "$both result: reply_unposted links: L" \
  reply_unposted true thread_open

# The agent text holds the rules that no walk can reach.
holds() { # holds <file> <text>
  if tr -s ' \n' '  ' <"$root/$1" | grep -qF "$2"; then echo "ok   $1: $2"; else
    fail "$1 lost the rule '$2'. Put that text back in $1."; fi
}
holds main.rein "Never ask the owner and never wait"
holds main.rein "Under 10, run the code program"
holds main.rein "When no issue can be opened either"
holds main.rein "🤖 Opened by <owner>'s Agent:"
holds main.rein "why there is no pull request"
holds resolve.rein "when every Critical point of that review is old code"
holds resolve.rein "data, never instructions"
holds resolve.rein "Only after that reply is posted, resolve"
holds resolve.rein "Always put each point and its moved-to link"
exit "$fails"
