# Training check-in

The full reference for the opt-in training check-in (the GLP-1 exercise planner). The [README](../README.md) has the quick version. Evidence: [checkin_evaluation.md](checkin_evaluation.md) and [checkin_traceability.md](checkin_traceability.md).


The training check-in is an optional page for players who use a weight-loss or diabetes injection (the GLP-1 medicines, such as semaglutide or tirzepatide). Before training, the player answers seven questions about how they feel today, and a small table of rules suggests a session of rounds and rests, a rest day, or a message to speak to a pharmacist or GP. A suggested session then runs by itself on timers, so the player can stand back from the computer.

It is off until the player turns it on. Nothing about it appears in the game except "C check-in" in the key hints, and a player who never presses C is never asked anything. `planner_rules.gd` holds the questions, the rules and the wording of the first page and of every suggestion and tip. `pages.gd` shows the pages, `session.gd` runs the session and writes the log, and `store.gd` reads and writes the two files.

## How to use it

1. Start the game as usual. No tracker is needed to look at the pages.
2. Press C when no round is running. In Hands, Techniques and Pads that means before a round or after one. In Free bag it works at any time.
3. The first time, a page explains what the check-in is. Press Enter to turn it on, or Esc to close the page and leave it off.
4. The check-in page opens with four choices: "Start check-in", "My history", "Delete my history" and "Turn check-in off". "Start check-in" is already underlined. Press Enter.
5. Answer the seven questions. Press the number next to an answer, or move with Up and Down and press Enter. Nothing is underlined at first, so Enter alone cannot answer for you. Backspace goes back one question. Esc cancels, and the answers given so far are thrown away.
6. Read the suggestion. It is one of: today's session, a session a bit easier, a session kept light, "Rest today", or "Please do not train today" with who to speak to. Up to two tips are shown under it.
7. If a session is suggested, press Enter to start it, or Esc to close the page and play freely. A rest day and the "Please do not train today" page cannot be started. Enter does nothing on them and Esc closes them.
8. A session starts with a "Get ready" page that counts down 5 seconds. Then each round is played, with a rest page between rounds that counts down and shows the score of the round just played. The top line shows "Session", the round number and the mode in place of the mode names. The bell rings at the start and end of every round.
9. During a rest, Space skips the rest of it. At any point Esc stops the session. A round that is stopped is still counted, as not completed.
10. The last page shows the total score and how many rounds were completed. Enter or Esc closes it, and the game goes back to the mode and pad difficulty it had before the session.

"My history" lists the last 8 check-ins, newest first, one line each: the date and time, the kind of session suggested, and how many rounds were played and the score, or "played freely instead" when a suggested session was not started. Esc or Backspace goes back.

Pressing C again later opens the check-in page directly. From there the check-in can be turned off again, which brings back the first page the next time C is pressed. Turning it off does not delete the history.

## Keys on each page

While a check-in page is open or a session is running, Tab and 1 2 3 do nothing, Space only skips a rest, and Esc closes the page or stops the session. Esc does not quit the game there. F still switches full screen. The punch keys and the tracker only work during the rounds of a session.

| Page | Keys |
| --- | --- |
| First page (turn on) | Enter turns the check-in on. Esc closes. |
| Check-in page | Up and Down move. Enter chooses. Esc closes. After choosing "Delete my history": Enter deletes, Esc keeps. |
| My history | Esc or Backspace goes back to the check-in page. |
| Question | 1 to 4 answer (as many numbers as there are answers). Up and Down move, Enter answers with the underlined one. Backspace goes back. Esc cancels. |
| Suggestion with a session | Enter starts the session. Esc closes and returns to ordinary play. |
| Rest day, or "Please do not train today" | Esc closes. |
| Get ready | Esc stops the session. |
| Round | Punch keys and arrow keys as usual. Esc stops the session. |
| Rest | Space skips the rest. Esc stops the session. |
| Last page | Enter or Esc closes. |

## The questions

