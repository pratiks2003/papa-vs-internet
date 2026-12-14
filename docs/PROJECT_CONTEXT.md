# Papa vs Internet: project context

A self-running Indian family sitcom channel (Instagram and YouTube, @papavsinternet). Each reel is about 40 s and teaches one scam or one phone skill through Papa, Mummy, Chintu and Bua.

## The parts

| Part | Where | Job |
|---|---|---|
| Brain | Salesforce org alias `pvi` (Developer Edition) | Agents decide everything: pick the story, check facts, write, critique, approve, review the render, plan strategy |
| Factory | GitHub Actions in this repo | Fetch news, draw scenes, make voices, render, check quality, host media, post (off) |
| Admin panel | LWR site "PVI Admin" in `pvi` | The owner's phone view: Today, Test reels, Episodes, Playbook, Health |
| Media host | GitHub Pages, `gh-pages` branch | `https://pratiks2003.github.io/papa-vs-internet/media/<slug>/reel.mp4` |

The `pvi` org is the only Salesforce org this project touches.

## Free services used

- **Language models:** Einstein Models API in `pvi` (GPT-4.1, Claude Sonnet 4.5, Gemini 2.5 Flash), with a fallback chain and a breaker.
- **Scene images:** Cloudflare Workers AI `flux-2-klein-4b`. The free 10,000 Neurons per day reset at 00:00 UTC; the ledger caps us at 9,000.
- **Voices:** Gemini TTS, 3 keys rotated. Kokoro runs locally as the fallback, and a reel voiced by Kokoro is held, never posted.
- **News:** Google News RSS, Bing News RSS, RBI press releases.

## Hard rules

- The admin site's **Posting** switch is the only posting control. A reel posts only when:
  - posting is enabled and not paused
  - the reel is Ready and approved by the owner (or auto-approve is on)
  - it is within the limits
  - it was voiced by Gemini
- The post slot is 21:00 IST every night (`post.yml`).
- At most 6 posts a day, with a 90-minute gap.
- "API access blocked" from Meta pauses everything. No retries.
- Never reword a prompt to get past the image safety filter. A blocked scene is swapped for a safe layout.
- No secrets in git. Keys live only in GitHub secrets (local `.env` is gitignored).
- Developer Edition storage is tiny (5 MB data, 20 MB files), so videos live on Pages and Salesforce keeps only links.

## Code map

- [pvi/](../pvi/): the Python factory (`produce.py` runs the pipeline; `factory.py` is the CLI for Actions)
- [web/](../web/): the HTML engine that animates each frame
- [force-app/](../force-app/main/default/): Salesforce objects, Apex agents (`PviFlow`, `PviAgents`, `PviLlm`), REST API (`PviApi`), admin LWC (`pviAdmin`)
- [.github/workflows/](../.github/workflows/): `tests`, `daily`, `pump`, `post` (manual, guarded), `ig-check`
- [tests/](../tests/): Python tests with every network call faked
