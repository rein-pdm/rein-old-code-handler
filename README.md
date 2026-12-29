# rein-old-code-handler

A [rein](https://github.com/tupe12334/rein) program for one rule: a Critical review point in old code (code that the pull request did not add or change) never blocks the merge of that pull request. The owner is never asked, and there is no new review round.

Each point gets a pull request through the `code` program, an issue when a pull request is not possible, or a record comment when no issue is possible. Points with the same cause share one pull request or issue. Its thread gets the link and is resolved. `main.rein` holds the steps.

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
