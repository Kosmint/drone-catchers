# Drone Catchers: rules for every AI agent

Read this file first. It applies to all agents (Claude, Gemini, others) and to humans working with them.
`CLAUDE.md` and `GEMINI.md` only add each agent's role on top of these rules.

Roblox game **Drone Catchers** (placeId 75170479657945, universeId 10778873502). A kid-friendly
collection/farm game: a rocket carries a drone up through sky layers, the player catches creatures
with a beam, brings them home and earns from them.

Start every session by reading `plan/README.md` and `plan/PROGRESS.md`. The plan lives in `plan/`:
`00_GAME_DESIGN`, `01_ARCHITECTURE`, `02_CONTENT`, `03_ART_AND_AUDIO`, `STAGES`, `PROGRESS`.

## Team and roles
- **Humans:** Kosmint (repo owner), muhammet842 and Çağan (`Cagan2112`). All three play the game,
  give feedback and may merge pull requests. The lead merges every PR itself ("Who merges" below).
- **Lead agent ("boss"):** the Claude session run by **muhammet842**. Plans stages, splits work
  into GitHub Issues, assigns each Issue to one person, reviews every PR, keeps `plan/PROGRESS.md`
  current, owns the Roblox Studio session by default.
- **Helper agents:** **Kosmint**'s Claude, and the Gemini helpers of Kosmint and Çağan (active
  again since the evening of 2026-12-04, decided by muhammet842). Kosmint's **DeepSeek** helper is
  **paused** since 2026-12-05 (muhammet842: no new DeepSeek work); its workflow stays in place, but
  the lead assigns it nothing until a human says otherwise. Helpers
  (and any other agent) take one Issue at a time, work on their own branch, open a PR, answer review comments.
  They do not change the plan or stage status on their own.

**Which one am I?** Run `gh api user --jq .login` (or ask your human). `muhammet842` → you are the
lead. Anyone else → you are a helper. If unsure, act as a helper. The DeepSeek helper has no `gh`:
its workflow prompt (`.github/agents/deepseek.md`) tells it that it is a helper.

## Issues: who takes what
- The lead assigns **every Issue to exactly one person** (GitHub assignee) and gives it one agent
  label: `agent:claude`, `agent:deepseek` or `agent:gemini`.
- A helper takes **only** Issues assigned to its own human **and** carrying its own agent label.
  Find them with (Gemini uses `--label agent:gemini`):
  `gh issue list --assignee @me --label agent:claude`
  `@me` is the GitHub account your `gh` is logged in as, i.e. your human. Never take an unassigned
  Issue or one assigned to someone else, and never change the assignee yourself.
- One Issue at a time. Comment "taking this" on the Issue before you start.
- **What DeepSeek gets** (paused since 2026-12-05, see "Team and roles"; this applies only if a
  human turns it back on. `agent:deepseek`, Kosmint only): lune specs, small client fixes and new
  pure modules (`scripts/tests/*.spec.luau`, `src/StarterPlayerScripts/`, new files in
  `src/ReplicatedStorage/Shared/`; of the existing shared modules only the client-side ones listed
  in `.github/agents/deepseek.md`).
  **Never** Studio work, visual work, data saving, economy, trade or remote validation (the human
  files below, and anything security-related). Its workflow drops changes outside those paths.
- **Stuck?** Comment on the Issue: what is blocked, why, and what you already tried. Then stop and
  wait for the lead's answer; don't work around it or start another Issue.

## Working rules
1. **Stages move on without a vote** (decided 2026-11-28). When a stage's work is done and passes its
   gate checks, the lead posts a gate Issue (summary + screenshots) for the humans and starts the
   next stage. Any human can pause this: write `dur` on the gate Issue or the Daily report (or add
   `otomasyon-durdur`). The lead then starts nothing new until a human writes `devam`.
2. Work **step by step**. After each step, check it actually works (playtest / console / screenshot)
   and ask: *would a player find this appealing?* If not, improve it before moving on.
