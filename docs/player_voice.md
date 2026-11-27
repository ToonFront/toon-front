---
id: 202611-toon-front-player-voice
title: "Toon Front: what players say, the voice behind the fun rubric"
type: note
domain: personal
tags: [godot, game, fun-project, research, playtest]
status: active
created: '2026-11-24'
updated: '2026-11-25'
source: 'research-funvoice-2, 2026-11-24 (corpus and draft of research-funvoice-1)'
related: [202611-toon-front-fun-rubric]
parent: ''
---

# What players say: the voice behind the fun rubric

research-funvoice-2, 2026-11-24, from the corpus and draft of research-funvoice-1. Rubric: `fun_rubric.md`.
Score of today's build: `score_today.md`.

## The corpus, and how to read the numbers

- 10,151 unique statements: YouTube comments 9,585 (about 75 videos, 39 search topics), Steam reviews 566 (11 games).
  32 game labels. Read only, no accounts. Rebuild: `python3 -I tools/corpus.py raw .`
- **Count** = keyword hits for a theme (`theme_counts.json`, or a narrower pattern named in the line). MEASURED as hits.
- **[k/20]** = on-topic share of 20 seeded random hits (`tools/sample20.py`; rules: `weights_k.tsv`). [x %] = older 8-12 sample.
- **Likes** = YouTube comment likes. Steam rows carry no likes. YouTube dates are "N years ago", so about-dates.
- **12-15** = how strong the claim is for players aged 12-15 today. Most young evidence is adults remembering school.
- Quotes are verbatim and under 15 words; "..." marks a cut.

## 1. What was fun in the moment

**Someone else's failure is the laugh: a scream, a fall, the physics' timing.** chaos_laugh 181 [13/20]; physics 17 [12/17].
- "so terrifying yet so hilarious at the same time" (Lethal Company, 18,000) https://www.youtube.com/watch?v=aLCN3V3p7yg&lc=UgwHnl8ocyigTDg04nB4AaABAg
- "Even the physics in this game has some comedic timing." (880) https://www.youtube.com/watch?v=aLCN3V3p7yg&lc=UgxBWibOHQEKPGr1U6J4AaABAg
- "Remember the days when u would laugh if u die." (Fortnite, 433) https://www.youtube.com/watch?v=ImmkRevZZ5c&lc=Ugxoeyq6w9Q5oyOSIDJ4AaABAg
- 12-15: medium. The same pattern in many games; the Fortnite line comes from players who were children then.

**Simple, casual, no sweats: the whole friend group can play.** casual 69 [60 %]; simple_pickup 73 [9/20].
- "simple enough to get my entire friend group to play" (Knockout City, 25) https://www.youtube.com/watch?v=QaDNEOzbsS4&lc=UgxK8u7kQB2SoDNgzYp4AaABAg
- "there were no sweats ... there wasn't 20 million items on the market" (Krunker, 3) https://www.youtube.com/watch?v=j-ru92oao4Y&lc=UgyMw7O-iLdIkIUsCgZ4AaABAg
- 12-15: medium. Krunker is a school-browser game; the statement looks back.

## 2. What they shared

**A shared clip is timing, a scream and a reaction, not kill skill.** share_clip 120 [13/20 about clips; most are
viewers of one Lethal Company compilation, not makers]. The 16 clip statements over 60 likes all praise timing, a
scream, chaos or a calm reaction. None praises a kill streak.
- "the timing, the cutoff scream, the absolute unlucky timing. Comedic Gold." (2,600) https://www.youtube.com/watch?v=aLCN3V3p7yg&lc=UgzbravvvCkk5tGEAat4AaABAg
- "The absolute chill state of this man while staring down death" (4,400) https://www.youtube.com/watch?v=aLCN3V3p7yg&lc=UgyJFWPq-vvwRxMX4nR4AaABAg
- "that smack sound cracked me up so hard" (Helldivers 2, 5) https://www.youtube.com/watch?v=qn60ZW4yB_A&lc=UgyExIxAFz2kvpDCwCt4AaABAg
- 12-15: weak. One compilation dominates, its audience is older, and TikTok and Shorts were not reached.

