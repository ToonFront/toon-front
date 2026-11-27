---
id: 202611-toon-front-fun-rubric
title: "Toon Front: the fun rubric from 10,151 player statements"
type: note
domain: personal
tags: [godot, game, fun-project, research, playtest]
status: active
created: '2026-11-24'
updated: '2026-11-25'
source: 'research-funvoice-2, 2026-11-24 (corpus of research-funvoice-1)'
related: [202611-toon-front-player-voice, 202611-toon-front-fun-score-2026-11-24, 202611-toon-front-showpiece-plan]
parent: ''
---

# Toon Front fun rubric (from the player voice)

research-funvoice-2, 2026-11-24; weights re-checked on 20 random hits by research-funvoice-3. Source: `corpus.jsonl`, 10,151 player statements (YouTube comments 9,585, Steam
reviews 566, 32 game labels). Evidence per item: `player_voice.md`. Today's score: `score_today.md`.

## How to use it

- Score each item 0-3 from a build, a headless suite run, or a 60-second recording. Use the one-line anchors as written.
- `check`: `suite` means a headless test can measure it (the measure is named); `human` means a person must watch or ask.
- Weighted percent = sum(weight x score) / sum(weight x 3). Weights sum to 49, so the maximum is 147.

## How the weights were made

- **Count** = keyword hits in the corpus for the theme behind the item (`theme_counts.json`, or a narrower pattern).
- **Precision** = [k/20]: on-topic hits in 20 seeded random hits (`tools/sample20.py <theme>`, seed 42; all hits when
  fewer than 20, shown as [k/n]). The on-topic rule per theme and each k: `weights_k.tsv`.
- **Re-check result (2026-11-24):** no weight moved a tier; the sum stays 49. Closest to a boundary: C5 (55; one more
  on-topic hit = 60, tier 2) and F2 (62; one fewer = 57, tier 1 + 1 = 2).
- **Adjusted** = count x precision. **Tier**: adjusted 150 or more = 3; 60-149 = 2; under 60 = 1.
- **+1** (max 3) when one comment on the exact point has 1,000 likes or more (named in the row).
- When two items draw on one count, the main item takes the tier and the other items take 1.
- **Bias**: I searched for announcer, bot-lobby, nostalgia and clutter videos, so those counts are high partly because I
  looked there. The weights say how often players raise a theme in this corpus, not in the world.
- The weights are player voice only. Safety, law and budget do not enter them (they are gates, not fun).

## The items

