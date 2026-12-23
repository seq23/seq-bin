// Match only a public verdict for this exact merged PR. Send references, never live output.
const [key, sha, evidence] = process.argv.slice(2);
const pr = /^seq23\/([\w.-]+)#([1-9]\d*)$/.exec(key ?? "");
if (!pr || !/^[a-f0-9]{7,40}$/i.test(sha ?? "") ||
    !new RegExp(`^https://github\\.com/seq23/[^/]+/pull/${pr[2]}#(?:issuecomment-\\d+|code)$`).test(evidence ?? "") ||
    new URL(evidence).pathname !== `/seq23/${pr[1]}/pull/${pr[2]}`) {
  console.error("NAMED STOP [REPAIR_REFERENCE_INVALID] No matching public verdict for this merge.");
  process.exit(2);
}

const origin = process.env.BOSS_OS_ORIGIN ?? "https://boss.sequoiataylor.com";
const passcode = process.env.BOSS_PASSCODE;
const title = `Live outcome repair for ${key} at ${sha}`;
let cookie;

async function request(path, body) {
  const response = await fetch(new URL(`/api/boss/${path}`, origin), {
    method: body ? "POST" : "GET",
    headers: { "content-type": "application/json", ...(cookie ? { cookie } : {}) },
    body: body ? JSON.stringify(body) : undefined,
    signal: AbortSignal.timeout(30000),
  });
  if (!response.ok) throw new Error(`Boss OS returned HTTP ${response.status} for ${path}`);
  return response;
}

async function main() {
  if (!passcode) throw new Error("The vault did not provide access to repair intake");
  const unlock = await request("auth/unlock", { passcode, jobKey: process.env.BOSS_JOB_KEY });
  cookie = unlock.headers.get("set-cookie")?.split(";", 1)[0];
  if (!cookie) throw new Error("Boss OS did not return a session");
  const { data } = await (await request("tasks")).json();
  if (!Array.isArray(data)) throw new Error("Boss OS did not return its recent tasks");
  if (data.some(task => task.title === title && !["failed", "cancelled"].includes(task.status))) {
    console.log("Live outcome repair already accepted.");
    return;
  }

  const reply = await request("tasks", {
    title, lane: "ops", employee_id: "emp_repo", intake_kind: "repository",
    input: {
      origin: "repair", repair_kind: "red_check", repair_source: "live_outcome",
      prompt: `Repair the live outcome from https://github.com/seq23/${pr[1]} after merge ${sha}. The public verdict is ${evidence}. Recheck the current live state and the proof command first. Fix the underlying defect if confirmed, or correct a bad proof with fresh independent evidence. Reuse any open fix; keep the normal review, data, payment and deployment gates. Report the new live proof or the specific blocker.`,
    },
  });
  const result = (await reply.json()).data;
  if (!result?.created || !result.task?.id) throw new Error("Boss OS did not accept the live repair");
  console.log("Live outcome repair accepted.");
}

try {
  await main();
} catch (error) {
  console.error("NAMED STOP [LIVE_REPAIR_NOT_QUEUED]", error.message);
  process.exitCode = 1;
}
