// Watches one domain until it can be registered. `alert(title, message, opts)` resolves to false
// when the phone push didn't go out, so the next check tries again.

// shortcut: this registry only serves Identity Digital TLDs such as .games, use IANA's RDAP list for others
const RDAP = "https://rdap.identitydigital.services/rdap/domain/";
const DAY = 86_400_000;
// After deleting a name the registry sells it through its "Dropzone" for 14 days, at a falling price. Ordinary
// registrars call it unavailable until day 14. Lookups can't see the Dropzone, so this counts days instead.
const DROPZONE_DAYS = 13;
const opens = (from, days) => new Date(Date.parse(from) + days * DAY).toUTCString().slice(0, 16);

async function readDomain(domain) {
  const res = await fetch(RDAP + domain, { signal: AbortSignal.timeout(15_000) });
  const body = await res.json();
  // Check the registry's own error code too, so a stray 404 page can't announce a false drop.
  // "available" only means the registry deleted it; see DROPZONE_DAYS.
  if (res.status === 404 && body.errorCode === 404) return { status: "available" };
  if (!res.ok || !body.status?.length) throw new Error(`registry answered HTTP ${res.status}`);
  const changed = body.events?.find((e) => e.eventAction === "last changed")?.eventDate;
  return { status: [...body.status].sort().join(", "), changed };
}

export async function checkDomain(domain, saved, alert, read = readDomain) {
  saved ||= { status: null, fails: 0 };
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
  console.log(`domain status: ${now.status}`);
  let sent = true;
  if (now.status === "available") {
    now.changed = (same && saved.changed) || now.changed || new Date().toISOString();
    now.day = Math.floor((Date.now() - Date.parse(now.changed)) / DAY);
    if (now.day >= DROPZONE_DAYS) {
      // Once a day until somebody registers it.
      if (now.day !== saved.day) sent = await alert(`${domain} should be open now`, "The registry's 14-day hold is ending. Try to register it today.", { url, priority: 5, tags: ["rotating_light"] });
    } else if (!same) {
      sent = await alert(`${domain} was deleted`, `You can't register it normally yet. The registry holds it for about 14 days, so try around ${opens(now.changed, DROPZONE_DAYS)}. Someone can pay more to take it sooner.`, { url, priority: 4, tags: ["hourglass"] });
    }
  } else if (!same) {
    let message = saved.status ? `Was: ${saved.status}. Now: ${now.status}.` : `Now watching. Status: ${now.status}.`;
    if (now.status.includes("pending delete") && now.changed) {
      message += ` You should be able to register it around ${opens(now.changed, 5 + DROPZONE_DAYS)}.`;
    }
    if (saved.status === "available") message = "It has been registered. If that wasn't you, someone else got it.";
    sent = await alert(`${domain} update`, message, { url, priority: 4, tags: ["globe_with_meridians"] });
  }
  const checked = new Date().toISOString();
  return sent ? { ...now, fails: 0, checked } : { ...saved, fails: 0, checked };
}
