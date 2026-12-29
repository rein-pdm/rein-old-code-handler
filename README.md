# rein-old-code-handler

A [rein](https://github.com/tupe12334/rein) program for one rule: a Critical review point in old code (code that the pull request did not add or change) never blocks the merge of that pull request. The owner is never asked, and there is no new review round.

Each point gets its own pull request through the `code` program, an issue when a pull request is not possible, or a record comment when no issue is possible. Its thread gets the link and is resolved. `main.rein` holds the steps.

## Install

```sh
rein install -g github:tupe12334/rein-old-code-handler#v0.1.0
```

It runs the `code` program (rein-code), so install that too.

## Use

```ts
import { main as old_code_handler } from "old-code-handler";
```

Inputs: `pr` (the pull request link), `points` (one line per point: link and point) and `answer` (the PR comment for a review body point). The end text is `result: <result>`, then `links:` and one line per point. The result is `linked`, `reply_unposted`, `read_failed` or `thread_open`.

## Check

```sh
sh scripts/test.sh
```

`.githooks/pre-push` runs the same check.
