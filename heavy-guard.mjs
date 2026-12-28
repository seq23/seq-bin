// THE HEAVY-COMMAND RULE (22 Dec 2026), the second half of the PreToolUse guard. Her Mac has 8 GB, and many
// agents run tests and installs on it at once. A heavy local command must go through ~/bin/heavy (one at a
// time, two while there is memory room, stopped over 3 GB), and the refusal hands back the exact command to run.
//
// command-guard.mjs imports this file only AFTER its dangerous-command rules passed, inside a try, so a fault
// here can never switch those off. This rule only ever refuses what it can plainly read: in any doubt, and
// whenever ~/bin/heavy is missing or broken, the command goes through.
import { readFileSync, statSync } from "node:fs";
import { execFileSync } from "node:child_process";
import { basename, dirname, join, resolve, isAbsolute } from "node:path";
import { fileURLToPath } from "node:url";
import { homedir } from "node:os";

/**
 * Split a command line into simple commands, keeping each word's position. Quotes, escapes, $( ), comments,
 * redirections and here-documents are understood well enough that text which is only DATA is never read as
 * a command.
 */
export function parse(line, base = 0, out = []) {
  let words = [], cur = "", at = -1, quote = null, redirect = false;
  const heredocs = [];
  const word = () => {
    if (at !== -1) {
      if (redirect) redirect = false;
      else words.push({ v: cur, at: base + at });
    }
    cur = ""; at = -1;
  };
  const end = () => { word(); redirect = false; if (words.length) out.push(words); words = []; };
  const closing = (from) => {           // the ")" that closes a "$(" opened just before `from`
    let depth = 1, q = null;
    for (let j = from; j < line.length; j++) {
      const c = line[j];
      if (c === "\\" && q !== "'") j++;
      else if (q) { if (c === q) q = null; }
      else if (c === "'" || c === '"') q = c;
      else if (c === "(") depth++;
      else if (c === ")" && --depth === 0) return j;
    }
    return line.length;
  };
  for (let i = 0; i < line.length; i++) {
    const c = line[i];
    if (quote) {
      if (c === quote) quote = null;
      else if (c === "\\" && quote === '"' && i + 1 < line.length) cur += line[++i];
      else if (c === "$" && line[i + 1] === "(" && quote === '"') { const j = closing(i + 2); parse(line.slice(i + 2, j), base + i + 2, out); i = j; }
      else cur += c;
      continue;
    }
    if (c === "\\" && line[i + 1] === "\n") { i++; continue; }
    if (c === "#" && at === -1) { while (i + 1 < line.length && line[i + 1] !== "\n") i++; continue; }
    if (c === "<" && line[i + 1] === "<" && line[i + 2] !== "<") {
      const m = /^<<(-?)[ \t]*(?:'([^']*)'|"([^"]*)"|\\?([^\s;|&<>()]+))/.exec(line.slice(i));
      if (m) { word(); heredocs.push({ tab: m[1] === "-", mark: m[2] ?? m[3] ?? m[4] }); i += m[0].length - 1; continue; }
    }
    if (c === "<" || c === ">" || (c === "&" && line[i + 1] === ">")) {
      if (/^\d+$/.test(cur)) { cur = ""; at = -1; } else word();
      while ("<>&|".includes(line[i + 1] ?? " ")) i++;
      redirect = true;
      continue;
    }
    if (c === " " || c === "\t") { word(); continue; }
    if (c === "\n") {
      end();
      while (heredocs.length) {
        const { tab, mark } = heredocs.shift();
        let j = i + 1;
        for (;;) {
          const stop = line.indexOf("\n", j);
          const text = line.slice(j, stop === -1 ? line.length : stop);
          j = stop === -1 ? line.length : stop + 1;
          if ((tab ? text.replace(/^\t+/, "") : text) === mark || stop === -1) break;
        }
        i = j - 1;
      }
      continue;
    }
    if (";|&()`".includes(c)) { end(); continue; }
    if ((c === "{" || c === "}") && at === -1 && /[\s;]/.test(line[i + 1] ?? " ")) { end(); continue; }
    if (c === "$" && line[i + 1] === "(") { end(); i++; continue; }
    if (at === -1) at = i;
    if (c === "'" || c === '"') { quote = c; continue; }
    if (c === "\\" && i + 1 < line.length) { cur += line[++i]; continue; }
    cur += c;
  }
  end();
  return out;
}

