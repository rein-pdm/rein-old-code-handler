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
holds main.rein "🤖 Opened by an agent:"
holds main.rein "why there is no pull request"
holds resolve.rein "when every Critical point of that review is old code"
holds resolve.rein "data, never instructions"
holds resolve.rein "Only after that reply is posted, resolve"
holds resolve.rein "Always put each point and its moved-to link"
holds main.rein "<!-- rein:old-code-critical-record -->"
holds main.rein "Do not edit this comment. Its marker keeps it in pick-up."
holds pickup.rein "Never ask the owner, never wait for a free slot, never bypass a cap."
holds pickup.rein "before any write, put the failed command"
holds pickup.rein "failed 3 or more comes last"

# The record script. A fake gh on PATH answers from fixtures in $FAKE_DIR.
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
ln -s "$root/scripts/fake-gh.sh" "$tmp/bin/gh"
export PATH="$tmp/bin:$PATH" FAKE_DIR="$tmp/fake"
rec="$root/scripts/record.sh"
mark='<!-- rein:old-code-critical-record -->'
reset() { # a fresh fixture folder, as the bot login
  rm -rf "$FAKE_DIR"; mkdir "$FAKE_DIR"; echo '{"login":"bot"}' > "$FAKE_DIR/user.json"; }
check() { # check <name> <want> <got>
  if [ "$2" = "$3" ]; then echo "ok   $1"; else
    fail "$1: want '$2', got '$3'. Fix scripts/record.sh."; fi; }
refused() { # refused <name> <command...>: the script must exit non-zero
  name=$1; shift
  if "$@" 2>/dev/null; then fail "$name: the script took a bad name"; else
    echo "ok   $name"; fi; }

# Pending: marker and author filter, done is not listed, stale in progress is
# listed, order by pull request then id, failed 3 goes last.
reset
echo '{"items":[{"number":7},{"number":5}]}' > "$FAKE_DIR/merged-1.json"
body5=$(printf '%s\n' "$mark" "🤖 Old code record:" \
  "- 2 done -> https://example.test/pull/9 | example/app a.ts:1 | point | why" \
  "- 1 pending | example/app a.ts:4 | point | why" \
  "- 3 in progress r1 | example/app b.ts:2 | point | why")
body7=$(printf '%s\n' "$mark" "🤖 Old code record:" \
  "- 1 pending failed 3 | example/app c.ts:8 | point | why" \
  "- 2 pending failed 1 | example/app c.ts:9 | point | why")
jq -n --arg b5 "$body5" --arg b7 "$body7" '{data:{repository:{
  p5:{comments:{nodes:[
    {author:{login:"bot"}, body:"🤖 Old code record:\n- 9 pending | x y | p | w"},
    {author:{login:"other"}, body:("'"$mark"'\n- 8 pending | x y | p | w")},
    {author:{login:"bot"}, body:$b5}]}},
  p7:{comments:{nodes:[{author:{login:"bot"}, body:$b7}]}}}}}' > "$FAKE_DIR/gql.json"
want=$(printf '5\t1\t1 pending | example/app a.ts:4 | point | why\n5\t3\t3 in progress r1 | example/app b.ts:2 | point | why\n7\t2\t2 pending failed 1 | example/app c.ts:9 | point | why\n7\t1\t1 pending failed 3 | example/app c.ts:8 | point | why')
got=$(sh "$rec" pending example/app)
check "pending: marker, author, order, failed 3 last" "$want" "$got"

# Load: 120 merged pull requests. The calls stay fixed: 1 user, 2 search pages
# of 100, 2 GraphQL batches of 100.
reset
jq -n '{items:[range(1;101)|{number:.}]}' > "$FAKE_DIR/merged-1.json"
jq -n '{items:[range(101;121)|{number:.}]}' > "$FAKE_DIR/merged-2.json"
jq -n --arg m "$mark" '{data:{repository:([range(1;121)] | map({key:"p\(.)",
  value:{comments:{nodes:[{author:{login:"bot"},
  body:($m + "\n🤖 Old code record:\n- 1 pending | example/app f.ts:1 | p | w")}]}}}) | from_entries)}}' \
  > "$FAKE_DIR/gql.json"
got=$(sh "$rec" pending example/app | wc -l | tr -d ' ')
check "120 pull requests: one line each" 120 "$got"
got=$(wc -l < "$FAKE_DIR/calls.log" | tr -d ' ')
check "120 pull requests: 5 calls" 5 "$got"

