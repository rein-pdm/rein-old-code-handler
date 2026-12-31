#!/bin/sh
# The one owner of the old-code record: its format, its states, its point ids,
# and the caps. Usage:
#   record.sh add <owner/repo> <pr> <file>   put points on the record of a pull
#       request and print the comment link. One point per line of the file:
#       <owner/repo> <file>:<line> | <point> | <why there is no pull request>
#   record.sh pending <owner/repo>           list open points: pr, id, line.
#       A line it cannot read: unreadable, pull request link, line.
#   record.sh state <owner/repo> <pr> <id> progress|failed|done [link]
#   record.sh title <owner/repo> <title>     link of an open or merged item with
#                                            that title, or none
#   record.sh cap <owner/repo>               ok when a slot is free, else full
# The record is one comment and the only state. Line 1 is the marker, then
# "🤖 Old code record:", then a note to people, then one line per point:
#   - <id> <state> | <owner/repo> <file>:<line> | <point> | <why>
# States: pending, pending failed <n>, in progress, in progress failed <n>,
# done -> <link>. Ids are numbers, unique in one record. When all points are
# done, the record gets a second marker and a header that the search skips.
# A failure exits non-zero with its step, target, command, error and run code.
# Reads: one search call per 100 merged pull requests, one GraphQL call per 100.
set -eu
mark='<!-- rein:old-code-critical-record -->'
# not "record": the search phrase "Old code record" must not match this line
done_mark='<!-- rein:old-code-critical-all-done -->'
head_open='🤖 Old code record:'
head_done='🤖 Finished old code list:'
note='Do not edit this comment. An automated run reads it to handle these points later. A person starts that run with: rein start ~/.config/rein/programs/npm/node_modules/old-code-handler/pickup.rein --input repo='
line_re='^- [A-Za-z0-9_-]+ (pending( failed [0-9]+)?|in progress( failed [0-9]+)?|done -> [^ ]+) \| '
run=${CLAUDE_CODE_SESSION_ID:-$(date -u +%Y%m%dT%H%M%SZ)}
tab=$(printf '\t')
die() { echo "record.sh: $1 (run $run)" >&2; exit 2; }
tmp=$(mktemp -d) || die "step: make a temp folder; next: check TMPDIR, then run again"
trap 'rc=$?; rm -rf "$tmp"; [ "$rc" -eq 0 ] || echo "record.sh: exit $rc (run $run)" >&2' EXIT
redact() { # first line only, secrets hidden, at most 200 characters
  printf '%s\n' "$1" | head -n 1 | sed -E \
    -e 's/(gh[pousr]_|github_pat_)[A-Za-z0-9_]+/[redacted]/g' \
    -e 's#://[^/@[:space:]]+@#://[redacted]@#g' \
    -e 's/([Aa]uthorization|[Cc]ookie):.*/\1: [redacted]/' \
    -e 's/([Bb]earer|[Bb]asic) +[^[:space:]]+/\1 [redacted]/g' \
    -e 's/(([Tt]oken|[Pp]assword|[Ss]ecret|[Kk]ey)[=:] *)[^[:space:]&]+/\1[redacted]/g' |
    cut -c1-200
}
gh_() { # gh_ <step> <target> <gh arguments>: the one way to call gh
  step=$1; target=$2; shift 2
  gh "$@" 2> "$tmp/gh.err" || die "step: $step; target: $target; command: $(redact "gh $*"); error: $(redact "$(cat "$tmp/gh.err")"); next: check 'gh auth status' and the access to $target, then run again"
}
bad() { die "bad $1: '$(redact "$2")'; expected $3; next: fix it and run again"; }
repo_ok() { printf '%s\n' "$1" | grep -Eq '^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$' ||
  bad owner/repo "$1" owner/name; }
num_ok() { printf '%s\n' "$1" | grep -Eq '^[1-9][0-9]*$' ||
  bad number "$1" "a pull request number"; }
