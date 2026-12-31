#!/bin/sh
# A fake gh for scripts/test.sh. It answers from the fixtures in $FAKE_DIR and
# logs one line per call to $FAKE_DIR/calls.log.
d=$FAKE_DIR
echo "$*" >> "$d/calls.log"
case "$*" in
  "api user -q .login")
    [ ! -f "$d/user.fail" ] || { echo "fake gh: no login" >&2; exit 1; }
    jq -r .login "$d/user.json" ;;
  *"api graphql"*)
    ks=$(printf '%s' "$*" | grep -o 'p[0-9][0-9]*: pullRequest' | cut -d: -f1 | tr '\n' ' ')
    jq -c --arg ks " $ks" '.data.repository |= with_entries(select(.key as $k | $ks | contains(" " + $k + " ")))' "$d/gql.json" ;;
  *"is:merged"*) cat "$d"/merged-*.json ;;
  *"is:pr is:open draft:false"*) cat "$d/cap-pr.json" ;;
  *"is:issue is:open"*) cat "$d/cap-issue.json" ;;
  *"in:title"*) cat "$d/title.json" ;;
  *"-X PATCH"*)
    for a in "$@"; do
      case $a in body=@*) cp "${a#body=@}" "$d/patched.body" ;; esac
    done
    echo '{"html_url":"https://example.test/record"}' ;;
  *"-F body=@"*)
    for a in "$@"; do
      case $a in body=@*) cp "${a#body=@}" "$d/posted.body" ;; esac
    done
    echo '{"html_url":"https://example.test/record"}' ;;
  *"issues/comments/"*) cat "$d/comment.json" ;;
  *"/collaborators/"*) a=${2#*collaborators/}; a=${a%/permission}
    cat "$d/perm-$a.json" 2>/dev/null || echo '{"permission":"read"}' ;;
  *"/comments"*)
    cat "$d/pr-comments.json"
    # a change made by someone else between two reads of the body
    if [ -f "$d/changed.json" ]; then mv "$d/changed.json" "$d/comment.json"; fi ;;
  *) echo "fake gh (run ${RUN_CODE:-unset}): no fixture for: $*" >&2; exit 1 ;;
esac
