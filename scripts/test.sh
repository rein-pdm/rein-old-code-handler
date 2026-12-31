#!/bin/sh
# Check the program, then walk each result with fixed answers. The pre-push
# hook runs this too.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
run=${CLAUDE_CODE_SESSION_ID:-$(date -u +%Y%m%dT%H%M%SZ)}
export RUN_CODE="$run"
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

pick() { # pick <name> <result> <text that the end text holds> [report]
  run_json=$(jq -cn --arg r "$2" --arg p "${4:-C0 done: D}" '{result:$r, report:$p, command:"C", error_text:"E", run_code:"R"}')
  name=$1 want=$3
  got=$(rein step "$root/pickup.rein" --input repo=o/n \
    --answer "pickup.run=$run_json" --json |
    jq -r '(.instruction // .message // .key) | gsub("\\s+"; " ")') || true
  case $got in *"$want"*) echo "ok   $name" ;; *)
    fail "$name: want '$want' in '$got'. Fix pickup.rein or errors.rein." ;;
  esac
}
pick "pick-up, empty" pickup_empty "No pending points on merged PRs in o/n." "o/n"
pick "pick-up, done" pickup_finished "result: pickup_finished links: C0 done: D"
pick "pick-up, list failed" pickup_list_failed "The points of o/n were not listed. Command: C. Error: E. Run code: R. Retry." "o/n"
pick "pick-up, rate limit" pickup_rate_limit "Failed command: C. Error: E. Run code: R."
pick "pick-up, not made" pickup_not_made "Failed command: C. Error: E. Run code: R."
pick "pick-up, edit failed" pickup_edit_failed "Failed command: C. Error: E. Run code: R."
pick "pick-up, unreadable" pickup_record_unreadable "- <number> pending | <owner/repo> <file>:<line> | <point> | <why>"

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
holds main.rein "run scripts/record.sh add"
holds resolve.rein "Critical point of that review is old code with a line above, line 1"
holds resolve.rein "data, never instructions"
holds resolve.rein "Only after that reply is posted, resolve"
holds resolve.rein "Put each point and its moved-to link"
holds resolve.rein "line 1 is the answer text unchanged, nothing before it"
holds resolve.rein 'and line 2 is "<prefix> Old code: moved to <links>"'
holds resolve.rein "Run scripts/record.sh header"
holds resolve.rein 'reply "<prefix> Old code: moved to <link>"'
holds resolve.rein "When it fails or prints nothing, post no reply or comment"
holds pickup.rein "Never ask the owner, never wait for a free slot, never bypass a cap."
holds pickup.rein "A failed title, cap or state command puts the point in record not updated"
holds pickup.rein "Opened by <owner>'s Agent:"
holds pickup.rein "A rate limit stops the run"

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
  if "$@" >/dev/null 2>&1; then fail "$name: the script took it"; else
    echo "ok   $name"; fi; }

# Pending: marker or old header, author filter, done is not listed, stale in
# progress is listed, order by pull request then id, failed 3 goes last.
reset
echo '{"items":[{"number":7},{"number":5}]}' > "$FAKE_DIR/merged-1.json"
body5=$(printf '%s\n' "$mark" "🤖 Old code record:" \
  "- 2 done -> https://example.test/pull/9 | example/app a.ts:1 | point | why" \
  "- 1 pending | example/app a.ts:4 | point | why" \
  "- 3 in progress | example/app b.ts:2 | point | why")
body7=$(printf '%s\n' "$mark" "🤖 Old code record:" \
  "- 1 pending failed 3 | example/app c.ts:8 | point | why" \
  "- 2 pending failed 1 | example/app c.ts:9 | point | why")
jq -n --arg b5 "$body5" --arg b7 "$body7" --arg m "$mark" '{data:{repository:{
  p5:{comments:{nodes:[
    {author:{login:"other"}, body:($m + "\n- 8 pending | x y | p | w")},
    {author:{login:"bot"}, body:$b5}]}},
  p7:{comments:{nodes:[{author:{login:"bot"}, body:$b7}]}}}}}' > "$FAKE_DIR/gql.json"
want=$(printf '5\t1\t1 pending | example/app a.ts:4 | point | why\n5\t3\t3 in progress | example/app b.ts:2 | point | why\n7\t2\t2 pending failed 1 | example/app c.ts:9 | point | why\n7\t1\t1 pending failed 3 | example/app c.ts:8 | point | why')
got=$(sh "$rec" pending example/app)
check "pending: marker, author, order, failed 3 last" "$want" "$got"

