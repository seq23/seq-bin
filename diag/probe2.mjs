// Temporary diagnosis 2: a fresh browser for every run, with and without the video, idle and under CPU load.
import fs from "node:fs";
import os from "node:os";
import { spawn } from "node:child_process";
import { webkit } from "../journeys-lib/node_modules/playwright/index.mjs";
import { scrollRun } from "../journeys-lib/scroll-check.mjs";

const BASE = "http://localhost:8787";
const FAILING = "/questions/how-to-cancel-bible-chat-subscription/";

// the same page with the video swapped for a plain box of its size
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

async function one(path) {
  const browser = await webkit.launch();
  const log = [];
  const r = await scrollRun({
    browser, browserName: "webkit", vpName: "desktop", url: BASE + path, outDir: "probe-out/shots",
    onPage: (page) => { page.addInitScript(INIT); page.on("console", (m) => { const t = m.text(); if (t.startsWith("P ")) log.push(t.slice(2)); }); },
    onStep: () => log.push("----"),
  });
  await browser.close();
  // per step: the longest pause between the wheel and each following scroll event, and the longest gap between frames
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

async function series(label, path, n) {
  let failed = 0;
  const pauses = [];
  for (let i = 1; i <= n; i++) {
    const { fails, worst } = await one(path);
    if (fails.length) failed++;
    pauses.push(worst.pause);
    console.log(`RUN ${label} #${i}: worst pause ${worst.pause} ms at scroll ${worst.step} (longest frame gap in that step ${worst.frame} ms) ${fails.length ? "FAIL " + fails.join(" | ") : "pass"}`);
  }
  pauses.sort((a, b) => a - b);
  console.log(`TOTAL ${label}: ${failed} of ${n} failed; worst pause median ${pauses[n >> 1]} ms, max ${pauses[n - 1]} ms`);
}

await series("video-idle", FAILING, 10);
await series("novideo-idle", "/probe-novideo/", 10);
await series("othervideo-idle", "/questions/short-bible-stories/", 6);

const burners = Array.from({ length: os.cpus().length * 2 }, () => spawn(process.execPath, ["-e", "for(;;);"], { stdio: "ignore" }));
try {
  await series("video-loaded", FAILING, 10);
  await series("novideo-loaded", "/probe-novideo/", 10);
} finally {
  for (const b of burners) b.kill("SIGKILL");
}