**A kill on a bot has no status in a clip.** 2 direct statements; bots_fake_hidden 13; "real players/people" 51.
- "when I hit a clip I go from happy to sad" (Marvel Rivals, 50) https://www.youtube.com/watch?v=MjnL4-Iclts&lc=Ugz-LqHsM30N8-ot8nd4AaABAg
- "Not that impressive, they're all bots." (Smash Karts, 20) https://www.youtube.com/watch?v=IjiSZ8gEQnw&lc=UgzndfGHDFZBf3ZefCd4AaABAg
- 12-15: medium in direction, weak in count. Smash Karts is a browser game with a young audience. What the clip should show instead: `score_today.md`, decision (a).

**Children made their own videos on weak machines.** 1 clear statement.
- "I used to make videos of it using an old normal laptop" (Roblox Arsenal, 26) https://www.youtube.com/watch?v=R4oRWh8aPEk&lc=UgzENqAd5iwCIRJ6-oB4AaABAg
- 12-15: weak in count, on point in fit (Roblox, 2020).

## 3. What they remember years later

**Friends, after school.** fun_friends 162 [13/20]; age_school 99 [12/20]. The strongest memory theme.
- "We didn't know we where making memories we only knew we where having fun" (Fortnite, 7,500) https://www.youtube.com/watch?v=ImmkRevZZ5c&lc=Ugyifm-6xueTpfZBZYh4AaABAg
- "i came home from school and played fortnite with my friends" (300) https://www.youtube.com/watch?v=ImmkRevZZ5c&lc=UgzOZiZrGIEbG92HjC54AaABAg
- "playing until midnight with 8+ friends" (PvZ Garden Warfare, 18) https://www.youtube.com/watch?v=6zxSAvkf9pE&lc=Ugy4BbjuR2C4scllYSV4AaABAg
- "I miss hopping on with my friends after school" (Rec Room, Steam) https://steamcommunity.com/profiles/76561199513023846/recommended/471710/
- 12-15: the strongest claim for the age band, though it looks back: these players were about 10-15 then.

**School computers and weak laptops.** age_school 99; device and browser words 40.
- "This is the perfect game to play at school" (Venge.io, 149) https://www.youtube.com/watch?v=Em4mBtSWwQM&lc=UgwToCXHVP6JLqmUgZB4AaABAg
- "so popular on the school computers they banned it" (Venge.io, 6) https://www.youtube.com/watch?v=Em4mBtSWwQM&lc=Ugzo2MGgs0uoJyDh_Jt4AaABAg
- 12-15: strong in fit (browser, school), but it looks back.

**The early, simple era.** simple_early 27; nostalgia 574 [90 %, but I searched nostalgia videos].
- "when 2 kills was considered a lot of kills" (Fortnite, 440) https://www.youtube.com/watch?v=ImmkRevZZ5c&lc=Ugz79aRQymaZ65SgtI14AaABAg
- "normal kids playing a good fps game in roblox" (Phantom Forces, 171) https://www.youtube.com/watch?v=JBSY4pz3Xto&lc=UgwRnhbYLvulonvKeOh4AaABAg
- 12-15: medium.

**One line, one sound.** music and menu 58 [5/20]; streak words 48 [14/20].
- "When he said "your majesty" ... i actually felt a WAVE of nostalgia" (PvZ Garden Warfare, 62) https://www.youtube.com/watch?v=JAXBL9tnl3U&lc=UgwoEdcqH6P60aRg_mV4AaABAg
- "MONSTER KILL ... Always give me the chills" (Unreal Tournament, 735) https://www.youtube.com/watch?v=MwxjYFqP35A&lc=Ugzo4A9b2rtnak6Tzzh4AaABAg
- 12-15: medium. One UT fan: "I was like 12 or 13" (37) https://www.youtube.com/watch?v=MwxjYFqP35A&lc=UgztEAFHI74D4SVUR7h4AaABAg

**A place, not a level.** map words 21 (thin).
- "It felt like a place." (Rec Room, Steam, 5,669 hours) https://steamcommunity.com/id/PizzaPieOhSoNice/recommended/471710/
- 12-15: medium. Rec Room skews young: "I was 10 during the time" https://steamcommunity.com/profiles/76561199742608789/recommended/471710/

