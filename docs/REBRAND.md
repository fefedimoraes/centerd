# Rebrand: Naming & Icon

Research-backed plan for renaming centerd and refreshing its icon. Naming science claims were
adversarially verified against primary sources (peer-reviewed papers, Homebrew docs, Apple docs);
every name candidate was individually collision-vetted with live web searches (July 2026).

> **DECIDED (July 2026):** the app is **Hither**. Bundle identifier changes to
> `com.bearforge.hither` (user decision; the resulting one-time Accessibility TCC reset is
> accepted and called out in the 0.2.0 release notes). Log subsystem `com.bearforge.hither`;
> config moves to `~/.config/hither/config.json` and defaults to `hither.*` keys, both with
> one-time copy migrations. Icon: done (see section 3). Ships as 0.2.0 — see
> `docs/RELEASING.md` for the rebrand release checklist.

---

## 1. Why rename at all

- **Phonological fluency drives liking.** Peer-reviewed evidence (Alter & Oppenheimer, PNAS 2006;
  Laham et al., JESP 2012) shows easy-to-pronounce names are systematically better liked and judged
  more positively — independent of length, novelty, or foreignness. A dropped-vowel spelling like
  "centerd" forces a parse ("center-d? centered?") — the exact anti-pattern. Spoken aloud it becomes
  "centered", which is un-Googleable.
- **The name no longer matches the product.** "centerd" says *center a window*; the app is a
  keyboard-driven window **switcher/summoner** (per-app hotkeys, cross-Space/fullscreen activation,
  window search palette).
- **Sound symbolism** (Lowrey & Shrum, JCR 2007): front vowels (i/e) connote small/sharp/fast —
  a good fit for a switcher — when congruent with the product category.
- **Distribution mechanics make uniqueness a hard requirement.** Homebrew: a cask-token collision
  permanently costs you the clean `brew install` token (the incumbent keeps it; you get a vendor
  prefix). Word-of-mouth threads (Reddit/HN "what to install on a new Mac") are the actual discovery
  channel for this category — a distinct, easily repeated, cleanly installable name compounds there
  (documented example: Rectangle rising against incumbent Spectacle).
- Getting into the **default homebrew-cask tap** requires notability (~225 GitHub stars for a
  self-submitted cask). Until then the personal tap works; the name should be chosen so the clean
  token is still free when the app qualifies.

## 2. Chosen name: **Hither**

The only candidate of ~70 generated (across 6 naming strategies) to survive strict collision
vetting fully **clear**, and the top scorer with all three judges (likability, spoken-word
memorability, product fit).

- **Meaning**: "to this place" — *come hither*. It frames the killer feature exactly: the window
  comes to **you**, from any Space or fullscreen, instead of you hunting for it.
- **Fluency**: HITH-er — two syllables, spelled exactly as heard, zero ambiguity after being spoken
  at a meetup (the fluency criterion "centerd" fails).
- **Charm**: archaic wit without try-hardness; `brew install --cask hither` reads delightfully.
- **Vetting** (verified): Homebrew cask/formula token `hither` fully available; no Mac app, window
  manager, dev tool, company, or software trademark uses it. Only prior software use is a dead,
  archived Python pipeline tool (2020). `hither.dev` unregistered; `hither.app` squatted Oct 2025
  (no site — possibly acquirable); `hither.com` is an abandoned 2013 blog.
- **Known weaknesses** (accepted): bare-word Google is dictionary-saturated — you own
  "hither mac"/"hither app" compounds, not the bare word (true of Rectangle/Loop/Ice too);
  possible mishearing as "HiThere"; mild "come-hither" flirtation connotation.

### The shortlist — top 20 across both naming rounds

~120 candidates were generated across 12 strategies over two rounds; every one was individually
collision-vetted with live web searches (Mac/iOS apps, Homebrew tokens, GitHub, trademarks).
Hither remains the only fully-clear name; the rest are "risky" — usable, with the caveat noted.

| # | Name | Hook | Vetting caveat |
|---|---|---|---|
| 1 | **Hither** | "Come hither" — the window comes to you | **Clear.** Brew token + hither.dev free; only bare-word dictionary noise |
| 2 | Behest | "At your behest" — windows at your command | Clear same-space; a "Behest AI" startup exists elsewhere |
| 3 | Yonder | Sibling of Hither: the window is yonder, the app erases the distance | Yondr (phone-pouch company) is a famous soundalike |
| 4 | Legato | Musical: smooth, connected, no gaps — anti-jank in one word | Long-dead Legato Systems (EMC, 2003); token free |
| 5 | Wend | "Wend your way" — archaic travel verb, 4 letters | A few small consumer iOS apps; mishearable as "wind" |
| 6 | Thither | "To there" — you jump straight to the window | Obscurer than Hither; token free |
| 7 | Latchkey | The key that opens the door without knocking | Imbue's `latchkey` CLI owns npm/PyPI names |
| 8 | Veer | Instant change of course, one syllable | Defunct HP Veer phone; generic-verb search dilution |
| 9 | Cometh | "The window cometh" — the pitch as a tiny joke | Web3 company "Cometh"; meme-adjacent tone |
| 10 | Chord | Keyboard chords + musical chords, double meaning | Generic word; several small "Chord" apps |
| 11 | Muster | Call every window to assemble (the palette) | Exact-match US trademark (advocacy SaaS) in another class |
| 12 | Kedge | Nautical: drop anchor ahead, haul yourself to it — pulling windows | Obscure; teaching moment required (can be a feature) |
| 13 | Refract | Light bent through glass to exactly where you point | Adjacent optics/design tools; fits Liquid Glass era |
| 14 | Gangway | The boarding bridge + the shout that clears a path | Playful; maritime search noise |
| 15 | Bidden | That which comes when bidden | Soft archaic texture; "forbidden" adjacency |
| 16 | Trapdoor | The stage device that drops you elsewhere instantly | Security connotation (backdoor) for some readers |
| 17 | Fenster | German for "window" — the yabai move | zserge/fenster (1.5k★ GUI lib) owns dev mindshare |
| 18 | Blit | Graphics term: pixels appear instantly, no transition | Blitapp/AppBlit on Mac; saturated term |
| 19 | Transom | Window over a door; "over the transom" = arriving unbidden | Tiny same-name macOS streaming utility (pre-alpha) |
| 20 | Attacca | Score marking: proceed without pause | Attacca Quartet fame; niche musical literacy needed |