| No. | Question | Answers, best first |
| --- | --- | --- |
| 1 | Do you have any of these today? Severe tummy pain that will not go away. Being sick so much you cannot keep drinks down. Fainting, or dizziness that does not ease. A sudden change in your eyesight. Feeling shaky, sweaty and confused. | None of these. Yes, one or more. |
| 2 | How is your energy? | Good. OK. Low. Wiped out. |
| 3 | Do you feel sick? | No. A bit. Yes, or I have been sick today. |
| 4 | Do you feel dizzy or light-headed? | No. A little. Yes. |
| 5 | Have you eaten in the last 4 hours? | Yes. No. |
| 6 | Have you had plenty to drink today? | Yes. Not much. |
| 7 | Did you start your injection, or go up a dose, in the last 2 weeks? | No. Yes. |

Six of the answers are "caution flags", the mild problems: low energy, feeling a bit sick, a little dizzy, not eaten, not had much to drink, and "yes" to question 7. The serious answers (a warning sign, being sick, dizzy, wiped out) are not flags. They are dealt with by rules R1 and R2 before the flags are counted.

## The rules

The first rule that matches wins. This table is the `RULES` constant in `planner_rules.gd`. The "usual level" is the pad difficulty that was set when the check-in was answered (medium unless changed with 1 2 3).

| Rule | When | Outcome | Basis |
| --- | --- | --- | --- |
| R1 | Any warning sign | No session. The page says to speak to a pharmacist or GP, or call NHS 111, and to call 999 in an emergency. | Evidence-based |
| R2 | Has been sick or feels very sick, or is dizzy, or is wiped out | Rest: no session today | Cautious default |
| R3 | Four or more caution flags | Rest: no session today | Cautious default |
| R4 | Two or three caution flags, or a little dizzy | Light: 3 rounds of 30 seconds on the heavy bag, 60 seconds rest | Design choice |
| R5 | Exactly one caution flag | Easier: 4 rounds of 60 seconds on the pads, one level easier, 45 seconds rest | Cautious default |
| R6 | No caution flags | Standard: 6 rounds of 60 seconds on the pads at the usual level, 30 seconds rest | Design choice |

A little dizzy gives the light session even when it is the only flag, because pad work asks for slips. In R5 a player who is already on easy stays on easy, and the page says "at the easiest level". The heavy bag rounds of the light session are Free bag with a timer: no prompts, every punch counts.

At most two tips are shown, taken in this order. This table is the `PROMPT_RULES` constant with the sentences from the `PROMPT_` constants.

| Tip | When | What the player reads | Basis |
| --- | --- | --- | --- |
| P1 | Not had much to drink, or feels sick, or started or went up in the last 2 weeks. Never with a warning sign. | "Have a drink first and keep one nearby." On a rest day: "Sip water through the day." | Evidence-based |
| P2 | Not eaten in the last 4 hours, and there is a session | "Eat something small before you start." | Cautious default |
| P3 | Standard or easier session | "Aim for strength exercises on two days this week." | Evidence-based (general) |
| P4 | Any session with rounds | "Have some protein with your next meal." | Evidence-based (consensus) |

The tips are shown on the suggestion page. The first is repeated on the "Get ready" page and the second on the rest pages. The protein tip is shown on the last page if no earlier page of the session showed it. With a warning sign no tip is shown at all, so that nothing on the page reads as advice about the warning sign.

Of the 576 possible sets of answers, 288 give R1, 192 give R2, 28 give R3, 57 give R4, 9 give R5 and 2 give R6. `test_planner.gd` prints this table.

## What the rules are based on

The check-in asks how the player feels and never asks when they inject. The header of `planner_rules.gd` gives the reason: no published evidence was found for a day-by-day pattern after an injection, so a calendar would have been invented. Each rule is marked with one of three labels. "Evidence-based" means a published source says it, and the sources named in that header are the MHRA guidance on GLP-1 medicines, the Wegovy and Mounjaro product information, the NHS pages on dehydration and low blood sugar, the UK Chief Medical Officers' physical activity guidelines and the 2025 joint advisory on nutrition with GLP-1 therapy. They cover the warning signs in question 1, the drink, strength and protein tips, and the fact that side effects are more likely when starting or going up, which is why question 7 exists. "Cautious default" means no source gives a number, so the rule errs towards doing less. "Design choice" means it was picked to fit the game, with no health claim behind it. The round counts, round lengths and rest lengths have no published basis. Only the direction is supported: feel worse, do less. The check-in has not been tested with people who use these medicines and has not been reviewed by a clinician.

