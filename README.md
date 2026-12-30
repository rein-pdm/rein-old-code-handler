# rein-old-code-handler

A [rein](https://github.com/tupe12334/rein) program for one rule: a Critical review point in old code (code that the pull request did not add or change) never blocks the merge of that pull request. The owner is never asked, and there is no new review round.

Each point gets a pull request through the `code` program, an issue when a pull request is not possible, or a record comment when no issue is possible. Points with the same cause share one pull request or issue. Its thread gets the link and is resolved. `main.rein` holds the steps.

## Record and pick-up

When a point gets no pull request and no issue, `main.rein` puts it on the one record comment of its pull request. The record starts with the marker `<!-- rein:old-code-critical-record -->`, then one line per point: `- <id> <state> | <repo> <file>:<line> | <point> | <why no pull request>`. The states are `pending`, `pending failed <n>`, `in progress <run code>` and `done -> <link>`. The record comment is the only state. There is no other storage and no lost-record search. An unresolved thread and the `reply_unposted` result are the trace of a record that could not be posted.

Do not edit the record comment. A manual edit that removes the marker drops the record from pick-up.

Pick-up runs when a cap frees. It is the `pickup.rein` program, not the `rein.json` entry (that stays `main.rein`). It reads merged pull requests only, one point at a time, and never waits for a slot:

```sh
rein start pickup.rein --input repo=owner/repo
```

Then answer each step with `rein answer` until it is done. `scripts/record.sh` does the reads and the one-line edits. A rare duplicate item is possible; the title search `[old-code <PR>/<id>]` bounds it.

## Install

```sh
rein install -g github:rein-pdm/rein-old-code-handler
```

It runs the `code` program (rein-code), so install that too.

## Use

```ts
import { main as old_code_handler } from "old-code-handler";
```

## Check

```sh
sh scripts/test.sh
```

`.githooks/pre-push` runs the same check. Turn it on once in a clone:

```sh
git config core.hooksPath .githooks
```

## License

[PolyForm Shield 1.0.0](LICENSE).