3. **Don't loop.** If the same approach fails twice, stop: find the root cause, try a different
   approach, or read the Roblox docs. If still blocked, say what is blocked and why in the Issue/PR
   and wait for the lead.
4. Quality over speed. No scuffed models, no placeholder visuals left behind without being tracked
   in `plan/PROGRESS.md` ("Placeholders to replace"; helpers list them in the PR, the lead adds them).
5. Stage gates are checked by the lead: playtest, clean console, screenshots on PC and phone, and
   *would a player find this appealing?* Human feedback on a gate Issue becomes Issues, even after
   the next stage has started.
6. **Original content only.** Style inspiration is fine; copying assets, characters or a specific
   existing game is not.

## Git workflow (main is protected)
- Never push to `main`. One Issue = one branch = one PR.
- Branch names: `<agent>/<issue-number>-<short-name>`, e.g. `gemini/12-beam-vfx`, `claude/15-hud`.
- Small, focused PRs. Fill in the PR template, link the Issue (`Closes #12`), add screenshots for
  anything visual and say whether it was tested in Studio.
- Claude reviews. Fix review comments on the same branch.
- **Any of the three humans may merge any PR**, including a PR from their own agent (decided
  2026-11-28). Merge when the lead has reviewed it and the `Checks` run is green.

### Who merges (decided 2026-12-04 by muhammet842: the lead merges everything)
**The lead merges every PR** (`gh pr merge <n> --merge`), helper PRs and its own, including PRs
that touch sensitive files. Humans are never asked to merge; they may still merge, and may revert
anything they don't like. Helpers never merge. The lead merges when **all** of these hold:
- `Checks` is green and `mergeStateStatus` is `CLEAN`;
- the lead reviewed it and tested it in Studio (the `lider-onayi` conditions); for the lead's own
  PRs, a separate sub-agent also reviewed it independently;
- if it touches a **sensitive file**, a separate sub-agent also did a security review (remote
  validation, data loss, duplication, economy exploits) and found nothing open. Sensitive files:
  - anything under `.github/` (workflows, agent instructions);
  - `AGENTS.md`, `CLAUDE.md`, `GEMINI.md`, `AUTOMATION.md`, `plan/STAGES.md`;
  - `Shared/Net.luau` (remote definitions);
  - `DataService` and anything that saves data (trade included);
  - economy, coins, purchases (`EconomyService`, `UpgradeService`, `EconomyRules`,
    `Config/Market`, …);
  - server services that validate remotes (anti-cheat): `ExpeditionService`, `AscentService`,
    `HazardRules`, …;
- nobody wrote `dur` (a `dur` stops merges too).

The report lists everything the lead merged under its own heading, sensitive-file PRs marked, so
humans can see and revert.
- Don't commit secrets, `.rbxl` place files or `.claude/settings.local.json`.
- **Only the lead edits `plan/PROGRESS.md`** (one small PR after work merges). Helpers never touch it:
  parallel PRs that each add a line there conflict with each other.

## Roblox Studio: one agent at a time
The live game is in Roblox Studio (Team Create).
- **Only one agent drives the Studio MCP at a time.** Studio work (scenery, uploads, playtests)
  belongs to whoever holds an Issue labelled `studio`. Others edit files only.
- Code that only lives in Studio (not in `src/`): `ReplicatedStorage.Assets`, `ReplicatedStorage.Inputs`,
  Workspace scenery. Don't delete them. (Remotes are created at runtime by `Net.init()`.)

## Rojo: `src/` is the source of truth for scripts
Rojo (version pinned in `rokit.toml`) live-syncs `src/` into the place. It manages only the script
folders in `default.project.json` (`ReplicatedStorage.Shared`, `ServerScriptService.ServerMain` +
`Services`, `StarterPlayerScripts.ClientMain` + `Controllers`); everything else stays in Team Create.
- **Never edit scripts in Studio.** Change the `.luau` file; a Studio edit is overwritten on the next sync.
- **Only the lead syncs into the Team Create place**, from its own clone (`rojo serve`, then
  Connect in the Rojo plugin). The project only connects to place 75170479657945 (`servePlaceIds`).
  The lead keeps that clone on `main`, switches to a PR branch only to test it, then back to `main`.
