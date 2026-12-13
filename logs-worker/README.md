# Setup log box (Cloudflare Worker + KV, free plan)

When a setup fails, the student is asked: "Send this setup report to your teacher?" On yes, the setup
report and log are sent here and the student sees a 6-letter code to tell the teacher. Every way a setup can
stop asks this: a failed check, a stop in step 1 (old Windows, full disk, no internet, no winget), an
unexpected error, and a stop in the one-line installers themselves (no download, a failed signature or
checksum, a managed computer that forbids scripts). Ctrl+C (the student's own choice) only says how to re-run.
Installer reports carry the version `installer` when no release could be read, and `zip` from
`install-windows.cmd`.

- Address: `https://freeaisetup-logs.giladfel.workers.dev/upload` (POST only, write-only; nothing can be read through it).
- Before sending, the setup replaces the home folder (in every form: backslashes, slashes, doubled backslashes) with `~`,
  and the user name and computer name with `<name>` (4+ letters; 2+ when a letter is outside English, also in its
  `\uXXXX` escaped form). The worker's own `redact` is a second pass, not the first.
  The check step logs only the course's VS Code add-ons; the student's own are a count.
- Each log is deleted automatically after 180 days (a deploy's own check, version `DEPLOY-CHECK`, and its issue record after 3 days). Up to 1.5 MB per log.
- Stored in the EU only: the KV namespace `freeaisetup-logs-eu` was created with the EU jurisdiction (it can only
  be set at creation). The Worker itself runs on Cloudflare's worldwide network; choosing its region needs a paid
  plan. `wrangler kv key list` on an EU namespace shows key names only; `kv key get` and the Cloudflare
  dashboard show each entry's details and expiry.
- Cost: none. Free plan limits (100,000 requests and 1,000 stored logs a day); above that, uploads fail.
- Keys look like `2026-11-09/windows/failed/AB3XYZ` (day / platform / result / code).

Reading logs (teacher's Cloudflare login), from this folder:

```powershell
npx wrangler kv key list --binding LOGS --remote --prefix 2026-11-09/
npx wrangler kv key get "2026-11-09/mac/failed/AB3XYZ" --binding LOGS --remote
npx wrangler kv key delete "2026-11-09/mac/failed/AB3XYZ" --binding LOGS --remote
```

Deploy after a change: `npx wrangler deploy`.

## Result of every setup run (anonymous)

`POST /result` with header `x-freeaisetup: 1` and a small JSON body (at most 16 KB). Every full setup run sends
one at its end, whatever the outcome, and so does a stop in the one-line installers; `MS_NO_COUNT=1` switches it
off. It carries: platform, pack version, a coarse OS ("Windows 11 Home 26100", "Darwin 15.1"), processor type,
outcome (`ok`, `failed`, `stopped`), how far the run got, first install / re-run / update, the optional parts
chosen, minutes taken, and the FAIL and WARN step lines of the setup and of its final check, with the home folder,
user name and computer name removed, and also a login inside an address (`user:password@`), e-mail addresses and
other accounts' folder names (removed by the setup, and again here by `redact` in `src/alerts.js`). No log, no install ID, no country, no address is stored.

Each run is one key, `results/<environment>/<day>/<platform>/<outcome>/<random 8 letters>`, its numbers also in
the key's metadata, deleted after 400 days. This store is in the EU jurisdiction, where a key listing returns names
only, without metadata (measured 2026-12-02), so the digest counts every run from its key name (platform, outcome)
and reads each run's metadata one key at a time, at most 600 reads per digest; any run beyond that or unreadable is
still counted and the digest says how many were not read. `wrangler kv key list` therefore shows names only; use
`wrangler kv key get --binding LOGS --remote <key>` for one run. At most 400
runs are stored per day for each environment and platform; the counter lives in the `AlertGate` Durable Object,
so two runs at once cannot both pass it. Past the cap the answer is `capped` and nothing is written.
The fortnight digest (1st and 15th) shows the runs of the fortnight: successful and failed by platform and OS, the parts chosen,
each part's result (ok, warned, failed, not reached), and the failures as cards with a Claude Code session button.
A step that failed twice in one run counts as one run; "Distinct issues" counts every failed step, also those past
the 10 cards shown. A second digest run on the same day sends nothing, and after more than 5 weeks without a digest
the email says how many earlier days it did not cover. Read them by hand:

```powershell
npx wrangler kv key list --binding LOGS --remote --prefix results/production/2026-11-
```

`POST /count` (one empty `stats/` key per successful install, from setups before 2026-11-24) is still accepted;
the digest shows them as "successful installs counted by older setups".

## Testing without the real log box

The setups and installers read `MS_LOG_URL` (another log box address) and `MS_LOG_ENV` (sent as
`x-freeaisetup-env`; tests send `local`). `tests/fake_logbox.py` is a local stand-in; `tests/exit-paths.ps1`
(Windows) and `tests/run-tests.ps1 -Only exits` (Mac/Linux, Docker) check that every stop offers the report
and that each run sends one result. Test hooks in the setups: `MS_TEST_FAIL_AT=precheck`,
`MS_TEST_CRASH=main|tools` (and `unbound` on Mac).

## Admin alerts (email)

Admin email standard v2 (2026-11-29): a failed report is only **recorded** on its issue; nothing is mailed at that moment.
One cron a day (06:00 UTC, Workers Free plan, no database to wake) then sends **one** mail listing every issue that is due
(priority, what failed, the report key, a button that opens a Claude Code session on it; issues with the same summary
are one entry with their counts added). An issue is due when it is new, or was seen again since it was last mailed and
22 h or more have passed. A day with nothing due sends nothing (no "all clear"), and a second cron run the same day sends
nothing (an atomic daily claim; a failed send gives it back). On the 1st and 15th the **fortnight digest** replaces that
mail: it lists every open issue and the install results of the fortnight, even when quiet (it proves the alerts still
work). An issue with no new report for 14 days counts as resolved (the digest lists it once under "Resolved"); a new report
reopens it and it is mailed again. Code: `src/alerts.js` (`onFailedReport`, `runDaily`, `sendDigest`); tests: `npm test`
(no network). All alert work runs in one Durable Object, `AlertGate`, one job at a time, so two reports or two cron runs
arriving together cannot both send an email or lose a count (`test/race.test.js`). It is created in the EU jurisdiction,
sleeps when idle, and is part of the Workers Free plan. `wrangler dev` cannot set a jurisdiction, so locally it runs
without one and says so in a warning. The deploy's own confirming upload (version `DEPLOY-CHECK`) is mailed like a
student's, in the next daily mail; its summary (so the subject, the card and the session button) starts "Deploy check, not a
student (no action needed)"; it is P3 MEDIUM (a student's failure is P2 HIGH), and once mailed its issue is resolved.

Uploads that send the header `x-freeaisetup-env: local` (tests) are stored but not emailed, and their
install counts go under `stats/local/`, outside the digest. Students'
setups send no such header, so their reports count as production.

Settings (Cloudflare secrets, set once with `npx wrangler secret put <NAME>`): `ADMIN_NOTIFY_EMAIL`,
`SES_FROM`, `SES_ACCESS_KEY_ID`, `SES_SECRET_ACCESS_KEY` (a send-only Amazon SES user, EU region
`SES_REGION`), `ADMIN_EMAIL_SESSION_FOLDER` (this project's folder on the teacher's computer),
`ADMIN_LOG_URL` (every mail links the current value, also for issues saved earlier; it must be an ordinary web page that opens after a browser sign-in, such as this KV namespace's page in the Cloudflare dashboard, never an API address that needs a token header). If a setting is missing or SES refuses, reports are still stored and the failure is recorded in `alerts/meta`
(the next digest shows it, once sending works again).
Alert status: `npx wrangler kv key get alerts/meta --binding LOGS --remote` (and `alerts/gatefail`, where the upload Worker records a gate it could not reach; the digest shows both).
A fortnight digest whose send failed is retried on the next cron day (`runScheduled`); an issue record is deleted when its latest report is (180 days), and holds no country.

KV write budget (d-f81fa9): the free plan allows 1,000 KV writes a day. `/upload`, `/count` and `/result` count their writes in the AlertGate's own storage (one counter per UTC day, `reserveKvWrites` in `src/alerts.js`) and stop at 900, leaving the rest for alert state and the daily/digest runs. Past that, or when KV itself refuses a write, they answer HTTP 503 with a short plain-text reason (`test/kvquota.test.js`). Admin mail repeats (standard v3): an unchanged open issue is mailed once, then weekly, or at once when its priority is raised or it gets twice as frequent (`isDue`, `test/weekly.test.js`).
