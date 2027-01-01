# journeys

Walks a site's customer journeys in a real browser (Playwright, phone size by default) and crawls for dead ends. Written after the
card-designs miss (19 Dec 2026): 100 designs shipped that were not links, and no test did what a customer does.

    journeys [--file journeys.json] [--base <site>=<url>]... [--only <id>]... [--must-only]
             [--dead-ends [--strict]] [--out DIR] [--step-timeout 15] [--journey-timeout 120] [--cap 200]
             [--viewports phone,tablet,desktop,small] [--shard i/n]

`--viewports` (which screens the scroll check uses) and `--shard` (which nth of the dead-end pages) split one walk between CI jobs
that run side by side. Run every part: a part checks only its own share, and its report line names it.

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
- The walk and the scroll check use one guard (`guard.mjs`). In the scroll check a refused call is a warning that names it ("the walker refused POST host/path during the scroll check"), and an embed from another site still loads, so the page is measured as a visitor sees it.
- Honest limit: a background write to another site that is not a payment host (an analytics beacon) is not refused, in the walk or the scroll check.
- Honest limit: a server-side redirect to another host may load one page before the tool sees it.

## Exit codes and named stops
`0` all pass. `1` `JOURNEY_FAILED <id> step <n>` (with the step, what it saw, a screenshot path in `journeys-out/`), `ZERO_JOURNEYS`, `DEAD_END_FOUND` (with `--strict`), `ZERO_PAGES_CRAWLED`. `2` `JOURNEYS_FILE_MISSING`, `JOURNEYS_FILE_INVALID`, `JOURNEY_UNSAFE`, usage. An unreachable site is a failed journey ("couldn't reach"), never a pass. Every wait has a named timeout.
Report: `journeys-out/report.md` and `report.json`.

## Every walk scrolls and watches (SCROLL_JUMP, WALK_ERROR)
No change to a site's journeys.json is needed: every page a journey reaches is scrolled and watched. Opt out only with a written reason.

**SCROLL_JUMP** (`scroll-check.mjs`): each page is scrolled down in steps of 70% of the screen height with a 250 ms pause, then back up once, in Chromium and WebKit (`--browsers`, default both) at phone 390x844 (touch), tablet 820x1180 (touch) and desktop 1440x900, plus 320x640 for the first screen only. FAIL on:
- layout shift above 0.1 (0.05 to 0.1 only warns; Chromium only: WebKit has no layout-shift entries, so there the report says so and position, height and covering still apply);
- the scroll position more than 24 px off where it was put (when not at the bottom), or the page height moving by more than 24 px;
- a fixed or sticky element covering an input, a primary button or a footer link at every scroll position, or changing height by more than 8 px;
- a footer link covered, cut off, or under 33 px tall on phone or tablet (33 to 44 px warns).
`journeys-out/filmstrip/` holds `<page>-<viewport>-<browser>-<step>.png` and a `.webm` video per run (CI artifact `journeys-filmstrip`). `--no-scroll` turns it off, `--scroll-cap n` limits pages (default 40).

A tall page is walked to its real end, however many steps that takes. A walk that cannot finish fails as `unfinished`, and says which: the page never ends (it keeps growing as it is scrolled), the scroll gets no further (10 scrolls in a row), or the time for that page ran out (`--scroll-timeout` seconds per page, screen size and browser, down and back up together; default 300).

**WALK_ERROR** (`walk-watch.mjs`): on every journey step and every scrolled page, a console error, an uncaught error or unhandled rejection, a failed request, a same-site subresource answer of 400 or more, or a broken image (`complete` with `naturalWidth` 0) fails with the URL, the step and the message. Third-party noise is allowed only by name with a reason, never a blanket:
```json
"allow_errors": [{ "name": "googletagmanager.com", "reason": "analytics tag the browser blocks; no effect on the page" }]
```
A name under 4 characters, a missing reason, a bare scheme or `*`, or the site's own host is refused (`JOURNEYS_FILE_INVALID`). An allowed finding is still printed as `ALLOWED`. Hydration and React warnings are covered only as console errors.

**scroll_skip** (a page that must not be scrolled, e.g. an ad slot that loads on purpose): `"scroll_skip": [{ "page": "/path", "reason": "why, 10+ characters" }]`; the report prints a `SKIP` line.
Named stops: `SCROLL_JUMP`, `WALK_ERROR` (exit 1), `SCROLL_ZERO_PAGES` (nothing was scrolled), `SCROLL_BROWSER_MISSING` (exit 2: install webkit with `npx playwright install --with-deps chromium webkit`).
Self-test: `node --test journeys-lib/test/selftest.test.mjs` (workflow `journeys-selftest.yml`).

## --dead-ends
Crawls "/" of each site, every page a journey visited, and sitemap.xml (cap 200 pages, same host). Warnings; `--strict` fails (a) and (b).
- (a) a grid of 4+ siblings with big images where half are not inside a link or button (the card-designs miss). Opt out one block with `data-journeys-ignore`.
- (b) a page with no link toward a buy path or a journey's next page and no enabled button. Pages that are buy paths, journey targets or a journey's last page are exempt. Lenient: any enabled button counts.
- (c) a details/summary that looks like a filter but has no form control inside. Warning only: this one is a name guess.
- (p) a crawled page wrote to a payment host by itself. The walker refuses it (the same guard as the walk) and names it. Warning only.

## In CI
Reusable workflow `.github/workflows/journeys.yml` (header of that file has the caller). Starter files: `templates/new-site/`.
