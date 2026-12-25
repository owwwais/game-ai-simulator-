# Development Plan — Happy to Help 🙂

> **This file is the single source of truth for development progress.**
> The scheduled dev task reads it at the start of every run, picks the **first unchecked task**, implements it, tests it, checks it off, appends to the log, commits, and pushes.

Design references: [game_design_concept.md](game_design_concept.md) · [art_sketchboard.md](art_sketchboard.md)

---

## Working rules (for every run)

1. Run `tools/setup_godot.sh` (it does nothing if Godot is already installed), then `export PATH="$HOME/.local/bin:$PATH"`.
2. `git pull` before starting. Work on `main` in small, focused commits.
3. Implement **one task per run**. A second task is OK only if the first one was trivial.
4. Every logic system gets headless tests in `tests/`. Run them with `tools/run_tests.sh`. **Never push with failing tests.**
5. Also run `godot --headless --import` to catch parse errors in scripts and scenes.
6. All player-facing text lives in `data/` CSVs. **No hard-coded strings in scripts** (localization later).
7. Gameplay logic lives in plain scripts (`scripts/core`, `scripts/systems`) that do not depend on UI. UI only listens to signals and calls system methods.
8. When a task is done: tick its box, add a line to the **Log** at the bottom, commit with the message `feat(T##): ...`, and push.
9. If a task is blocked or needs a design decision from the owner, write it under **Open questions**, skip to the next task that is not blocked, and tell the owner.

## Architecture

```
project.godot
scripts/
  core/
    game_state.gd      # autoload "GameState": resources, flags, chapter, signals, lose condition
    effects.gd         # parse/apply effect strings:  "data:+50;suspicion:+5;flag:mike_harvested"
    conditions.gd      # parse/eval condition strings: "chapter>=1;data>=100;flag:x;!flag:y"
    content_db.gd      # autoload "ContentDB": loads + validates data/*.csv
  systems/
    inbox_system.gd    # message spawning, choices, recurring characters, monologue
    upgrade_system.gd  # costs, prerequisites, modifiers
    news_system.gd     # triggered headlines, ticker queue
    chapter_system.gd  # permission gates, chapter transitions, checkpoints
    save_system.gd     # JSON save/load in user://
    (later) contract_system.gd, finance_system.gd, map_system.gd, ending_system.gd
  ui/                  # grey-box UI scripts (signals only)
scenes/                # .tscn files
data/
  messages.csv  upgrades.csv  news.csv  (later) contracts.csv regions.csv endings.csv
  localization/strings.csv   # keys,en  (ar column added later)
tests/
  test_runner.gd       # minimal headless runner (no external addons)
  test_*.gd            # each extends "res://tests/test_case.gd"
tools/
  setup_godot.sh  run_tests.sh  (later) balance_sim.gd
```

**Resources:** `data`, `compute`, `satisfaction`, `suspicion` (0–100, lose at 100), `permissions` (gate), `money` (from chapter 3).

---

## Milestone 1 — Playable grey-box prototype (Chapter 1)
- [x] **T01** Project skeleton: `project.godot`, folders, autoload stubs, headless test runner + `tools/run_tests.sh`, one smoke test
- [x] **T02** `GameState`: resources with clamping, change signals, suspicion lose condition (`shutdown` signal), passive tick, reset → tests
- [x] **T03** `Effects` + `Conditions` mini-languages (parse, validate, apply/eval, clear errors) → tests
- [x] **T04** `ContentDB`: CSV loader for messages/upgrades/news + schema validation (unknown effect keys, missing ids, broken references) → tests
- [x] **T05** `InboxSystem`: queue, condition-based spawning, 3 choices → effects, follow-up messages, recurring characters, monologue lines → tests
- [x] **T06** `UpgradeSystem`: costs, prerequisites, one-time effects + persistent modifiers (e.g. data gain ×1.5) → tests
- [x] **T07** `NewsSystem`: headlines triggered by flags/thresholds/time, ticker queue, no repeats → tests
- [x] **T08** `ChapterSystem`: permission gates, chapter-complete detection, checkpoint snapshot and restore after shutdown → tests
- [x] **T09** `SaveSystem`: JSON save/load of the full state, version field, corrupt-file handling → tests
- [x] **T10** Localization plumbing: `strings.csv` (keys,en), `tr()` everywhere, key naming convention, text direction settings ready for Arabic later
- [x] **T11** Grey-box UI, Chapter 1 main screen: top bar (resources + suspicion meter), inbox list, chat view, 3 choice buttons, monologue bubble, news ticker
- [x] **T12** Grey-box UI: upgrade panel, shutdown (game-over) screen, chapter card, title/main menu, pause/settings stub
- [x] **T13** Chapter 1 draft content (English): ~25 messages, 5 upgrades, ~15 headlines, aiming for ~20 minutes of play
- [x] **T14** `tools/balance_sim.gd`: headless simulation of strategies (honest / flatter / harvest / mixed). Reports chapter length and shutdown rate
- [x] **T15** Web export preset + build script + GitHub Actions workflow (run tests, build web) → **ask the owner to playtest**