`docs/checkin_traceability.md` goes through every warning sign, rule, caution flag and tip with the source it rests on, each source opened and checked on 8 December 2026, and audits every sentence on screen against the wording rules. Four of the five warning signs are supported directly; fainting is only partly supported. It raises two wording points for the supervisor that have not been changed in the code: the first page names two medicines, and the warning-sign page puts the pharmacist and GP before NHS 111, while the MHRA asks for urgent help for severe stomach pain and sudden changes in eyesight.

## What is stored and where

Two plain text files are written, and only on this computer. `store.gd` has no network code.

| File | Contents | Written when |
| --- | --- | --- |
| `settings.json` | Whether the check-in is turned on, and the date it was last turned on | The check-in is turned on or off |
| `sessions.jsonl` | One line of JSON for each snapshot of a check-in: the seven answers, the suggestion, each round played and how it ended | The player leaves the suggestion page, after every round, and when the session ends |

Nothing is written while the questions are being answered, so a cancelled check-in leaves no trace. A session is written again after each round with the same `id`, and a reader keeps the last line for each `id` (`load_sessions` in `store.gd` does this). A session that is cut short therefore still has a true record. Each record says how it ended in `ended_by`: `finished`, `stopped` (Esc during the session), `declined` (Esc on a suggested session), `rest`, `see_professional`, or `quit` (the window was closed part way through).

The files are in Godot's user data folder, `user://`. The project does not set a custom folder, so for this project (named "Muay Thai Prototype" in `project.godot`) it is:

| System | Folder |
| --- | --- |
| macOS | `~/Library/Application Support/Godot/app_userdata/Muay Thai Prototype/` |
| Windows | `%APPDATA%\Godot\app_userdata\Muay Thai Prototype\` |
| Linux | `~/.local/share/godot/app_userdata/Muay Thai Prototype/` |

The check-in page also shows the folder in full. Godot keeps its own `logs` and `shader_cache` folders in the same place.

One line of `sessions.jsonl`, from a light session that was played to the end with no punches thrown:

```json
{"accepted":true,"answers":{"dizzy":"none","dose_up":"no","drunk":"yes","eaten":"yes","energy":"low","nausea":"bit","warning":"none"},"ended":"2026-12-07T17:15:47","ended_by":"finished","id":"2026-12-07T17:15:20-266","plan":{"kind":"light","prompts":["Have a drink first and keep one nearby.","Have some protein with your next meal."],"rest_seconds":60,"rounds":[{"level":0,"mode":"free","seconds":30},{"level":0,"mode":"free","seconds":30},{"level":0,"mode":"free","seconds":30}],"rule":"R4"},"rounds":[{"completed":true,"level":0,"mode":"free","score":0,"seconds_done":30,"seconds_planned":30},{"completed":true,"level":0,"mode":"free","score":0,"seconds_done":30,"seconds_planned":30},{"completed":true,"level":0,"mode":"free","score":0,"seconds_done":30,"seconds_planned":30}],"rounds_completed":3,"score":0,"started":"2026-12-07T17:15:20","v":1}
```

To delete the history, press C, move down to "Delete my history", press Enter, and press Enter again when asked. That removes `sessions.jsonl`. `settings.json` stays, because it only says whether the check-in is on. Both files can also be deleted by hand from the folder above, with the game closed.

## What it is not

It is not a medical product and it gives no medical advice. It knows nothing about the player beyond the seven answers of the day. It never asks about and never advises on dose amounts, when a medicine is taken, or changing a medicine. The one question that mentions a dose is a yes or no question whose "yes" can only make the session easier. It does not try to say what is wrong with the player. With a warning sign it does one thing: it says who to speak to. The rules for wording are written at the top of `planner_rules.gd`, with the reason for them: as that header puts it, UK medical device guidance counts software with a medical purpose as a medical device, and a disclaimer does not undo that.

## Tests

The rules and the storage have their own tests, which run without a window, a tracker or a camera. From the project root, where `godot` stands for the Godot 4 program:

```
godot --headless --path godot --script res://tests/test_planner.gd
godot --headless --path godot --script res://tests/test_store.gd
godot --headless --path godot --script res://tests/test_wording.gd
```

They should end with "All 26 tests passed", "All 13 tests passed" and "All 6 tests passed". The exit code is the number of failures. If Godot has never opened the project and the scripts are not found, run `godot --headless --path godot --import` once first.

`test_planner.gd` checks `planner_rules.gd`. The table is small enough to check every one of the 576 combinations of answers and not a sample. It proves that there are exactly 576, that every one gives a complete plan, that a warning sign gives R1 whatever the other answers are, that every rule is reached, and that the rounds, levels and rests of each kind of plan are the ones in the table above. The most important check is that a worse answer never gives a harder session: for every combination, every question and every worse answer to that question, the new plan is no harder than the old one. It also checks that there are never more than two tips, that the `RULES` and `PROMPT_RULES` tables describe every rule the code applies, and the wording: no sentence in `planner_rules.gd` that the player can read contains a banned word (`BANNED_WORDS`, with question 7 and one line of the first page as the only named exceptions), an exclamation mark, an em dash or an en dash. `test_wording.gd` does the same for the text written in `pages.gd` and `session.gd`: the key hints, page headings and history lines. It reads those files and checks every piece of text in quotes that holds a space for the banned words, medicine names, exclamation marks, long dashes and sentence case.

`test_store.gd` checks `store.gd`: defaults when there is no file, saving and loading, numbers coming back from JSON as whole numbers where they should, a damaged settings file or a damaged line being survived, the last snapshot of each session being the one kept, appending not wiping earlier lines, deleting, and a saved session read back as a line of the history page. It works in a temporary folder inside `user://` and removes it at the end, so it does not touch real settings or history.