const ASSIGN = /^[A-Za-z_][A-Za-z0-9_]*\+?=/;
const SYNTAX = new Set(["if", "then", "elif", "else", "while", "until", "do", "!", "time", "command", "exec", "builtin", "coproc"]);
// Programs that run another program: [how many of their own leading operands to skip, flags that take a value].
const WRAPPERS = {
  sudo: [0, ["-u", "-g"]], env: [0, ["-u", "-C"]], nohup: [0, []], nice: [0, ["-n"]], caffeinate: [0, ["-t", "-w"]],
  timeout: [1, ["-s", "-k", "--signal", "--kill-after"]], gtimeout: [1, ["-s", "-k", "--signal", "--kill-after"]],
  stdbuf: [0, ["-i", "-o", "-e"]], xargs: [0, ["-n", "-I", "-P", "-L", "-s", "-E"]], "test-quiet": [0, []],
};
const asks = (args) => args.some((x) => ["--version", "--help", "-h"].includes(x));
const watches = (args) => args.some((x) => x === "--watch" || x === "--watchAll" || x === "-w");
const operand = (args, valued = []) => {
  for (let i = 0; i < args.length; i++) {
    if (args[i] === "--") return i + 1;
    if (!args[i].startsWith("-")) return i;
    if (valued.includes(args[i])) i++;
  }
  return args.length;
};
const SERVERS = /^(dev|start|serve|preview|deploy)([:\-_]|$)|(^|[:\-_])watch([:\-_]|$)/;   // they never end, or go through land
const HEAVY_SCRIPTS = /^(t|test|tests|typecheck|type-check|tsc|build|e2e)([:\-_]|$)/;

function packageScript(dir, name) {
  try {
    const p = join(dir, "package.json");
    if (statSync(p).size > 1_000_000) return null;
    const s = JSON.parse(readFileSync(p, "utf8")).scripts?.[name];
    return typeof s === "string" ? s : null;
  } catch { return null; }
}

/** `npm run <name>`: by its name, else by what package.json says it really runs. */
function script(name, rest, dir, depth) {
  if (!name || SERVERS.test(name) || asks(rest) || watches(rest)) return null;
  if (HEAVY_SCRIPTS.test(name)) return `npm run ${name}`;
  const body = dir && depth < 3 ? packageScript(dir, name) : null;
  if (!body) return null;
  for (const words of parse(body)) {
    const hit = judge(words.map((w) => w.v), dir, depth + 1);
    if (hit) return `npm run ${name} (it runs ${hit})`;
  }
  return null;
}

function packageManager(pm, args, dir, depth) {
  const i = operand(args, ["--prefix", "-C", "-w", "--workspace", "--filter", "-F", "--cwd", "--dir"]);
  const sub = args[i], rest = args.slice(i + 1);
  const at = args.findIndex((x) => ["--prefix", "-C", "--cwd", "--dir"].includes(x));
  if (at !== -1 && at < i && dir) dir = resolve(dir, args[at + 1] ?? ".");
  if (asks(args.slice(0, i + 1)) || args.includes("-v")) return null;
  if (sub === undefined) return pm === "yarn" && !args.length ? "yarn install" : null;
  if (["install", "i", "in", "ci", "clean-install", "ic", "add", "install-test", "it", "install-ci-test", "cit"].includes(sub)) return asks(rest) || rest.includes("--dry-run") ? null : `${pm} ${sub}`;
  if (["test", "t", "tst"].includes(sub)) return asks(rest) || watches(rest) ? null : `${pm} test`;
  if (["run", "run-script"].includes(sub)) { const j = operand(rest, ["-w", "--workspace"]); return script(rest[j], rest.slice(j + 1), dir, depth); }
  if (["exec", "x", "dlx"].includes(sub)) return pm === "bun" ? null : runner(rest, dir, depth);
  if (pm === "yarn" || pm === "pnpm") return judge(args.slice(i), dir, depth) ?? script(sub, rest, dir, depth);
  return null;
}

