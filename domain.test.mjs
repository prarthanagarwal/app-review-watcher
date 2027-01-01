// Run: node --test
import test from "node:test";
import assert from "node:assert/strict";
import { checkDomain } from "./domain.mjs";

test("waits out the Dropzone before saying a name is open, retries unsent alerts, ignores fake 404s", async (t) => {
  t.mock.timers.enable({ apis: ["Date"], now: Date.parse("2026-12-31T05:40:00Z") });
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
  assert.match((await tick(held("pending delete")))[0].message, /Wed, 13 Jan 2027/);
  assert.equal((await tick([404, "<html>edge error</html>"])).length, 0);
  pushOk = false;
  await tick([404, '{"errorCode":404}']);
  pushOk = true;
  const [deleted] = await tick();
  assert.match(deleted.title, /was deleted/);
  assert.match(deleted.message, /Wed, 13 Jan 2027/);
  t.mock.timers.setTime(Date.parse("2027-01-13T05:30:00Z"));
  assert.equal((await tick()).length, 0);
  t.mock.timers.setTime(Date.parse("2027-01-13T05:50:00Z"));
  const [open] = await tick();
  assert.match(open.title, /should be open now/);
  assert.equal(open.priority, 5);
  assert.equal((await tick()).length, 0);
  t.mock.timers.setTime(Date.parse("2027-01-14T05:50:00Z"));
  assert.equal((await tick()).length, 1);
  assert.match((await tick(held("add period")))[0].message, /has been registered/);
  for (let i = 1; i <= 5; i++) assert.equal((await tick([500, "{}"])).length, 0);
  assert.match((await tick())[0].title, /Can't check/);

  // The Mac passes the cloud's result in instead of asking the registry.
  const mirror = async (changed) => { saved = await checkDomain("x.games", saved, async () => true, async () => ({ status: "available", changed })); };
  await mirror("2027-01-02T00:00:00Z");
  assert.equal(saved.changed, "2027-01-02T00:00:00Z");
  await mirror("2027-01-05T00:00:00Z"); // the first deletion date seen wins
  assert.equal(saved.changed, "2027-01-02T00:00:00Z");
});