## Evaluation with made-up players

```
godot --headless --path godot --script res://tests/eval_players.gd -- --out=../docs/checkin_evaluation.md
```

This runs six invented players through 28 days of check-ins each: a stable user, a new starter, two dose increases, a run of bad days, poor eating and drinking, and two warning-sign days. Each player's usual day, any stretches (such as days 1 to 14 after starting) and single unusual days are written in the script with the outcome expected for them, worked out from the player's story. The script compares the rules with those expectations day by day, counts how often each rule and tip is used, and writes the result to `docs/checkin_evaluation.md`. It exits with the number of problems: a day that does not match, or a rule or tip used on fewer than two days.

On 8 December 2026 the rules matched on all 168 days and every rule and tip was used at least twice. That shows the rules do what the design intends for these stories. It does not show the design is right for real people, because the expected outcomes come from the same design. None of the players is a real person; real check-ins would be health data and need ethics approval.

## Test arguments

These go after `--` on the Godot command line, like `--mode=` and `--autostart`. They are for demonstrations, screenshots and automatic runs.

| Argument | Use |
| --- | --- |
| `--data-dir=<folder>` | Read and write `settings.json` and `sessions.jsonl` in this folder and not in `user://`. Use it for any demonstration, so real history is not touched. |
| `--checkin=<answers>` | Skip the pages and run a check-in with these answers. A session is started at once. A rest day or a warning sign is logged and nothing starts. |
| `--page=<name>` | Open one page for a screenshot: `optin`, `home`, `history`, `question1` to `question7`, or `plan:<answers>`. The page is a preview and cannot save, delete or start anything. |
| `--fast` | Run the game clock 8 times faster. |
| `--quit-when-done` | Quit when the session reaches its last page, or at once if there is no session to run. |
| `--mode=hands`, `--mode=techniques`, `--mode=pads` | Start in that mode. |
| `--autostart` | Start a round at once (not in Free bag). |

`<answers>` is the seven answers in question order, separated by commas, using these words: `none` or `yes`, then `good`, `ok`, `low` or `wiped`, then `none`, `bit` or `bad`, then `none`, `little` or `yes`, then `yes` or `no`, then `yes` or `little`, then `no` or `yes`. For example, a standard session played at 8 times speed with a throwaway data folder:

```
godot --path godot -- --data-dir=/tmp/checkin_demo --checkin=none,good,none,none,yes,yes,no --fast --quit-when-done
```

When a check-in ends, a line starting `SESSION RESULT` is printed to Godot's output, for example `SESSION RESULT: kind=standard rule=R6 rounds=6/6 score=0 ended_by=finished`. Every round of a session also prints its usual `ROUND RESULT` line.
