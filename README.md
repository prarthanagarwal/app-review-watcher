# Pounce

Tells you the moment something that goes fast is up for grabs. It sends an alert to your phone and
puts a paw in your Mac's menu bar. It watches two things, each with its own switch:

- **App Review appointments** on [Meet with Apple](https://developer.apple.com/events/view/upcoming-events/),
  when Apple posts a new one or a full one opens up. They fill within hours and aren't announced.
- **A `.games` domain name** (optional), when its registry status changes or it can be registered.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/panel-dark.png">
  <img src="docs/panel-light.png" width="336" alt="The Pounce panel: App Review with one open appointment, a watched domain, a switch for each, and recent alerts">
</picture>

It doesn't book or buy anything. The alert links straight to the page and you take it from there.

## How it works

| Part | Where it runs | What it does |
|---|---|---|
| `watch.mjs` on a schedule | GitHub Actions, every 10 minutes | Opens Apple's public schedule in headless Chrome, looks the domain up in its registry, and sends a phone alert when something changes. Runs whether or not your Mac is on. |
| `watch.mjs` on your Mac | Every 5 minutes while the Mac is awake | Copies the cloud's latest results for the menu bar app and shows a banner for new alerts. If the cloud hasn't checked in 25 minutes, the Mac checks for itself. |
| Menu bar app | Your Mac | Shows every listed appointment, the domain's status and recent alerts, with a switch for each watcher. |

An appointment counts as **open** when its page shows a Request or Register button and no
"Registration full" notice. Open results are confirmed with a second page load before an alert goes out.

The menu bar icon stays a quiet paw while nothing is available. It turns green and says **Open** or
**Available** when there's something to grab, red for unread alerts, and becomes an orange warning if
checks have stopped getting through.

A switch turns its watcher off everywhere. The app saves the choice in your repository's `WATCH_OFF`
variable through the GitHub CLI, so the cloud stops sending phone alerts too.

## Set up your own copy

You need a Mac with [Node.js](https://nodejs.org), Google Chrome, Xcode (or its command line tools)
and the [GitHub CLI](https://cli.github.com).

1. Fork this repository and clone your fork.
2. Install the Mac side. This builds the menu bar app, schedules the watcher and starts both at login:
   ```sh
   ./scripts/install-mac.sh
   ```
   It prints a random [ntfy](https://ntfy.sh) topic name at the end.
3. Install the ntfy app on your phone and subscribe to that topic.
4. Give the cloud watcher the same topic, and your time zone for the times shown in alerts:
   ```sh
   gh secret set NTFY_TOPIC --body "the-topic-from-step-2"
   gh variable set WATCH_TIMEZONE --body "Asia/Kolkata"
   ```
5. Enable Actions on your fork and run the **Pounce** workflow once from the Actions tab.

Use **Send Test Alert to Phone** in the menu bar app's ⋯ menu to confirm phone alerts arrive.

### Recommended: a reliable clock (Cloudflare, free)

GitHub's scheduler often skips runs on small repositories; in testing it ran once in 7½ hours instead
of every 10 minutes. The `cloudflare/` folder holds a tiny Worker that starts the workflow every 10
minutes instead (those runs start within seconds) and pushes an ntfy alert if no check has succeeded
for 45 minutes.

1. Create a [fine-grained GitHub token](https://github.com/settings/personal-access-tokens/new) for
   this repository only, with the **Actions: Read and write** permission.
2. Set `REPO` in `cloudflare/wrangler.toml` to your fork, then deploy:
   ```sh
   cd cloudflare
   npx wrangler login
   npx wrangler deploy
   pbpaste | npx wrangler secret put GITHUB_TOKEN   # with the token copied to the clipboard
   ```
3. Give it your ntfy topic the same way: `echo -n "your-topic" | npx wrangler secret put NTFY_TOPIC`

### Optional: watch a domain

Add `"domain": "example.games"` to `~/Library/Application Support/AppReviewWatcher/config.json`, and give
the cloud the same name as a secret, so it stays out of your public logs:

```sh
gh secret set WATCH_DOMAIN --body "example.games"
```

### Optional: get told if the watcher itself stops

Create a free check at [healthchecks.io](https://healthchecks.io) with a 30-minute period and save its
ping URL as a secret. The watcher pings it after every successful check, so you hear about it if the
checks stop for any reason:

```sh
gh secret set HEALTHCHECK_URL --body "https://hc-ping.com/your-check-id"
```

## Good to know

- GitHub's own scheduler is best-effort and may skip most runs; use the Cloudflare clock above. The Mac is a further fallback while it's awake.
- ntfy topics are readable by anyone who knows the name. The installer generates a long random one; keep it out of the repository.
- Results are stored as a single commit on the `state` branch, so the main branch history stays clean.
- To watch a different kind of activity, set the `WATCH_MATCH` environment variable to a pattern such as `group lab`.
- `./scripts/uninstall-mac.sh` removes the Mac side.

## Files

- `watch.mjs`: the watcher (used both in the cloud and on the Mac)
- `.github/workflows/watch.yml`: the cloud check (GitHub's cron is kept as a backup)
- `cloudflare/`: the Worker that starts it every 10 minutes and watches for stale results
- `MenuBarApp/`: the SwiftUI menu bar app
- `scripts/`: Mac install and uninstall
