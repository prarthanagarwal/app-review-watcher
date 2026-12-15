// Run: node --test
import test from "node:test";
import assert from "node:assert/strict";
import { checkDomain } from "./domain.mjs";

test("alerts on changes and on the drop, retries unsent alerts, ignores fake 404s", async () => {
  let registry, saved, pushOk = true, sent;
  globalThis.fetch = async () => new Response(registry[1], { status: registry[0] });
  const tick = async (r) => {
    if (r) registry = r;
    sent = [];
    saved = await checkDomain("x.games", saved, async (title, message, opts) => { if (pushOk) sent.push({ title, message, ...opts }); return pushOk; });
    return sent;
  };
  const held = (status) => [200, JSON.stringify({ status: [status], events: [{ eventAction: "last changed", eventDate: "2026-12-26T05:00:00Z" }] })];

  assert.match((await tick(held("redemption period")))[0].message, /Now watching/);
  assert.equal((await tick()).length, 0);
  assert.match((await tick(held("pending delete")))[0].message, /Thu, 31 Dec 2026/);
  assert.equal((await tick([404, "<html>edge error</html>"])).length, 0);
  pushOk = false;
  await tick([404, '{"errorCode":404}']);
  pushOk = true;
  const [drop] = await tick();
  assert.match(drop.title, /AVAILABLE/);
  assert.equal(drop.priority, 5);
  assert.match((await tick(held("add period")))[0].message, /has been registered/);
  for (let i = 1; i <= 5; i++) assert.equal((await tick([500, "{}"])).length, 0);
  assert.match((await tick())[0].title, /Can't check/);

  // The Mac passes the cloud's result in instead of asking the registry.
  saved = await checkDomain("x.games", saved, async () => true, async () => ({ status: "available" }));
  assert.equal(saved.status, "available");
});