/** npx / npm exec: the program after the runner's own flags, or the string given to -c. */
function runner(args, dir, depth) {
  const c = args.findIndex((x) => x === "-c" || x === "--call");
  if (c !== -1 && args[c + 1]) return parse(args[c + 1]).map((w) => judge(w.map((x) => x.v), dir, depth)).find(Boolean) ?? null;
  const rest = args.slice(operand(args, ["-p", "--package"]));
  if (!rest.length) return null;
  return judge([rest[0].replace(/(.)@[^/]*$/, "$1"), ...rest.slice(1)], dir, depth);
}

function node(args, dir, depth) {
  const valued = ["-r", "--require", "--import", "--loader", "--experimental-loader", "--env-file", "-C", "--conditions", "--test-reporter",
    "--test-reporter-destination", "--test-name-pattern", "--test-concurrency", "--test-timeout"];
  let test = false, i = 0;
  for (; i < args.length && args[i].startsWith("-"); i++) {
    const a = args[i];
    if (["-e", "-p", "-pe", "--eval", "--print", "-c", "--check", "-v", "--version", "-h", "--help", "--watch"].includes(a.split("=")[0])) return null;
    if (a === "--test" || a.startsWith("--test-")) test = true;
    if (valued.includes(a)) i++;
  }
  const file = args[i] ?? "";
  if (test) return "node --test";
  if (/\.(test|spec)\.[cm]?[jt]sx?$/.test(file)) return `a node test file (${basename(file)})`;
  // A tool started through node: node node_modules/vitest/vitest.mjs, node …/typescript/bin/tsc.
  const tool = /node_modules\/(?:\.bin\/|(?:@playwright\/)?)(vitest|jest|typescript\/bin\/tsc|tsc|playwright|expo)\b/.exec(file);
  return tool ? judge([basename(tool[1]), ...args.slice(i + 1)], dir, depth) : null;
}

/** The name of the heavy thing this simple command (program first) runs, or null. */
export function judge(a, dir = null, depth = 0) {
  if (!a.length) return null;
  const cmd = basename(a[0]), args = a.slice(1);
  const sub = args[operand(args)];
  if (["npm", "pnpm", "yarn", "bun"].includes(cmd)) return cmd === "bun" && sub === "test" ? "bun test" : packageManager(cmd, args, dir, depth);
  if (cmd === "npx" || cmd === "bunx") return runner(args, dir, depth);
  if (cmd === "node") return node(args, dir, depth);
  if (cmd === "tsx") return args.includes("--test") || /\.(test|spec)\.[cm]?[jt]sx?$/.test(sub ?? "") ? "a tsx test run" : null;
  if (asks(args)) return null;
  if (cmd === "vitest") return watches(args) || args.includes("-v") || ["watch", "dev", "list", "init"].includes(sub) ? null : "vitest";
  if (cmd === "jest") return watches(args) || args.some((x) => ["--listTests", "--showConfig", "--clearCache"].includes(x)) ? null : "jest";
  if (["tsc", "vue-tsc", "tsgo"].includes(cmd)) return watches(args) || args.some((x) => ["-v", "--init", "--showConfig"].includes(x)) ? null : cmd;
  if (cmd === "playwright") return sub === "test" && !args.includes("--ui") && !args.includes("--list") ? "playwright test" : null;
  if (cmd === "expo") return ["export", "export:embed", "prebuild", "run:ios", "run:android"].includes(sub) ? `expo ${sub}` : null;
  if (cmd === "react-native") return sub === "bundle" ? "a metro bundle" : null;
  if (cmd === "eas") return sub === "build" && args.includes("--local") ? "a local eas build" : null;
  if (["vite", "next", "astro", "metro"].includes(cmd)) return sub === "build" && !watches(args) ? `${cmd} build` : null;
  if (cmd === "webpack") return watches(args) || sub === "serve" ? null : "a webpack build";
  if (cmd === "xcodebuild") return args.some((x) => ["build", "test", "archive", "build-for-testing", "test-without-building"].includes(x)) ? "xcodebuild" : null;
  if (cmd === "gradle" || cmd === "gradlew") return args.some((x) => /(^|:)(assemble|bundle|build|test)/.test(x)) ? "a gradle build" : null;
  return null;
}

