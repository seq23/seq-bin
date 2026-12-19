# journeys

Walks a site's customer journeys in a real browser (Playwright, phone size by default) and crawls for dead ends. Written after the
card-designs miss (19 Dec 2026): 100 designs shipped that were not links, and no test did what a customer does.

    journeys [--file journeys.json] [--base <site>=<url>]... [--only <id>]... [--must-only]
             [--dead-ends [--strict]] [--out DIR] [--step-timeout 15] [--journey-timeout 120] [--cap 200]

Install once: `npm ci --prefix ~/bin/journeys-lib && npx --prefix ~/bin/journeys-lib playwright install chromium`
(without it `journeys` prints `NAMED STOP [JOURNEYS_TOOL_NOT_INSTALLED]` and the command to run).

## journeys.json

    { "sites": { "shop": "https://example.com" },       // name -> the live url; --base shop=<preview> overrides it
      "buy_paths": ["/card-designs", "/start"],         // pages that lead to buying; the dead-end check looks for a way toward them
      "journeys": [ { "id": "card-design", "site": "shop", "who": "...", "must": true, "viewport": "desktop" /* optional */,
                      "steps": [ ... ] } ] }

| step | does |
|---|---|
| `{"go": "/path"}` | opens the page (a failed or 4xx/5xx answer fails the step) |
| `{"see": "text"}` | the page shows this text (case, accents and spacing forgiven; Spanish pages work) |
| `{"tap": "Design 3"}` or `{"tap": "button=Continue"}` | presses the link, button or text; `role=name` for a role |
| `{"fill": {"Recipient name": "Grandma"}}` | types into the field with that label (then placeholder) |
| `{"select": {"Occasion": "Birthday"}}` | chooses that option |
| `{"stop_before": "Send my card"}` | must be the last step: the button must exist and be enabled; it is NEVER pressed |

## Safety (it can never spend money or send mail)
- A `tap` whose text is pay, send, buy, order, purchase, donate, subscribe (and Spanish pagar, enviar, comprar) is refused before the walk (`JOURNEY_UNSAFE`, exit 2); use `stop_before`. At run time a button whose text, aria-label or title says so is refused too.
- Non-GET requests to payment hosts are aborted; a navigation to a host that is not one of the journey's sites ends the journey there ("left the site ... stopped there"), so a redirect to Stripe is a stop, not a pass for later steps.
- Honest limit: a server-side redirect to another host may load one page before the tool sees it.

## Exit codes and named stops
`0` all pass. `1` `JOURNEY_FAILED <id> step <n>` (with the step, what it saw, a screenshot path in `journeys-out/`), `ZERO_JOURNEYS`, `DEAD_END_FOUND` (with `--strict`), `ZERO_PAGES_CRAWLED`. `2` `JOURNEYS_FILE_MISSING`, `JOURNEYS_FILE_INVALID`, `JOURNEY_UNSAFE`, usage. An unreachable site is a failed journey ("couldn't reach"), never a pass. Every wait has a named timeout.
Report: `journeys-out/report.md` and `report.json`.

## --dead-ends
Crawls "/" of each site, every page a journey visited, and sitemap.xml (cap 200 pages, same host). Warnings; `--strict` fails (a) and (b).
- (a) a grid of 4+ siblings with big images where half are not inside a link or button (the card-designs miss). Opt out one block with `data-journeys-ignore`.
- (b) a page with no link toward a buy path or a journey's next page and no enabled button. Pages that are buy paths, journey targets or a journey's last page are exempt. Lenient: any enabled button counts.
- (c) a details/summary that looks like a filter but has no form control inside. Warning only: this one is a name guess.

## In CI
Reusable workflow `.github/workflows/journeys.yml` (header of that file has the caller). Starter files: `templates/new-site/`.