- **Helpers and humans test on a local copy:** in Studio, File → Download a Copy, open the `.rbxl`,
  run your own `rojo serve` and Connect to that copy. Never connect to the Team Create place, and
  never commit the `.rbxl`.
- New script = new file under a mapped folder (`.server.luau` / `.client.luau` / `.luau`). `.luau`
  files are stored with LF (`.gitattributes`).

## Project facts agents keep getting wrong
- Flight is 2.5D: the drone moves on an X/Y plane at `Balance.flight.origin` (20000, 100, 0), seen by a
  fixed side camera (FOV 35, 62 studs visible vertically). **0.1 studs = 1 demo unit.**
- Chapter 1 zones (200 studs each): **Low Sky** 0–200, **Sunset Heights** 200–400, **Edge of Space**
  400–600. There is no Storm Layer.
- Flight look = the approved browser demo: flat low-poly 2D sky and clouds (`SkyController`,
  art from `art/demo_sky.py`, asset ids in `Config/SkyArt`).
- Server is authoritative (ExpeditionService validates catches). Never trust the client; validate
  every remote argument (see `src/ReplicatedStorage/Shared/Net.luau`).
- Debug commands (Studio/owner only) via `ReplicatedStorage.Remotes.DebugCommand`:
  `engine <1-30>`, `drone "<stat> <lvl>"`, `cooldown`, `coins`, `reset`, `dump`.

## Studio MCP quirks
- The place has **no PlayerModule**: never `WaitForChild("PlayerModule")`.
- `execute_luau` runs in a separate VM: `require` gives fresh module copies, not the running game's
  state. Inspect instances instead. Studio's HttpService can't reach localhost.
- Launch a test flight by clicking `LocalPlayer.PlayerGui.HUD.Base.Launch` (gamepad keys don't fire
  Input Action bindings from the MCP).
- SurfaceGui art gets washed out by tone mapping; the zone presets add CC saturation/contrast for it.
- PowerShell 5.1 mangles UTF-8: use .NET `ReadAllText`/`WriteAllText` with UTF-8 (no BOM).

## End of a work session
Commit on your branch, open/update the PR, and save the place if you changed Studio. The lead also
updates `plan/PROGRESS.md` and puts the synced clone back on `main` first.

## Automation
Helpers run unattended: assigning an Issue, or a comment or review on it, wakes the right helper.
Kosmint's Claude runs in GitHub Actions and starts at once (Kosmint's DeepSeek also runs there but
is paused since 2026-12-05). The Gemini helpers
(`scripts/gemini-helper.ps1` on Kosmint's and Çağan's PCs) check every hour; they were paused on
2026-12-04 and are active again since that evening (decided by muhammet842). The lead gives
self-contained client/UI work to the Geminis and Kosmint's Claude, server and joined-up work to
Kosmint's Claude, and pure modules and specs to the Geminis or Kosmint's Claude. When a helper's
queue is longer than 3 Issues, the extra work goes to the other helpers first; the lead takes work
itself only when every helper's queue is full. The lead's own work is Studio work, stage contracts,
gate checks and end-to-end tests (`.github/agents/lead-loop.md` "Token budget").
Everyone uses their own subscription; DeepSeek (paused) is the one pay-per-use API key (Kosmint's). The lead runs locally on a loop. Labels `soru`, `insan-karari`,
`lider-onayi`, `otomasyon-durdur` and the `#nobot` comment marker are explained in `AUTOMATION.md`.
Helpers follow `.github/agents/helper.md` (DeepSeek: `.github/agents/deepseek.md`); the lead's cycle
is `.github/agents/lead-loop.md`.