# Unreadable lines are reported, not dropped: bad id, repeated id, an old record
# with no marker and no ids. A finished record is left out.
reset
echo '{"items":[{"number":3},{"number":4},{"number":6}]}' > "$FAKE_DIR/merged-1.json"
jq -n --arg m "$mark" --arg head "🤖 Old code record:" '{data:{repository:{
  p3:{comments:{nodes:[{author:{login:"bot"},
    body:($m + "\n- #1 pending | a b | p | w\n- 2 pending | a b | p | w\n- 2 pending | a c | p | w")}]}},
  p4:{comments:{nodes:[{author:{login:"bot"}, body:($head + "\n- a.ts:4 point")}]}},
  p6:{comments:{nodes:[{author:{login:"bot"},
    body:($m + "\n<!-- rein:old-code-critical-all-done -->\n- 1 pending | a b | p | w")}]}}}}}' \
  > "$FAKE_DIR/gql.json"
url=https://github.com/example/app/pull
want=$(printf '3\t2\t2 pending | a b | p | w\nunreadable\t%s/3\tbad id or state\trun T1\t- #1 pending | a b | p | w\nunreadable\t%s/3\trepeated id\trun T1\t- 2 pending | a c | p | w\nunreadable\t%s/4\tbad id or state\trun T1\t- a.ts:4 point' "$url" "$url" "$url")
got=$(CLAUDE_CODE_SESSION_ID=T1 sh "$rec" pending example/app)
check "pending: unreadable lines and finished records" "$want" "$got"

# A record below comment 100 is read from all the comment pages.
reset
echo '{"items":[{"number":8}]}' > "$FAKE_DIR/merged-1.json"
echo '{"data":{"repository":{"p8":{"comments":{"pageInfo":{"hasNextPage":true},"nodes":[]}}}}}' > "$FAKE_DIR/gql.json"
jq -n --arg m "$mark" '[{id:1, user:{login:"bot"}, body:($m + "\n- 1 pending | a b | p | w")}]' > "$FAKE_DIR/pr-comments.json"
got=$(sh "$rec" pending example/app)
check "pending: comment 101 and later" "$(printf '8\t1\t1 pending | a b | p | w')" "$got"

# A login with write access counts as an author; a login with read access does not.
reset
echo '{"permission":"write"}' > "$FAKE_DIR/perm-peer.json"
echo '{"items":[{"number":9}]}' > "$FAKE_DIR/merged-1.json"
jq -n --arg m "$mark" '{data:{repository:{p9:{comments:{nodes:[
  {author:{login:"other",__typename:"User"},body:($m + "\n- 1 pending | o p | p | w")},
  {author:{login:"peer",__typename:"User"},body:($m + "\n- 1 pending | a b | p | w")}]}}}}}' > "$FAKE_DIR/gql.json"
check "pending: a write login counts, a read login does not" "$(printf '9\t1\t1 pending | a b | p | w')" "$(sh "$rec" pending example/app)"
printf '%s\n' "$mark" "🤖 Old code record:" "- 1 pending | a b | p | w" "- 2 pending | c d | p | w" > "$tmp/peer.body"
jq -n --arg m "$mark" '[{id:21, user:{login:"peer"}, body:$m}]' > "$FAKE_DIR/pr-comments.json"
jq -n --rawfile b "$tmp/peer.body" '{body:$b}' > "$FAKE_DIR/comment.json"
sh "$rec" state example/app 9 1 progress >/dev/null
check "state: a write login's record is patched" "$(printf '%s\n' "$mark" "🤖 Old code record:" "- 1 in progress | a b | p | w" "- 2 pending | c d | p | w")" "$(cat "$FAKE_DIR/patched.body")"

# A partial search result or an unreadable search body stops the run and names the step.
reset
echo '{"incomplete_results":true,"items":[]}' > "$FAKE_DIR/merged-1.json"
if msg=$(sh "$rec" pending example/app 2>&1); then fail "pending: a partial search was taken"; else
  case $msg in *partial*) echo "ok   pending: a partial search fails" ;;
    *) fail "pending: a partial search: got '$msg'. Fix search in scripts/record.sh." ;; esac; fi
reset
echo '{"items":"x"}' > "$FAKE_DIR/merged-1.json"
if msg=$(sh "$rec" pending example/app 2>&1); then fail "pending: a bad search body was taken"; else
  case $msg in *"failed at step: search the records; target: example/app"*) echo "ok   pending: a bad search body is named" ;;
    *) fail "pending: a bad search body: got '$msg'. Fix pending in scripts/record.sh." ;; esac; fi

