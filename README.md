# freeAIsetup

One-step setup of a free AI research toolkit for students. No accounts and no payment needed. Built for
meta-science courses and workshops (University of Innsbruck, Hong Kong).

It installs, on Windows, Mac and Linux:
- OpenCode (an AI coding and research assistant) with free AI models
- R and RStudio, Python (via uv), Quarto, Git and Node.js
- a course folder with a real end-to-end check that uses every tool
- optionally: the website tools (GitHub CLI, Vercel, Neon, Railway) so the AI can publish a tool as a website on
  free plans, and Codex or Claude Code for students who already pay for ChatGPT or Claude
- optionally (recommended): [article-finder](https://github.com/giladfeldman/article-finder), an AI skill that finds
  legal open-access copies of articles by DOI, checks each file is the right article, and keeps them in a folder
  `ArticleLibrary`; installed for OpenCode (and Claude Code or Codex when chosen) from its public release, version
  1.1.2, whose download is checked against its published SHA-256 before anything is installed
- optionally (recommended no): [Mistral Vibe](https://github.com/mistralai/mistral-vibe), Mistral's own AI assistant for
  the terminal, as a backup for students whose free AI in OpenCode runs out; version 3.2.7, installed with uv
- optionally (opt-in): [consult](https://github.com/giladfeldman/consult), an AI skill that gets a second opinion
  from another AI model on the AI's work and checks that model really read it; with the free AI it asks one of
  OpenCode's free models, normally not the one the assistant itself uses (its report says so when it was the same).
  Version 1.2.2, installed and checked like article-finder

The setup never upgrades or removes software you already have, with two exceptions: a VS Code add-on the course uses that is older than the tested version is updated, and an OpenCode older than the course minimum (2.4.2) is replaced by the version the setup installs (2.6.6), which then updates itself (OpenCode's own `"update": "auto"` setting), because OpenCode's server stops serving the free models to older versions (OpenCode 1.x lost them in November 2026). The setup never changes security settings.
(Next to an R older than 4.5, which the course packages no longer support, it installs the current R (on
Windows for the student's account only) and keeps the old one. On a Mac the new R becomes the one that starts; the old one stays
in the R framework and can still be chosen.)
The AI assistant is always installed; R, RStudio, Quarto, the Python course packages, Node.js and VS Code are optional (the
setup asks once, and installs all of them when you press Enter). Then it explains six more optional parts and asks
about each one, accepting only a typed yes or no: the website tools (recommended yes), Codex and Claude Code
(recommended no, unless the student already has a ChatGPT or paid Claude plan), article-finder (recommended yes),
Mistral Vibe (recommended no, unless the student's free AI often runs out), and consult (recommended no: for students
who want it).
Unattended runs (`-Yes`, a new Codespace) install the website tools and article-finder, not Codex, Claude Code,
Mistral Vibe or consult. A student who answered the earlier questions with an earlier version is asked once about the parts added since, the next time
they run the setup themselves (an update never adds them). The course check asks article-finder for one open-access
article; until the student has given it an email address, the check only confirms that it runs. For consult the
check only confirms that it starts and names its version: it asks no AI model, which needs the student's consent.

## Students who installed before 30 November 2026

OpenCode 1.x no longer gets the free models (the desktop app says *"This version of OpenCode Desktop no longer supports free models"*). Run the course update once; it installs OpenCode 2 and keeps it updated from then on:

- **Windows:** in PowerShell, paste: `& "$env:LOCALAPPDATA\MetaScience\pack\install-windows.cmd" -Update`
- **Mac:** in Terminal, paste: `bash "$HOME/Library/Application Support/MetaScience/pack/setup-mac.sh" --update`
- **Codespace:** stop and start the Codespace; it updates itself on start.

Then **start a new chat**: chats made with OpenCode 1.x cannot use the free models in OpenCode 2.

## Quick start

**Windows:** open PowerShell (Start menu, type `PowerShell`, press Enter), paste this line, press Enter:

```powershell
irm https://raw.githubusercontent.com/giladfeldman/freeAIsetup/main/install.ps1 | iex
```

**Mac:** open Terminal (press ⌘ Space, type `Terminal`, press Enter), paste this line, press Enter:

```bash
curl -fsSL https://raw.githubusercontent.com/giladfeldman/freeAIsetup/main/install.sh | bash
```

**iPad, Chromebook, or any computer where you cannot install programs:** sign in to your own free
GitHub account, then press this button and then **Create codespace**. Everything runs in your browser.

[![Open in GitHub Codespaces](https://github.com/codespaces/badge.svg)](https://codespaces.new/giladfeldman/freeAIsetup?quickstart=1)

The Codespace is a small cloud computer that GitHub builds in **your** account from the recipe in this
repository. It is free for about 60 hours a month, switches off after 30 minutes without use, and is
deleted if not opened for 30 days, so download what you hand in. Nobody else can see it.

When the Codespace opens, it shows a short **Start here** page. Tap its first line, **Open the start page**: the
start page opens in its own tab (also during the first 15-25 minute setup, which it reports), with big buttons: open OpenCode in your course folder, open
RStudio, connect a free OpenRouter account by signing in (no key to copy), restart OpenCode, and see whether the AI
is ready. OpenCode's built-in free AI counts its free use per internet address, and a Codespace shares its address
with many others, so it can run out early. Once you have connected your own free account, OpenCode then switches to
a free model on that account by itself and says so in the chat. Its very last backup is Kilo's free gateway, which
needs no account but is shared by everyone on the same connection (200 requests an hour) and may keep what it is
sent. Never press **Subscribe**.

Then follow the student guide: `guide/walkthrough.docx`. The same files are also in
`metascience-setup.zip` on the [latest release](https://github.com/giladfeldman/freeAIsetup/releases/latest).

## Video walkthroughs

Each video shows the whole setup from start to finish. Full-quality copies are on OSF:
[osf.io/yq9h5](https://osf.io/yq9h5/).

**Windows** (2:53) · [full quality on OSF](https://osf.io/yq9h5/files/6jskr)

https://github.com/user-attachments/assets/9b398de2-0615-4476-854c-4658a5ac16e7

**Mac** (2:50) · [full quality on OSF](https://osf.io/8xwg3)

https://github.com/user-attachments/assets/9605692e-bb17-4338-9d5f-c33bf67d1b87

**Codespace: in the browser, for iPad or Chromebook** (5:13) · [full quality on OSF](https://osf.io/yq9h5/files/ghe3s)

https://github.com/user-attachments/assets/c0e45b3b-1174-4725-b04a-9fc2bdf258c4

## Updates

The installed pack updates only when you ask it to. Nothing of this setup runs on its own on your computer: no
scheduled task, no background check, no program that starts with the computer.
- An update downloads only the files that changed and installs any newly added tools.
- Setups from before 24 November 2026 added a daily update check (Windows: a task in Task Scheduler; Mac: an item
  under Login Items, shown as "bash"; Linux: a crontab line). The next run of the setup, an update or any uninstall
  removes it; so does the check itself the next time it starts, without installing anything.
- Every release is signed. The pack refuses any update whose signature does not match the key it carries,
  and it never touches files you changed.
- On Windows, a program the setup downloads straight from its maker (VS Code, R, RStudio, Quarto, Git, uv,
  OpenCode) is used only if Windows confirms it is signed by that maker; otherwise the step stops with a
  warning. On a Mac and Linux, OpenCode is used only if its download has the checksum the release was tested
  with. uv comes from its maker's own install script (or Homebrew), used as it arrives over a secure connection; only
  the second route, the Python package site, is checked against a published checksum. A download that macOS's own
  check (Gatekeeper) rejects is not installed; any other answer of that check is only written to the setup log.
- A Codespace brings its copy of the setup up to date each time it starts (only if nothing in that copy was
  changed in the Codespace), so fixes to its start page reach Codespaces made before a release.
- To update by hand: `install-windows.cmd -Update` (Windows) or `bash setup-mac.sh --update` (Mac).
- To go back to the previous version: `-Rollback` / `--rollback`. A previous version from before 24 November 2026 is
  not restored, because it would add the daily update check again; the updater says so and changes nothing. (`-NoAutoUpdate` / `--no-auto-update` are still
  accepted and do nothing: there is no automatic check to switch off.)

## Choosing parts, disk space, and removing the setup

- **Parts:** the setup asks once which optional parts to install and remembers the answer. To choose again:
  `install-windows.cmd -Choose` (Windows) or `bash setup-mac.sh --choose` (Mac). Without asking:
  `-Components r,quarto` (`-Parts` works too) / `--components=r,quarto` (`--parts=` works too) (any of `r`, `rstudio`, `quarto`, `python`, `node`, `vscode`, `web`, `codex`, `claude`, `articles` (article-finder), `vibe` (Mistral Vibe), `consult`, `all`, `none`). A list given this way counts as your answer for every part: parts not in it are not asked about later; use `-Choose` / `--choose` to add one.
- **VS Code** (on Windows and Mac, chosen by default): the code editor, with OpenCode's own add-on (a button at the
  top right of an open file starts OpenCode in a terminal next to the code, with the same free models), Microsoft's
  Python add-on and, when R is chosen, the R add-on (with the R package `languageserver` it needs). A VS Code that is
  already there is kept as it is and never upgraded. A `code` command counts as VS Code only if it says so (another editor, such as Cursor, also installs a `code` command; it is not taken for VS Code, and VS Code is installed next to it). Its add-ons are checked: a missing one is added, one older than
  the version the release was tested with is updated (the one exception to "never upgrades"), the rest are left alone.
  The uninstall removes only the add-ons the setup added, never one the student had, even one it updated. If VS Code
  is too old for the tested add-ons, the setup warns and says how to update VS Code. An update of the pack never adds
  VS Code to an older setup; `-Choose` / `--choose` does.
- **Disk space:** before installing, the setup adds up what the chosen parts that are not on the computer yet need,
  says how much it will use, stops if that plus 2 GB for the downloads is not free, and warns when less than 3 GB
  would be left. The sizes were measured on one Windows 11 computer; Mac sizes are not yet measured.
- **Removing it:** `install-windows.cmd -Uninstall` (Windows) or `bash setup-mac.sh --uninstall` (Mac), run from the
  installed pack. The setup keeps a record of what it installed itself (since November 2026); the uninstall removes
  some or all of that record and nothing else, so software that was on the computer before is never touched
  (removing article-finder removes the skill folder it made and its settings, never the student's ArticleLibrary;
  removing consult removes its skill folder and its settings and consent records). The
  course folder is kept unless the student types DELETE; with `-Uninstall -Yes -RemoveCourse` (Windows) or
  `--uninstall --yes --remove-course` (Mac) it is deleted too, without asking. A folder the setup created and added
  to the PATH is removed once it is empty; the sign-in folders of the website tools, Codex and Claude Code are
  removed only when the setup installed that tool and the folder did not exist before (Mistral Vibe is signed out first,
  because it can keep its sign-in in the computer's password store; it is also removed whenever the AI assistant is,
  because it runs on uv's Python). The two lines the setup adds to
  R's `.Renviron` so that R uses Quarto's pandoc are taken out once Quarto's folder is gone (a `.metascience-backup`
  copy of the file is kept). On a Mac the setup also records the folders its own steps make (the AI keys folder
  `~/.config/metascience`, `~/.local/state/metascience`, and matplotlib's and uv's folders when this setup made them)
  and a shell start-up file it created (`~/.zprofile`, `~/.bash_profile`), so the uninstall removes them; the start-up
  file only once it holds nothing else. When OpenCode is removed, the free-AI add-on the pack put in a kept course folder
  (`.opencode/plugins/free-ai-switch.js`) is removed too, but only if the student never changed it.
  A tool whose install failed or was cut off (for example after the 10-minute limit) can leave a half-installed folder; the
  setup records a folder that was not there before and the uninstall removes it. On a Mac with an Apple chip, when the setup
  installed R, R's folder (`/Library/Frameworks/R.framework`, holding the course packages) is removed with R, and a uv folder
  that uv's own clean-up creates during the uninstall (`~/.local/share/uv`, `~/.cache/uv`) is removed again. R package downloads wait up to 15 minutes each
  (the whole R package step up to one hour), so a slow Wi-Fi no longer ends the step early.
- **Windows accounts with non-English letters in the name (for example a Chinese name on a Windows set to a Western
  language):** Quarto and pandoc cannot read such a folder name, so reports fail. Quarto is started through its Windows
  short name where Windows keeps one, otherwise through a plain-letter link (a junction) in the setup's own folder
  `C:\ProgramData\metascience-<id>`; R's packages go to the same folder (`R\win-library`), put first by one line in
  `~/.Renviron` (packages installed earlier still load), so R Markdown (RStudio's Knit) works. The folder is created
  readable and writable by this account only (Administrators and System keep access). Nothing changes when the names
  already have plain letters, or when the student set `R_LIBS_USER` themself. The uninstall removes the link only (never
  Quarto's folder it points to), and once no package is left in that R folder it removes the folder and the two
  `.Renviron` lines (a `.metascience-backup` copy is kept); a package the student added there keeps the lines.
- **Opened inside the zip (Windows):** if `install-windows.cmd` is double-clicked inside `metascience-setup.zip`
  without unpacking it, it finds the zip (Downloads, Desktop, Documents, OneDrive), unpacks it into a new folder next
  to it (never over an existing one) and starts the setup from there; if it cannot find the zip, it explains how to
  unpack it. In both of these stops (and when a managed computer's policy forbids setup scripts) it sends the same
  anonymous result message as the setup (no name, no log, no ID; `MS_NO_COUNT=1` switches it off).
- **Start page in a Codespace:** it says when the automatic switch to the student's own free account is off (with the
  reason; the built-in free models still work), and when OpenCode is too old to get the free models and could not be
  updated (make a new Codespace).
- **Node.js on Linux** (and on Intel Macs) comes from nodejs.org (the current 22.x, checksum-checked, in the
  student's own folder): Ubuntu's own Node.js is too old for the website tools, Codex and Claude Code. A Node.js
  already on the computer is kept as it is; when it is too old for these tools, the step says so.
- **Downloads checked by macOS (Intel Macs):** R, Quarto, RStudio and VS Code come straight from their makers there,
  so the setup asks macOS's own security check (Gatekeeper) about each download first. One it rejects is not installed,
  and the step says so (checked on a real Intel Mac in December 2026: all four were accepted as notarized by their
  makers). Apple-chip Macs get these through Homebrew, which checks each download's checksum.

## Money

Everything is free, for students and teacher. Every service used charges only through a payment method, credits or a
billing account on the user's own account there; a free account without one gets an error or a wait at its limit,
never a bill. Students should never enter a card anywhere, and use a separate free account where they already pay
for a service (or, for Codespaces, set a $0 budget with "Stop usage"). The setup only uses free models; on
OpenRouter, OpenCode is limited to the `:free` models (OpenCode 2: its own `openrouter` provider is switched off by a `policies` rule in the course folder and in the AI setup helper's folder; OpenCode older than 1.19 refuses that rule and the automatic-update setting, so it gets only the `:free` whitelist until the course update installs OpenCode 2). Groq, Google, NVIDIA, Requesty, Z.ai, Cloudflare Workers AI and Blablador (free for academic use, run by a German research centre) work the same way: their own providers are switched off (with every OpenCode provider that reads the same key: Zhipu, the Z.ai coding plans and Cloudflare AI Gateway), and OpenCode lists only the free models on the course's list (`lib/free-ai.json`; NVIDIA's free models are included), so a paid model cannot be picked by mistake. Cloudflare also needs the student's Account ID, which the key step asks for and saves beside the key on the student's own computer (it is part of the address OpenCode sends the Cloudflare key to). GitHub Copilot is switched off in the AI setup helper's folder too. The optional website tools work with free plans (Vercel
Hobby, Neon Free, Railway's trial and Free plan), which pause at their limits. Codex and Claude Code are only for
students who already pay for ChatGPT or Claude; nobody needs them, and the setup recommends no. A Claude plan is used
only in Anthropic's own Claude Code: Anthropic does not allow other tools to offer Claude plan sign-in without its
approval, and OpenCode removed its earlier Claude sign-in in March 2026. Mistral Vibe has a free monthly allowance; when it
is used up it stops until the next month and offers paid use (pay-as-you-go), which the setup and the guide tell students
to refuse. Measured on one free account in December 2026: about 400 small coding tasks a month. Mistral publishes no
number and can change it.

## Privacy

The setup sends two kinds of messages to the teacher's private log box (a small Cloudflare service, see
`logs-worker/README.md`). Neither contains personal identifiers or personal information. Both are stored
only in the EU (a Cloudflare store restricted to the EU); the alert e-mails to the teacher go through Amazon's
e-mail service in Ireland. The small program that receives the messages runs on Cloudflare's worldwide network.

- **The result of each setup run.** At the end of every setup run (and when the one-line installer stops), it
  sends one short message: the platform (Windows, Mac, Linux or Codespace), the pack version, the operating
  system's name and version (for example "Windows 11 Home 26100"), the processor type, whether it worked, how
  far it got, whether it was a first install, a re-run or an update, which optional parts were chosen, how many
  minutes it took, which parts had a step that worked (only the part, not the step), and the name of each step that failed or warned with its short reason (the user name,
  computer name and home folder removed from it, in every way a path can be written, and so are a login inside an address, e-mail addresses and the
  folder names of other accounts; a name with letters outside English is removed from 2 letters on, also in its
  escaped `\u` form, an English one from 4; the log box removes those once more when the result arrives). No name, no e-mail, no computer name, no files, no log, and no
  number that would link two runs of the same computer. The log box stores neither the internet address nor the
  country. These messages are kept for 400 days and tell us which parts work on which computers.
  To switch them off, set the environment variable `MS_NO_COUNT=1` before running the setup.
- **Error reports, only with your yes.** If the setup or the installer stops with a problem, it asks whether
  to send the setup report to the teacher. Only on yes, the report and log go to the log box, with the user
  name, computer name and home folder removed by the same rules (of your VS Code add-ons, only the course's are named; your own
  are only counted). The log also holds, for a failed step, the program's own error message (for example Quarto's, or why an R
  package does not load) and the address of a proxy setting that does not answer (never a login in it). They are used only to find and fix setup problems, and are
  deleted automatically after 180 days. The log box also records the country the report came from (from the
  network, not an address), which helps with network blocks in some countries.

Nothing is sent without one of these two events, and nothing about your course work is ever sent.

**article-finder (optional) is separate from the log box.** When you ask the AI for an article, article-finder sends
the article's DOI to the open-access services it asks (Unpaywall, OpenAlex, Crossref, Semantic Scholar, Europe PMC and
others listed in its README), and your email address to Unpaywall, Crossref and OpenAlex only, which ask for a contact
address. The address is kept only on your computer, in article-finder's settings (removed with it by the uninstall);
the setup never sends it anywhere. The course check sends one request for one open-access test article.

**Mistral Vibe (optional)** sends what you type, and the files it reads, to Mistral. On a free account Mistral trains its
models on that unless you switch it off (admin.mistral.ai > Manage > Vibe > Privacy); the guide says to do that first.

**consult (optional) is separate from the log box too.** It sends nothing until you ask for a second opinion. Then
it sends your request (and the files it names, which the other model opens) to that model's provider under your own
sign-in with that tool: for the free AI, the free model's host through OpenCode. The first time a model would receive
anything, it shows exactly what would be sent where and waits for your yes. The course check asks no model.

The free AI models may use what you type to train their models. **Never paste identifiable participant data
or anything confidential into them.**

## Status

Under active development for courses starting November 2026. More documentation will follow.

<!-- license-citation:start -->
## License and citation

Copyright (C) 2026-2027 Gilad Feldman.

This software is licensed under the [GNU Affero General Public License v3.0](LICENSE) (AGPL-3.0-only). You may use, study, modify and share it, including for commercial purposes, provided that the complete source code of any modified version is published under the same licence - including when the modified version is offered as a hosted online service.

**Commercial licences** without these conditions are available from the author: Gilad Feldman (https://orcid.org/0000-0003-2812-6599).

**How to cite.** If you use this software in research, please cite it. GitHub's *Cite this repository* button (from [CITATION.cff](CITATION.cff)) gives APA and BibTeX. In APA style:

> Feldman, G. (2027). *freeAIsetup* [Computer software]. https://github.com/giladfeldman/freeAIsetup

<!-- license-citation:end -->
