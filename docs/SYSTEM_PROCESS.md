# How an episode gets made

## Daily flow

1. **14:00 IST** (after the Gemini quota resets): `daily.yml` runs on GitHub Actions. It fetches news from RSS, groups reports of the same story, flags official sources and sends the signals to Salesforce (`/pvi/v1/signals`).
2. **Plan:** Salesforce creates a Planned episode. It follows the Playbook mix (70% scam, 30% phone skill).
3. **Agents:** each `tick` runs one step in Salesforce:
   - **Scout** picks the story.
   - **Fact checker** confirms it against the evidence. The verified link, source and date are forced into the script.
   - **Writer** writes the script using the component guide.
   - **Critic** scores it. A weak script goes back for a rewrite, at most 2 times.
   - **Showrunner** approves or rejects it.
4. **Render:** the factory takes the approved script and:
   - draws scenes on Cloudflare, swapping in a safe layout for any blocked image
   - makes voices with Gemini (Kokoro as the fallback)
   - times every beat, speeding up by at most 1.12× to fit 35 to 45 s
   - renders 1080×1920 at 30 fps in Chromium
   - mixes music and sound effects at -14 LUFS
   - runs QA checks (length, audio, voice coverage, black frames, layout, hook within 3 s)
5. **Host:** the MP4 and cover go to GitHub Pages. Salesforce gets the links, the QA result and the SEO captions.
6. **Review:** the render-review agent marks the episode Ready, sends it back (at most 3 renders) or holds it.
7. **Owner:** opens the admin site and taps Approve, Hold or Remake.
8. **Post:** `post.yml` runs at 21:00 IST (Instagram, then YouTube). Salesforce returns a reel only if the admin site's Posting switch is on, posting isn't paused, the reel is approved and it's within the limits.

## Schedules (Salesforce, converted from IST because the owner's user is in Los Angeles time)

- Agent tick every 30 min
- Strategist at 06:00 IST: reads results and updates lessons
- Cleanup at 03:00 IST
- `pump.yml` on GitHub every 2 h, in case an approved episode is waiting to render

## If something breaks

- **Image safety block:** the scene is swapped for a safe one. It is charged once and never retried.
- **Gemini quota:** that key and model pair is marked dead and the next one is tried. If all fail, Kokoro voices the reel and it is held.
- **LLM errors:** the next model in the chain is used. After 6 errors in an hour the breaker opens.
- **Meta "API access blocked":** Playbook is set to Paused and the run exits. Nothing is retried.

## Change log

- **2026-12-14 (late):** Storage that lasts for years.
  - **Salesforce (5 MB, about 2 KB a record):** nightly cleanup at 03:00 IST. Logs, logins and unused news are kept 14 days; used news 90; usage rows 60; held, rejected or stuck episodes 30; posted episodes and posts 120; topic memory 180. Characters, sources, playbook, lessons and any episode still waiting to post are never deleted. Steady state is about 1,300 records (about 2.6 MB). Above 70 % used, every window halves; above 80 %, HQ shows a warning.
  - **GitHub Pages (1 GB):** only the newest 40 reel folders are kept (about 10 MB each), in one squashed commit.
  - **Remade reel:** Gemini voices, 66 s, no instruction read aloud. Posted on Instagram and YouTube.

- **2026-12-14:** Admin LWR site live (login only). News, factory and publishers (off) added. Episode 1 made end to end on Actions: 44.8 s, QA pass, held because of Kokoro.
  - **Showrunner:** ships good, fact-checked scripts when rewrites run out.
  - **Voices:** short TTS prompt, length check, pause shortening, speed-up up to 1.18×.
  - **Scripts:** at most 90 words and 10 lines; scene speakers must be drawn; unused scenes are skipped.
  - **Cards:** captions on the news and tip cards.
  - **Schedule:** daily run moved to 14:00 IST (after the Gemini quota reset).
  - **Admin site:** own login screen (hashed password, signed 30-day token, lockout); the site is public, but data needs the token.
  - **Tests:** 39 Python, 14 Apex.
- **2026-12-13:** Repo, secrets, YouTube OAuth, Instagram check. Character refs and stickers. Render engine. Salesforce data model, agents, REST API and schedules (12 Apex tests). Pages site for privacy and terms.
