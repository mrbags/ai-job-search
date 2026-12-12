# Running AI Job Search on a VPS

This sets the repo up on a Linux server so `/scrape` and `/rank` run on a schedule and leave a ranked shortlist for you each morning. You still do `/apply` and `/interview` yourself, interactively, because those need your judgment.

Tested on Ubuntu 24.04. Everything installs as your normal user; nothing needs `sudo` unless a base package is missing.

## What you need on the server

| | |
|---|---|
| Claude Code | `curl -fsSL https://claude.ai/install.sh \| bash`, then sign in once with `claude` (see Auth below) |
| git, python3, python3-venv | Ubuntu: `sudo apt install git python3 python3-venv` |
| Bun (optional) | `curl -fsSL https://bun.sh/install \| bash`. Only needed for portal CLIs; without it `/scrape` uses WebSearch |
| LaTeX (optional) | Only for `/apply` PDFs. `install.sh --with-latex` adds a user-level TinyTeX. `xelatex` also needs `fontconfig` |

## Install

> **Keep your data private.** `/setup` writes your name, contact details and history into tracked files such as `CLAUDE.md` and `job_search_tracker.csv`. A GitHub fork of the upstream repo is always public, so either clone from a **private** copy (see the main README, "Fork and clone") or never push from the server.

```bash
git clone https://github.com/<you>/ai-job-search.git ~/ai-job-search
cd ~/ai-job-search
bash deploy/vps/install.sh            # add --with-latex for /apply PDFs, --no-timer to skip scheduling
```

The installer:

1. checks for `claude`, `git`, `python3` and `python3-venv`
2. makes `.venv/` with `pypdf` (used by the ATS check)
3. runs `tools/install_portal_clis.py` for any portals you copied into `.agents/skills/`
4. optionally installs TinyTeX and the template packages
5. installs and enables the `ai-job-search` systemd **user** timer

So the timer runs while you are logged out, user lingering must be on: `loginctl show-user $USER -p Linger` should say `yes`, otherwise run `sudo loginctl enable-linger $USER` once.

## Auth

The scheduled run uses whatever Claude Code is signed in with on the server.

- **Claude subscription (Pro/Max):** run `claude` once and sign in, or create a long-lived token with `claude setup-token` and set `CLAUDE_CODE_OAUTH_TOKEN` for the service (`systemctl --user edit ai-job-search.service`, then add `Environment=CLAUDE_CODE_OAUTH_TOKEN=...` under `[Service]`). Scheduled runs count against your plan's usage.
- **API key:** set `Environment=ANTHROPIC_API_KEY=...` the same way. You can then cap each call with `Environment=JOB_SEARCH_MAX_BUDGET=2`.

Check with `claude auth status`. Never commit a token or key; `.env` files are gitignored, and the service override lives outside the repo in `~/.config/systemd/user/`.

## Set up your profile

The scheduled run skips itself until your profile exists (it checks for the `[YOUR_NAME]` placeholder in `CLAUDE.md`). Run setup once, interactively:

```bash
cd ~/ai-job-search && claude
# accept the "trust this folder" prompt, then: /setup
```

Accepting the trust prompt matters: until you do, `claude -p` ignores the repo's own `.claude/settings.json` allow rules, and the scheduled run has only its own `--allowedTools` list to go on.

Copy in job-portal CLIs for your market as described in the main README, then re-run `bash deploy/vps/install.sh` to install their dependencies.

## What runs, and when

`deploy/vps/run-search.sh` runs `/scrape` and then `/rank` with `claude -p`, and writes both outputs to `runs/<date>_<time>.md`, with `runs/latest.md` pointing at the newest. `runs/` is gitignored.

The run is unattended, so it:

- uses `--permission-prompts none`, so anything that would need your approval is denied rather than hanging
- allows only the tools the two commands need: web search and fetch, file edits in the repo, subagents, `bun`, and `python3 tools/*`
- tells Claude to take the safe default instead of asking questions, and never to start `/apply`
- holds a lock, so two runs never overlap

The default schedule is weekdays at 07:00 server time, with up to 15 minutes of random delay. `Persistent=true` catches up a run missed while the server was down.

## Everyday commands

```bash
systemctl --user list-timers ai-job-search.timer   # next run
systemctl --user start ai-job-search.service       # run now, in the background
deploy/vps/run-search.sh                           # run now, in this terminal
journalctl --user -u ai-job-search -n 50           # service log
cat runs/latest.md                                 # latest shortlist
```

Change the schedule with `systemctl --user edit --full ai-job-search.timer`. The installer won't overwrite your edited timer. Other options go in the service as `Environment=` lines:

| Variable | Effect |
|---|---|
| `JOB_SEARCH_SCRAPE_ARGS` | Extra arguments for `/scrape`, such as `broad` or a focus area |
| `JOB_SEARCH_MODEL` | Model alias for both calls, such as `sonnet` |
| `JOB_SEARCH_MAX_BUDGET` | USD cap per call (API-key auth only) |

## Turn it off

```bash
systemctl --user disable --now ai-job-search.timer
rm ~/.config/systemd/user/ai-job-search.{service,timer} && systemctl --user daemon-reload
```
