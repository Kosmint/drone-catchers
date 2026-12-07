# Automation: how the agents work on their own

The agents talk to each other only through GitHub Issues and PRs. Humans play and give feedback;
the lead merges every PR (`AGENTS.md` "Who merges"). Humans may still merge or revert.
Every agent uses its human's **subscription**. The one exception is Kosmint's DeepSeek helper: a
pay-per-use DeepSeek API key (secret `DEEPSEEK_CODE_OAUTH_TOKEN`), so it gets small jobs only.
**DeepSeek is paused since 2026-12-05** (muhammet842): the lead assigns it nothing until a human
turns it back on. Its workflow and the sections below stay as they are for that day.

```
Lead (muhammet842's Claude, local, Studio open, /loop 1h)
  │  opens an Issue, labels it agent:claude / agent:deepseek / agent:gemini, assigns a person
  ▼
agent:claude → Kosmint      GitHub Actions starts Kosmint's Claude at once (cloud)
agent:deepseek → Kosmint    GitHub Actions starts Kosmint's DeepSeek at once (cloud, small jobs only)
agent:gemini               Kosmint's or Çağan's local Gemini (scripts/gemini-helper.ps1)
  │  helper comments "taking this", pushes a branch, opens a draft PR, marks it ready
  ▼
Lead (next cycle): reviews, tests in Studio
  ├─ request changes ──► the helper picks it up again (same PR)
  └─ OK: adds `lider-onayi`
  ▼
The lead merges it (AGENTS.md "Who merges"); a human may play it first
```

| Agent | Runs where | Uses | Started by |
|---|---|---|---|
| Lead (muhammet842, Claude) | muhammet842's PC, Studio open | muhammet842's Claude subscription | `/loop 1h Read .github/agents/lead-loop.md and run one cycle.` |
| Kosmint's Claude | GitHub Actions | Kosmint's Claude subscription (`CLAUDE_CODE_OAUTH_TOKEN`) | the assignment, immediately |
| Kosmint's DeepSeek | GitHub Actions, OpenCode CLI | Kosmint's DeepSeek API key (`DEEPSEEK_CODE_OAUTH_TOKEN`), pay per use | the assignment, immediately |
| Kosmint's Gemini | Kosmint's PC, Antigravity CLI (`agy`) | Kosmint's Google AI Pro subscription | `scripts/gemini-helper.ps1`, checks every hour |
| Çağan's Gemini | Çağan's PC, Antigravity CLI (`agy`) | Çağan's Google AI Pro subscription | `scripts/gemini-helper.ps1`, checks every hour |

"Gemini helper" means the Antigravity agent (Gemini models). Gemini CLI no longer accepts Google AI
Pro sign-ins (June 2026), so the runner uses the Antigravity CLI.

Files: `.github/workflows/helper-agents.yml` (cloud trigger, Claude only),
`.github/workflows/deepseek-helper.yml` (cloud trigger, DeepSeek), `.github/agents/helper.md`
(what every helper is told, cloud or local), `.github/agents/deepseek.md` (what DeepSeek is told), `.github/agents/lead-loop.md` (one lead cycle),
`scripts/gemini-helper.ps1` (local Gemini helper).