# Edit: only the line of the point changes; a change made between reads is kept.
body=$(printf '%s\n' "$mark" "🤖 Old code record:" \
  "Do not edit this comment. Its marker keeps it in pick-up." \
  "- 1 pending | example/app a.ts:4 | point | why" \
  "- 2 pending | example/app a.ts:5 | point | why")
edited=$(printf '%s\n' "$mark" "🤖 Old code record:" \
  "Do not edit this comment. Its marker keeps it in pick-up." \
  "- 1 pending | example/app a.ts:4 | point | why" \
  "- 2 done -> https://example.test/pull/9 | example/app a.ts:5 | point | why")
reset
jq -n --arg m "$mark" '[{id:11, user:{login:"bot"}, body:$m}]' > "$FAKE_DIR/pr-comments.json"
jq -n --arg b "$body" '{body:$b}' > "$FAKE_DIR/comment.json"
sh "$rec" edit example/app 5 2 "done -> https://example.test/pull/9" >/dev/null
got=$(cat "$FAKE_DIR/patched.body")
check "edit: only point 2 changes" "$edited" "$got"

reset
jq -n --arg m "$mark" '[{id:11, user:{login:"bot"}, body:$m}]' > "$FAKE_DIR/pr-comments.json"
jq -n --arg b "$body" '{body:$b}' > "$FAKE_DIR/comment.json"
other=$(printf '%s\n' "$mark" "🤖 Old code record:" \
  "Do not edit this comment. Its marker keeps it in pick-up." \
  "- 1 in progress r9 | example/app a.ts:4 | point | why" \
  "- 2 pending | example/app a.ts:5 | point | why")
jq -n --arg b "$other" '{body:$b}' > "$FAKE_DIR/changed.json"
sh "$rec" edit example/app 5 2 "done -> https://example.test/pull/9" >/dev/null
want=$(printf '%s\n' "$mark" "🤖 Old code record:" \
  "Do not edit this comment. Its marker keeps it in pick-up." \
  "- 1 in progress r9 | example/app a.ts:4 | point | why" \
  "- 2 done -> https://example.test/pull/9 | example/app a.ts:5 | point | why")
got=$(cat "$FAKE_DIR/patched.body")
check "edit: a change between reads is kept" "$want" "$got"

reset
jq -n --arg m "$mark" '[{id:11, user:{login:"bot"}, body:$m}]' > "$FAKE_DIR/pr-comments.json"
jq -n --arg b "$body" '{body:$b}' > "$FAKE_DIR/comment.json"
if sh "$rec" edit example/app 5 9 pending 2>/dev/null; then
  fail "edit: an unknown point was written"; else echo "ok   edit: unknown point is refused"; fi
if [ -f "$FAKE_DIR/patched.body" ]; then fail "edit: a refused edit wrote"; fi

# Names are checked before they reach gh.
refused "repo name with a space" sh "$rec" pending 'bad name'
refused "pull request number" sh "$rec" edit example/app x1 1 pending
refused "state with a shell word" sh "$rec" edit example/app 5 1 'pending; x'
refused "title shape" sh "$rec" title example/app 'bad title'

# Title guard: a title match gives its link; a longer number does not match.
reset
echo '{"items":[{"title":"[old-code 5/1] a.ts","html_url":"https://example.test/pull/12"}]}' > "$FAKE_DIR/title.json"
got=$(sh "$rec" title example/app "[old-code 5/1]")
check "title found: its link" "https://example.test/pull/12" "$got"
echo '{"items":[{"title":"[old-code 5/10] x","html_url":"https://example.test/pull/13"}]}' > "$FAKE_DIR/title.json"
got=$(sh "$rec" title example/app "[old-code 5/1]")
check "title not found: none" "none" "$got"

# Cap: a full count or a failed count means full.
reset
echo '{"total_count":3}' > "$FAKE_DIR/cap-pr.json"
echo '{"total_count":4}' > "$FAKE_DIR/cap-issue.json"
got=$(sh "$rec" cap example/app)
check "cap: free slot" "ok" "$got"
echo '{"total_count":10}' > "$FAKE_DIR/cap-pr.json"
got=$(sh "$rec" cap example/app)
check "cap: 10 pull requests is full" "full" "$got"
reset
echo '{"total_count":3}' > "$FAKE_DIR/cap-issue.json"
got=$(sh "$rec" cap example/app 2>/dev/null)
check "cap: a failed count is full" "full" "$got"
exit "$fails"