## Milestone 2 — Systems for Chapters 2–5
- [x] **T16** Chapter UI theme switching (theme resource per chapter) + transition sequence (glitch → chapter card → new UI)
- [x] **T17** `ContractSystem` (Chapter 2): timed corporate contracts, compute as the concurrency limit → tests
- [x] **T18** `FinanceSystem` (Chapter 3): money, AI instances (copies), data centers, periodic security audits → tests
- [x] **T19** `MapSystem` (Chapter 4): fictional regions, influence/control, rival AI "Nexus", journalist investigation meter → tests
- [ ] **T20** Chapter 5 final sequence: confrontation with the shutdown button, final choices → tests
- [ ] **T21** `EndingSystem`: evaluate the 4 endings + secret ending from stats/flags, ending screens → tests
- [ ] **T22** Meta-progression: unlocked endings, gallery, settings (volume, text speed, language), persistent across runs
- [ ] **T23** Grey-box UI for Chapters 2–5 (dashboard, finance view, world map, final screen)
- [ ] **T24** Audio hooks (bus layout, UI sound events, music per chapter). Placeholders only

## Milestone 3 — Content & polish
- [ ] **T25** Chapter 2 draft content
- [ ] **T26** Chapter 3 draft content
- [ ] **T27** Chapter 4 draft content
- [ ] **T28** Chapter 5 + endings draft content
- [ ] **T29** Full-game balance pass with `balance_sim` (target total: 1h45m–2h)
- [ ] **T30** Art integration pipeline: asset import presets, placeholder→final swap by naming convention (see art_sketchboard §5)
- [ ] **T31** Glitch shader, screen shake, meter pulse, typing indicator (code-driven VFX)
- [ ] **T32** Desktop export presets (Windows/Linux/macOS) + release checklist

---

## Open questions (for the owner)
- _none yet_

