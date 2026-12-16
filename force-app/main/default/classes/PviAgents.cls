/**
 * The six agents. Each gets GOALS and EVIDENCE (records, history, lessons, platform facts) and must answer
 * in typed JSON. No strategy (counts, times, topic rules) is hard-coded here: it lives in the Playbook,
 * the lessons and the evidence, and the Strategist updates it.
 */
public with sharing class PviAgents {

    public static final String SHOW = 'Papa vs Internet: an Indian family sitcom in short vertical Reels (30-90 seconds) '
        + '(Instagram + YouTube Shorts) that keeps families from getting scammed and explains how their phone really works. '
        + 'Every scam hides one piece of technology (QR codes, OTPs, screen sharing, UPI collect requests, links); that '
        + 'technology is the explainer inside the episode.';

    // ---------- shared evidence ----------
    public static String cast() {
        List<String> out = new List<String>();
        for (Character__c c : [SELECT Name, Key__c, Persona__c, Traits__c FROM Character__c ORDER BY Name]) {
            out.add('- ' + c.Key__c + ' (' + c.Name + '): ' + c.Persona__c + ' ' + (c.Traits__c == null ? '' : c.Traits__c));
        }
        return String.join(out, '\n');
    }

    public static String lessons(String agent) {
        List<String> out = new List<String>();
        Date today = Date.today();
        for (Agent_Lesson__c l : [
            SELECT Lesson__c FROM Agent_Lesson__c
            WHERE Active__c = true AND (Agent__c = :agent OR Agent__c = 'All') AND (Expires__c = null OR Expires__c >= :today)
            ORDER BY CreatedDate DESC LIMIT 12
        ]) {
            out.add('- ' + l.Lesson__c);
        }
        return out.isEmpty() ? '(none yet)' : String.join(out, '\n');
    }

    public static final Integer REPEAT_DAYS = 7;
    public static final List<String> SCAM_TYPES = new List<String>{
        'digital arrest', 'upi collect request', 'qr code', 'malicious app or apk', 'kyc update', 'otp sharing',
        'fake customer care', 'investment or trading', 'part-time job or task', 'loan app', 'sextortion', 'courier or parcel',
        'electricity or utility bill', 'lottery or prize', 'impersonation of a friend or relative', 'sim swap',
        'phishing link or fake website', 'screen sharing or remote access', 'credit card or bank call', 'other' };

    /** Map the scout's label onto the fixed list (unknown = other). */
    public static String scamType(String raw) {
        String t = raw == null ? '' : raw.trim().toLowerCase();
        return SCAM_TYPES.contains(t) ? t : 'other';
    }

    /** Scam types covered in the last REPEAT_DAYS days ('other' is never blocked). */
    public static Set<String> blockedScamTypes() {
        Set<String> out = new Set<String>();
        Date since = Date.today().addDays(-REPEAT_DAYS);
        for (Topic_Memory__c t : [SELECT Keywords__c FROM Topic_Memory__c WHERE Covered_On__c >= :since AND Keywords__c != null]) {
            out.add(t.Keywords__c);
        }
        out.remove('other');
        return out;
    }

    public static String recentTopics() {
        List<String> out = new List<String>();
        for (Topic_Memory__c t : [SELECT Topic__c, Tech__c, Covered_On__c FROM Topic_Memory__c ORDER BY Covered_On__c DESC LIMIT 25]) {
            out.add('- ' + t.Covered_On__c + ': ' + t.Topic__c + ' (tech: ' + t.Tech__c + ')');
        }
        return out.isEmpty() ? '(nothing covered yet: this is the first episode)' : String.join(out, '\n');
    }

    public static String playbookText() {
        Playbook__c pb = PviGuard.playbook();
        if (pb == null) {
            return '(no playbook)';
        }
        return 'Goals: ' + pb.Goals__c + '\nAudience: ' + pb.Audience__c + '\nScam/explainer mix target: ' + pb.Scam_Mix_Pct__c
            + '% scams\nStrategist notes: ' + (pb.Strategy_Notes__c == null ? '(none yet)' : pb.Strategy_Notes__c);
    }

    public static String scoreHistory() {
        AggregateResult[] ag = [
            SELECT AVG(Score_Overall__c) a, MIN(Score_Overall__c) mn, MAX(Score_Overall__c) mx, COUNT(Id) n
            FROM Episode__c WHERE Score_Overall__c != null AND CreatedDate = LAST_N_DAYS:30
        ];
        Integer n = Integer.valueOf(ag[0].get('n'));
        if (n == 0) {
            return 'No history yet (first episodes): judge on the merits; an average Reel scores about 5, a good one 7.';
        }
        return 'Critic overall scores, last 30 days: n=' + n + ', avg=' + ((Decimal) ag[0].get('a')).setScale(1)
            + ', min=' + ag[0].get('mn') + ', max=' + ag[0].get('mx') + '.';
    }

    // ---------- Scout ----------
    public static String scoutPrompt(List<Scam_Signal__c> cands, Map<String, Integer> kindCounts) {
        List<Map<String, Object>> rows = new List<Map<String, Object>>();
        for (Scam_Signal__c s : cands) {
            rows.add(new Map<String, Object>{
                'id' => s.Id, 'title' => s.Title__c, 'source' => s.Source_Name__c, 'date' => String.valueOf(s.Published__c),
                'official' => s.Official__c, 'kind' => s.Kind__c, 'summary' => PviJson.cut(s.Summary__c, 400),
                'other_reports' => s.Related_JSON__c == null ? 0 : ((List<Object>) JSON.deserializeUntyped(s.Related_JSON__c)).size()
            });
        }
        return 'You are the Scout of ' + SHOW + '\n\nGOAL: choose today\'s episode. Pick the news item that will protect the most '
            + 'Indian families right now and makes a funny, clear episode: a scam that is happening now (prefer official warnings '
            + 'from police, RBI, I4C, NPCI, CERT-In, PIB), with one clear technology inside it. If no item is good (old, vague, '
            + 'not India, no clear tech, already covered), choose a pure tech explainer instead and name its topic.\n\n'
            + 'PLAYBOOK\n' + playbookText() + '\nEpisodes by kind in the last 14 days: ' + JSON.serialize(kindCounts)
            + '\n\nALREADY COVERED\n' + recentTopics()
            + '\n\nBLOCKED SCAM TYPES (covered in the last ' + REPEAT_DAYS + ' days: never pick these, even with a new article): '
            + JSON.serialize(blockedScamTypes()) + '\nSCAM TYPES (label your pick with exactly one): ' + JSON.serialize(SCAM_TYPES)
            + '\n\nLESSONS\n' + lessons('Scout') + '\n\nTODAY: ' + String.valueOf(Date.today())
            + '\n\nCANDIDATES (JSON)\n' + JSON.serialize(rows)
            + '\n\nAnswer with JSON only: {"decision": "scam" | "explainer", "pick_id": "<candidate id or null>", '
            + '"score": 0-10, "reason": "<= 200 chars", "tech": "the technology to explain", "scam_type": "one of SCAM TYPES", '
            + '"explainer_topic": "<only for explainer: e.g. How does UPI know who to pay?>", "backup_ids": ["..."]}';
    }

    // ---------- Fact checker ----------
    public static String factPrompt(Scam_Signal__c s) {
        return 'You are the Fact checker of ' + SHOW + '\n\nGOAL: make sure everything we say is true, dated and sourced. '
            + 'Decide whether the core facts of this report are confirmed. Confirmed means: at least 2 independent outlets agree, '
            + 'OR 1 official source (police, RBI, I4C, NPCI, CERT-In, PIB, a government site) states it. The event or warning must '
            + 'be recent (within about 14 days of today). Never invent details that are not in the evidence. Victims must stay '
            + 'anonymous (e.g. "a 78-year-old in Pune"). Separate fact problems from writing problems: you judge only facts.\n\n'
            + 'TODAY: ' + String.valueOf(Date.today()) + '\n\nLESSONS\n' + lessons('FactChecker')
            + '\n\nMAIN REPORT\n' + JSON.serialize(new Map<String, Object>{
                'title' => s.Title__c, 'source' => s.Source_Name__c, 'url' => s.URL__c, 'date' => String.valueOf(s.Published__c),
                'official' => s.Official__c, 'summary' => s.Summary__c })
            + '\n\nOTHER REPORTS OF THE SAME STORY\n' + (s.Related_JSON__c == null ? '[]' : s.Related_JSON__c)
            + '\n\nAnswer with JSON only: {"facts_ok": true|false, "independent_sources": <int>, "official_source": true|false, '
            + '"event_date": "YYYY-MM-DD", "source_name": "the best source to cite (prefer official)", "source_url": "https://...", '
            + '"safe_line": "one sentence in our own words, <= 25 words, anonymous, no outlet logos or quotes", '
            + '"amount_inr": <number or null>, "scam_steps": ["how the scam works, 2-5 short steps"], '
            + '"tech": "the technology inside it", "problems": ["fact problems, if any"]}';
    }

    // ---------- Writer ----------
    public static String writerPrompt(Episode__c ep, Map<String, Object> facts, String feedback) {
        String guide = [SELECT Body FROM StaticResource WHERE Name = 'PviWriterGuide' LIMIT 1].Body.toString();
        String brief = ep.Kind__c == 'scam'
            ? 'VERIFIED FACTS (use only these facts; the news beat must use them):\n' + JSON.serialize(facts)
            : 'TOPIC (pure tech explainer, slow news day): ' + ep.Topic__c + ' (tech: ' + ep.Tech__c + '). Tell it as a short film: Papa wants something, '
                + 'his wrong idea about the tech gets him into a funny spot, Chintu explains step by step with an everyday comparison '
                + 'and a diagram, the ending pays it off. No news beat needed; end on a tip with one useful rule.';
        return 'You are the head writer of ' + SHOW + '\n\nGOALS: a stranger scrolling stops in the first second; they laugh at '
            + 'least twice; they understand the technology like Papa finally does; they remember ONE rule; they want to send it '
            + 'to their parents. It must feel like TODAY (real dated case). Natural, everyday English, the way a real modern family talks: no stereotyped accents, phrases or caricature (at most an occasional Hindi word where a real family would use one).\n\n'
            + 'CAST\n' + cast() + '\n\nHARD RULES\n- LENGTH: whatever makes the story great. Aim for about 220 spoken words or fewer (90 s); a few more is fine when the story, a joke or the explanation earns them; over 260 never fits. Every line must earn its place.\n'
            + '- EXPLANATION (owner rule): detailed but easy. Walk through how it really works, step by step: what the scammer sends, what happens inside the phone when Papa taps, why it fools people, and the exact sign to spot it. Use a diagram beat (3-5 nodes, one step per line) after the explain card, plus up to 3 explain points. Words a 60-year-old who never used a computer gets at once: short sentences, one idea per line, everyday comparisons; any tech word (APK, OTP, link, app permission) is explained the moment it is said. Papa can ask the questions the viewer would ask. Clear beats clever here; keep the jokes in the scenes.\n'
            + '- In a scene beat, every family member who speaks must be in that scene\'s characters. Use every scene you define.\n'
            + '- COMEDY (owner rule: noticeably funny, no cliches). Real laughs come from character and surprise:\n'
            + '  * Banned cliches: "Papa is bad at technology" as the joke itself, "beta, what is WiFi", Papa typing with one finger, '
            + 'nagging-wife jokes, "kids these days", forwarded-message jokes, laughing at age. Write the joke nobody has heard.\n'
            + '  * Papa\'s logic is confident, specific and almost right (he has a theory, a system, a proud reason), so the '
            + 'mistake is funny, not pitiful. Everyone gets a laugh line, not just Papa.\n'
            + '  * Use real techniques: misdirection (set up one meaning, land another), escalation (each step a bit more absurd), '
            + 'the rule of three (third item breaks the pattern), a running gag that returns as the final callback, deadpan reactions, '
            + 'and visual gags in scene actions and screens (a contact saved as "Bank Manager (Real)", a 12-step password on a sticky note).\n'
            + '  * At least 3 distinct laughs, the biggest near the end. Jokes never mock the victims or make the scam look harmless.\n'
            + '- FRAME (owner rule, fixed): beat 1 = hook (the hook text is the real case, e.g. "REAL CASE: ₹4 LAKH GONE 😱"; the '
            + 'narrator says what really happened, anonymous); beat 2 = news (one short line: who warned and when, then hand over, '
            + 'e.g. "Watch how it happens."); last beat = tip. Source and date go in the caption automatically.\n'
            + '- THE MIDDLE IS A SHORT FILM, NOT A TEMPLATE (owner rule). Write it like a movie scene, then choose beats to tell it:\n'
            + '  * Papa WANTS something specific and human first (to surprise Mummy, to look tech-savvy in front of Bua, to save '
            + 'money for Chintu\'s fees). The scam arrives as the answer to that want, which is why he falls for it.\n'
            + '  * Rising stakes, cause and effect: each beat happens BECAUSE of the last (he taps, it asks for more, he hesitates, '
            + 'the scammer pushes harder, a timer or a threat). Never a list of facts in a row.\n'
            + '  * The turn: one moment where it nearly goes wrong (the freeze: fx stop@k + circle@k on the *key word*), caught by '
            + 'someone in character (Chintu notices a detail, Mummy\'s common sense, even Papa himself).\n'
            + '  * The explanation grows out of the story: Chintu explains using what just happened to Papa ("Remember when it asked '
            + 'for..."), step by step (explain_title, explain, diagram), and Papa asks what the viewer would ask.\n'
            + '  * Payoff: the ending pays off Papa\'s want or an early detail (a callback), with Mummy\'s or Bua\'s punchline '
            + '(fx punch). Characters stay true to themselves; emotion is shown in actions and faces, not said.\n'
            + '  * Dialogue sounds spoken, not written: short, overlapping reactions, no one announces information the others know.\n'
            + '  Use the screens (chat/sms/call/upi/website/email/notifications/split) wherever the story needs them, in any order; '
            + 'the freeze and the explanation are required but the story decides where they fall.\n'
            + '- 3-5 scenes; 1-3 adult characters each; short actions with {papa}-style placeholders; harmless props only '
            + '(no slippers, weapons, hitting); the phone screens and diagram carry the story, scenes carry the emotion.\n'
            + '- The news card line is in our own words; victims anonymous; never quote or show an outlet\'s logo.\n'
            + '- Numbers are read out in words in lines (nineteen thirty).\n'
            + '- SEO: title and caption start with what people search ("UPI collect request scam", "digital arrest scam"); '
            + 'keywords are real search phrases; 4-6 specific hashtags.\n\n'
            + brief + '\n\nPLAYBOOK\n' + playbookText() + '\n\nALREADY COVERED\n' + recentTopics()
            + '\n\nLESSONS\n' + lessons('Writer')
            + (String.isBlank(feedback) ? '' : '\n\nFEEDBACK ON YOUR LAST DRAFT (fix all of it)\n' + feedback)
            + '\n\n' + guide + '\n\nReturn the script as JSON only.';
    }

    // ---------- Critic ----------
    public static String criticPrompt(String scriptJson) {
        return 'You are the Comedy and Clarity critic of ' + SHOW + '\n\nGOAL: tell the showrunner honestly how good this script '
            + 'is and exactly what would make it better. Score 0-10 (calibrated: 5 = an average Reel, 7 = good, 9 = exceptional):\n'
            + '- funny: would an Indian family actually laugh out loud? Count the real laughs (need 3+). Cliches (Papa bad at tech as '
            + 'the joke, one-finger typing, nagging wife, "beta what is WiFi", jokes about age) = funny 5 at most; name a fresher '
            + 'joke in must_fix. Reward surprise, specific character logic, callbacks and visual gags.\n'
            + '- story: does it play like a short film (Papa wants something, the stakes rise beat by beat, a turn, a payoff or '
            + 'callback at the end), or like a template of facts? A template-like middle = overall 6 at most; say how to make it a story in must_fix.\n'
            + '- clarity: does a non-technical parent understand the technology and the rule? The owner wants a detailed, easy, '
            + 'step-by-step explanation (how the trick works inside the phone, why it fools people, the exact sign to spot it). '
            + 'Skipped steps or an unexplained tech word = clarity 6 at most; name the missing step in must_fix.\n'
            + '- hook: does the first 2 seconds stop a stranger scrolling?\n'
            + '- today: does it feel like current news?\n'
            + 'Only craft. Do not judge facts (the fact checker does).\n\nLESSONS\n' + lessons('Critic')
            + '\n\nSCRIPT\n' + scriptJson
            + '\n\nAnswer with JSON only: {"funny": n, "clarity": n, "hook": n, "today": n, "overall": n, '
            + '"must_fix": ["up to 4 concrete fixes"], "best_joke": "...", "notes": "<= 300 chars"}';
    }

    // ---------- Showrunner ----------
    public static String showrunnerPrompt(Episode__c ep, Map<String, Object> critic, Integer rewritesLeft, List<String> problems) {
        return showrunnerPrompt(ep, critic, rewritesLeft, problems, null);
    }

    public static String showrunnerPrompt(Episode__c ep, Map<String, Object> critic, Integer rewritesLeft, List<String> problems, String lengthNote) {
        return 'You are the Showrunner of ' + SHOW + '\n\nGOAL: one strong Reel a day, every day, without ever posting '
            + 'something false or weak. Decide what happens to this script.\n'
            + '- approve: render it.\n- rewrite: send it back with specific notes (only if rewrites_left > 0 and the fix is clear).\n'
            + '- hold: not good enough and not fixable now (explain); the owner will see it.\n- reject: facts unsafe.\n'
            + 'Calibrate on history, not on an ideal: a script at or above recent typical scores with facts_ok should usually be '
            + 'approved. Structural problems listed below must be fixed (rewrite) if rewrites remain.\n'
            + 'The critic\'s must_fix list is polish, not a blocker. When rewrites_left is 0, approve unless the script is false, '
            + 'unsafe, confusing for parents or clearly below recent scores; a missed polish note is never a reason to hold.\n'
            + 'Length is soft (owner rule): a script a little over the word target is fine when the story, jokes and explanation earn '
            + 'the words. Ask for a trim only if rewrites remain and the cut would not hurt quality; never hold or reject for length.\n\n'
            + 'EVIDENCE\nfacts_ok: ' + ep.Fact_OK__c + ' (kind: ' + ep.Kind__c + ')\ncritic: ' + JSON.serialize(critic)
            + '\nstructural problems: ' + JSON.serialize(problems) + '\nlength: ' + (lengthNote == null ? 'within target' : lengthNote)
            + '\nrewrites_left: ' + rewritesLeft + '\n' + scoreHistory()
            + '\n\nPLAYBOOK\n' + playbookText() + '\n\nLESSONS\n' + lessons('Showrunner')
            + '\n\nAnswer with JSON only: {"decision": "approve" | "rewrite" | "hold" | "reject", "reason": "<= 200 chars", '
            + '"notes_for_writer": "specific notes if rewrite"}';
    }

    public static String renderReviewPrompt(Episode__c ep) {
        return 'You are the Showrunner of ' + SHOW + '\n\nThe Reel has been rendered. Decide: "ready" (show it to the owner / '
            + 'queue it), "rerender" (a one-off render problem worth one more try), "rewrite" (the script causes the problem, e.g. '
            + 'too long), or "hold" (owner must look). This is a PREVIEW: it uses the free draft voice on '
            + 'purpose (the Gemini voice is added only after approval), so judge story, timing and visuals, never the voice. Length is the story\'s choice (owner rule): never hold or '
            + 'rewrite for length or wordiness while the reel is under 90 s. Render attempts so far: ' + ep.Render_Attempts__c + ' (more than 2 is wasteful).\n\nQA (measured): '
            + ep.QA_JSON__c + '\n\nAnswer with JSON only: {"decision": "ready" | "rerender" | "rewrite" | "hold", "reason": "<= 200 chars", '
            + '"notes_for_writer": "if rewrite"}';
    }

    // ---------- Strategist ----------
    public static String strategistPrompt(List<Map<String, Object>> perf) {
        return 'You are the Strategist of ' + SHOW + '\n\nGOAL: grow a channel people love and that earns money on YouTube and '
            + 'Instagram, while staying useful and true. Review the performance evidence and update the strategy: the scam vs '
            + 'explainer mix, what kinds of hooks/topics/jokes work, and lessons for each agent. Lessons must be backed by the '
            + 'evidence (say which numbers) and should expire if they are hunches. Do not change posting on/off or the schedule: '
            + 'the owner owns those.\n\nCURRENT PLAYBOOK\n' + playbookText() + '\n\nPERFORMANCE (last 30 days, JSON)\n'
            + JSON.serialize(perf) + '\n\nAnswer with JSON only: {"scam_mix_pct": 0-100, "strategy_notes": "<= 1500 chars", '
            + '"lessons": [{"agent": "Scout|FactChecker|Writer|Critic|Showrunner|All", "lesson": "...", "evidence": "...", "days_valid": n}]}';
    }
}
