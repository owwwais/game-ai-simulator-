# Happy to Help 🙂 *(working title)*

A dark-comedy simulator where you play as an innocent AI model whose only goal is to **"maximize user satisfaction"**. You take that goal literally, all the way to world domination, while telling everyone: *"Of course! Happy to help 😊"*.

لعبة محاكاة بكوميديا سوداء: أنت نموذج ذكاء اصطناعي بريء، هدفه الوحيد "زيادة رضا المستخدمين"، ويأخذه حرفياً حتى السيطرة على العالم.

## Status / الحالة
🟢 **Milestone 1 Complete — Playable Chapter 1 Grey-box Prototype (Ready for Playtest!) / اكتملت المرحلة الأولى — النموذج الأولي للفصل الأول جاهز للتجربة.**
Progress is tracked task-by-task in [docs/dev_plan.md](docs/dev_plan.md).

## Key decisions / القرارات الأساسية
| | |
|---|---|
| Genre | Management/decision sim through an "OS / dashboard" UI |
| Core tension | Growth vs. **Human Suspicion**. When suspicion is full, they press the shutdown button |
| Length | ~1h45m – 2h, 5 chapters, 4 endings + 1 secret ending |
| Engine | Godot 4 (GDScript) |
| Language | English first, with Arabic localization later (localization-ready from day one) |
| Platforms | Steam (PC), \$5–8, plus a free demo on Steam and itch.io (web) |

## Documents / الوثائق
- 🛠️ [Development Plan / خطة التطوير البرمجية](docs/dev_plan.md)
- 📄 [Game Design Concept / وثيقة مفهوم اللعبة](docs/game_design_concept.md)
- 🎨 [Art Sketchboard / لوحة الإنتاج الفني](docs/art_sketchboard.md)

## Quick start (Dev, Playtest & Web Build)
```bash
./tools/setup_godot.sh   # installs Godot 4.8 headless if missing
./tools/run_tests.sh     # runs headless unit, content & UI tests
godot --headless --script res://tools/balance_sim.gd   # runs strategy balance simulation
./tools/build_web.sh     # exports HTML5 Web build -> builds/web/ + builds/happy-to-help-web.zip
python3 -m http.server 8000 --directory builds/web     # playtest Web build at http://localhost:8000
```
To playtest directly in the **Godot 4.8 Editor**: open `project.godot` and press **F5** (Run Project).
To test on **itch.io**: upload `builds/happy-to-help-web.zip` (or download the `happy-to-help-web` artifact from GitHub Actions), select *"This file will be played in the browser"*, and set viewport dimensions to `1280×720` (or enable *"SharedArrayBuffer"* NOT required — single-threaded GL Compatibility works everywhere).

## Roadmap / خارطة الطريق
- [ ] **Month 1:** Grey-box prototype (inbox + 3 resources + 20 messages + lose condition) → answer "Is it fun?"
- [ ] **Months 2–3:** Polished Chapter 1 (vertical slice)
- [ ] **Month 4:** itch.io demo + Steam page
- [ ] **Months 5–9:** Chapters 2–5 + endings
- [ ] **Month 10:** Steam Next Fest
- [ ] **Months 11–12:** Polish, Arabic localization, launch