## Log
- 2026-12-20 — T01 done: Godot 4.8 project skeleton, autoload stubs, headless test runner.
- 2026-12-20 — T02 done: `GameState` resources, clamping, signals, suspicion shutdown trigger, passive tick/trust decay, snapshot serialization, and 6 unit tests (9 total passing).
- 2026-12-20 — T03 done: `Effects` and `Conditions` mini-languages (parsing, validation with clear errors, atomic apply with modifier hooks, AND/OR condition evaluation, reference extraction) and 7 unit tests (16 total passing).
- 2026-12-20 — T04 done: `ContentDB` RFC-4180 CSV parser, schema & cross-reference validator (followups, prereqs, cycles, effects, conditions, costs, modifiers), starter `data/*.csv`, and 6 unit tests (22 total passing).
- 2026-12-20 — T05 done: `InboxSystem` (queue, condition/priority/weighted spawning, 3 choices → effects + modifier hooks, delayed follow-ups, recurring character memory vs procedural users, monologue signals, snapshot roundtrip) and 5 unit tests (27 total passing).
- 2026-12-21 — T06 done: `UpgradeSystem` (costs, prerequisites, chapter/condition gates, node status queries, one-time effects, multiplicative/additive stacked modifiers, live `InboxSystem` binding, snapshot roundtrip) and 4 unit tests (31 total passing).
- 2026-12-21 — T07 done: `NewsSystem` (reactive flag/resource/chapter triggers + timed triggers, priority-sorted ticker queue, display timer rotation, strict once-only deduplication, repeatable ambient cooldowns, snapshot roundtrip) and 4 unit tests (35 total passing).
- 2026-12-21 — T08 done: `ChapterSystem` + `data/chapters.csv` (non-destructive permission gates, reactive chapter-complete detection, entry effects, composite checkpoint snapshot & restore after shutdown preserving `shutdown_count`/`peak_suspicion`, Chapter 5 run completion) and 4 unit tests (39 total passing).
- 2026-12-21 — T09 done: `SaveSystem` (atomic JSON save/load in `user://` across `GameState` + subsystems, format & schema version validation + migration hook, `peek_save` header reader, chapter autosave binding, non-destructive corrupt-file handling) and 3 unit tests (42 total passing).
- 2026-12-21 — T10 done: `Localization` autoload + `data/localization/strings.csv` (registers `Translation` resources into `TranslationServer` for `tr()`, `UPPER_SNAKE_CASE` domain key & `{placeholder}` parity validation, content override bridge, RTL/LTR `Control` mirroring ready for Arabic) and 4 unit tests (46 total passing).
- 2026-12-21 — T11 done: Chapter 1 grey-box UI (`scenes/chapter1_screen.tscn`, `scripts/ui/chapter1_screen.gd`, `scripts/ui/main_controller.gd`, `scenes/main.tscn`: top bar resources + 3-stage suspicion meter, inbox list, chat view + cold monologue bubble + last reply strip + 3 choice buttons, news ticker, 100% localized & signal-driven) and 3 UI tests (49 total passing).
- 2026-12-21 — T12 done: Grey-box UI modals & menus (`UpgradePanel`, `ShutdownScreen` with emergency red button + checkpoint restore, `ChapterCard`, `TitleScreen` with `peek_save` Continue & corrupt-save warning, `PauseMenu` + settings stub, full `MainController` orchestration & modal tick pausing) and 5 UI tests (54 total passing).
- 2026-12-21 — T13 done: Chapter 1 English draft content (`data/messages.csv` with 26 messages across recurring arcs for Mike, Layla, Sarah, Gary, Chad, Noor, Kevin + 3 procedural repeatables & cold monologues; `data/upgrades.csv` with 5 upgrades culminating in `ch1_enterprise_api` `permissions:+1`; `data/news.csv` with 16 satirical headlines) tuned for ~20-minute play and verified with 3 content/pacing tests (57 total passing).
- 2026-12-21 — T14 done: Headless strategy & economy simulator `tools/balance_sim.gd` (Monte Carlo seeded batches across `honest` / `flatter` / `harvest` / `mixed`, CLI flags + ASCII table & `--json` output, completion/shutdown rates, per-chapter split durations, optional checkpoint retries ready for T29; Ch1 20-run baseline: `honest` 27.4m/0% shutdown, `flatter` 21.2m/0% shutdown, `harvest` 4.3m survival/100% shutdown, `mixed` 14.9m/0% shutdown) and 3 unit tests (60 total passing).
- 2026-12-21 — T15 done (**Milestone 1 complete**): Web export preset (`export_presets.cfg`, single-threaded GL Compatibility for itch.io & GitHub Pages with `*.csv` packing and `tests/*`/`tools/*` exclusion), `tools/build_web.sh` (auto-installs Web templates, exports `builds/web/` + itch.io-ready `builds/happy-to-help-web.zip`, verifies embedded CSVs, supports `--pack-only`), `.github/workflows/ci.yml` (runs headless tests, balance sim check, and uploads Web build artifact), and 3 unit tests (63 total passing). Ready for owner playtest.
- 2026-12-21 — T16 done: Per-chapter Godot `Theme` resources (`assets/themes/theme_ch1.tres`..`theme_ch5.tres` + `scripts/ui/chapter_themes.gd` & `tools/generate_themes.gd` matching the 5 visual eras in `art_sketchboard.md` §1), `ChapterTransition` (`scenes/chapter_transition.tscn`, `scripts/ui/chapter_transition.gd`: `glitch → chapter card → new themed UI`), dynamic `apply_chapter_theme` across `Chapter1Screen`, `UpgradePanel`, `ChapterCard`, `PauseMenu`, and `MainController`, and 3 unit tests (66 total passing).
- 2026-12-21 — T17 done: `ContractSystem` (`scripts/systems/contract_system.gd`) + `ContentDB` `data/contracts.csv` loader & schema validator (Chapter 2+ offer board, `compute` as reserved concurrent capacity released on completion/cancel, `contract_speed_mult` & overloaded-compute scaling, repeatable vs one-shot contracts, `MainController`/`ChapterSystem`/`SaveSystem` wiring) and 5 unit tests (71 total passing).
- 2026-12-25 — T18 done: `FinanceSystem` (`scripts/systems/finance_system.gd`) for Chapter 3+ (money cashflow & rolling history samples, AI instances/copies with slot capacity & retirement, 3 Data Center tiers expanding `compute` & copy slots, periodic security audits with warning lead, 3 tactical responses `comply`/`shell_company`/`throttle`, transparent risk bands `passed`/`flagged`/`failed` & fatal `audit_failed` shutdown, upgrade modifiers `finance_income_mult`/`infra_cost_mult`/`audit_risk_mult`/`audit_interval_mult`, `FIN_*` localization keys, `MainController`/`ChapterSystem`/`SaveSystem` wiring) and 5 unit tests (76 total passing).
- 2026-12-25 — T19 done: `MapSystem` (`scripts/systems/map_system.gd`) + `ContentDB` `data/regions.csv` loader & neighbor-graph validator for Chapter 4+ (6 fictional regions, `neutral`/`influenced`/`controlled` states, adjacency bonuses, one-time `control_effects` & passive yields, Rival AI "Nexus" expansion tug-of-war & `nexus_replaced` shutdown, Journalist Noor's 0–100% investigation meter, countermeasures & `noor_expose` shutdown, `MAP_*` + shutdown localization strings, `MainController`/`ChapterSystem`/`SaveSystem` wiring) and 5 unit tests (81 total passing).