## 4. Why they quit, and why games died

**Nobody knew it existed, and it looked like nothing.** quit_marketing_identity 88 [14/20].
- "didn't even know this game came out until everyone started talking" (Concord, 9,800) https://www.youtube.com/watch?v=llTHKy4iFAw&lc=UgwYWO8Q7VZ-CXFqFrJ4AaABAg
- "forgettable, bland" (Concord, 4,100) https://www.youtube.com/watch?v=llTHKy4iFAw&lc=UgwJYkTH1IFap35Q7qN4AaABAg
- 12-15: weak (an adult AAA audience). The lesson still holds: an identity you read at a glance.

**A wall before play: price, paywall, login.** money 116 [16/20]; fun_free 128 [15/20].
- "died as soon as they took it off steam and added the epic login" (Fall Guys, 2,100) https://www.youtube.com/watch?v=Gnvcq3W5Mqk&lc=UgxB8gVB8kvWAR3awZZ4AaABAg
- "then it went behind the 20 dollar paywall" (Knockout City, 447) https://www.youtube.com/watch?v=QaDNEOzbsS4&lc=Ugz5whuokQeaWjNw5jd4AaABAg
- 12-15: medium. Fall Guys was a family game ("I used to play this with my nephew", 82).

**Stomped, never winning.** quit_sweats_skillgap 149 [9/20].
- "I could NEVER win a single game" (Fall Guys, 202) https://www.youtube.com/watch?v=Gnvcq3W5Mqk&lc=UgzGJceNg9RORFvfPdp4AaABAg
- "the cycle of getting stomped, put in a bot lobby" (Marvel Rivals, 600) https://www.youtube.com/watch?v=0_DKx3JpY3o&lc=UgyGUXW4C8xDsEp3Cc94AaABAg
- 12-15: medium.

**Too much: items, mechanics, grind.** grind 131 [30 %, a weak keyword]; cheaters 101; empty servers 128 [70 %].
- "I just hate how complicated the game got." (Roblox BedWars, 89) https://www.youtube.com/watch?v=m8UTnnN2c7c&lc=UgzbiwOs7BOxaoukGxR4AaABAg
- "me and my friends all agree hackers ruined the game" (Roblox BedWars, 5) https://www.youtube.com/watch?v=m8UTnnN2c7c&lc=UgyR2NUdCew1WGOIfu94AaABAg
- 12-15: medium (BedWars has a young audience). Cheaters and empty servers are server problems, not rubric items.

## 5. Voices: the announcer, and what that means for the commander

**Loved when it escalates with the player's deed and is acted.** voice_announcer 307 [17/20]; streak words 48 [14/20].
- "20 kills in a row and the announcer just says "HOLY SHIT"" (Halo, 3,800) https://www.youtube.com/watch?v=Jb92rBEGoj0&lc=Ugw_ck4cdrThDjyCHWt4AaABAg
- "I really want the halo announcer to say "I quit"" (215) https://www.youtube.com/watch?v=Jb92rBEGoj0&lc=UgyHOjGfOCx38PkKAxF4AaABAg
- "The announcer's acting is incredible" (TF2, 585) https://www.youtube.com/watch?v=6v-NgOjU3mA&lc=UgwGJqG_D8e1Xa-9iRN4AaABAg
- "makes me feel like I'm actually tuning in for a show" (Splatoon, 327) https://www.youtube.com/watch?v=9S23z4v0vGs&lc=UgzMRsbHUynpC7_ThpV4AaABAg
- The top step players want is the voice losing its composure. For 12-15 it must be a clean line ("I quit").
- 12-15: medium. UT and Halo fans are adults remembering their teens; Splatoon skews young.

**Hated when a few lines repeat.** repeat words 18 [4/18]; annoying or mute 82 [5/20]; direct mute requests 5.
- "where they only had 3 lines" (Borderlands, Claptrap, 3,400) https://www.youtube.com/watch?v=K3R3iBwGTKA&lc=UgyVqTHYadgjR98V6th4AaABAg
- "make the game better because of the jokes" (840) https://www.youtube.com/watch?v=K3R3iBwGTKA&lc=UgzxHs0JQERT8NwhXYJ4AaABAg
- 12-15: weak to medium. Mute evidence is thin: fans of a voice watch videos about it, and haters do not.