id_ok() { printf '%s\n' "$1" | grep -Eq '^[A-Za-z0-9_-]+$' ||
  bad "point id" "$1" "letters, digits, _ or -"; }
title_ok() { printf '%s\n' "$1" | grep -Eq '^\[old-code [1-9][0-9]*/[A-Za-z0-9_-]+\]$' ||
  bad title "$1" "[old-code <pr>/<id>]"; }

login() { # the gh login that writes the records
  gh_ "read the gh login" "gh user" api user > "$tmp/user.json"
  jq -r .login "$tmp/user.json"
}

comments() { # comments <owner/repo> <pr>: every page into $tmp/list.json
  gh_ "read the comments" "$1#$2" api --paginate "repos/$1/issues/$2/comments" > "$tmp/list.json"
}

find_record() { # find_record <owner/repo> <pr>: set cid and body
  me=$(login)
  comments "$1" "$2"
  cid=$(jq -s -r --arg mark "$mark" --arg head "$head_open" --arg login "$me" '
    add | [.[] | select(.user.login == $login and
      ((.body | startswith($mark)) or (.body | startswith($head))))]
    | sort_by(.body | startswith($mark) | not) | .[0].id // empty' "$tmp/list.json")
  : > "$tmp/body"
  [ -n "$cid" ] || return 0
  # read the body again just before the write, so a change made since is kept.
  # shortcut: a run that edits the same comment at the same moment can still
  # overwrite it; the title guard bounds the harm to one duplicate item. Upgrade
  # with a compare-and-set on the comment's updated_at, if that happens.
  gh_ "read the record" "$1#$2" api "repos/$1/issues/comments/$cid" > "$tmp/comment.json"
  jq -r '.body | gsub("\r"; "")' "$tmp/comment.json" > "$tmp/body"
}

write_record() { # write_record <owner/repo> <pr>: write $tmp/new, print its link
  # all points done: the second marker, and a header the search does not match
  if grep -q '^- ' "$tmp/new" &&
    ! grep '^- ' "$tmp/new" | grep -qvE '^- [A-Za-z0-9_-]+ done -> '; then
    awk -v a="$head_open" -v b="$head_done" -v m="$done_mark" '
      $0 == a { print b; print m; next } { print }' "$tmp/new" > "$tmp/fin"
    mv "$tmp/fin" "$tmp/new"
  fi
  if [ -n "$cid" ]; then
    gh_ "write the record" "$1#$2" api -X PATCH "repos/$1/issues/comments/$cid" -F body=@"$tmp/new" > "$tmp/written.json"
  else
    gh_ "post the record" "$1#$2" api "repos/$1/issues/$2/comments" -F body=@"$tmp/new" > "$tmp/written.json"
  fi
  jq -r .html_url "$tmp/written.json"
}

add() {
  [ $# -eq 3 ] || die "usage: record.sh add <owner/repo> <pr> <file>"
  repo=$1; pr=$2; file=$3
  repo_ok "$repo"; num_ok "$pr"
  [ -s "$file" ] || bad "points file" "$file" "a file with one point per line"
  if wrong=$(grep -vE '^[^|]+ \| [^|]+ \| .+$' "$file"); then
    bad "point line" "$wrong" "<owner/repo> <file>:<line> | <point> | <why>"
  fi
  find_record "$repo" "$pr"
  { printf '%s\n' "$mark" "$head_open" "$note$repo"
    # keep every old line; give each "- " line a state and a unique id; then
    # add the new points that are not on the record yet
    LINE_RE=$line_re awk -v a="$head_open" -v b="$head_done" '
      FILENAME == ARGV[1] {
        if ($0 == "" || $0 == a || $0 == b || index($0, "<!-- rein:") == 1 ||
          index($0, "Do not edit this comment.") == 1) next
        old[++n] = $0
        if ($0 ~ ENVIRON["LINE_RE"]) { split($0, w, " "); if (w[2] + 0 > max) max = w[2] + 0 }
        next
      }
      { new[++m] = $0 }
      END {
        for (i = 1; i <= n; i++) {
          l = old[i]
          if (l ~ /^- /) {
            id = ""; rest = "pending | " substr(l, 3)
            if (l ~ ENVIRON["LINE_RE"]) { split(l, w, " "); id = w[2]; rest = substr(l, length(id) + 4) }
            if (id == "" || id in used) id = ++max
            used[id] = 1; l = "- " id " " rest
            have[substr(l, index(l, " | ") + 3)] = 1
          }
          print l
        }
        for (j = 1; j <= m; j++) if (!(new[j] in have)) {
          have[new[j]] = 1; print "- " ++max " pending | " new[j] }
      }' "$tmp/body" "$file"
  } > "$tmp/new"
  write_record "$repo" "$pr"
}

pending() {
  [ $# -eq 1 ] || die "usage: record.sh pending <owner/repo>"
  repo=$1; repo_ok "$repo"
  owner=${repo%%/*}; name=${repo#*/}
  me=$(login)
  # merged pull requests with an unfinished record, oldest first
  gh_ "search the records" "$repo" api --paginate -X GET search/issues \
    -f q="repo:$repo is:pr is:merged \"Old code record\" in:comments" \
    -f sort=created -f order=asc -f per_page=100 > "$tmp/search.json"
  jq -r '.items[].number' "$tmp/search.json" > "$tmp/nums"
  : > "$tmp/out"
  while [ -s "$tmp/nums" ]; do # one GraphQL call per 100 pull requests
    head -n 100 "$tmp/nums" > "$tmp/batch"
    tail -n +101 "$tmp/nums" > "$tmp/rest"; mv "$tmp/rest" "$tmp/nums"
    q="query { repository(owner: \"$owner\", name: \"$name\") {"
    for n in $(cat "$tmp/batch"); do
      q="$q p$n: pullRequest(number: $n) { comments(first: 100) { pageInfo { hasNextPage } nodes { author { login } body } } }"
    done
    gh_ "read the records" "$repo" api graphql -f query="$q } }" > "$tmp/gql.json"
    # a pull request with more than 100 comments: read all its pages
    jq -r '.data.repository | to_entries[]
      | select(.value.comments.pageInfo.hasNextPage) | .key[1:]' "$tmp/gql.json" > "$tmp/long"
    for n in $(cat "$tmp/long"); do
      comments "$repo" "$n"
      jq --arg k "p$n" --slurpfile c "$tmp/list.json" '.data.repository[$k].comments.nodes =
        [$c[][] | {author: {login: .user.login}, body}]' "$tmp/gql.json" > "$tmp/full.json"
      mv "$tmp/full.json" "$tmp/gql.json"
    done
    # rank: 0 open, 1 failed 3 or more, 2 unreadable
    jq -r --arg mark "$mark" --arg done "$done_mark" --arg head "$head_open" \
      --arg re "$line_re" --arg login "$me" --arg url "https://github.com/$repo/pull/" '
      .data.repository | to_entries[] | .key[1:] as $pr | .value.comments.nodes[]
      | select(.author.login == $login) | (.body | gsub("\r"; "")) as $b
      | select(($b | startswith($mark)) or ($b | startswith($head)))
      | ($b | split("\n")) as $all | select($all | any(. == $done) | not)
      | [$all[] | select(startswith("- "))] as $lines
      | if ($lines | length) == 0 then
          [2, ($pr | tonumber), 0, "unreadable", $url + $pr, "no point line"]
        else
          range($lines | length) as $i | $lines[$i] as $l
          | ($l | split(" ")[1]) as $id
          | if ($l | test($re) | not) or ($lines[:$i] | any(startswith("- \($id) "))) then
              [2, ($pr | tonumber), $i, "unreadable", $url + $pr, $l]
            elif ($l | test("^- [^ ]+ done ")) then empty
            else
              ([$l | split(" | ")[0] | capture("failed (?<n>[0-9]+)$").n | tonumber][0] // 0) as $f
              | [(if $f >= 3 then 1 else 0 end), ($pr | tonumber), $id, $pr, $id, $l[2:]]
            end
        end | @tsv' "$tmp/gql.json" >> "$tmp/out"
  done
  # failed 3 or more comes last; then pull request number, then point id
  sort -t "$tab" -k1,1n -k2,2n -k3,3V "$tmp/out" | cut -f4-
}

state() {
  [ $# -ge 4 ] || die "usage: record.sh state <owner/repo> <pr> <id> progress|failed|done [link]"
  repo=$1; pr=$2; id=$3; to=$4; link=${5:-}
  repo_ok "$repo"; num_ok "$pr"; id_ok "$id"
  case $to in
    progress|failed) ;;
    done) printf '%s\n' "$link" | grep -Eq '^https://[^[:space:]|]+$' ||
      bad link "$link" "an https:// link" ;;
    *) bad state "$to" "progress, failed or done <link>" ;;
  esac
  find_record "$repo" "$pr"
  [ -n "$cid" ] || die "no record comment on $repo#$pr; next: run record.sh pending $repo"
  awk -v id="$id" -v to="$to" -v link="$link" '
    !hit && index($0, "- " id " ") == 1 && (p = index($0, " | ")) > 0 {
      was = substr($0, length(id) + 4, p - length(id) - 4)
      f = match(was, /failed [0-9]+$/) ? substr(was, RSTART + 7) + 0 : 0
      if (to == "done") st = "done -> " link
      else if (to == "failed") st = "pending failed " (f + 1)
      else st = "in progress" (f ? " failed " f : "")
      $0 = "- " id " " st substr($0, p); hit = 1 }
    { print }
    END { if (!hit) exit 3 }' "$tmp/body" > "$tmp/new" ||
    die "point $id is not on the record of $repo#$pr; next: run record.sh pending $repo"
  write_record "$repo" "$pr" > /dev/null
  echo "ok $pr $id"
}

title() {
  [ $# -eq 2 ] || die "usage: record.sh title <owner/repo> <title>"
  repo=$1; t=$2
  repo_ok "$repo"; title_ok "$t"
  gh_ "search the title" "$repo" api --paginate -X GET search/issues \
    -f q="repo:$repo in:title \"$t\"" -f per_page=100 > "$tmp/title.json"
  # a closed item that was not merged does not hold the point
  jq -s -r --arg t "$t" '[.[].items[] | select(.title | startswith($t))
    | select(.state == "open" or .pull_request.merged_at != null)][0].html_url // "none"' "$tmp/title.json"
}

count() { # count <search query>: print its total, or fail
  gh_ "count the open items" "$repo" api -X GET search/issues -f q="$1" -f per_page=1 > "$tmp/count.json"
  n=$(jq -r .total_count "$tmp/count.json")
  case $n in ''|*[!0-9]*) die "step: count the open items; target: $repo; error: total_count is '$(redact "$n")'; next: run again" ;; esac
  echo "$n"
}

cap() {
  [ $# -eq 1 ] || die "usage: record.sh cap <owner/repo>"
  repo=$1; repo_ok "$repo"
  prs=$(count "repo:$repo is:pr is:open draft:false")
  iss=$(count "repo:$repo is:issue is:open")
  if [ "$prs" -lt 10 ] && [ "$iss" -lt 50 ]; then echo ok; else echo full; fi
}

cmd=${1:-}
if [ $# -gt 0 ]; then shift; fi
case $cmd in
  add|pending|state|title|cap) "$cmd" "$@" ;;
  *) die "usage: record.sh add|pending|state|title|cap ..." ;;
esac
