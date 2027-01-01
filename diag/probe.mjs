// Temporary diagnosis: run the scroll check many times in WebKit and log the scroll position over time.
import fs from "node:fs";
import { webkit } from "../journeys-lib/node_modules/playwright/index.mjs";
import { scrollRun } from "../journeys-lib/scroll-check.mjs";

const BASE = process.env.PROBE_BASE || "http://localhost:8787";
const PLAN = (process.env.PROBE_PLAN || "/questions/how-to-cancel-bible-chat-subscription/:25,/questions/short-bible-stories/:8,/free-bible-chat/:8")
  .split(",").map((s) => { const [p, n] = s.split(":"); return [p, Number(n)]; });

const INIT = () => {
  const log = (s) => console.log("P " + Math.round(performance.now()) + " " + s);
  const y = () => Math.round(scrollY);
  addEventListener("wheel", (e) => log(`wheel dy=${e.deltaY} y=${y()}`), { passive: true, capture: true });
  addEventListener("scroll", () => log(`scroll y=${y()} h=${document.documentElement.scrollHeight}`), { passive: true });
  const media = (kind) => (e) => { const t = e.target; if (t && t.tagName) log(`${kind} ${t.tagName} ${String(t.currentSrc || t.src || t.href || "").split("/").pop()} y=${y()}`); };
  addEventListener("load", media("load"), true);
  addEventListener("error", media("error"), true);
  addEventListener("DOMContentLoaded", () => new ResizeObserver(() => log(`resize body=${document.body.scrollHeight} y=${y()}`)).observe(document.body));
  if (document.fonts) document.fonts.addEventListener("loadingdone", () => log(`fonts y=${y()}`));
};

fs.mkdirSync("probe-out", { recursive: true });
const browser = await webkit.launch();
for (const [path, n] of PLAN) {
  let failed = 0, shown = 0;
  for (let i = 1; i <= n; i++) {
    const log = [];
    const r = await scrollRun({
      browser, browserName: "webkit", vpName: "desktop", url: BASE + path, outDir: `probe-out/shots`,
      onPage: (page) => {
        page.addInitScript(INIT);
        page.on("console", (m) => { const t = m.text(); if (t.startsWith("P ")) log.push(t.slice(2)); });
      },
      onStep: () => log.push("---- walker measured and took its picture ----"),
    });
    const jumps = r.findings.filter((f) => f.level === "fail").map((f) => f.message);
    if (jumps.length) failed++;
    console.log(`RUN ${path} #${i}: ${jumps.length ? "FAIL " + jumps.join(" | ") : "pass"}`);
    const name = path.replace(/\W+/g, "-");
    fs.writeFileSync(`probe-out/${name}${i}-${jumps.length ? "fail" : "pass"}.log`, log.join("\n") + "\n");
    if (jumps.length && shown < 3) {
      shown++;
      // the picture marks split the log into steps: print the failing step and the one before it
      const step = Number((jumps[0].match(/scroll (\d+)/) || [])[1] || 1);
      const marks = log.map((l, k) => (l.startsWith("----") ? k : -1)).filter((k) => k >= 0);
      console.log(log.slice(marks[step - 2] ?? 0, (marks[step] ?? log.length) + 1).join("\n"));
    }
  }
  console.log(`TOTAL ${path}: ${failed} of ${n} runs failed`);
}
await browser.close();