**No loved announcer names the player.** UT, Halo and TF2 name the deed ("Monster kill"). 0 statements ask to be
named. This supports main's decision (b): name by role or callsign, and let the deed be the star.

## 6. Bots

**Labelled, opt-in or offline bots are fine; hidden bots are a betrayal.** bots 463 [19/20; on Steam, TF2 "bots" are
cheat bots, a confound]; bots_fake_hidden 13.
- "the fact that they're hiding the bots is crazy" (Marvel Rivals, 394) https://www.youtube.com/watch?v=MjnL4-Iclts&lc=UgyI1f4Zp01ty3hO9KF4AaABAg
- "if i wanted bot lobbies, i'd go to vs ai" (1,300) https://www.youtube.com/watch?v=0_DKx3JpY3o&lc=Ugx4a9y2NDBM6Ins8xt4AaABAg
- "The one thing I liked the most about GW2 is the offline capabilities." (PvZ, 168) https://www.youtube.com/watch?v=6zxSAvkf9pE&lc=UgzN0tN7Mr4-YhwkcBN4AaABAg
- 12-15: medium. A bot lobby after a loss feels patronising: "the Rivals devs think I'm a toddler" (277) https://www.youtube.com/watch?v=0_DKx3JpY3o&lc=UgykFCe5LXqCNsHuniF4AaABAg

**Players spot bots by tells, and generated names make humans look like bots.** bot-name tells 29 [18/20] (23 in the first count).
- "the bots never have lord icons, use default skins" (Marvel Rivals, 452) https://www.youtube.com/watch?v=MjnL4-Iclts&lc=UgxhS33xXjJ_9QdqZiV4AaABAg
- auto-generated names "made me feel less like I was playing ... with other real people" (Fall Guys, 863) https://www.youtube.com/watch?v=Gnvcq3W5Mqk&lc=UgxzHCfwhFAzCeIAjGl4AaABAg
- 12-15: medium. Humans need a mark bots never have (rubric D5).

## 7. Camera and clutter

**Clutter that hides the fight drives players out.** cam_clutter 72 [18/20], nearly all from one Marvel Rivals video.
- "Readability isnt the name of the game" (847) https://www.youtube.com/watch?v=DBaYr5Asoy8&lc=Ugzf667L_vPJ2A4RnsN4AaABAg
- "being able to see through the chaos is a skill gap" (1,100) https://www.youtube.com/watch?v=DBaYr5Asoy8&lc=UgxYiaRhxSGsX58e26t4AaABAg
- 12-15: weak (one adult-skewing game).

## Gaps and biases

- **Reddit** not reachable: 403 to curl, blocked for the fetch tool, no reddit.com results in search. No Reddit quotes.
- **CrazyGames, Poki, Common Sense kid reviews**: comments load in the browser, not reachable. TikTok not tried.
  These are where 12-15s write today, so the band's present voice is mostly missing.
- **Own-view statements**: third-person 13 hits [3/13: it adds clutter], none on one's body blocking aim; the own-view blocker rests on measurement.
- **Age**: 86 statements carry an age cue, nearly all adults remembering school. A present-day pattern finds 16; most
  are a parent, an uncle or a joke ("he loved how wacky it was", Rumbleverse, 6,
  https://www.youtube.com/watch?v=vn-ClZN7vek&lc=UgyFqY_EaXxfU66tnSt4AaABAg).
- **Thin sources**: Battlefield Heroes 18 statements (EA forums 403). Steam pages ignore paging: 50-70 reviews a game.
- **Selection**: I chose the videos, so announcer, bots, nostalgia and clutter are high partly by choice.
  Precision on 20 random hits: 4/18 (repeat words) and 3/13 (third-person) up to 19/20 (bots); custom servers 25 % (old).
- **Likes** reward early and funny comments. A high-like comment is a popular view, not a measured share of players.
