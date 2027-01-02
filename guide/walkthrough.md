---
title: "Setting up your AI research assistant"
subtitle: "Meta-science and open science course — step-by-step guide for students"
---

# What you will have at the end

- **OpenCode**: an AI assistant that can read your course files, write code, run it, and save results. It comes with free AI models. **You do not need an account or a credit card for it.**
- **R, RStudio and Python**: the analysis tools the AI uses, and that you can use yourself.
- **Quarto**: turns analyses into reports.
- **VS Code** (Windows and Mac): a code editor, with an OpenCode button inside it, Python support, and R support when R is installed.
- A course folder called **MetaScience** in your home folder, with the course rules for the AI (`AGENTS.md`).
- If you say yes: the **website tools** (GitHub CLI, Vercel, Neon, Railway), so the AI can put a tool you built online
  (Part 6), and, only if you pay for ChatGPT or Claude, **Codex** or **Claude Code** (Part 7).
- If you say yes: **article-finder**, which lets the AI find free, legal copies of research articles for you (Part 8).
- If you say yes: **Mistral Vibe**, a backup AI assistant for when the free AI in OpenCode has run out (Part 9).
- If you say yes: **consult**, which lets the AI ask another AI model for a second opinion on its work (Part 10).

The setup takes **20-40 minutes**, most of it waiting. You only need to do something at a few points, marked with a hand: ✋.

## Money: everything here is free, and stays free

Nothing in this course costs money. Every service used here charges **only through a payment method, credits or a
billing account on your own account there**. A free account without one cannot be charged: when a free allowance
runs out, you get an error message or a wait until the next day or month, never a bill.

- **Never enter a credit card, bank details or PayPal** anywhere for this course: not in OpenCode, OpenRouter,
  Groq, Google AI Studio, NVIDIA, Requesty, Z.ai, Cloudflare, Blablador or GitHub. Nobody from the course will ever ask you to.
- **Never click** "Upgrade", "Subscribe", "Buy credits", "Add credits", "Auto-recharge", "Go", "Extra usage",
  "Set up billing" or "Enable pay-as-you-go".
- **If you already pay for one of these services** (a card on your GitHub account, credits on OpenRouter, a Google
  Cloud billing account), use a separate free account for the course, or ask your teacher first.
- **GitHub Codespaces with a card already on your GitHub account:** before you create the Codespace, open
  github.com/settings/billing → **Budgets and alerts** → **New budget** → **Product-level budget** → **Codespaces**,
  amount **$0**, tick **"Stop usage when budget limit is reached"**, then **Create budget**. Without a card on GitHub, the Codespace simply stops when the free monthly hours are used up.
- Seeing **"$0.00"**, "credits" or a dollar price next to a model on these websites is normal. It shows what the
  service *would* cost paying customers.
- On OpenRouter, the setup lets OpenCode show **only the free models** (names ending in `:free`). This also holds for the AI setup helper.
- If a page ever asks you for payment to continue, stop and tell your teacher.

**Before you start:**

1. Plug in your laptop. Connect to the university Wi-Fi.
2. Have about 10 GB of free disk space. The setup itself uses about 5 GB when none of the tools are on your laptop yet, and less when some are or when you leave parts out. At the start it tells you how much space it will use. It stops if there is not enough (it needs 2 GB more while it installs), and warns if little room would be left for your course work.
3. Know your laptop password (the one you use to log in).

# Part 1 — Run the setup

You copy **one line** into a window and press Enter. Nothing to download or unzip first.

*Why not a downloaded file?* Windows (Smart App Control) and macOS (Gatekeeper) block setup files that a web browser downloaded. The line below downloads the setup files itself, checks that they are the genuine, signed course files, and starts the setup.

## Windows

1. Click **Start**, type `PowerShell`, and click **Windows PowerShell**. (Not "Run as administrator".) A blue or black window opens.
2. Copy this line (select it, then Ctrl+C):

   ```
   irm https://raw.githubusercontent.com/giladfeldman/freeAIsetup/main/install.ps1 | iex
   ```

3. **Right-click** inside the PowerShell window (this pastes the line), then press **Enter**.
   - ✋ **If the window fills with program text** (lines starting with `#` and `$`) and nothing installs: the end of the line, ` | iex`, was missing. Nothing was installed and nothing is broken. Copy the **whole** line again, including ` | iex` at the end, and paste it.