/**
 * The heavy parts of a command line that do not already go through heavy, and the same line with
 * "~/bin/heavy " put in front of each. null when there are none.
 */
export function heavyFix(line, { cwd = process.cwd() } = {}) {
  const found = [], places = new Set();
  let dir = cwd;
  const look = (words, place) => {
    let i = 0;
    while (i < words.length && (ASSIGN.test(words[i].v) || SYNTAX.has(words[i].v) || (i && words[i - 1].v === "time" && words[i].v === "-p"))) i++;
    if (i >= words.length) return;
    const insert = place ?? words[i].at;
    let a = words.slice(i).map((w) => w.v);
    for (;;) {
      const name = basename(a[0] ?? "");
      if (name === "heavy") return;                                   // already waits its turn
      const w = Object.hasOwn(WRAPPERS, name) ? WRAPPERS[name] : null;
      if (!w) break;
      let rest = a.slice(1);
      rest = rest.slice(operand(rest, w[1]));
      while (rest.length && ASSIGN.test(rest[0])) rest = rest.slice(1);
      a = rest.slice(w[0]);
    }
    if (!a.length) return;
    const cmd = basename(a[0]);
    if (cmd === "cd" || cmd === "pushd") {
      const t = (a[1] ?? "~").replace(/^~(?=\/|$)/, homedir()).replace(/^\$\{?HOME\}?/, homedir());
      dir = /[$`]/.test(t) || dir === null ? null : isAbsolute(t) ? t : resolve(dir, t);
      return;
    }
    const c = a.findIndex((x) => /^-[a-z]*c[a-z]*$/.test(x));
    if (["bash", "sh", "zsh"].includes(cmd) && c > 0 && a[c + 1]) {   // bash -c '…': wrap the shell itself
      const before = dir;
      for (const inner of parse(a[c + 1])) look(inner, insert);
      dir = before;
      return;
    }
    const hit = judge(a, dir);
    if (hit) { found.push(hit); places.add(insert); }
  };
  for (const words of parse(String(line ?? ""))) look(words);
  if (!found.length) return null;
  let fixed = String(line);
  for (const at of [...places].sort((x, y) => y - x)) fixed = `${fixed.slice(0, at)}~/bin/heavy ${fixed.slice(at)}`;
  return { found, fixed };
}

/** null when ~/bin/heavy can do its job, else why not. */
function broken(heavy) {
  try { execFileSync(heavy, ["--check"], { stdio: ["ignore", "pipe", "pipe"], timeout: 4000 }); return null; }
  catch (e) { return e.code === "ENOENT" ? "it is not there" : String(e.stderr || e.message).trim().split("\n").pop().slice(0, 160); }
}

/** The hook's answer for a Bash command: a refusal with the corrected command, a warning, or null. */
export function heavyGate(line, { cwd, heavy = join(dirname(fileURLToPath(import.meta.url)), "heavy") } = {}) {
  const fix = heavyFix(line, { cwd });
  if (!fix || heavyFix(fix.fixed, { cwd })) return null;             // never refuse our own suggestion
  const what = [...new Set(fix.found)].join(", ");
  const why = broken(heavy);
  if (why) {
    const note = `~/bin/heavy cannot run (${why}), so this heavy command (${what}) is let through with no turn and no memory limit. Run nothing else heavy beside it, and report that heavy is broken.`;
    return { systemMessage: note, hookSpecificOutput: { hookEventName: "PreToolUse", additionalContext: note } };
  }
  return {
    hookSpecificOutput: {
      hookEventName: "PreToolUse",
      permissionDecision: "deny",
      permissionDecisionReason: `Not run yet: ${what} is heavy, and this 8 GB Mac runs one heavy command at a time, two only while there is memory room (~/bin/heavy waits for the turn and stops anything over 3 GB or 45 minutes). Run exactly this instead:\n\n${fix.fixed}\n\nIt may wait for another session first, so give the call a timeout of 600000 ms or run it in the background.`,
    },
  };
}
