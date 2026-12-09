# Training check-in: traceability and wording audit

Checked on 8 December 2026 against the sources listed at the end. Every source was opened on that date. Quotes are kept short; follow the link for the full text.

The rules live in `godot/planner_rules.gd` (`RULES`, `PROMPT_RULES`). The made-up player evaluation is in `checkin_evaluation.md`.

## Summary

- **Supported by a source:** four of the five warning signs, rule R1 itself, the dose-increase caution flag, the drink tip, the strength tip and the protein tip.
- **Partly supported:** fainting as a warning sign, and the "eat something small" tip.
- **No published basis:** the round counts, round lengths and rest lengths of every session, and the thresholds in R2 to R6 (how many flags lead to rest, light or easier). These are cautious defaults or design choices, as the plan already says.
- **Two wording points for Dean:** the opt-in names two medicines, and the warning-sign message puts the pharmacist and GP before NHS 111, while the MHRA asks for urgent help for two of the signs.

## Traceability

### Warning signs (question 1, rule R1)

| Warning sign on screen | What the source says | Source | Verdict |
| --- | --- | --- | --- |
| Severe tummy pain that will not go away | Pancreatitis: "severe pain in the stomach that radiates to the back and does not go away"; seek urgent medical help | MHRA GLP-1 page; NHS semaglutide; Wegovy SmPC 4.4 | Supported |
| Being sick so much you cannot keep drinks down | "severe or persistent nausea, vomiting or diarrhoea that is preventing you from drinking enough fluids": contact a pharmacist or doctor | MHRA GLP-1 page | Supported |
| Fainting, or dizziness that does not ease | Get help if "you feel dizzy when you stand up and it does not go away". Fainting itself is not named on the medicine pages | NHS dehydration | Partly supported |
| A sudden change in your eyesight | "change in their eyesight, such as sudden blindness": urgently contact a doctor | MHRA GLP-1 page; Wegovy SmPC 4.4; NHS semaglutide | Supported |
| Feeling shaky, sweaty and confused | Low blood sugar symptoms include sweating, shaking and feeling confused; more likely with other diabetes medicines | NHS low blood sugar; NHS semaglutide | Supported |

### Rules

| Rule | When | Outcome | Basis in code | What the sources say | Verdict |
| --- | --- | --- | --- | --- | --- |
| R1 | Any warning sign | No session; pharmacist, GP, NHS 111, 999 | Evidence-based | The signs above call for medical help, urgent for pain and eyesight; NHS semaglutide says call 111 for serious side effects | Supported. See wording point 2 |
| R2 | Very sick, dizzy, or wiped out | Rest | Cautious default | Sickness, tiredness and dizziness are listed side effects; dizziness mostly during dose escalation; take care with machines if dizzy (SmPC 4.7, 4.8) | Consistent with sources. No source says to rest from exercise |
| R3 | Four or more caution flags | Rest | Cautious default | Nothing published | No published basis |
| R4 | Two or three flags, or a little dizzy | Light: 3 × 30 s bag, 60 s rest | Design choice | Nothing published | No published basis |
| R5 | One flag | Easier: 4 × 60 s pads, one level down, 45 s rest | Cautious default | Nothing published | No published basis |
| R6 | No flags | Standard: 6 × 60 s pads, 30 s rest | Design choice | Nothing published | No published basis |

### Caution flags

| Flag | Why it is a flag | Source | Verdict |
| --- | --- | --- | --- |
| Started or went up a dose in the last 2 weeks | Stomach side effects "were most frequently reported during dose escalation"; stomach emptying slows more "at the beginning of treatment and during dose increases" | Wegovy SmPC 4.8; MHRA GLP-1 page | Supported |
| A bit sick | Nausea is very common (43.9% on semaglutide 2.4 mg) and can lead to dehydration | Wegovy SmPC 4.4, 4.8 | Supported as a reason for caution |
| A little dizzy | Dizziness is common, mainly during dose escalation | Wegovy SmPC 4.7, 4.8 | Supported as a reason for caution |
| Low energy | Fatigue is listed as very common | Wegovy SmPC 4.8 | Supported as a reason for caution |
| Not eaten in 4 hours | Exercise without eating is a cause of low blood sugar, mainly with insulin | NHS low blood sugar | Partly supported. The risk applies mainly to insulin and sulfonylurea users |
| Not drunk much | "To avoid dehydration, it is important to drink plenty of fluids" | MHRA GLP-1 page | Supported |

### Tips