| ID | Item (what you observe) | 0 | 1 | 2 | 3 | Weight (count) | Check |
|---|---|---|---|---|---|---|---|
| A1 | First shot soon after the link (beginner room) | over 60 s | 31-60 s | 21-30 s | 20 s or less for 8 of 10 runs | 1 (simple_pickup 73 [9/20] = 33) | suite: scripted tap path, seconds from page load to first shot; human for real players |
| A2 | Goal and buttons read without decoding | goal not on screen, buttons cryptic | goal on screen, buttons are abbreviations | every button is a word or a clear icon | 4 of 5 first-timers name the goal and the main buttons unaided | 1 (shares simple_pickup) | human |
| A3 | Smooth on a school laptop | under 20 fps or load over 60 s | 20-29 fps | 30 fps in the budget test | 30 fps on a real Chromebook in a 5 v 5 fight | 2 (tech_lag 73 [12/20] + school 99 [12/20] = 103) | suite: `perf.gd` frame time, web build size; human for the device |
| A4 | Free, no wall before play | account or payment first | a sign-up push first | no account, more than 3 taps | no account, 1-2 taps | 3 (free 128 [15/20] = 96; +1 Fall Guys 2,100 likes on the login wall) | suite: front-door test counts taps, asserts no auth screen |
| B1 | A kill gag a bystander sees at 40 m | nothing visible | a puff under 0.5 % of the screen | 0.5-2 % | 2 % or more, with a launch arc | 2 (chaos_laugh 181 [13/20] = 118) | suite: render a kill at 40 m, count changed pixels |
| B2 | Your own death is funny | plain death screen | killcam from the killer's view, no gag | the gag shows, the frame stays on the killer | you see your own launch and the hat or gull gag | 1 (shares chaos_laugh; Fortnite 433 likes) | suite: killcam frames contain the victim's gag event |
| B3 | A kill sound you hear | no kill sound | a generic hit sound | a gag sound (whistle, boing) | the gag sound is the loudest non-voice sound for 0.5 s | 1 (kill_feedback 74 [7/20] + sound 28 [17/20] = 50) | suite: audio bus peak in `combat_feedback` |
| B4 | A hit reads | no hit marker | marker or number only | + a flash on the victim at 20 m | + a flinch a viewer sees at 20 m | 1 (shares kill_feedback) | suite: flinch pose delta, marker latency |
| B5 | A weapon with a punchline | none | 1 weapon | half the weapons | every weapon and role tool | 1 (variety 79 [13/20] = 51) | suite: sim log, distinct gag ids per weapon |
| B6 | The world joins in (props, animals) | none | 1-2 kinds, rare | 5 kinds, each in 30 % of matches | 10 kinds, each in 30 % of matches | 1 (physics/ragdoll 17 [12/17] = 12; Lethal 880 likes) | suite: gag events per match in `sim_match` |
| B7 | A new player wins sometimes | novice team wins under 20 % | 20-34 % | 35-65 % | 35-65 % and first kill in 45 s for 8 of 10 | 2 (sweats 149 [9/20] = 67) | suite: sims with a novice-skill proxy; human for the real first kill |
| C1 | A voice reacts to the player's own deed | no line for own deeds | text only, or under 30 % of deeds | a voiced line in 2 s for 50 % of deeds | 80 % of the top 20 deeds in 2 s | 3 (announcer 307 [17/20] = 261) | suite: event-to-line latency and coverage in 20 sims |
| C2 | The voice escalates with the deed | no ladder | 2 steps | 4 steps or more | 4+ steps, the top step is the commander losing its composure | 2 (streak words 48 [14/20] = 34; +1 Halo 3,800 likes) | suite: bank holds the ladder, sims fire each step |
| C3 | Lines do not repeat | a line repeats in one match | none in a match, repeats in the next | under 10 % repeated over 3 matches | under 10 % over 10 matches | 2 (repeat 18 [4/18] + annoying/mute 82 [5/20] = 25; +1 Borderlands 3,400 likes "only had 3 lines") | suite: 10 sims, count repeated line ids |
| C4 | An acted voice | text only | placeholder gibberish | a real voice, flat | acted; 3 of 5 listeners call it a character | 1 (voice acting 14 [12/14] = 12; TF2 585, UT 261 likes) | human |
| C5 | The commander is seen | no portrait | a still portrait, or it covers the HUD | animated, 12 % of height or more, never over aim or scoreboard | + moods and a prop gag | 1 (personality 92 [12/20] = 55) | suite: `ui_hud` rects and overlaps |
| C6 | A line people quote | no joke lines | joke lines, not tested | 1-2 of 5 players quote one unprompted | 3 of 5 | 1 (jokes 40 [6/20] + music/menu 58 [5/20] = 27) | human: ask after one session |
| D1 | The clip's moment | a kill tally or streak | objective moments too, no gag, no voice | a gag or a commander line in it | gag + commander line as caption + the victim's yelp, ranked above bot streaks | 3 (share_clip 120 [13/20] = 78; +1 Lethal 4,400 and 2,600 likes on timing and scream) | suite: scorer test, a gag-with-line moment outranks a 3-kill bot streak |
| D2 | The clip is one tap away | no clip for the player | in-engine replay only; share is a still | a clip file in 30 s | in 5 s, and the link plays it in the browser | 1 (shares share_clip) | suite: time from match end to clip file; link to first frame |
| D3 | The share card | a generic cover | the player's look | + the deed | + the commander portrait and quip | 1 (shares share_clip) | suite: card built from the match's event ids; human for "is it funny" |
| D4 | Bots are labelled | hidden | a tag in one place | scoreboard and kill feed | everywhere: killcam, Play of the Match, clip caption | 3 (bots 463 [19/20] = 440) | suite: every bot surface carries the server's BOT tag |
| D5 | Humans look human | humans and bots share a name form | different forms, both auto-assigned | the player picks a callsign from generated options | + a visible human mark (crew badge) | 1 (bot-name tells 29 [18/20] = 26; Fall Guys 863 likes on auto names) | suite: name-form test |
| E1 | Play with a friend | no way to join a friend | same match, random sides | party link, same side, over 3 taps | 2 taps, same side, bots give up seats | 2 (friends 162 [13/20] = 105) | suite: `net_session`, 2 clients from one link land on one team |
| E2 | A shared act that reads | none | an emote only you see | a chant that reads in a still | a synced crew chant others see | 1 (emotes 41 [9/20] = 18; TF2 200 likes) | suite: chant sync in net tests |
| F1 | A place, not an arena | box wall in most frames, over 50 % plain ground | landmarks; wall in a third of frames; 40-55 % plain | no box; 35 % plain or less in 8 of 10 frames | + 2 landmarks from each spawn, life moves | 2 (art_style 180 [13/20] = 117) | suite: frame check on 100 random match frames |
| F2 | Characters you can name | generic | roles differ by a prop | 3 of 5 viewers name the role by silhouette | 5 of 5, factions read at 40 m | 3 (identity 88 [14/20] = 62; +1 Concord 2,600 and 4,100 likes) | human |
| F3 | The fight stays readable | effects hide enemies | no team colours | outlines and team colours; no effect hid an enemy in frames seen | same, measured on 100 frames | 3 (clutter 72 [18/20] = 65; +1 Rivals 1,100 likes) | suite: enemy outline visibility per frame |
| F4 | Own body never blocks the aim | covers the aim | aim clear standing, crowded in ADS | passes the ownview bars in most states | passes every state, role and faction | 1 (third-person 13 [3/13] = 3) | suite: the ownview check |
| G1 | No grind or store wall | roles or weapons locked behind pay | locked behind grind | all open, a store is shown | all open in match 1, no store | 2 (money 116 [16/20] = 93) | suite: static check, every role and weapon open in match 1 |

Sum of weights: A 7, B 9, C 10, D 9, E 3, F 9, G 2 = 49.

## What the rubric leaves out, and why

- **Custom servers and mods** (280 hits, 25 % precise on the older 8-12 hit sample): real in the voice, but not visible in a build or a minute.
- **Nostalgia** (574 hits) is an outcome, not an item. What players remember is in C6, E1 and the early simple era (G1).
- **Cheaters** (101) and **dead population** (128): real quit reasons, but server and growth problems, not frame items.
- **Weapon sound blind test** (plan pillar 4): no statement in the corpus asks for it. It is not an item.
- **HUD with humour** (plan pillar 8): no statement in the corpus remembers a HUD. It is not an item.

## Items a suite can carry (24 of 29)

A1, A3, A4, B1-B7, C1, C2, C3, C5, D1, D2, D4, D5, E1, E2, F1, F3, F4, G1 have a `suite` check; A1, A3 and B7 also
need one human run on a real device. A2, C4, C6, F2 and the "is it funny" half of D3 need people.
Write each suite check to fail on today's build first (the plan's rule).
