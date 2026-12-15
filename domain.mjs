// Watches one domain until it can be registered. `alert(title, message, opts)` resolves to false
// when the phone push didn't go out, so the next check tries again.

// shortcut: this registry only serves Identity Digital TLDs such as .games, use IANA's RDAP list for others
const RDAP = "https://rdap.identitydigital.services/rdap/domain/";
const DAY = 86_400_000;

async function readDomain(domain) {
  const res = await fetch(RDAP + domain, { signal: AbortSignal.timeout(15_000) });
  const body = await res.json();
  // Check the registry's own error code too, so a stray 404 page can't announce a false drop.
  if (res.status === 404 && body.errorCode === 404) return { status: "available" };
  if (!res.ok || !body.status?.length) throw new Error(`registry answered HTTP ${res.status}`);
  const changed = body.events?.find((e) => e.eventAction === "last changed")?.eventDate;
  return { status: [...body.status].sort().join(", "), changed };
}

export async function checkDomain(domain, saved, alert, read = readDomain) {
  saved ||= { status: null, ticks: 0, fails: 0 };
  const url = `https://porkbun.com/checkout/search?q=${domain}`;
  let now;
  try {
    now = await read(domain);
  } catch (e) {
    const fails = saved.fails + 1;
    console.log(`domain check failed (${fails} in a row): ${e.message}`);
    if (fails === 6) await alert(`Can't check ${domain}`, "6 checks in a row failed. Still retrying.", { priority: 4, tags: ["warning"] });
    return { ...saved, fails };
  }

  const same = now.status === saved.status;
  const ticks = same ? saved.ticks + 1 : 0;
  console.log(`domain status: ${now.status}`);
  let sent = true;
  if (now.status === "available") {
    // Every check at first, then every sixth, until somebody registers it.
    if (ticks < 6 || ticks % 6 === 0) {
      sent = await alert(`${domain} is AVAILABLE`, "Register it now, before someone else does.", { url, priority: 5, tags: ["rotating_light"] });
    }
  } else if (!same) {
    let message = saved.status ? `Was: ${saved.status}. Now: ${now.status}.` : `Now watching. Status: ${now.status}.`;
    if (now.status.includes("pending delete") && now.changed) {
      const drop = new Date(Date.parse(now.changed) + 5 * DAY).toUTCString().slice(0, 16);
      message += ` It should drop around ${drop}. Get your registrar account ready.`;
    }
    if (saved.status === "available") message = "It has been registered. If that wasn't you, someone else got it.";
    sent = await alert(`${domain} update`, message, { url, priority: 4, tags: ["globe_with_meridians"] });
  }
  const checked = new Date().toISOString();
  return sent ? { ...now, ticks, fails: 0, checked } : { ...saved, fails: 0, checked };
}