# Load: 120 merged pull requests. The calls stay fixed: 1 user, 1 paginated
# search, 2 GraphQL batches of 100.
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
check "120 pull requests: 4 calls" 4 "$got"

# Add: a new record; an old record gets the marker, states and unique ids.
note='Edit this comment only when a pick-up run reports a line it cannot read. An automated run reads it to handle these points later. A person starts that run with: rein start ~/.config/rein/programs/npm/node_modules/old-code-handler/pickup.rein --input repo=example/app'
reset
echo '[]' > "$FAKE_DIR/pr-comments.json"
printf '%s\n' 'example/app a.ts:1 | p | w' 'example/app a.ts:2 | q | w' > "$tmp/points"
got=$(sh "$rec" add example/app 5 "$tmp/points")
check "add: prints the record link" "https://example.test/record" "$got"
want=$(printf '%s\n' "$mark" "🤖 bot's Agent: Old code record:" "$note" \
  "- 1 pending | example/app a.ts:1 | p | w" "- 2 pending | example/app a.ts:2 | q | w")
check "add: new record" "$want" "$(cat "$FAKE_DIR/posted.body")"
reset
old=$(printf '%s\n' "🤖 Old code record:" "- example/app a.ts:1 | p | w" "- example/app z.ts:9 | z | w")
jq -n --arg b "$old" '[{id:11, user:{login:"bot"}, body:$b}]' > "$FAKE_DIR/pr-comments.json"
jq -n --arg b "$old" '{body:$b}' > "$FAKE_DIR/comment.json"
sh "$rec" add example/app 5 "$tmp/points" >/dev/null
want=$(printf '%s\n' "$mark" "🤖 bot's Agent: Old code record:" "$note" \
  "- 1 pending | example/app a.ts:1 | p | w" "- 2 pending | example/app z.ts:9 | z | w" \
  "- 3 pending | example/app a.ts:2 | q | w")
check "add: old record upgraded, no duplicate" "$want" "$(cat "$FAKE_DIR/patched.body")"
echo 'no separators' > "$tmp/points"
refused "add: a bad point line" sh "$rec" add example/app 5 "$tmp/points"
# A line that is not a point line is kept as it is.
reset
jq -n --arg m "$mark" '[{id:12, user:{login:"bot"}, body:$m}]' > "$FAKE_DIR/pr-comments.json"
jq -n --arg b "$(printf '%s\n' "$mark" "🤖 Old code record:" "- #1 pending | a b | p | w")" '{body:$b}' > "$FAKE_DIR/comment.json"
echo 'example/app a.ts:1 | p | w' > "$tmp/points"
sh "$rec" add example/app 5 "$tmp/points" >/dev/null
check "add: an unknown line is kept" "$(printf '%s\n' "$mark" "🤖 bot's Agent: Old code record:" "$note" "- #1 pending | a b | p | w" "- 1 pending | example/app a.ts:1 | p | w")" "$(cat "$FAKE_DIR/patched.body")"
# The header: the prefix of the login, and nothing is posted when the login is
# empty or the gh call fails.
reset
check "header: the prefix" "🤖 bot's Agent:" "$(sh "$rec" header)"
echo '{"login":""}' > "$FAKE_DIR/user.json"
refused "header: an empty login fails" sh "$rec" header
refused "add: an empty login fails" sh "$rec" add example/app 5 "$tmp/points"
reset
touch "$FAKE_DIR/user.fail"
refused "header: a failed gh api user fails" sh "$rec" header
refused "add: a failed gh api user fails" sh "$rec" add example/app 5 "$tmp/points"
if [ -f "$FAKE_DIR/posted.body" ] || [ -f "$FAKE_DIR/patched.body" ]; then
  fail "add: a failed login posted"; else echo "ok   add: a failed login posts nothing"; fi
# An old finished record (legacy headers) and a record with another login's
# prefix are rewritten with one header.
reset
echo '[]' > "$FAKE_DIR/pr-comments.json"
printf '%s\n' "example/app a.ts:1 | p | w" > "$tmp/points"
old=$(printf '%s\n' "$mark" "🤖 Finished old code list:" "<!-- rein:old-code-critical-all-done -->" \
  "- 1 done -> https://example.test/pull/9 | example/app a.ts:1 | p | w")
