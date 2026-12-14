# Session handoff (14 Dec 2026, early morning IST)

## Where things stand

- **Episode 1** ("WhatsApp investment scam with Scam Alert") was made end to end by the system from real news: 40 news stories, then scout, fact check, writer and critic (2 rewrites), showrunner approval, render, QA and render review.
  - Reel: 44.8 s, all QA checks pass, -14.2 LUFS, 3 drawn scenes.
  - Video: https://pratiks2003.github.io/papa-vs-internet/media/a03bm00002FMZQTAA5-8fabbe56/reel.mp4
  - Status **Held** on purpose: it uses the local Kokoro voices because the Gemini free quota ran out. A Kokoro reel is never posted.
- **Admin site:** https://orgfarm-cdb89602ad-dev-ed.develop.my.site.com/pviadmin/. It has its own login screen; the owner has the credentials. The Test tab shows Episode 1.
  - Only a salted hash is stored. A signed token lasts 30 days, and every action checks it.
  - After 5 wrong tries in 15 minutes, logins lock for 15 minutes.
  - To change the password, run this anonymous Apex in `pvi`: `PviAuth.setPassword('<user>', '<new password>');`. It also signs out every device.
- **Posting is OFF.** The admin site's Posting switch is the only control (the GitHub variable gate was removed). The slot is 21:00 IST nightly. Nothing has been uploaded anywhere.
- **Tests:** 39 Python, 14 Apex, all passing.

## Next automatic step

At **14:00 IST** today `daily.yml` makes a fresh test episode with **Gemini** voices. The Gemini free quota resets at 13:30 IST (midnight Pacific). Check it in the Test tab afterwards.

## Learned tonight (fixed in code)

- **Long instructions read aloud:** Gemini TTS said the style instruction too. The first reel came out at 193 s. Now a short "Say …:" prompt is used, plus a length check, a retry with the bare line, then Kokoro.
- **Real pace:** Gemini speaks about 1.9 words a second. Scripts are now at most 90 words and 10 lines. Long pauses are shortened, and the speed-up limit is 1.18×.
- **Shared quota:** all 3 Gemini keys hit their quota together, so they likely share one Google project. Each line is one request.
- **Showrunner polish notes:** the showrunner held a good script over the critic's polish notes. Now, when rewrites run out, a script with confirmed facts scoring 7/10 or more ships.
- **Scene casting:** the writer put Bua's line in a scene without Bua. The validator now rejects that, and unused scenes are never drawn.
- **Captions on cards:** the news and tip cards had no captions. Now they do.
- **Deploys:** they need "allow deployments with Apex jobs" (now on in `pvi`) because of the 4 schedules.

## Open items

- **Gemini quota:** if 3 keys from one project are too few (an episode is about 10 requests plus retries), keys from separate Google projects would triple it.
- **Salesforce triggering GitHub:** not built yet; it would need a fine-grained PAT. For now the `pump.yml` cron runs every 2 h, plus manual runs.
- **Metrics workflow:** not built (nothing is posted yet).
- **Blocked stickers:** papa_smug, papa_proud, chintu_angry and bua_shocked use fallbacks.
- **Scene s3 of Episode 1** drew fine once and was blocked once. Flux is non-deterministic, and the swap worked.

## How to run things by hand

- New test episode: run the **Daily episode** workflow on GitHub (test = true).
- Continue or render: run the **Pump agents** workflow (voice: auto or kokoro).
- Re-render an episode: in Salesforce, set its Status to Approved and Render_Attempts to 0, then run Pump.