4. It says *"downloading the setup files"*, then *"downloaded and checked. Starting the setup"*, and shows the steps. Leave the window open.
   - ✋ It asks *"What should the setup install?"* and lists R, RStudio, Quarto, the Python course packages, Node.js and VS Code, each with the space it needs. Press **Enter** to install all of them (recommended). Leave a part out only if your teacher says you will not need it: type the numbers you want (for example `1 3`) and press Enter. The AI assistant is always installed. You are asked only once (to choose again later, see Part 5).
   - ✋ Then it asks about six **optional extras**, one at a time. Each is explained on screen. For each one, type **yes** or **no** and press Enter (Enter alone does not count):
     - *Publishing your tools as websites*: the free website tools (Part 6). Recommended: **yes**.
     - *Codex*: only if you have a ChatGPT plan (Part 7). Otherwise: **no**.
     - *Claude Code*: only if you pay for Claude (Part 7). Otherwise: **no**.
     - *article-finder*: lets the AI find research articles for you (Part 8). Recommended: **yes**.
     - *Mistral Vibe*: a backup AI assistant with its own free allowance (Part 9). Recommended: **no**, unless your free AI often runs out. You can add it later (Part 5).
     - *consult*: a second opinion from another AI model (Part 10). Recommended: **no**, unless you want it.
   - ✋ **If it says *"Smart App Control is ON"*:** this Windows protection blocks parts of R and Python that the course needs. Windows Security opens by itself. Click **Smart App Control settings**, choose **Off**, confirm (Windows asks for the computer's administrator password; on a laptop owned by your employer or school, ask its IT), then go back to the PowerShell window and press **Enter**. Your normal virus protection stays on. Windows may not let you switch it back on later without a reset; if you do not want that, type **Q** and ask your teacher about the browser-only option.
   - ✋ Windows may ask *"Do you want to allow this app to make changes to your device?"* If you know your computer's admin password, click **Yes**. If you do not, click **No**: the setup then installs that tool just for your account.
5. ✋ Near the end it asks *"Connect a free OpenRouter account as a backup for the AI?"* Type **y** and press Enter (or **n** to do it later, Part 3). Press Enter again at *"connect now?"*. A browser page opens: sign in with Google or GitHub and press **Allow**. The setup receives the key by itself; nothing to copy. At *"other free services too?"* press Enter (no).

## Mac

1. Open **Terminal**: press **⌘ + Space**, type `Terminal`, press Enter. A white or black window with a blinking cursor opens.
2. Copy this line (select it, then ⌘ + C):

   ```
   curl -fsSL https://raw.githubusercontent.com/giladfeldman/freeAIsetup/main/install.sh | bash
   ```

3. Click in the Terminal window, paste with **⌘ + V**, and press **Enter**.
   - ✋ **If the window fills with program text** and nothing installs: the end of the line, ` | bash`, was missing. Nothing was installed. Copy the **whole** line again, including ` | bash`, and paste it.
4. ✋ It asks *"What should the setup install?"* and lists R, RStudio, Quarto, the Python course packages, Node.js and VS Code, each with the space it needs. Press **Enter** to install all of them (recommended). Leave a part out only if your teacher says you will not need it: type the numbers you want (for example `1 3`) and press Enter. The AI assistant is always installed. You are asked only once (to choose again later, see Part 5).
   - ✋ Then it asks about six **optional extras**, one at a time. Each is explained on screen. For each one, type **yes** or **no** and press Enter (Enter alone does not count):
     - *Publishing your tools as websites*: the free website tools (Part 6). Recommended: **yes**.
     - *Codex*: only if you have a ChatGPT plan (Part 7). Otherwise: **no**.
     - *Claude Code*: only if you pay for Claude (Part 7). Otherwise: **no**.
     - *article-finder*: lets the AI find research articles for you (Part 8). Recommended: **yes**.
     - *Mistral Vibe*: a backup AI assistant with its own free allowance (Part 9). Recommended: **no**, unless your free AI often runs out. You can add it later (Part 5).
     - *consult*: a second opinion from another AI model (Part 10). Recommended: **no**, unless you want it.
   - ✋ When asked for a **Password**, type your Mac login password and press Enter. **Nothing appears while you type**, which is normal.
5. ✋ If a window asks to install *"command line developer tools"*, click **Install**, then **Agree**. This alone can take 10–40 minutes; the setup continues by itself afterwards. If the screen goes dark or locks meanwhile, log in again: the setup keeps running underneath.
   - ✋ If macOS asks whether *"Terminal"* may access your **Downloads** folder, click **Allow**.
6. ✋ Near the end it asks *"Connect a free OpenRouter account as a backup for the AI?"* Type **y** and press Enter (or **n** to do it later, Part 3). Press Enter again at *"connect now?"*. A browser page opens: sign in with Google or GitHub and press **Allow**. The setup receives the key by itself; nothing to copy. At *"other free services too?"* press Enter (no).

## If GitHub is blocked (for example in mainland China)

Use these lines instead. They fetch the same signed files from jsDelivr, a public mirror:

- **Windows:** `irm https://cdn.jsdelivr.net/gh/giladfeldman/freeAIsetup@main/install.ps1 | iex`
- **Mac:** `curl -fsSL https://cdn.jsdelivr.net/gh/giladfeldman/freeAIsetup@main/install.sh | bash`

## What success looks like

At the end you see a table like this:

```
  OK    git                    git version 2.xx
  OK    uv                     uv 0.xx
  OK    Rscript                R version 4.x
  OK    quarto                 1.xx
  OK    opencode               opencode v2.x
  OK    AI step                free model read the article and wrote check/out/extract.csv
  OK    Python step            AI answer verified; course packages load
  OK    R step                 statcheck re-checked the reported t-test
  OK    Report step            Quarto + R rendered check/report.html
  OK    MCP tools              6 configured, all switched off

ALL CHECKS PASSED. Your computer is ready for the course.
```

If the free AI switch has backups, extra lines may appear: **Automatic AI switch** names the first backup, and **Last-resort AI backup** appears when Kilo's free gateway is the very last one (it is shared by everyone on your internet connection and may keep what you send, so share nothing personal there).

If you left out some parts, their lines say **SKIP** and the last line says *"ALL CHECKS PASSED for the parts you chose"*.

This check gave the AI a real (fictional) article abstract. The AI extracted four facts. Python checked the AI's answer, R re-checked the reported t-test with **statcheck**, and Quarto made a small report. These are the same steps you will use in the course.

## If something says FAIL

1. **Run the setup again** (paste the same line again). It skips everything that already works and repairs the rest. Most problems (slow Wi-Fi, a busy server) go away on the second run.
2. **Let the AI setup helper look at it.** When something fails, the setup asks *"Start the AI setup helper?"* Press Enter. OpenCode starts in the same window with a free AI model. It reads the setup log, explains in plain words what went wrong, and suggests fixes one step at a time.
   - The helper explains each fix in one sentence and then runs it by itself. The usual commands for deleting files, using administrator rights and changing security settings are blocked. This is not a complete protection: stop it (see below) if it does something you do not want. If a fix needs one of those, it tells you the exact command and you decide whether to type it.
   - The helper never removes or upgrades software you already have, and never asks for passwords or accounts.
   - To stop it, type `/exit` and press Enter. If it cannot fix the problem, it writes a note for the teacher in the folder **`MetaScience-help`** in your home folder.
3. **Send the report to the teacher.** When something fails, the setup also asks *"Send this setup report to your teacher?"* Press Enter for yes; any other answer sends nothing. You get a short code (for example `AB3XYZ`): tell the teacher this code. The report holds the setup log and no course work; your user name and logins inside addresses are removed. If sending does not work, show the teacher the file **`setup-report.txt`** in your MetaScience folder.
4. **"AI step" FAIL only?** The free AI may be busy. Everything else is fine. Try later with the check command below.

To start the AI helper again later:

- **Windows:** in PowerShell, paste: `& "$env:LOCALAPPDATA\MetaScience\pack\install-windows.cmd" -Fix`
- **Mac:** in Terminal, paste: `bash "$HOME/Library/Application Support/MetaScience/pack/setup-mac.sh" --fix`

**Software you already have is safe.** If R, Git or another tool is already on the computer (also when another user account installed it), the setup uses it as it is. It never upgrades or removes it. Three exceptions: VS Code add-ons the course uses (OpenCode, Python, R) are added if missing and updated if older than the course needs; OpenCode is brought up to the version the free models need and then keeps itself up to date; and the course packages need R 4.5 or newer, so next to an older R the setup installs the current R (on Windows just for your account; on a Mac it asks for your password). Your old R stays.

**Older Macs (macOS 13 and earlier):** Homebrew no longer supplies ready-built packages for these and would compile Node.js and uv from source, which can take hours and fill the disk. When the setup sees that, it says *"Homebrew has no ready-built … downloading it from its maker instead"* and downloads Node.js (nodejs.org) and uv (astral.sh) directly. Nothing for you to do.

To re-run only the check:

- **Windows:** in PowerShell, paste: `& "$env:LOCALAPPDATA\MetaScience\pack\install-windows.cmd" -Check`
- **Mac:** in Terminal, paste: `bash "$HOME/Library/Application Support/MetaScience/pack/setup-mac.sh" --check`

## Messages you may see, and what to do

| The setup says | What it means | What to do |
|---|---|---|
| *"Smart App Control blocked …"* or *"Windows protected your PC"* | You double-clicked a downloaded setup file. | Close it and use the one-line method in Part 1 instead. The setup then tells you whether Smart App Control needs to be switched off. |
| *"An Application Control policy has blocked this file"* in R or Python | Smart App Control is on and blocks a package file. | Switch it off (Windows Security > App & browser control > Smart App Control settings > Off), then run the setup line again. |
| *"This computer is managed by an organisation …"* | A school or company laptop that blocks scripts. | Use your own laptop, or ask the teacher. Do not try to get around the block. Say yes to *"Send a short report to your teacher?"*. |
| *"The setup files could not be downloaded"* or *"Download stopped"* | The internet connection kept dropping (each file is tried five times), or a network blocks GitHub and jsDelivr. | Paste the line again; files that already arrived are kept. If it stops twice, say yes to *"Send a short report to your teacher?"*, then try a phone hotspot. |
| *"Your R (4.x) is too old for the course packages"* | The course R packages need R 4.5 or newer. | Nothing: the setup installs the current R next to your old one, which stays. In RStudio, if it still starts the old R, choose the new one under **Tools > Global Options > General > R version** (Windows). |
| *"git: version 2.x is older than 2.34"* (or node, uv, quarto) in the check | A tool that was already on the computer is too old for the course. The setup keeps it as it is. | Update that tool (Git 2.34, Node.js 20, uv 0.3, Quarto 1.0 or newer), or uninstall it and run the setup again: the setup then installs the current one. Everything else works. |
| *"Free usage limit reached"* (in the check, or later in OpenCode) | The built-in free models allow only a limited number of requests from one internet address. On shared class Wi-Fi, many students share one address. | See *"When the free models are busy"* in Part 2. Everything else is installed and works. |
| *"Blocked site — github.com cannot be reached from this network"* (or another site) | Your network blocks that site. This is common in China and on some school or hotel Wi-Fi. | The setup switches to mirror sites where it can (Python, R packages, OpenCode), and takes Quarto from inside RStudio (a large download from RStudio's maker). For the rest, connect to a phone hotspot or your VPN and run the setup again. |
| *"Proxy — Windows is set to send internet traffic through …, but nothing answers there"* | Windows/Mac is told to use a VPN or proxy app that is not running. | Start your VPN app (for example Clash or v2rayN) and run the setup again, or switch off *"Use a proxy server"* in the Windows proxy settings. |
| *"Proxy — the setting HTTPS_PROXY (or HTTP_PROXY) of this account sends internet traffic through …, but nothing answers there"* (or, in the check, *"OpenCode follows the setting HTTPS_PROXY=…, but nothing answers there"*) | A leftover VPN or proxy setting (an environment variable) points at an app that is not running. Websites may still open, but OpenCode follows the setting and cannot reach the AI. | Start your VPN or proxy app, or remove the setting: Windows: Start menu > type *"environment variables"* > *Edit environment variables for your account* > select the setting > *Delete*; Mac: remove the line that sets it from `~/.zshrc`, `~/.zprofile`, `~/.bash_profile` or `~/.profile`. Then open a new window and run the setup or the check again. |
| *"macOS's security check (Gatekeeper) rejected …: it was not installed"* (Mac) | The downloaded program did not pass the Mac's own security check, so the setup did not install it. The download may be damaged, or not from its maker. | Run the setup again later or on another network. If it says this again, say yes to *"Send a short report to your teacher?"*. |
| *"Homebrew — its installer could not be downloaded from raw.githubusercontent.com"* (Mac) | Your network blocks the site Homebrew's installer comes from. | Try another network, a phone hotspot or a VPN, then run the setup again. |
| *"Internet access — no download site can be reached"* | No site could be reached. | Check the Wi-Fi. On a café, hotel or university network, open a web page first; you may need to log in there. |
| *"AI step … the free models refuse this network or region"* | The free AI is not offered from where you are. | Turn on your VPN and run the check again. Everything else is installed and works. |

**Using a VPN:** if your VPN app has a *TUN* or *global* mode, turn it on during the setup. Then every program uses the VPN, not only the web browser.

# Part 2 — First steps in OpenCode

1. Open **OpenCode** from the Start menu (Windows) or the Applications folder (Mac).
2. ✋ Mac only, the first time: if macOS says the app *"is downloaded from the internet"*, click **Open**.
3. Choose **Add project** (older versions: **Open folder**) and select the **MetaScience** folder in your home folder:
   - **Windows:** `C:\Users\<your name>\MetaScience`
   - **Mac:** your home folder → `MetaScience`
4. The model shown at the bottom should be a free one: it has a **Free** label (older versions: its name ends in **`-free`**). If not, click the model name and choose **DeepSeek V4.1 Flash** (with the **Free** label).
   - ✋ **OpenCode asks before it changes a file or runs a command.** To let it work without asking each time, open **Settings → Preferences** and switch on auto-accept. Only do this inside the MetaScience folder.
5. Try your first task. Type:

   > Read check/sample-abstract.txt and tell me, with an exact quote for each, whether the study was preregistered, whether data are open, and what the sample size was.

6. Then try one that uses the tools:

   > Write an R script in analysis/ that reads check/out/extract.csv and prints it as a table. Run it and show me the output.

**When the free models are busy.** The built-in free models have a daily limit per internet address: everyone on the
same Wi-Fi shares one count, and it starts again at midnight UTC (01:00 in Central Europe, 08:00 in Hong Kong). When
you see *"Free usage limit reached"* (or the AI stops answering), switch the model (click the model name at the
bottom), in this order, and try again:

1. **DeepSeek V4.1 Flash** (the usual default; every model in this list has the **Free** label)
2. **MiMo V2.6 Flash**
3. **SubQ Savant 1.4** (with the **Free** label): it has a daily count of its own, so it often still answers when
   the first two are used up. The setup adds it to the automatic switch below. **Muse Ember 1.1** (from Meta, also
   with the **Free** label) is a further one to try; OpenCode offers it only in some regions and for a limited time.
4. any other model with the **Free** label: some have a daily count of their own (in a class test on 2026-11-08, when
   the first two were used up, an NVIDIA Nemotron free model still answered). Note: OpenCode says some of its free
   models may use what you type to improve the model (SubQ Savant, Muse Ember, DeepSeek and Hy4 do not). Do not paste personal
   or confidential data into a chat with a free model. A few free models (for example Tinsel Alpha) are offered only
   in some regions.
5. an **OpenRouter** model ending in `:free`, after connecting the free OpenRouter account (Part 3); its count is
   per account, not per internet address

A phone hotspot gives you a different internet address. In a class, connect a free account (Part 3) before the
session: then the switch below happens by itself.

**Automatic switch.** After you have connected a free account (Part 3, OpenRouter is the quickest), OpenCode notices
when the built-in free use is used up and switches the chat by itself to a free model on your own account (OpenRouter
`:free`, Groq, Google, NVIDIA, Requesty, Z.ai, Cloudflare Workers AI or Blablador, whichever you connected; the first one in this
order that still has free use left; then SubQ Savant 1.4 and Muse Ember 1.1, which are used even when you connected no
account, if the check found them answering). The very last backup is **Kilo's free gateway** (OpenCode 2 only): it needs no
account, but its limit (200 requests an hour) is shared by everyone on the same internet connection, and some of its
free models may keep what you send them, so do not paste personal or confidential data. It shows a short note in the
chat when it switches. If you
see a **Subscribe** button, do **not** press it: everything in this course is free. In a Codespace, the **Start
page** (the first link on the **Start here** page the Codespace opens with; or the PORTS tab, globe next to "Start
page") has a **Connect OpenRouter** button and a **Restart OpenCode** button for this.

**Seeing a figure in the browser version.** OpenCode in a Codespace has no built-in web browser panel, but a picture
(PNG) the AI made opens next to the chat: tap the panel button at the top right of OpenCode, then **+**, then the file
name. The course rules (`AGENTS.md`) tell the AI to save figures as PNG and to explain this.

**OpenCode inside VS Code (optional).** If you prefer to see your code while you talk to the AI, open **VS Code**,
choose **File > Open Folder** and select the **MetaScience** folder. Open any file, then click the **OpenCode** button
at the top right of the file. OpenCode starts in a panel below your code, with the same free models and rules.
✋ The first time, VS Code asks *"Do you trust the authors of the files in this folder?"*: it is your own course
folder, so click **Yes, I trust the authors**.

**Rules the AI follows** are in `AGENTS.md`. Read them. They match the course rules: never invent numbers or citations, quote the source, log what it did in `log/ai-log.md`.

# Part 3 — Optional: more free AI services

The built-in free models are enough for the course. If they are busy, you can add more free services. Each one needs a free sign-up. **Use your university email address, and never add a card (see "Money" above).** Create these accounts at home, before a workshop: some services stop giving free use when many new accounts come from one internet connection.

| Service | Free allowance (Nov 2026) | Card needed? | Notes |
|---|---|---|---|
| OpenRouter | 50 requests per day on `:free` models | No | Many models in one place |
| Groq | 1,000 requests per day; 8,000 tokens per minute | No | Very fast; send excerpts, not whole papers |
| Google AI Studio (Gemini) | Free tier; limits shown in AI Studio | No | You must be 18+. Never link a billing account. On the free tier your prompts may be used by Google, so never paste personal or confidential data. |
| NVIDIA (build.nvidia.com) | Free "for prototyping" (NVIDIA Developer Program); limits shown on the site | No | Some accounts are asked for a phone number. There is no card field: paid use needs a separate company license. |
| Requesty | 200 requests per day on its free models (Dec 2026) | No | The course uses its free NVIDIA Nemotron 3 Ultra. A free account answers only a few requests at once, so it sometimes waits a moment. Never "top up". |
| Z.ai | GLM-4.7-Flash is free; no daily limit published (Dec 2026) | No | Sometimes busy for a moment; OpenCode tries again by itself. |
| Cloudflare Workers AI | 10,000 "neurons" (Cloudflare's unit of use) per day (Dec 2026) | No | Paste two things: the API token and your **Account ID** (both on the Workers AI page, "Use REST API"). Never upgrade to "Workers Paid". |
| Blablador | Free for academic use; 40 requests per minute, no daily limit published (Dec 2026) | No | Run by a research centre in Jülich, Germany, which says it neither stores your prompts nor trains AI on them. On its sign-in page choose **MyAccessID** and then your university; if your university is not listed, skip this service. Press **Create Token** and copy the key at once: it is shown only once and stops working after a year at most. It was down about one day in ten in autumn 2026, so connect another service too. Its model names (such as `alias-code`) stay the same while Jülich changes the model behind them, so answers can change from one month to the next. |

OpenCode shows only the free models of each service you connect (for every service but OpenRouter, the ones on the
course's list); the paid ones are hidden, so you cannot pick one by mistake. Each service counts its free use per
account, so a busy classroom network does not use it up for you.

**Hong Kong:** Groq refuses Hong Kong (tested Dec 2026); OpenRouter, Requesty, Z.ai, Cloudflare and Blablador answer there (signing in to Blablador with a Hong Kong university login is not tested yet).

To add keys:

- **Windows:** in PowerShell, paste: `& "$env:LOCALAPPDATA\MetaScience\pack\install-windows.cmd" -Keys`
- **Mac:** in Terminal, paste: `bash "$HOME/Library/Application Support/MetaScience/pack/setup-mac.sh" --keys`

**OpenRouter (recommended, one click):** the setup opens OpenRouter's page. Sign in with Google or GitHub and press **Allow**; the key arrives by itself. In a Codespace, the easier way is the **Connect a free OpenRouter account** button on the start page; in the terminal, OpenRouter shows a short code instead: copy it and paste it into the terminal. If OpenRouter later says it blocks free models for your account, open https://openrouter.ai/settings/privacy and allow free models.

**Other services (optional):** answer **y** to *"other free services too?"*. For each one the setup opens the sign-up page and waits. Create a key, copy it, paste it into the window (it stays hidden), and press Enter. Press Enter without pasting to skip a service.

The setup then tests each key. A key that does not answer is shown as a WARN, never as a failure of the setup.

Keys are saved only on your laptop, in your user folder (`.config/metascience/keys`). They are never inside the course folder, so you will not share them by accident.

**Mistral:** its free mode no longer includes API keys (paying is required since 2026), so it is not in the setup. Its chat in the browser (Vibe, formerly Le Chat) is free to use without a card, and so is its assistant for the terminal, which needs no key (Part 9).

# Part 4 — Optional: MCP tools (extra abilities for the AI)

MCP tools give the AI extra abilities. They are installed in the course settings but **switched off**, so the AI does not use them unless you decide it should. The list is in `MCP-TOOLS.txt` in your course folder.

| Tool | What it lets the AI do |
|---|---|
| `fetch` | read a web page as text |
| `markitdown` | turn a PDF, Word or Excel file into text it can read |
| `papers` | search arXiv, PubMed, Crossref, OpenAlex, Semantic Scholar, and download open papers |
| `zotero` | read your Zotero library (Zotero must be open) |
| `browser` | control a web browser: open journal pages, click, download |
| `r` | run R code inside R or RStudio |

To switch one on, open `opencode.json` in the MetaScience folder. Find the tool's name, change `"enabled": false` to `"enabled": true`, save, and restart OpenCode.

# Part 5 — Change what is installed, or remove it

**Get the newest course pack:** the setup never runs on its own, so nothing updates by itself. When your teacher
says there is a new version, run the same one line from Part 1 again. It keeps what you installed and your choices.
(Setups from before 24 November 2026 added a daily update check, which could open a window by itself; running the
line again removes it.)

**Choose the parts again** (to add one you left out):

- **Windows:** in PowerShell, paste: `& "$env:LOCALAPPDATA\MetaScience\pack\install-windows.cmd" -Choose`
- **Mac:** in Terminal, paste: `bash "$HOME/Library/Application Support/MetaScience/pack/setup-mac.sh" --choose`

Leaving a part out here does not remove it; the setup just stops installing and updating it.

**Remove what the setup installed:**

- **Windows:** in PowerShell, paste: `& "$env:LOCALAPPDATA\MetaScience\pack\install-windows.cmd" -Uninstall`
- **Mac:** in Terminal, paste: `bash "$HOME/Library/Application Support/MetaScience/pack/setup-mac.sh" --uninstall`

It lists what the setup itself installed (for example RStudio, R and the course R packages, Quarto, Node.js, VS Code
and its add-ons, the website tools, Codex, Claude Code, article-finder, Mistral Vibe, consult, and the AI assistant with its tools). Type the numbers of what to remove, or **A** for all of it, and confirm with **y**.

- It removes only what the setup installed. Programs that were on your laptop before the setup are not listed and
  are never touched.
- Your course folder (**MetaScience**) is kept, unless you type **DELETE** when asked. Copy your work somewhere safe
  first. If you remove OpenCode, the free-AI add-on file the setup put in that folder is removed too (only if you did
  not change it).
- For programs installed for the whole computer, Windows may ask for permission and the Mac for your password.
- Setups from before November 2026 kept no list of what they installed. Then only the course pack and the daily
  update check they added can be removed this way. Remove other programs yourself (Windows: **Settings > Apps > Installed apps**;
  Mac: drag them from **Applications** to the **Bin**).
- Mistral Vibe is signed out before it is removed. It runs on the Python that comes with the AI assistant, so removing
  the AI assistant removes Mistral Vibe too. Your Mistral account stays; you can delete it on Mistral's website.
- On a Mac, Homebrew stays in place, because other programs may use it.
- On a Mac, removing everything also removes your saved AI keys (the `.config/metascience` folder). Keep a copy of a
  key first if you want to use it again.
- If the setup added a line to R's `.Renviron` file so that R uses Quarto's pandoc, the uninstall takes those two lines
  out again once Quarto's folder is gone (a copy of the file is kept next to it, ending `.metascience-backup`).
- If an install failed or was cut off and left a half-installed folder that was not there before, the uninstall removes that folder too.
- On a Windows account whose name has non-English letters, the setup keeps Quarto's link and R's packages in its own
  plain-letter folder (`C:\ProgramData\metascience-...`, only your account can use it) so that R Markdown works. The
  uninstall removes the link (never Quarto's own folder) and, once no package is left there, that folder and the line
  the setup added to R's `.Renviron` (a copy of the file is kept). If you added R packages there yourself, they and the
  line stay.
- On a Mac with an Apple chip, if the setup installed R, R's own folder (`/Library/Frameworks/R.framework`, where the course packages were put) is removed together with R.

# Part 6 — Optional: publish a tool as a website

If you said **yes** to the website tools, the AI assistant can put a tool you built online, for free. You need these
free accounts only when you want to publish; sign in to each one once. **Never enter a card on any of them** (see
"Money" above): their free plans need none, and at a free limit the service pauses until the next month.

| Tool | What it does | Free plan (checked Nov 2026) | Sign in once (in a terminal, or let the AI run it) |
|---|---|---|---|
| GitHub CLI (`gh`) | keeps your code on GitHub | free | `gh auth login` |
| Vercel (`vercel`) | puts your tool online as a website | Hobby plan: free; at a monthly limit that feature pauses for 30 days | `vercel login` |
| Neon (`neonctl`) | a Postgres database for your tool | Free plan: 1 GB per project, 100 compute hours a month; at the limit the database pauses, nothing is deleted | `neonctl auth` |
| Railway (`railway`) | a small server, only if your tool needs one | a one-time $5 trial for 30 days, then $1 of free use a month | `railway login` |

Each sign-in opens your browser; sign in with GitHub where you can. Railway gives its full trial only after you
connect GitHub. Railway deletes the stored data of a trial 30 days after its free credit runs out, so keep a copy of
anything important.

**Keep your data in the EU.** When the AI creates something, ask it to choose the EU location: Neon
`aws-eu-central-1` (Frankfurt), Vercel functions `fra1` (Frankfurt), Railway `europe-west4` (Amsterdam). Not London:
it is outside the EU.

**Ask the AI**, for example: *"Put this tool online as a website on Vercel, with a Neon database in Frankfurt. Explain
each step before you do it."* Never publish personal data of participants.

**Your git e-mail.** Vercel's free plan refuses to publish a change whose e-mail is not on your GitHub account
(it says *"GitHub couldn't verify an account for the commit"*). The AI sets it for you; to do it yourself, after
`gh auth login` run this once (the same line works in PowerShell and in the Mac Terminal). It uses your private
GitHub address (a number, a plus and your GitHub name, at users.noreply.github.com), so your real e-mail stays private:

```
git config --global user.email "$(gh api user --jq '.id')+$(gh api user --jq '.login')@users.noreply.github.com"
```

# Part 7 — Optional: use your ChatGPT or Claude plan

Only if you **already pay** for ChatGPT or Claude. The course needs only the free AI. Do not buy a plan for it.

- **ChatGPT plan (Plus or higher), inside OpenCode:** in OpenCode type `/connect`, choose **OpenAI**, then
  **ChatGPT Plus/Pro**, and sign in in the browser. OpenCode then offers the ChatGPT models.
- **ChatGPT plan, with Codex** (if you installed it): open a terminal in your course folder, type `codex`, choose
  **Sign in with ChatGPT**, and sign in in the browser.
- **Claude plan (Pro, Max or Ultra), with Claude Code** (if you installed it): open a terminal in your course folder,
  type `claude`, and sign in with your Claude account in the browser. A Claude plan **cannot** be connected to
  OpenCode: Anthropic allows it only in its own Claude Code.

These use your plan's own limits. Never choose "extra usage", "buy credits" or an API key that bills you.

# Part 8 — Optional: find articles with article-finder

If you said yes to article-finder, ask the AI assistant in your course folder for an article by its DOI, for
example: *"Get me the PDF of the article with DOI 10.1371/journal.pmed.0020124."*

- ✋ **The first time**, the AI asks for your email address. Give your real address: Unpaywall, Crossref and OpenAlex
  (free services that list open-access articles) ask for one. It is kept only on your computer.
- It downloads only **free, legal** copies (open access). It never gets around a paywall. If an article is not open,
  the AI says so; then try your university library or email the author.
- It checks that the file really is the article you asked for, and keeps it in the folder **ArticleLibrary** in your
  home folder. If it is a preprint (an earlier version), the AI says so.
- Removing article-finder (Part 5) keeps your ArticleLibrary folder.

# Part 9 — Optional: Mistral Vibe, a backup when your free AI runs out

You do not need this part for the course. **Mistral Vibe** is a separate AI assistant from Mistral, a French company. It
works in a terminal, like OpenCode, and has its own free monthly allowance. Use it for small jobs when the free models in
OpenCode have run out. (Not installed? Run the setup again and choose again, see Part 5.)

**Before you use it the first time, in this order:**

1. ✋ Make a free account at `console.mistral.ai`. **Do not enter a payment card**, and do not choose a paid plan. If it
   asks for something you do not want to give (for example a phone number), stop: you do not need Mistral Vibe.
2. ✋ **Turn off training.** Mistral trains its AI on what free users send, unless you switch it off. Go to
   `admin.mistral.ai`, then **Manage > Vibe > Privacy**, and switch off **Allow your interactions to be used to train our
   models**. If you cannot find that switch, ask your teacher before you use it. Mistral may move it.
3. Open a terminal in your course folder, type `vibe`, press Enter, and sign in with your Mistral account in the browser. The first start can take a minute
   on a slow laptop.

**Using it:**

- Type what you want in plain words, as in OpenCode. It changes files in the folder you started it in **without
  asking first**, and asks before it runs a command. Start it only in your course folder, never in your home folder.
- It asks whether you trust the folder. Say yes only for your own course folder: it then also reads the course rules
  (`AGENTS.md`).
- **When the allowance is used up**, it says so, with the date it starts again (usually the first of the next month), and
  offers *pay-as-you-go*. **Say no.** Go back to OpenCode, or wait.
- The Privacy rules below hold here too: published papers and course materials only.
- To sign out, type `vibe logout` in a terminal.

# Part 10 — Optional: a second opinion with consult

If you said yes to consult, you can ask the AI assistant to have another AI model check its work, for example:
*"Get a second opinion from the free model on the analysis script you just wrote."* With the free AI, say **the free
model**: consult then asks one of OpenCode's free models, normally a different one from the model the assistant itself
uses. If it was the same model, the report says so: then it is a careful re-check, not an independent second opinion.
A second opinion takes several minutes. Ask the AI which model answered.

- ✋ **The first time**, the AI shows you exactly what would be sent where (your request and the files it names, to
  the free model's host) and sends nothing until you say yes. Your answer is remembered.
- consult counts an answer only if the other model proves it read the work. It reports what the other model found,
  and also when it could not run.
- A second opinion is a claim to check, not a fact: AI models are often wrong in both directions.
- Free models are busy at times; then consult says the model could not run. Try again later.

# Privacy rules

**What the setup sends to the teacher, and nothing else:**

- **The result of each setup run:** at the end of every run, the setup sends one short message: the kind of
  computer (Windows, Mac, Linux or Codespace), the setup's version, the system's name and version (for example
  "Windows 11 Home 26100"), the processor type, whether it worked and how far it got, whether it was a first
  install, a re-run or an update, which optional parts you chose, how many minutes it took, which parts had a step that worked, and the name of each
  step that failed or warned with its short reason. Your user name, computer name, home folder (in every way a path can be written), e-mail addresses
  and other accounts' folder names are removed from those reasons; a name with letters outside English (for example a
  short Chinese name) is removed from two letters on, also when it is written as `\u` codes. No name, no files, no log, no internet address
  or country, and nothing that links two runs of the same computer is kept. These messages are kept for 400 days
  and tell the teacher which parts work on which computers. To switch them off, set `MS_NO_COUNT=1` before running
  the setup (ask your teacher how).
- **Error reports, only if you say yes:** when something fails, the setup asks before sending its report. Your user
  name, computer name and home folder are removed first (the same rules as above, for the whole report and log). Of your VS Code add-ons, only the course's are named. The reports are used only to fix setup problems and are
  deleted after 180 days.

Both kinds of message are stored only in the EU (a Cloudflare store restricted to the EU). The alert e-mails to the teacher go through Amazon's e-mail service in Ireland.

**article-finder (if you chose it)** sends nothing to the teacher. When you ask for an article, it sends the
article's DOI to the open-access services it asks, and your email address only to Unpaywall, Crossref and OpenAlex.

**Mistral Vibe (if you chose it)** sends nothing to the teacher. What you type into it, and the files it reads, go to
Mistral, which trains its AI on them unless you switch that off (Part 9).

**consult (if you chose it)** sends nothing to the teacher. When you ask for a second opinion, it sends your request
and the files it names to the other AI model (with the free AI: the free model's host), only after you said yes once.

**What you type into the AI:**

- Put only **published, public papers and course materials** into any AI.
- Never paste personal data: names of participants, grades, health information, or other people's emails.
- The free models chosen as defaults keep no data and do not train on it, but other free models may. Treat everything you type as public.

# Bonus: AI you already get as a student

These are **not required**. They are offers some of you may want to use.

**University of Innsbruck students**

- **Academic AI** (`uibk.academic-ai.at`, log in with your university account): the university's own AI chat with top models (GPT-5.x, Claude, Gemini, Mistral). It includes a **€20 monthly budget** paid by the university, and is the university's recommended, data-protection-compliant option. It is browser-only for students.
- **Microsoft Copilot** is included in the university's Microsoft 365 account.

**Any verified student**

- **GitHub Copilot for students:** free for students verified through GitHub Education (`education.github.com`). OpenCode can connect to it: in OpenCode type `/connect` and choose GitHub Copilot.

Offers change often. The teacher keeps this list updated.
