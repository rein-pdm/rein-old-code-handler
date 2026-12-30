#!/bin/sh
# Read and edit the old-code record comments, and check the caps. Usage:
#   record.sh pending <owner/repo>                 list open points: pr, id, line
#   record.sh edit <owner/repo> <pr> <id> <state>  change the state of one point
#   record.sh title <owner/repo> <title>           print the link of an item with
#                                                  that title, or none
#   record.sh cap <owner/repo>                     print ok when a slot is free
# Every name is checked before it reaches gh. Reads cost one search call per
# 100 merged pull requests and one GraphQL call per 100 of them.
set -eu
mark='<!-- rein:old-code-critical-record -->'
tab=$(printf '\t')
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
die() { echo "record.sh: $1" >&2; exit 2; }
repo_ok() { printf '%s\n' "$1" | grep -Eq '^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$' ||
  die "bad owner/repo: $1"; }
num_ok() { printf '%s\n' "$1" | grep -Eq '^[1-9][0-9]*$' || die "bad number: $1"; }
id_ok() { printf '%s\n' "$1" | grep -Eq '^[A-Za-z0-9_-]+$' || die "bad point id: $1"; }
state_ok() { printf '%s\n' "$1" | grep -Eq '^(pending|pending failed [1-9][0-9]*|in progress [A-Za-z0-9T:_-]+|done -> https://[^[:space:]|]+)$' ||
  die "bad state: $1"; }
title_ok() { printf '%s\n' "$1" | grep -Eq '^\[old-code [1-9][0-9]*/[A-Za-z0-9_-]+\]$' ||
  die "bad title: $1"; }

login() { # the gh login that writes the records
  gh api user > "$tmp/user.json"
  jq -r .login "$tmp/user.json"
}

pending() {
  [ $# -eq 1 ] || die "usage: record.sh pending <owner/repo>"
  repo=$1; repo_ok "$repo"
  owner=${repo%%/*}; name=${repo#*/}
  me=$(login)
  : > "$tmp/nums"; page=1
  while :; do # merged pull requests, oldest first, all pages
    gh api -X GET search/issues -f q="repo:$repo is:pr is:merged \"Old code record\" in:comments" \
      -f sort=created -f order=asc -f per_page=100 -f page="$page" > "$tmp/page.json"
    jq -r '.items[].number' "$tmp/page.json" >> "$tmp/nums"
    if [ "$(jq '.items | length' "$tmp/page.json")" -lt 100 ]; then break; fi
    page=$((page + 1))
  done
  : > "$tmp/out"
  while [ -s "$tmp/nums" ]; do # one GraphQL call per 100 pull requests
    head -n 100 "$tmp/nums" > "$tmp/batch"
    tail -n +101 "$tmp/nums" > "$tmp/rest"; mv "$tmp/rest" "$tmp/nums"
    # shortcut: reads the first 100 comments of each pull request; a record
    # below comment 100 is missed, upgrade with comment paging.
    q="query { repository(owner: \"$owner\", name: \"$name\") {"
    for n in $(cat "$tmp/batch"); do
      q="$q p$n: pullRequest(number: $n) { comments(first: 100) { nodes { author { login } body } } }"
    done
    gh api graphql -f query="$q } }" > "$tmp/gql.json"
    jq -r --arg mark "$mark" --arg login "$me" '
      .data.repository | to_entries[] | .key[1:] as $pr | .value.comments.nodes[]
      | select(.author.login == $login and (.body | startswith($mark)))
      | .body | split("\n")[] | select(startswith("- ")) | sub("^- "; "") as $raw
      | ($raw | split(" | ")[0]) as $head
      | ($head | split(" ")) as $w
      | ($head | sub("^[^ ]+ "; "")) as $st
      | select($w[0] | test("^[A-Za-z0-9_-]+$"))
      | select($st | startswith("done") | not)
      | (if $st | test("^pending failed [0-9]+$") then ($st | split(" ")[2] | tonumber) else 0 end) as $f
      | [(if $f >= 3 then 1 else 0 end), ($pr | tonumber), $w[0], $raw] | @tsv' \
      "$tmp/gql.json" >> "$tmp/out"
  done
  # failed 3 or more comes last; then pull request number, then point id
  sort -t "$tab" -k1,1n -k2,2n -k3,3V "$tmp/out" | cut -f2-
}

edit() {
  [ $# -eq 4 ] || die "usage: record.sh edit <owner/repo> <pr> <id> <state>"
  repo=$1; pr=$2; id=$3; state=$4
  repo_ok "$repo"; num_ok "$pr"; id_ok "$id"; state_ok "$state"
  me=$(login)
  gh api --paginate "repos/$repo/issues/$pr/comments" > "$tmp/list.json"
  cid=$(jq -s -r --arg mark "$mark" --arg login "$me" '
    add | [.[] | select(.user.login == $login and (.body | startswith($mark)))]
    | .[0].id // empty' "$tmp/list.json")
  [ -n "$cid" ] || die "no record comment on $repo#$pr"
  # read the body again just before the write, so a change made since is kept.
  # shortcut: a run that edits the same comment at the same moment can still
  # overwrite it; the title guard bounds the harm to one duplicate item. Upgrade
  # with a compare-and-set on the comment's updated_at, if that happens.
  gh api "repos/$repo/issues/comments/$cid" > "$tmp/comment.json"
  jq -r .body "$tmp/comment.json" > "$tmp/body"
  awk -v id="$id" -v st="$state" '
    !hit && index($0, "- " id " ") == 1 && index($0, " | ") > 0 {
      $0 = "- " id " " st substr($0, index($0, " | ")); hit = 1 }
    { print }
    END { if (!hit) exit 3 }' "$tmp/body" > "$tmp/new" ||
    die "point $id is not on the record of $repo#$pr"
  gh api -X PATCH "repos/$repo/issues/comments/$cid" -F body=@"$tmp/new" > /dev/null
  echo "ok $pr $id"
}

title() {
  [ $# -eq 2 ] || die "usage: record.sh title <owner/repo> <title>"
  repo=$1; t=$2
  repo_ok "$repo"; title_ok "$t"
  gh api -X GET search/issues -f q="repo:$repo in:title \"$t\"" -f per_page=30 > "$tmp/title.json"
  jq -r --arg t "$t" '[.items[] | select(.title | startswith($t))][0].html_url // "none"' "$tmp/title.json"
}

count() { # count <search query>: print its total, or fail
  gh api -X GET search/issues -f q="$1" -f per_page=1 > "$tmp/count.json" || return 1
  n=$(jq -r .total_count "$tmp/count.json") || return 1
  case $n in ''|*[!0-9]*) return 1 ;; esac
  echo "$n"
}

cap() {
  [ $# -eq 1 ] || die "usage: record.sh cap <owner/repo>"
  repo=$1; repo_ok "$repo"
  # a failed count counts as full
  prs=$(count "repo:$repo is:pr is:open draft:false") || { echo full; return 0; }
  iss=$(count "repo:$repo is:issue is:open") || { echo full; return 0; }
  if [ "$prs" -lt 10 ] && [ "$iss" -lt 50 ]; then echo ok; else echo full; fi
}

cmd=${1:-}
if [ $# -gt 0 ]; then shift; fi
case $cmd in
  pending) pending "$@" ;;
  edit) edit "$@" ;;
  title) title "$@" ;;
  cap) cap "$@" ;;
  *) die "usage: record.sh pending|edit|title|cap ..." ;;
esac
