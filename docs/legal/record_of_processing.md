---
id: 202611-toon-front-record-of-processing
title: "Toon Front: record of processing (GDPR Art 30)"
type: note
domain: personal
tags: [godot, game, fun-project, privacy, legal]
status: active
created: '2026-11-25'
updated: '2026-11-25'
source: 'research/2026-11-23/legal_posture_memo.md sections 1, 3 and 4; gate L answers, 2026-11-25'
related: [202611-toon-front-net, 202611-toon-front-playtest-kit]
parent: ''
---

# Toon Front: record of processing

GDPR Art 30. The under-250 exemption does not apply: the match server runs every day, so the processing is not
occasional (Art 30(5)). Research-based, no lawyer (gate L, 2026-11-25). Keep this page in step with
`tools/web/legal/privacy.html`.

- **Controller:** AI-AG, CVR 39251639, the address on the contact page (tools/web/legal/contact.html). No representative, no DPO (not required at this scale).
- **Data subjects:** players of Toon Front, a free browser game for players aged 13 and older (a general audience).
  No age gate. Children may play, so every flow below works without parental consent.
- **Categories of data:** network identifiers (IP address, random session tag), a generated player name, play
  events. No real name, no e-mail, no account, no free text, no payment data, no special categories (Art 9).
- **Security (Art 32):** TLS to the page and the match server (`wss://`); the server logs no IP address; nothing
  typed by a player is stored; storage on the device holds no identifier until a Yes to statistics.

| Flow | Purpose | Legal basis | Recipients (processors) | Retention |
|---|---|---|---|---|
| IP address, page load | Serve the page files | Art 6(1)(f): run the service | Vercel (Hobby plan: **no DPA**; the design owner accepts the gap, 2026-11-25); US company | Vercel's logs: 1 hour |
| IP address, online play | Connect the player; rule-8 rate limit per address (`net_guard.gd`, memory only) | Art 6(1)(f): run and protect the service | Railway (DPA: the design owner signs it via DocuSign before the pages go live; SCCs for the US transfer); EU West region | Server memory until restart; Railway's logs at most 90 days |
| Server log: generated name, seat, team, join and leave, ping, frame rate, silence, lost packets every 10 s | Run the match; find lag | Art 6(1)(f): run the service | Railway | Railway's logs: at most 90 days |
| Reports and removals by seat (no names) | Fairness and safety | Art 6(1)(f): safety of the match | Railway | Railway's logs: at most 90 days |
| Session tag (8 random bytes, memory) | Make a ban hold for a match or a room | Art 6(1)(f); storage exempt as needed for the service | Railway (server memory) | Until reload; until the server restarts |
| Settings, statistics answer, first-session profile (`front.cfg`) | Keep the player's choices; the beginner room | No personal data sent; cookie order § 4 (needed for the service) | None (device only) | Until the player clears the site's data |
| Play statistics: random id, device counters, test arm, events | Measure whether the game is fun (Test 1) | Art 6(1)(a) consent, players 16 or older only (D-L1) | PostHog EU Cloud, Frankfurt, when switched on | **Off this release.** When on: id renewed every 7 days, deleted at No; PostHog keeps 6 months (D-L3) |

**Transfers outside the EU:** Railway (US company) under its DPA with the 2021 Standard Contractual Clauses.
Vercel (US company) has no DPA with AI-AG on the Hobby plan; its own privacy policy covers its logs. The privacy page
says this plainly.

**Before play statistics are switched on:** sign PostHog's DPA; EU Cloud; "Discard client IP data" on; GeoIP off;
retention 6 months; write the two-page DPIA (memo section 4); update this record and the privacy page.

**Re-check before each next step:** quick chat (UK OSA, DSA), adverts (COPPA, DSA Art 28), accounts (a new memo).