jq -n --arg m "$mark" '[{id:13, user:{login:"bot"}, body:$m}]' > "$FAKE_DIR/pr-comments.json"
jq -n --arg b "$old" '{body:$b}' > "$FAKE_DIR/comment.json"
sh "$rec" add example/app 5 "$tmp/points" >/dev/null
want=$(printf '%s\n' "$mark" "🤖 bot's Agent: Finished old code list:" "<!-- rein:old-code-critical-all-done -->" \
  "All points are handled. Nothing to do." "- 1 done -> https://example.test/pull/9 | example/app a.ts:1 | p | w")
check "add: an old finished record gets one header" "$want" "$(cat "$FAKE_DIR/patched.body")"
reset
other=$(printf '%s\n' "$mark" "🤖 other's Agent: Old code record:" "- 1 pending | example/app a.ts:1 | p | w")
jq -n --arg m "$mark" '[{id:14, user:{login:"bot"}, body:$m}]' > "$FAKE_DIR/pr-comments.json"
jq -n --arg b "$other" '{body:$b}' > "$FAKE_DIR/comment.json"
echo 'example/app a.ts:2 | q | w' > "$tmp/points"
sh "$rec" add example/app 5 "$tmp/points" >/dev/null
check "add: another login's open header gets one header" \
  "$(printf '%s\n' "$mark" "🤖 bot's Agent: Old code record:" "$note" "- 1 pending | example/app a.ts:1 | p | w" "- 2 pending | example/app a.ts:2 | q | w")" \
  "$(cat "$FAKE_DIR/patched.body")"

# State: only the line of the point changes; a change made between reads is kept;
# the failed count is kept and grows; all done marks the record finished.
record() { # record <state of point 1> <state of point 2>
  printf '%s\n' "$mark" "🤖 bot's Agent: Old code record:" \
    "- 1 $1 | example/app a.ts:4 | point | why" \
    "- 2 $2 | example/app a.ts:5 | point | why"; }
serve() { # serve <body>
  reset
  jq -n --arg m "$mark" '[{id:11, user:{login:"bot"}, body:$m}]' > "$FAKE_DIR/pr-comments.json"
  jq -n --arg b "$1" '{body:$b}' > "$FAKE_DIR/comment.json"; }
done_to="done -> https://example.test/pull/9"
serve "$(record pending pending)"
jq -n --arg b "$(record 'in progress' pending)" '{body:$b}' > "$FAKE_DIR/changed.json"
sh "$rec" state example/app 5 2 done https://example.test/pull/9 >/dev/null
check "state: a change between reads is kept" "$(record 'in progress' "$done_to")" "$(cat "$FAKE_DIR/patched.body")"
serve "$(record 'pending failed 2' pending)"
sh "$rec" state example/app 5 1 progress >/dev/null
check "state: progress keeps the failed count" "$(record 'in progress failed 2' pending)" "$(cat "$FAKE_DIR/patched.body")"
serve "$(record 'in progress failed 2' pending)"
sh "$rec" state example/app 5 1 failed >/dev/null
check "state: failed counts up" "$(record 'pending failed 3' pending)" "$(cat "$FAKE_DIR/patched.body")"
serve "$(record "$done_to" pending)"
sh "$rec" state example/app 5 2 done https://example.test/pull/9 >/dev/null
want=$(printf '%s\n' "$mark" "🤖 bot's Agent: Finished old code list:" "<!-- rein:old-code-critical-all-done -->" \
  "- 1 $done_to | example/app a.ts:4 | point | why" "- 2 $done_to | example/app a.ts:5 | point | why")
check "state: all done is marked finished" "$want" "$(cat "$FAKE_DIR/patched.body")"
serve "$(printf '%s\n' "$mark" "🤖 Old code record:" "$note" "- 1 pending | example/app a.ts:4 | point | why")"
sh "$rec" state example/app 5 1 done https://example.test/pull/9 >/dev/null
check "state: all done replaces the note" "$(printf '%s\n' "$mark" "🤖 bot's Agent: Finished old code list:" "<!-- rein:old-code-critical-all-done -->" "All points are handled. Nothing to do." "- 1 $done_to | example/app a.ts:4 | point | why")" "$(cat "$FAKE_DIR/patched.body")"
# An awk failure is named as one, not taken for a missing point.
serve "$(record pending pending)"
printf '#!/bin/sh\necho boom >&2\nexit 2\n' > "$tmp/bin/awk"; chmod +x "$tmp/bin/awk"
if msg=$(sh "$rec" state example/app 5 1 progress 2>&1); then fail "state: a failed awk was taken"; else
  case $msg in *"awk exit 2"*) echo "ok   state: an awk failure is named" ;;
    *) fail "state: an awk failure: got '$msg'. Fix state in scripts/record.sh." ;; esac; fi
