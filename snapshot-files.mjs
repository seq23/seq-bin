#!/usr/bin/env node
// The file work of mac-snapshot.sh. The list of names always comes from rsync's own dry run, so rsync stays
// the one judge of what is left out; this only sizes, clones and compares what is on that list.
//   size <srcdir> <list> <stage-device>   -> "files bytes image-bytes copy-bytes"
//   put  <srcdir> <destdir> <list>        -> clones each file (cp -c: a copy only where a clone cannot be made)
//   same <staging> <image>                -> "files bytes image-files differences", exit 1 on any difference
//   reclaim <today's name>  (rclone lsjson on stdin) -> bytes the run may free on Drive
import fs from "node:fs";
import path from "node:path";
import { execFileSync } from "node:child_process";

// Already packed: the image cannot shrink these. Everything else is counted at 60% (text shrinks far more).
const PACKED = /\.(png|jpe?g|heic|webp|gif|mp4|m4[av]|mov|webm|mp3|aac|ogg|flac|zip|gz|tgz|xz|zst|bz2|7z|pdf|docx|pptx|xlsx|pack|dmg|epub|apk|aab|ipa|onnx|enc|woff2?)$/i;
// The image's own housekeeping, not ours.
const VOLUME_OWN = new Set([".fseventsd", ".Spotlight-V100", ".Trashes", ".TemporaryItems"]);

// rsync writes a control byte as \#ooo.
const names = (list) =>
  fs.readFileSync(list, "latin1").split("\n")
    .map((l) => Buffer.from(l.replace(/\\#([0-7]{3})/g, (_, o) => String.fromCharCode(parseInt(o, 8))), "latin1").toString("utf8"))
    .filter((l) => l && l !== "./" && l !== ".");

const lstat = (p) => { try { return fs.lstatSync(p); } catch (e) { if (e.code === "ENOENT") return null; throw e; } };

function size(src, list, stageDev) {
  let n = 0, bytes = 0, image = 0, copy = 0;
  for (const name of names(list)) {
    const st = lstat(path.join(src, name));
    if (!st?.isFile()) continue;
    n++; bytes += st.size;
    image += PACKED.test(name) ? st.size : st.size * 0.6;
    if (String(st.dev) !== stageDev) copy += st.size;
  }
  console.log(`${n} ${bytes} ${Math.ceil(image)} ${copy}`);
}

function put(src, dest, list) {
  const files = new Map(), dirs = [];
  let gone = 0;
  fs.mkdirSync(dest, { recursive: true });
  for (const name of names(list)) {
    const from = path.join(src, name), to = path.join(dest, name), st = lstat(from);
    if (!st) { gone++; continue; }
    if (st.isDirectory()) { fs.mkdirSync(to, { recursive: true }); dirs.push([to, st.mode]); continue; }
    const into = path.dirname(to);
    fs.mkdirSync(into, { recursive: true });
    if (st.isSymbolicLink()) { fs.symlinkSync(fs.readlinkSync(from), to); continue; }
    if (!st.isFile()) continue;  // a socket or a pipe holds nothing to keep
    if (!files.has(into)) files.set(into, []);
    files.get(into).push(from);
  }
  const cp = (froms, into) => execFileSync("/bin/cp", ["-c", "-p", ...froms, into + "/"], { stdio: ["ignore", "ignore", "pipe"] });
  for (const [into, all] of files) {
    for (let i = 0; i < all.length; i += 200) {
      const chunk = all.slice(i, i + 200);
      try { cp(chunk, into); } catch {
        // One at a time: a file that vanished while we worked is noted; any other failure stops the run.
        for (const from of chunk) {
          try { cp([from], into); } catch (e) { if (lstat(from)) throw new Error(String(e.stderr || e.message)); gone++; }
        }
      }
    }
  }
  for (const [d, mode] of dirs.reverse()) fs.chmodSync(d, (mode & 0o777) | 0o700);
  if (gone) console.log(`${gone} files vanished while being copied (moved during the run)`);
}

const CHUNK = 1 << 20;
const a = Buffer.alloc(CHUNK), b = Buffer.alloc(CHUNK);
function sameBytes(one, two) {
  let x, y;
  try {
    x = fs.openSync(one, "r"); y = fs.openSync(two, "r");
    if (fs.fstatSync(x).size !== fs.fstatSync(y).size) return false;
    for (;;) {
      const n = fs.readSync(x, a, 0, CHUNK, null);
      let m = 0;
      while (m < n) { const got = fs.readSync(y, b, m, n - m, null); if (!got) return false; m += got; }
      if (!n) return true;
      if (a.compare(b, 0, n, 0, n) !== 0) return false;
    }
  } catch { return false; }  // a file that cannot be read is a difference, never a match
  finally { if (x !== undefined) fs.closeSync(x); if (y !== undefined) fs.closeSync(y); }
}

function walk(root, rel, each) {
  for (const e of fs.readdirSync(path.join(root, rel), { withFileTypes: true })) {
    if (!rel && VOLUME_OWN.has(e.name)) continue;
    const r = rel ? `${rel}/${e.name}` : e.name;
    if (e.isDirectory()) walk(root, r, each); else each(r, e);
  }
}

function same(staging, image) {
  let n = 0, bytes = 0, other = 0, diff = 0;
  walk(staging, "", (r, e) => {
    const one = path.join(staging, r), two = path.join(image, r);
    if (e.isSymbolicLink()) {
      try { if (fs.readlinkSync(one) !== fs.readlinkSync(two)) diff++; } catch { diff++; }
    } else if (e.isFile()) {
      n++; bytes += fs.statSync(one).size;
      if (!sameBytes(one, two)) diff++;
    }
  });
  walk(image, "", (r, e) => { if (e.isFile()) other++; });
  console.log(`${n} ${bytes} ${other} ${diff}`);
  if (diff || n !== other) process.exit(1);
}

// What the upload step would delete: today's earlier copy, and every older copy but the newest one.
function reclaim(today) {
  let rows = [];
  try { rows = JSON.parse(fs.readFileSync(0, "utf8")); } catch { /* no folder yet: nothing to free */ }
  const olds = rows.filter((r) => /^mac-snapshot-\d{4}-\d\d-\d\d\.dmg$/.test(r.Name) && r.Name !== today)
    .sort((p, q) => p.Name.localeCompare(q.Name)).slice(0, -1);
  const mine = rows.find((r) => r.Name === today);
  console.log(olds.reduce((s, r) => s + r.Size, mine ? mine.Size : 0));
}

const [cmd, ...args] = process.argv.slice(2);
const run = { size, put, same, reclaim }[cmd];
if (!run) { console.error("usage: snapshot-files.mjs size|put|same|reclaim …"); process.exit(64); }
run(...args);
