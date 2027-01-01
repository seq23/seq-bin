// Temporary diagnosis 3: make the machine cold before each run (no GStreamer registry, empty disk cache), as it is for
// the first video a CI job paints; run the old walker and the fixed walker on the same page.
import fs from "node:fs";
import os from "node:os";
import { spawn, execSync } from "node:child_process";
import { webkit } from "../journeys-lib/node_modules/playwright/index.mjs";
import { scrollRun as oldRun } from "../journeys-lib/scroll-check.mjs";
import { scrollRun as fixedRun } from "../journeys-lib/scroll-check-fixed.mjs";

const BASE = "http://localhost:8787";
const FAILING = "/questions/how-to-cancel-bible-chat-subscription/";
const sh = (c) => { try { return execSync(c, { shell: "/bin/bash" }).toString().trim(); } catch (e) { return "ERR " + e.message.split("\n")[0]; } };

const src = fs.readFileSync(`pbs/site/public${FAILING}index.html`, "utf8");
const noVideo = src.replace(/<video\b[\s\S]*?<\/video>/g, '<div style="width:320px;height:569px;margin:0 auto;background:#222"></div>');
if (noVideo === src) throw new Error("no video found on the failing page");
fs.mkdirSync("pbs/site/public/probe-novideo", { recursive: true });
fs.writeFileSync("pbs/site/public/probe-novideo/index.html", noVideo);

const INIT = () => {
  const log = (s) => console.log("P " + Math.round(performance.now()) + " " + s);
  addEventListener("wheel", () => log("wheel"), { passive: true, capture: true });
  addEventListener("scroll", () => log("scroll " + Math.round(scrollY)), { passive: true });
  let last = 0;
  const frame = () => { const n = performance.now(); if (last && n - last > 60) log("framegap " + Math.round(n - last)); last = n; requestAnimationFrame(frame); };
  requestAnimationFrame(frame);
};

const cold = () => sh("rm -rf ~/.cache/gstreamer-1.0; sync; echo 3 | sudo tee /proc/sys/vm/drop_caches >/dev/null");

async function one(scrollRun, path) {
  const browser = await webkit.launch();
  const log = [];
  const r = await scrollRun({
    browser, browserName: "webkit", vpName: "desktop", url: BASE + path, outDir: "probe-out/shots",
    onPage: (page) => { page.addInitScript(INIT); page.on("console", (m) => { const t = m.text(); if (t.startsWith("P ")) log.push(t.slice(2)); }); },
    onStep: () => log.push("----"),
  });
  await browser.close();
  let step = 1, last = null, pause = 0, frame = 0;
  const steps = [];
  for (const l of log) {
    if (l === "----") { if (step > 1) steps.push({ step: step - 1, pause, frame }); step++; last = null; pause = 0; frame = 0; continue; }
    const [t, kind, v] = l.split(" ");
    if (kind === "wheel") last = Number(t);
    else if (kind === "scroll" && last !== null) { pause = Math.max(pause, Number(t) - last); last = Number(t); }
    else if (kind === "framegap") frame = Math.max(frame, Number(v));
  }
  const worst = steps.reduce((a, b) => (b.pause > a.pause ? b : a), { step: 0, pause: 0, frame: 0 });
  return { fails: r.findings.filter((f) => f.level === "fail").map((f) => f.message), worst };
}

async function series(label, path, n, prep) {
  for (const [who, run] of [["old", oldRun], ["fixed", fixedRun]]) {
    let failed = 0;
    const pauses = [];
    for (let i = 1; i <= n; i++) {
      prep?.();
      const t0 = Date.now();
      const { fails, worst } = await one(run, path);
      if (fails.length) failed++;
      pauses.push(worst.pause);
      console.log(`RUN ${label} ${who} #${i}: worst pause ${worst.pause} ms at scroll ${worst.step} (frame gap ${worst.frame} ms), run ${Date.now() - t0} ms ${fails.length ? "FAIL " + fails.join(" | ") : "pass"}`);
    }
    pauses.sort((a, b) => a - b);
    console.log(`TOTAL ${label} ${who}: ${failed} of ${n} failed; worst pause median ${pauses[n >> 1]} ms, max ${pauses[n - 1]} ms`);
  }
}

console.log("CACHE before any browser: " + sh("ls ~/.cache 2>/dev/null | tr '\\n' ' '"));
await series("video-first", FAILING, 1);
console.log("CACHE after the first video: " + sh("ls ~/.cache ~/.cache/gstreamer-1.0 2>/dev/null | tr '\\n' ' '"));
await series("video-warm", FAILING, 5);
await series("video-cold", FAILING, 8, cold);
await series("novideo-cold", "/probe-novideo/", 5, cold);

const burners = Array.from({ length: os.cpus().length * 2 }, () => spawn(process.execPath, ["-e", "for(;;);"], { stdio: "ignore" }));
try {
  await series("video-cold-loaded", FAILING, 8, cold);
} finally {
  for (const b of burners) b.kill("SIGKILL");
}