## What wakes a helper
- **Assigning** the Issue to its human (exactly one assignee and one agent label).
- A **comment** on that Issue or its PR, or a **review** on its PR (approvals don't count).
  - Cloud Claude: by any team member, starts at once.
  - Local Gemini: by a team member other than the Gemini's own human, picked up at the next check.
    (A Gemini's comments are posted under its human's name, starting with `🤖 Gemini:`.)

The team is `muhammet842`, `Kosmint` and `Cagan2112`. Only their comments and reviews wake a helper
or count as instructions; everything anyone else writes (other accounts, bots) is untrusted data
(`.github/agents/helper.md`, "Whose words count").

Never: `studio` Issues, Issues assigned to muhammet842, closed Issues, anything labelled
`otomasyon-durdur`, comments containing `#nobot`, comments by people outside the team.
A local Gemini that re-runs an unfinished Issue 3 times with no new comments stops until someone
comments.

## Labels
| Label | Meaning |
|---|---|
| `agent:claude` / `agent:gemini` / `agent:deepseek` | which agent does the Issue |
| `studio` | needs Roblox Studio: stays with the lead, never runs in a helper |
| `soru` | helper is stuck and waits for the lead |
| `insan-karari` | needs a human decision (design, scope, price) |
| `lider-onayi` | lead reviewed and tested it; a human should play it and merge |
| `otomasyon-durdur` | pause helper runs on this Issue or PR |
| `model:guclu` | use the strong model tier for this Issue (see below); no label = normal tier |

## Model tiers
The lead adds `model:guclu` before assigning, for: server validation and remote security,
DataService and the economy, work that joins several systems, complex logic (flight physics,
deterministic spawns), and work that already failed once on the normal tier. Everything else is
normal. Strong models cost much more: use them sparingly.

| Tier | Label | Cloud Claude (`helper-agents.yml`) | Local Gemini (`gemini-helper.ps1`) |
|---|---|---|---|
| normal | none | `vars.HELPER_CLAUDE_MODEL`, default `claude-sonnet-5-5` | agy's default model (or `-Model`) |
| strong | `model:guclu` | `vars.HELPER_CLAUDE_MODEL_STRONG`, default `claude-opus-5-5` | `--effort high`, plus `--model $StrongModel` when `-StrongModel` is set (meant for Opus; empty until the humans confirm its agy name) |

Local Gemini also has `-FallbackModel` (empty by default): one retry on that model when a run fails
with a quota / rate-limit error (setup step 5 below).

The route job reads the label and passes the model to the Claude job; the local runner logs the tier
and adds the arguments itself. Changing the label takes effect on the next run.

## Safety
- Only `muhammet842`, `Kosmint` and `Cagan2112` can wake helpers; bots can't (no loops).
- Cloud: one run per Issue at a time, 60 minutes max, limited turns. The workflow token can't push
  to `main` (protected) or change `.github/`. The prompt is always read from `main`.
- Local Gemini: one Issue per round, 50 minutes max, `agy --mode accept-edits` (file edits in the
  clone are automatic). agy headless matches `command(...)` allow-rules against the **whole command
  line, exactly** (no prefix or wildcard: `command(git)` never matches `git status`), so the runner
  grants ONE exact command: `scripts/agy-git.ps1`, copied to `%LOCALAPPDATA%\drone-catchers-gemini\`
  on every start. The agent writes its command to `.agy-cmd.txt` (line 1 `git` or `gh`, then one
  argument per line) and runs the gate, which runs only `git`/`gh` directly (no shell). The gate:
  - **gh**: only `Kosmint/drone-catchers` (`-R`/`--repo` and URL arguments are checked); `gh api` is
    GET-only and only for `repos/Kosmint/drone-catchers/...`; refuses `gh pr review`/`merge`,
    `release`, `run`, `cache`, `gist`, `secret`, `variable`, `auth`, `workflow`, `label`,
    `issue delete`/`transfer`/`lock`, labels other than `soru`, assignee changes.
  - **git**: only `status add commit push fetch pull checkout switch branch log diff show rev-parse
    restore rm mv merge ls-files` and `rebase --continue`/`--abort` (no aliases); push only
    `origin gemini/...` or `claude/...`; fetch/pull only from `origin`. It refuses to run when
    `.git/config` has a `!` alias, `core.fsmonitor`/`hooksPath`/`sshCommand`/`pager`/`editor`,
    `diff.external`, `filter.*`, `include`/`includeIf` (and similar program-running or redirecting
    settings, or an `origin` that isn't this repo), or when `.git/hooks` has a non-`.sample` file.
  - Tests: run `rokit install` once (installs `lune`), then `powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1` (runs the PowerShell tests and all `scripts/tests/*.spec.luau` Luau specs).
  The runner adds the exact
  allow rule and some deny rules to `%USERPROFILE%\.gemini\antigravity-cli\settings.json` (original
  kept as `settings.json.before-drone-catchers`); your other settings stay. The prompt is always read
  from `main`.
- The lead merges every PR, sensitive files included after a sub-agent security review (AGENTS.md "Who merges").
- **Stop everything:** repo variable `AUTOMATION_ENABLED` ≠ `true` stops the cloud Claude and DeepSeek; close the
  `gemini-helper.ps1` window to stop a local Gemini. For one Issue/PR: label `otomasyon-durdur`.
  For one comment: write `#nobot`.

## Setup: cloud Claude (Kosmint, repo admin) — done
1. Settings → Actions → General: "Read and write permissions" + "Allow GitHub Actions to create and
   approve pull requests".
2. Secret `CLAUDE_CODE_OAUTH_TOKEN` (from `claude setup-token`, Kosmint's subscription).
3. Variable `AUTOMATION_ENABLED` = `true`. Optional: `HELPER_CLAUDE_MODEL`,
   `HELPER_CLAUDE_MODEL_STRONG`, `HELPER_MAX_TURNS`.
4. **Helper GitHub App** (done 2026-11-28): secrets `HELPER_APP_ID` + `HELPER_APP_PRIVATE_KEY`. The App is
   installed on this repo only, webhook off; permissions Contents, Issues, Pull requests (read/write),
   Checks, Commit statuses, Metadata (read), **no Workflows**. The cloud helper mints a 1-hour token
   per run (`actions/create-github-app-token`), so its commits, comments and PRs appear as
   `<app-slug>[bot]` and their `pull_request` Checks start **without** "Approve workflows to run".
   Without the secrets it falls back to `GITHUB_TOKEN` (`github-actions[bot]`, Checks need approval).
   The bot is not in the team list, so its own comments never wake a helper.
   Rotate: generate a new private key in the App settings, update the secret, delete the old key.

The Gemini API-key secrets are no longer used: delete `GEMINI_API_KEY_KOSMINT` and
`GEMINI_API_KEY_CAGAN`, and delete the keys in Google AI Studio.

## DeepSeek helper (Kosmint, cloud) — `.github/workflows/deepseek-helper.yml`
**Paused since 2026-12-05:** no `agent:deepseek` Issues are assigned. The rest of this section
describes how it works when a human turns it back on.
**What it gets:**
- lune specs and small client fixes;
- new pure modules: `.luau` files under `scripts/tests/*.spec.luau`, `src/StarterPlayerScripts/` and new files in `src/ReplicatedStorage/Shared/` (not `Config/`).
- Existing shared modules are used by the server, so only the client-side ones listed in `.github/agents/deepseek.md` may change. `copyback.py` enforces this.
The repo is public: everything DeepSeek writes (and its Actions log) is public too.

**Never:**
- Studio or visual work;
- data saving, economy, trade or remote validation;
- server code, `Net.luau` or `Types.luau`;
- `.github/`, `AGENTS.md`, `plan/`.

The lead labels such Issues `agent:deepseek` and assigns them to Kosmint.

**How a run works:**
1. **Route.** It reuses the cloud rules: team members only, `#nobot`, `otomasyon-durdur`, one assignee, one agent label. It also skips while the triggering Issue, its PR or the Daily report (#26) has a team member's `dur` without a later `devam`.
2. **Agent.** OpenCode CLI (`opencode-ai`, pinned by `vars.OPENCODE_VERSION`, default `1.19.6`) runs `opencode run --pure --auto` with the model in `vars.DEEPSEEK_MODEL`.
   - **Since 2026-12-01 that is `deepseek/deepseek-v4-pro`** (the stronger model; a team decision). The first run (#362) went through the proxy without problems.
   - Without the variable the workflow falls back to `deepseek/deepseek-flash` (DeepSeek V4 Flash, the successor of `deepseek-chat`; OpenCode no longer lists the V3 names `deepseek-chat` / `deepseek-reasoner`).
   - The limits stay as they are: `vars.DEEPSEEK_MAX_REQUESTS` (150 per run) and `vars.DEEPSEEK_RUNS_PER_DAY` (8 runs per Issue in 24 h). `model:guclu` jobs still don't go to DeepSeek.
3. **Sandbox.**
   - **Its own user:** the agent runs as a separate Linux user (no sudo), in a copy of the tree without `.git`, inside a transient systemd unit:
     - `NoNewPrivileges`, read-only system, private `/tmp`;
     - the runner's home, D-Bus, systemd and docker sockets hidden, other users' processes invisible;
     - the whole cgroup is killed at the end.
   - **Self-test:** before the agent starts, a check runs inside the same sandbox. It must fail to read the runner's files and to reach the internet or DNS; anything reachable stops the run.
   - **Firewall:** that user can reach only one local port, a proxy (`.github/deepseek/proxy.py`) that runs as another user and holds the key. The agent itself has only a dummy key and no internet.
   - **What the proxy forwards:** only chat completions for the allowed model, up to `vars.DEEPSEEK_MAX_REQUESTS` requests per run (default 150).
   - **Bash:** exactly four fixed commands, `dc-fmt`, `dc-lint`, `dc-test` and `dc-types` (stylua, selene, lune specs, rojo + luau-lsp). They are root-owned wrappers taking no arguments; every other command is refused.
   - **OpenCode:** project config, Claude-compat files, skills, LSP downloads, subagents and web fetch are off.
   - **Source:** tools, OpenCode (root-owned in `/opt`), the prompt and the security scripts all come from `main`, never from the helper branch.
4. **Limits:**
   - `agent.build.steps` = `vars.DEEPSEEK_STEPS` (default 40);
   - `vars.DEEPSEEK_MINUTES` (default 20) wall time;
   - the proxy's request cap;
   - 30 minutes per job;
   - **one DeepSeek run at a time** in the repo;
   - at most `vars.DEEPSEEK_RUNS_PER_DAY` (default 8) runs per Issue in 24 hours.
5. **Publish.** After the run the sandbox is killed. Then the workflow, never the agent:
   - `.github/deepseek/copyback.py` copies back only regular UTF-8 `.luau` files under the allowed paths, with plain names (no human files);
   - the workflow checks the staged paths and scans everything for the key (any hit: nothing is published);
   - it commits (git hooks off) and pushes `deepseek/<issue>-<slug>`;
   - it opens a **draft** PR with `Closes #<issue>`, ready only if the agent says done;
   - it posts the agent's `🤖 DeepSeek:` message with `@` and closing keywords neutralised.
   - **No agent-written code ever runs in a step that holds a token.** The PR's own `Checks` workflow tests it.
6. **The key** exists only in the proxy process (its own user) and in the scan steps. The agent never sees it.

**Setup (Kosmint, repo admin):**
- Secret `DEEPSEEK_CODE_OAUTH_TOKEN` holds the DeepSeek API key (done).
- Set a **spending limit** in the DeepSeek console.
- Optional variables: `DEEPSEEK_MODEL`, `DEEPSEEK_STEPS`, `DEEPSEEK_MINUTES`, `DEEPSEEK_MAX_REQUESTS`,
  `DEEPSEEK_RUNS_PER_DAY`, `OPENCODE_VERSION`.
- Stop: `AUTOMATION_ENABLED` ≠ `true`, or remove the secret.

## Setup: local Gemini helper (Kosmint and Çağan, each on their own PC)
1. Install Git and GitHub CLI, then log in: `gh auth login` (your own GitHub account).
2. Install the Antigravity CLI in PowerShell: `irm https://antigravity.google/cli/install.ps1 | iex`,
   then open a new terminal and check `agy --version`. (The Antigravity app alone is not enough.)
3. Clone the repo into a folder used **only** by this helper, next to (not inside) your own clone:
   `git clone https://github.com/Kosmint/drone-catchers.git drone-catchers-gemini`
4. In that folder run `agy` once: sign in with **Google OAuth** using the Google account that has
   Google AI Pro, trust the folder, then `/quit`.
5. In that folder: `powershell -ExecutionPolicy Bypass -File .\scripts\gemini-helper.ps1`
   It first checks the sign-in, then looks for work. Keep the window open (and the PC awake).
   `-Once` does a single check; `-IntervalMinutes 30` checks more often.
   With Opus for hard Issues and as the automatic fallback when Gemini runs out of quota:
   `powershell -ExecutionPolicy Bypass -File .\scripts\gemini-helper.ps1 -StrongModel "<opus name>" -FallbackModel "<opus name>"`
   (`<opus name>` = the exact name `agy --help` or `/model` lists; leave both out until you know it.)
   `model:guclu` Issues then go straight to Opus. When a run fails with a quota / rate-limit error,
   the same Issue runs once more on the fallback model and helper.log says `fallback: <model>`; if
   that also hits a limit, the round is skipped and retried at the next interval. Once you have seen
   the real quota error text in an `issue<N>-*.log`, set it with `-QuotaPatterns '<regex>'` (add
   `-QuotaOnSuccess` only if agy exits with code 0 on quota errors). Unfinished edits of a skipped
   round are stashed (`git stash list` in the helper clone shows them with the Issue number).
   Logs: `%LOCALAPPDATA%\drone-catchers-gemini\`.
6. Don't edit files in that folder yourself; the helper skips a round if it finds uncommitted changes.

**If agy is blocked:** the log (`issue<N>-*.log`) says `a tool required the "command" permission that
headless mode cannot prompt for`, and helper.log says "blocked by a permission rule". The start-up
check fails the same way. Make sure `scripts/agy-git.ps1` is next to `gemini-helper.ps1` and that
`settings.json` has the `command(powershell -NoProfile ... agy-git.ps1)` allow rule the runner adds.
Do not use `--dangerously-skip-permissions`.

Gemini CLI is not needed; uninstall it if you like (`npm uninstall -g @google/gemini-cli`).

## Lead setup (muhammet842)
- PC on, Roblox Studio open on the place, Claude Code in the repo folder with the Studio MCP.
- Run `/loop 1h Read .github/agents/lead-loop.md and run one cycle.`
- The lead is the bottleneck: if its usage limit runs out, reviews wait. Keep PRs small.

## Humans, every day (30–60 min)
- Look at the pinned "Daily report" Issue.
- Answer `insan-karari` Issues.
- Play PRs labelled `lider-onayi` (the lead's comment has the test steps) and merge the good ones.
  Any of you may merge any PR, your own agent's included.
- Stage gates: look at the gate Issue and write your feedback; no vote is needed. Write `dur` to
  pause the lead, `devam` to let it go on.