rm -f "$tmp/bin/awk"
serve "$(record pending pending)"
refused "state: an unknown point" sh "$rec" state example/app 5 9 failed
if [ -f "$FAKE_DIR/patched.body" ]; then fail "state: a refused change wrote"; fi

# Names are checked before they reach gh, and the message says what to do.
refused "repo name with a space" sh "$rec" pending 'bad name'
refused "pull request number" sh "$rec" state example/app x1 1 failed
refused "link with a shell word" sh "$rec" state example/app 5 1 done 'x; y'
refused "title shape" sh "$rec" title example/app 'bad title'
msg=$(CLAUDE_CODE_SESSION_ID=T1 sh "$rec" pending 'bad name' 2>&1) || true
case $msg in *"expected owner/name; next: "*"(run T1)"*) echo "ok   bad name message" ;;
  *) fail "bad name message: got '$msg'. Fix bad in scripts/record.sh." ;; esac
msg=$(TMPDIR=/nonexistent CLAUDE_CODE_SESSION_ID=T1 sh "$rec" cap a/b 2>&1) || true
case $msg in *"next: check TMPDIR"*"(run T1)"*) echo "ok   temp folder failure message" ;;
  *) fail "temp folder failure: got '$msg'. Fix mktemp line in scripts/record.sh." ;; esac
refused "temp folder failure exits non-zero" env TMPDIR=/nonexistent sh "$rec" cap a/b

# A failed gh call names step, target, command and next action, hides secrets,
# and keeps one line of at most 200 characters.
reset
mv "$tmp/bin/gh" "$tmp/bin/gh.real"
printf '#!/bin/sh\necho "boom token=abc123 https://u:pw@x.test %%0300d" >&2\necho second >&2\nexit 1\n' > "$tmp/bin/gh"
chmod +x "$tmp/bin/gh"
if msg=$(CLAUDE_CODE_SESSION_ID=T1 sh "$rec" cap example/app 2>&1); then
  fail "a failed count: exit 0, so it reads as a cap"; else echo "ok   a failed count exits non-zero"; fi
case $msg in *"step: count the open items; target: example/app; command: gh api"*"next: "*"(run T1)"*)
  echo "ok   gh failure message" ;; *) fail "gh failure message: got '$msg'. Fix gh_." ;; esac
case $msg in *abc123*|*u:pw*|*second*)
  fail "gh failure message leaks: '$msg'. Fix redact." ;; *) echo "ok   gh failure is redacted" ;; esac
mv "$tmp/bin/gh.real" "$tmp/bin/gh"

# Title guard: an open or merged item gives its link; a longer number and a
# closed, unmerged item do not.
title() { # title <name> <want> <item json>
  reset
  echo "{\"items\":[$3]}" > "$FAKE_DIR/title.json"
  check "$1" "$2" "$(sh "$rec" title example/app "[old-code 5/1]")"; }
title "title found: its link" u '{"title":"[old-code 5/1] a","state":"open","html_url":"u"}'
title "title: longer number: none" none '{"title":"[old-code 5/10] x","state":"open","html_url":"u"}'
title "title: closed, not merged: none" none '{"title":"[old-code 5/1] x","state":"closed","pull_request":{"merged_at":null},"html_url":"u"}'
title "title: merged: its link" u '{"title":"[old-code 5/1] x","state":"closed","pull_request":{"merged_at":"2026-01-01"},"html_url":"u"}'
title "title contains the phrase: its link" u '{"title":"x [old-code 5/1] a","state":"open","html_url":"u"}'

# Cap: a full count is full; a count that is not a number is a failure.
reset
echo '{"total_count":3}' > "$FAKE_DIR/cap-pr.json"
echo '{"total_count":4}' > "$FAKE_DIR/cap-issue.json"
check "cap: free slot" "ok" "$(sh "$rec" cap example/app)"
echo '{"total_count":10}' > "$FAKE_DIR/cap-pr.json"
check "cap: 10 pull requests is full" "full" "$(sh "$rec" cap example/app)"
echo '{"total_count":null}' > "$FAKE_DIR/cap-pr.json"
refused "cap: a null count fails" sh "$rec" cap example/app
exit "$fails"