| Tip | Source says | Source | Verdict |
| --- | --- | --- | --- |
| Have a drink first and keep one nearby | Drink plenty of fluids; take precautions to avoid fluid depletion | MHRA GLP-1 page; Wegovy SmPC 4.4 | Supported |
| Sip water through the day (rest days) | If you feel sick, start with small sips | NHS dehydration | Supported |
| Eat something small before you start | Smaller, more frequent meals help with symptoms; exercise without eating can lower blood sugar | Joint advisory 2025; NHS low blood sugar | Partly supported. Cautious default |
| Aim for strength exercises on two days this week | "build strength on at least 2 days a week" | UK CMO guidelines | Supported. The 2025 joint advisory asks for three times a week; the tip uses the general UK guideline |
| Have some protein with your next meal | Higher protein targets proposed during weight loss; eat protein first in a meal | Joint advisory 2025 | Supported |

## Wording audit

Every sentence the player can see was checked against the plan's do and do-not list, which follows the MHRA guidance on intended purpose. The sentences are listed by `player_strings()` in `planner_rules.gd` and by `tests/test_wording.gd` for the pages.

| Rule from the plan | How the game meets it | Verdict |
| --- | --- | --- |
| Call it a "training check-in" that adjusts the game session; do not call it treatment support or name a brand | Called "Training check-in" everywhere. No brand names. The opt-in names two medicines by their generic names | Met, with point 1 below |
| Output only game settings and general prompts | Plans are rounds, lengths, rests and four general tips | Met |
| Do not mention dose, injection day, timing or missed doses | Only question 7 mentions a dose, as yes or no. The disclaimer says "It will never tell you to change, skip or time your medication" | Met. The disclaimer mentions timing only to rule it out; owner's call whether to keep it |
| Ask about a dose increase as yes or no only | Question 7 is yes or no | Met |
| Do not store dose amounts or schedules, or give reminders | The log stores the seven answers, the plan and the scores. No amounts, dates of doses or reminders | Met |
| For warning signs, signpost only | The warning page says not to train and names pharmacist, GP, NHS 111 and 999 | Met, with point 2 below |
| Do not name a condition or say what is wrong | Warning signs are described as symptoms. No condition is named on any screen | Met |
| Do not judge weight, alert on it or set targets | Weight is not asked for or stored | Met |
| Say "suggested" and "today's session"; never "safe", "treat", "prevent", "monitor" | Plan page says "Suggested for today" and "Today's session". Automatic scans of all check-in text find none of the banned words | Met |

### Points for Dean

1. **Medicine names in the opt-in.** "If you use a weight-loss or diabetes injection such as semaglutide or tirzepatide..." links the feature to specific medicines, which the MHRA lists as a sign of a medical purpose. Removing the two names keeps the meaning: "If you use a weight-loss or diabetes injection, you can turn on a short check-in before each session."
2. **Order of the warning-sign message.** The MHRA asks for urgent help for severe stomach pain and sudden changes in eyesight. The game says "Speak to your pharmacist or GP, or call NHS 111. Call 999 in an emergency." Putting urgent help first would match the sources better, for example "Get advice today: call NHS 111, or 999 in an emergency. You can also speak to your pharmacist or GP."

Neither has been changed in the code, because both touch wording the plan asked Dean to approve.

## Limits of this check

- The sources were read by the developer, not a clinician. A pharmacist or sports scientist should review the rules if one is available.
- The Mounjaro product information was not rechecked on 8 December; the Wegovy product information was used for frequencies and timing.
- The NHS low blood sugar page was last reviewed in August 2023 and its next review date has passed.

## Sources

Opened on 8 December 2026.

- [GLP-1 medicines for weight loss and diabetes: what you need to know](https://www.gov.uk/government/publications/glp-1-medicines-for-weight-loss-and-diabetes-what-you-need-to-know/glp-1-medicines-for-weight-loss-and-diabetes-what-you-need-to-know), MHRA, updated 23 November 2026
- [Wegovy summary of product characteristics](https://www.medicines.org.uk/emc/product/13803/smpc/print), Novo Nordisk, sections 4.4, 4.7, 4.8
- [Semaglutide](https://www.nhs.uk/medicines/semaglutide/), NHS, reviewed 15 May 2026
- [Low blood sugar (hypoglycaemia)](https://www.nhs.uk/conditions/low-blood-sugar-hypoglycaemia/), NHS, reviewed 3 August 2023
- [Dehydration](https://www.nhs.uk/conditions/dehydration/), NHS, reviewed 1 May 2026
- [Physical activity for adults and older adults](https://www.gov.uk/government/publications/physical-activity-guidelines-adults-and-older-adults/physical-activity-for-adults-and-older-adults-19-and-over-text-of-the-infographic), UK Chief Medical Officers, updated 16 July 2026
- [Nutritional priorities to support GLP-1 therapy for obesity: a joint advisory](https://pmc.ncbi.nlm.nih.gov/articles/PMC12304835/), Mozaffarian et al., Obesity, 2025
