// duty-pause.mjs against a stand-in Boss OS (a local HTTP server): exit 0 only when the read-back agrees; an
// outage, a refused sign-in, an unknown duty or a read-back that disagrees is never "done". Run: node tests/test-duty-pause.mjs
import http from "node:http";
import { dutyPause } from "../duty-pause.mjs";

let state, posts, mode;
const reset = (m = {}) => { state = { duty_kdp_publish: false }; posts = []; mode = m; };
const server = http.createServer((req, res) => {
  let body = ""; req.on("data", (d) => (body += d)).on("end", () => {
    const send = (code, obj, headers = {}) => { res.writeHead(code, { "content-type": "application/json", ...headers }); res.end(JSON.stringify(obj)); };
    if (req.url === "/api/boss/auth/unlock") {
      if (mode.signin === "refused" || JSON.parse(body || "{}").passcode !== "pc") return send(401, { ok: false });
      return send(200, { ok: true }, { "set-cookie": "boss=s1; Path=/; HttpOnly" });
    }
    if (req.headers.cookie !== "boss=s1") return send(401, { ok: false });
    if (req.url === "/api/boss/duties/all") {
      if (mode.list === "down") return send(500, {});
      return send(200, { ok: true, data: { duties: Object.entries(state).map(([id, paused]) => ({ id, name: `name of ${id}`, paused })) } });
    }
    const m = req.url.match(/^\/api\/boss\/duties\/([^/]+)\/pause$/);
    if (m && req.method === "POST") {
      posts.push([decodeURIComponent(m[1]), JSON.parse(body).paused]);
      if (mode.post === "refused") return send(409, { ok: false, error: { message: "The duty changed while you were editing it" } });
      if (mode.post !== "lies") state[decodeURIComponent(m[1])] = JSON.parse(body).paused;
      return send(200, { ok: true });
    }
    send(404, {});
  });
});
await new Promise((r) => server.listen(0, "127.0.0.1", r));
const origin = `http://127.0.0.1:${server.address().port}`;
const run = (id, action, o = {}) => dutyPause(id, action, { origin, passcode: "pc", ...o });

let pass = 0, fail = 0;
const check = (what, ok) => { if (ok) pass++; else { fail++; console.log(`FAIL: ${what}`); } };

reset(); let r = await run("duty_kdp_publish", "pause");
check(`pause: exit 0, read back paused (${r.line})`, r.code === 0 && /paused \(read back from Boss OS\)/.test(r.line) && state.duty_kdp_publish === true);
check("…one POST {paused:true}", posts.length === 1 && posts[0][1] === true);
r = await run("duty_kdp_publish", "pause");
check("already paused: exit 0, no second POST", r.code === 0 && posts.length === 1 && /already was/.test(r.line));
r = await run("duty_kdp_publish", "resume");
check("resume: exit 0, read back running", r.code === 0 && state.duty_kdp_publish === false && posts.at(-1)[1] === false);
reset(); r = await run("duty_nope", "pause");
check(`an unknown duty: exit 2 DUTY_UNKNOWN, no POST (${r.line})`, r.code === 2 && /DUTY_UNKNOWN/.test(r.line) && posts.length === 0);
reset(); r = await run("duty_kdp_publish", "pause", { passcode: "" });
check("no passcode: exit 3, nothing sent", r.code === 3 && posts.length === 0);
reset({ signin: "refused" }); r = await run("duty_kdp_publish", "pause");
check("a refused sign-in: exit 1 BOSS_SIGNIN_REFUSED", r.code === 1 && /BOSS_SIGNIN_REFUSED/.test(r.line) && !state.duty_kdp_publish);
reset({ list: "down" }); r = await run("duty_kdp_publish", "pause");
check("the duty list down: exit 1 DUTY_LIST_UNREAD, no POST", r.code === 1 && /DUTY_LIST_UNREAD/.test(r.line) && posts.length === 0);
reset({ post: "refused" }); r = await run("duty_kdp_publish", "pause");
check(`Boss OS refuses the pause: exit 1 with its reason (${r.line})`, r.code === 1 && /DUTY_PAUSE_REFUSED\] Boss OS answered HTTP 409: The duty changed/.test(r.line));
reset({ post: "lies" }); r = await run("duty_kdp_publish", "pause");
check("the POST says ok but the read-back disagrees: exit 1 DUTY_NOT_READ_BACK, never done", r.code === 1 && /DUTY_NOT_READ_BACK/.test(r.line));
reset(); r = await dutyPause("duty_kdp_publish", "pause", { origin: "http://127.0.0.1:1", passcode: "pc" });
check(`Boss OS unreachable: exit 1 BOSS_UNREACHABLE (${r.line})`, r.code === 1 && /BOSS_UNREACHABLE/.test(r.line));
r = await run("duty_x;rm", "pause"); check("a bad id is usage, exit 2", r.code === 2);
r = await run("duty_kdp_publish", "delete"); check("a bad action is usage, exit 2", r.code === 2);

server.close();
console.log(`test-duty-pause: ${pass} passed, ${fail} failed`);
process.exit(fail ? 1 : 0);
