// Should I plant? share your report (10 Dec 2026), end to end on the React (Lovable) site:
// PL_TODAY=2026-12-10 PL_SITE=http://127.0.0.1:5175 node test/self-share.e2e.mjs
import { db, device, emails, errs, SITE, b, text, wait, click, submit, linkIn, shot, answer } from "./harness-teams.mjs";
let failed = 0;
const ok = (c, m) => { console.log(c ? "ok -" : "FAIL -", m); if (!c) failed++; };
const q = async (s, p) => (await db.query(s, p)).rows;

// 1. He starts Should I plant? and finishes his own assessment
const him = await device("owner", 390);
await him.goto(SITE + "/should-i-plant"); await him.waitForSelector('[data-act="sip-start"]', { timeout: 20000 });
await click(him, '[data-act="sip-start"]'); await him.waitForSelector("#sip-name", { timeout: 20000 });
await him.fill("#sip-name", "Ryan Holland"); await click(him, ".sip-married .seg button"); await him.fill("#sip-wife", "Brooke");
await submit(him, ".sip-form"); await him.waitForURL(/\/t\//, { timeout: 20000 });
await answer(him, 900);  // the helper doesn't know this finish screen, so check the screen itself
ok(/Your report is ready/.test(await text(him)), "he finishes his own assessment");
const cid = (await q(`select id from public.cases where settings->>'purpose' = 'self'`))[0].id;
const tok = Object.fromEntries((await q(`select role, token from public.participants where case_id = $1`, [cid])).map((r) => [r.role, r.token]));

// His wife finishes and shares with him; three references finish (through the same database functions the site calls)
await q(`select public.pl_finish($1, $2)`, [tok.spouse, { privateNote: "WIFE-PRIVATE-NOTE", likert: { a: 3 } }]);
await q(`select public.pl_self_share($1, true)`, [tok.spouse]);
for (const [n, i] of [["Al Ames", 5], ["Bo Burke", 4], ["Cy Cole", 3]]) {
  const id = (await q(`select public.pl_add_my_ref($1, $2, $3, 'Friend', '') as id`, [tok.planter, n, n.split(" ")[0].toLowerCase() + "@x.com"]))[0].id;
  await q(`select public.pl_finish((select token from public.participants where id = $1), $2)`, [id, { items: { rf_call: i, rf_vision: i }, follow: i, ready: 0, strength: "REF-SECRET-WORDS" }]);
}

// 2. His page has the share card; he adds his pastor
await him.goto(SITE + "/should-i-plant"); await him.waitForSelector('[data-act="board-add"]', { timeout: 20000 });
let t = await text(him);
ok(/Share with your pastor or a coach/.test(t) && /never your wife's report or any one person's answers/.test(t), "his page offers to share his report, and says what they will and won't see");
await shot(him, "share-card-light"); await him.emulateMedia({ colorScheme: "dark" }); await wait(300); await shot(him, "share-card-dark"); await him.emulateMedia({ colorScheme: "light" });
await him.fill('.board-form input[aria-label="Their name"]', "James Hoxworth"); await him.fill('.board-form input[type="email"]', "James@Bridge.org");
await submit(him, ".board-form"); await wait(1200);
const mail = emails.find((e) => e.kind === "self_share");
ok(mail && mail.to === "james@bridge.org" && /Ryan shared his Plumbline report with you/.test(mail.subject), "his pastor gets the email");
ok(/James Hoxworth/.test(await text(him)) && /Take back/.test(await text(him)), "and he sees who has his report");

// 3. His pastor opens the link with no account
const link = linkIn(mail);
ok(/\/b\/[a-f0-9]{20,}$/.test(link), "the email carries a private /b/ link");
const pastor = await device(null, 390);
await pastor.goto(link); await pastor.waitForSelector(".notice.chalk", { timeout: 20000 }); await wait(800);
t = await text(pastor);
ok(/Ryan Holland shared this report with you/.test(t) && /"you" means Ryan/.test(t), "his pastor sees whose report it is and that it's read-only");
ok(/What Ryan's references see in him/.test(t) && /The average of 3 references/.test(t) && /Would join his launch team/.test(t), "with the average of his references");
ok(!/REF-SECRET-WORDS|WIFE-PRIVATE-NOTE|PRIVATE-NOTE-XYZ/.test(t) && !/Brooke's report|Read Brooke/.test(t), "never a reference's words, a private note or his wife's report");
ok(!(await pastor.$('[data-act="board-add"]')) && !(await pastor.$('[data-act="solo-add-ref"]')), "and nothing he can change");
await shot(pastor, "viewer-light"); await pastor.emulateMedia({ colorScheme: "dark" }); await wait(300); await shot(pastor, "viewer-dark");

// 4. He takes it back and the link stops working
him.once("dialog", (d) => d.accept());
await him.click('[data-act="board-remove"]'); await wait(1200);
await pastor.goto(link); await wait(2500);
ok(/That link isn't working/.test(await text(pastor)), "he takes it back and the link stops working");

ok(!errs.length, "no page errors" + (errs.length ? ": " + errs.slice(0, 3).join(" | ") : ""));
await b.close();
if (failed) { console.error(`${failed} share check(s) failed`); process.exit(1); }
console.log("\nAll Should I plant? share checks passed");
process.exit(0);