Notable blocked names (same-space collisions found, do not use): Beckon (2026 macOS utility,
tagline literally "windows should come when called"), Summon, Casement (an active same-name
**keyboard-driven macOS window switcher**), Mullion, Fenestra (both existing macOS window
managers), Conjure, Hark, Ajar, Foyer, Lintel, Scry, Behold, Segue, Facet, Keyhole, Sesame,
Skylight, Trice, Alight, Forthwith, Posthaste, Wink, Whistle (Homebrew formula, 15.6k★),
Sightglass (too close to SwitchGlass, John Siracusa's app switcher).

## 3. Icon

### Chosen icon (implemented)

The shipped icon (from the user's `icon/selected_image.png` mockup, recreated as vectors in
`icon/icon.svg` + `icon/icon-small.svg`): **the switcher HUD itself** — a dark plum tile
(#2A2937→#1D1B28) of window rows, the selected row a hot magenta→orange pill
(#B51E9F→#E0567A→#F98838) with a black window slot, and the current-window dot glowing
amber (#FFB636). The icon literally shows the product (the Things/Fantastical move). The small
variant simplifies to three bold elements so it reads at 16px. All 10 `AppIcon.appiconset` slots
are regenerated via `icon/generate.sh`; build verified.

Open follow-ups: (a) the in-app control identity is still indigo→purple — decide whether to
re-tint `DesignSystem.Gradients`/HUD default accent to the icon's magenta→orange; (b) build the
Icon Composer `.icon` file from the same SVG layers for the macOS 26 dynamic glass treatment.

### Exploration (kept for reference)

Earlier concepts in `icon/concepts/` (A summoned-to-front ghosts, B beckoning arc, C arrival +
speed trail, D portal slit, E keycap chevron, F fanned deck, G command bar, H cross-Space leap) —
superseded by the chosen HUD-tile design; B's beckoning arc remains a candidate for onboarding /
empty-state illustration.

### macOS 26 guidance that shaped the direction

Verified macOS 26 guidance (Apple HIG + Icon Composer docs):

- Icons are now **layered artwork** (background + up to 4 foreground layer groups); the system
  renders Liquid Glass specular/refraction dynamically per size/appearance.
- Design flat vector layers — **no baked shadows, gradients-as-lighting, or specular**; text must
  be outlined. SVG-first workflow is Apple's own recommendation → the existing
  `icon/generate.sh` + SVG pipeline is the right base; an Icon Composer project importing the
  same SVG layers yields the macOS 26 `.icon` format.
- Must read at 16px: one bold silhouette, minimal strokes.

## 4. Rename mechanics (when a name is chosen)

Surface inventory (verified by grep):

| Identity | Current | Notes |
|---|---|---|
| Bundle ID | `com.fefedimoraes.centerd` | **Changing it resets every user's Accessibility grant** (TCC pins the designated requirement). Options: keep the bundle ID under the new brand (invisible to users), or change it and call out the re-grant in release notes. **Decided: change it** to `com.bearforge.hither`; the re-grant is announced in the release notes. |
| App/product name, scheme, folder | `centerd` | Xcode target/product rename + repo rename (GitHub auto-redirects old URLs) |
| Config path | `~/.config/centerd/config.json` | Migrate: on first launch, if new path missing and old exists, copy (don't move — allow rollback) |
| UserDefaults keys | `centerd.*` (5 keys) | Migrate once at launch or accept reset (they're low-stakes: stats, skip-version, what's-new) |
| Log subsystem | `com.fefedimoraes.centerd` | Follow bundle-ID decision |
| Homebrew cask | `centerd` in `fefedimoraes/tap` | Add new cask; keep old as a deprecated alias pointing at the new one for a few releases |
| README/docs, `Changelog.swift`, menu header | "centerd" strings | Straight rename; announce the rebrand in the next What's New entry |

Suggested order: pick name → register `<name>.dev` + GitHub repo → rename Xcode product (keep
bundle ID) → config/defaults migration shim → icon swap → cask rename with alias → release notes
announcing the rebrand.

---

*Sources: PNAS 2006 (name fluency), JESP 2012 (name-pronunciation effect), JCR 2007 (phonetic
symbolism), Homebrew cask token docs & acceptable-casks policy, Apple HIG app icons + Icon Composer
documentation (macOS 26), Amphetamine naming-policy case (2020-21). Full citations in
`docs/BEST_PRACTICES.md` research trail and the workflow transcripts.*
