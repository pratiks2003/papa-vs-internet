/**
 * The episode state machine. advance() makes exactly ONE agent decision and records it, so it works within
 * Developer Edition limits (queueable chain depth 5) and every step is visible in Agent_Run__c.
 *
 * Planned (no kind)          -> Scout picks a signal or an explainer topic
 * Planned (scam, signal)     -> Fact checker verifies -> Writing, or back to scouting
 * Writing                    -> Writer -> In Review
 * In Review (no critic)      -> Critic
 * In Review (critic done)    -> Showrunner -> Approved | Writing (rewrite) | Held | Rejected
 * Approved -> Rendering -> Rendered (GitHub factory, via PviApi)
 * Rendered                   -> Showrunner render review -> Ready | Approved (rerender) | Writing | Held
 * Ready                      -> owner approves in the admin site -> posting (guarded)
 */
public without sharing class PviFlow {
    public static final Integer MAX_REWRITES = 2;       // every gate needs an exit
    public static final Integer MAX_RENDERS = 3;
    public static final Integer MAX_SCOUT_ATTEMPTS = 3;
    public static final Set<String> ACTIVE = new Set<String>{ 'Planned', 'Writing', 'In Review', 'Approved', 'Rendering', 'Rendered' };

    public class Step {
        public String did = 'nothing';
        public Id episodeId;
        public String status;
        public String note;
    }

    private static final String EP_FIELDS = 'Id, Name, Status__c, Kind__c, Topic__c, Tech__c, Hook__c, Script_JSON__c, Signal__c, '
        + 'Critic_JSON__c, Fact_OK__c, Fact_JSON__c, Rewrite_Count__c, Render_Attempts__c, QA_JSON__c, Feedback__c, '
        + 'Scout_Attempts__c, Is_Test__c, Log__c, Explainer_Topic__c, Craft_Pass__c, Voice_Fallback__c, News_URL__c, News_Source__c, News_Date__c, Decision__c, Decision_Reason__c, Final_Render__c, Scam_Type__c';

    private static Episode__c nextWork() {
        List<String> order = new List<String>{ 'Rendered', 'In Review', 'Writing', 'Planned' };
        for (String st : order) {
            List<Episode__c> rows = Database.query('SELECT ' + EP_FIELDS + ' FROM Episode__c WHERE Status__c = :st ORDER BY CreatedDate LIMIT 1');
            if (!rows.isEmpty()) {
                return rows[0];
            }
        }
        return null;
    }

    public static Step advance() {
        Step s = new Step();
        Episode__c ep = nextWork();
        if (ep == null) {
            return s;
        }
        s.episodeId = ep.Id;
        try {
            if (ep.Status__c == 'Rendered') {
                renderReview(ep, s);
            } else if (ep.Status__c == 'In Review' && String.isBlank(ep.Critic_JSON__c)) {
                critic(ep, s);
            } else if (ep.Status__c == 'In Review') {
                showrunner(ep, s);
            } else if (ep.Status__c == 'Writing') {
                writer(ep, s);
            } else if (ep.Status__c == 'Planned' && String.isBlank(ep.Kind__c)) {
                scout(ep, s);
            } else if (ep.Status__c == 'Planned') {
                factCheck(ep, s);
            }
        } catch (PviLlm.PviCircuitOpenException e) {
            s.did = 'waiting';
            s.note = e.getMessage();
        } catch (Exception e) {
            s.did = 'error';
            s.note = PviJson.cut(e.getMessage(), 250);
            appendLog(ep, 'ERROR ' + s.note);
            update ep;
        }
        PviLlm.flush();
        s.status = ep.Status__c;
        return s;
    }

    /** Create a planned episode (if none is in progress). Returns the active or new episode id. */
    public static Id plan(Boolean isTest) {
        List<Episode__c> act = [SELECT Id FROM Episode__c WHERE Status__c IN :ACTIVE ORDER BY CreatedDate LIMIT 1];
        if (!act.isEmpty()) {
            return act[0].Id;
        }
        Episode__c ep = new Episode__c(Name = 'Planned ' + String.valueOf(Date.today()), Status__c = 'Planned',
            Is_Test__c = isTest, Rewrite_Count__c = 0, Render_Attempts__c = 0, Scout_Attempts__c = 0);
        insert ep;
        return ep.Id;
    }

    public static void appendLog(Episode__c ep, String line) {
        String entry = Datetime.now().format('yyyy-MM-dd HH:mm', 'Asia/Kolkata') + ' ' + line;
        String log = String.isBlank(ep.Log__c) ? entry : ep.Log__c + '\n' + entry;
        ep.Log__c = log.length() > 32000 ? log.right(32000) : log;
    }

    // ---------- steps ----------
    static void scout(Episode__c ep, Step s) {
        Date since = Date.today().addDays(-10);
        List<Scam_Signal__c> cands = new List<Scam_Signal__c>();
        if ((ep.Scout_Attempts__c == null ? 0 : ep.Scout_Attempts__c) < MAX_SCOUT_ATTEMPTS) {
            cands = [
                SELECT Id, Title__c, Source_Name__c, Published__c, Official__c, Kind__c, Summary__c, Related_JSON__c
                FROM Scam_Signal__c WHERE Status__c = 'New' AND Published__c >= :since
                ORDER BY Official__c DESC, Published__c DESC LIMIT 25
            ];
        }
        Map<String, Integer> kinds = new Map<String, Integer>{ 'scam' => 0, 'explainer' => 0 };
        for (AggregateResult ar : [SELECT Kind__c k, COUNT(Id) n FROM Episode__c WHERE CreatedDate = LAST_N_DAYS:14 AND Kind__c != null GROUP BY Kind__c]) {
            kinds.put(String.valueOf(ar.get('k')), Integer.valueOf(ar.get('n')));
        }
        PviLlm.Result r = PviLlm.callJson('Scout', PviAgents.scoutPrompt(cands, kinds), ep.Id, null, cands.size() + ' candidates');
        String decision = PviJson.pick(PviJson.str(r.json, 'decision', ''), new Set<String>{ 'scam', 'explainer' }, 'explainer');
        String pickId = PviJson.str(r.json, 'pick_id', null);
        Scam_Signal__c picked;
        for (Scam_Signal__c c : cands) {
            if (c.Id == pickId) {
                picked = c;
            }
        }
        s.did = 'scout';
        String scamType = PviAgents.scamType(PviJson.str(r.json, 'scam_type', ''));
        if (decision == 'scam' && picked != null && PviAgents.blockedScamTypes().contains(scamType)) {
            // hard rule (owner): the same kind of scam never runs twice within 7 days
            update new Scam_Signal__c(Id = picked.Id, Status__c = 'Rejected',
                Scout_Notes__c = PviJson.cut('same scam type as a recent episode: ' + scamType, 255));
            ep.Scout_Attempts__c = (ep.Scout_Attempts__c == null ? 0 : ep.Scout_Attempts__c) + 1;
            appendLog(ep, 'Scout picked a repeat (' + scamType + ', covered in the last ' + PviAgents.REPEAT_DAYS + ' days): ' + picked.Title__c + ' -> scouting again');
            update ep;
            return;
        }
        if (decision == 'scam' && picked != null) {
            ep.Scam_Type__c = scamType;
            ep.Kind__c = 'scam';
            ep.Signal__c = picked.Id;
            ep.Topic__c = PviJson.cut(picked.Title__c, 255);
            ep.Tech__c = PviJson.cut(PviJson.str(r.json, 'tech', ''), 255);
            ep.Name = PviJson.cut(picked.Title__c, 80);
            update new Scam_Signal__c(Id = picked.Id, Status__c = 'Picked', Score__c = PviJson.num(r.json, 'score', null),
                Scout_Notes__c = PviJson.cut(PviJson.str(r.json, 'reason', ''), 255));
            appendLog(ep, 'Scout picked: ' + picked.Title__c + ' (' + PviJson.str(r.json, 'reason', '') + ')');
        } else {
            ep.Kind__c = 'explainer';
            ep.Explainer_Topic__c = PviJson.cut(PviJson.str(r.json, 'explainer_topic', 'How your phone really works'), 255);
            ep.Topic__c = ep.Explainer_Topic__c;
            ep.Tech__c = PviJson.cut(PviJson.str(r.json, 'tech', ''), 255);
            ep.Name = PviJson.cut('Explainer: ' + ep.Topic__c, 80);
            ep.Fact_OK__c = true;   // general tech explainer: no news claims to verify
            ep.Status__c = 'Writing';
            appendLog(ep, 'Scout chose an explainer: ' + ep.Topic__c + ' (' + PviJson.str(r.json, 'reason', '') + ')');
        }
        update ep;
    }

    static void factCheck(Episode__c ep, Step s) {
        Scam_Signal__c sig = [SELECT Id, Title__c, Source_Name__c, URL__c, Published__c, Official__c, Summary__c, Related_JSON__c
                              FROM Scam_Signal__c WHERE Id = :ep.Signal__c];
        PviLlm.Result r = PviLlm.callJson('FactChecker', PviAgents.factPrompt(sig), ep.Id, sig.Id, sig.Title__c);
        Boolean ok = PviJson.bool(r.json, 'facts_ok');
        String url = PviJson.str(r.json, 'source_url', sig.URL__c);
        if (ok && (String.isBlank(url) || !url.startsWith('https://'))) {
            ok = false;   // we must be able to cite it
        }
        sig.Verdict_JSON__c = PviJson.cut(r.text, 32000);
        sig.Facts_OK__c = ok;
        sig.Status__c = ok ? 'Verified' : 'Rejected';
        s.did = 'factcheck';
        if (ok) {
            ep.Fact_OK__c = true;
            ep.Fact_JSON__c = PviJson.cut(JSON.serialize(r.json), 32000);
            ep.News_Source__c = PviJson.cut(PviJson.str(r.json, 'source_name', sig.Source_Name__c), 255);
            ep.News_URL__c = url;
            try {
                ep.News_Date__c = Date.valueOf(PviJson.str(r.json, 'event_date', String.valueOf(sig.Published__c)));
            } catch (Exception e) {
                ep.News_Date__c = sig.Published__c;
            }
            if (String.isNotBlank(PviJson.str(r.json, 'tech', ''))) {
                ep.Tech__c = PviJson.cut(PviJson.str(r.json, 'tech', ''), 255);
            }
            ep.Status__c = 'Writing';
            appendLog(ep, 'Facts confirmed (' + PviJson.num(r.json, 'independent_sources', 0) + ' sources, official=' + PviJson.bool(r.json, 'official_source') + ')');
        } else {
            ep.Kind__c = null;
            ep.Signal__c = null;
            ep.Scout_Attempts__c = (ep.Scout_Attempts__c == null ? 0 : ep.Scout_Attempts__c) + 1;
            appendLog(ep, 'Facts not confirmed: ' + JSON.serialize(PviJson.arr(r.json, 'problems')) + ' -> scouting again');
        }
        update sig;
        update ep;
    }

    static void writer(Episode__c ep, Step s) {
        Map<String, Object> facts = String.isBlank(ep.Fact_JSON__c) ? new Map<String, Object>()
            : (Map<String, Object>) JSON.deserializeUntyped(ep.Fact_JSON__c);
        PviLlm.Result r = PviLlm.callJson('Writer', PviAgents.writerPrompt(ep, facts, ep.Feedback__c), ep.Id, ep.Signal__c,
            'rewrite ' + ep.Rewrite_Count__c);
        Map<String, Object> sc = r.json;
        // the news card must carry the verified source, whatever the writer typed
        if (ep.Kind__c == 'scam' && ep.News_URL__c != null) {
            Map<String, Object> news = PviJson.obj(sc, 'news');
            news.put('url', ep.News_URL__c);
            news.put('source', ep.News_Source__c);
            news.put('date', String.valueOf(ep.News_Date__c));
            sc.put('news', news);
        }
        PviValidator.dropUnusedScenes(sc);
        List<String> problems = PviValidator.validate(sc);
        ep.Script_JSON__c = JSON.serialize(sc);
        ep.Hook__c = PviJson.cut(PviJson.str(sc, 'hook', ''), 255);
        ep.Name = PviJson.cut(PviJson.str(sc, 'topic', ep.Name), 80);
        ep.Critic_JSON__c = null;
        String lengthNote = PviValidator.lengthNote(sc);
        ep.Feedback__c = !problems.isEmpty() ? 'STRUCTURE: ' + String.join(problems, '; ') : lengthNote;
        ep.Status__c = 'In Review';
        s.did = 'write';
        appendLog(ep, 'Writer draft ' + (Integer.valueOf(ep.Rewrite_Count__c == null ? 0 : ep.Rewrite_Count__c) + 1) + ': '
            + PviValidator.wordCount(sc) + ' words, ' + problems.size() + ' structural problems');
        update ep;
    }

    static void critic(Episode__c ep, Step s) {
        PviLlm.Result r = PviLlm.callJson('Critic', PviAgents.criticPrompt(ep.Script_JSON__c), ep.Id, null, ep.Hook__c);
        ep.Critic_JSON__c = PviJson.cut(JSON.serialize(r.json), 32000);
        ep.Score_Funny__c = PviJson.num(r.json, 'funny', null);
        ep.Score_Clarity__c = PviJson.num(r.json, 'clarity', null);
        ep.Score_Hook__c = PviJson.num(r.json, 'hook', null);
        ep.Score_Overall__c = PviJson.num(r.json, 'overall', null);
        s.did = 'critic';
        appendLog(ep, 'Critic: overall ' + ep.Score_Overall__c + ' (funny ' + ep.Score_Funny__c + ', clarity ' + ep.Score_Clarity__c + ', hook ' + ep.Score_Hook__c + ')');
        update ep;
    }

    static void showrunner(Episode__c ep, Step s) {
        Map<String, Object> critic = (Map<String, Object>) JSON.deserializeUntyped(ep.Critic_JSON__c);
        List<String> problems = new List<String>();
        if (String.isNotBlank(ep.Feedback__c) && ep.Feedback__c.startsWith('STRUCTURE:')) {
            problems.add(ep.Feedback__c.removeStart('STRUCTURE: '));
        }
        Integer used = ep.Rewrite_Count__c == null ? 0 : Integer.valueOf(ep.Rewrite_Count__c);
        Integer left = Math.max(0, MAX_REWRITES - used);
        String lengthNote = String.isNotBlank(ep.Feedback__c) && ep.Feedback__c.startsWith('LENGTH') ? ep.Feedback__c : null;
        PviLlm.Result r = PviLlm.callJson('Showrunner', PviAgents.showrunnerPrompt(ep, critic, left, problems, lengthNote), ep.Id, null, ep.Hook__c);
        String d = PviJson.pick(PviJson.str(r.json, 'decision', ''), new Set<String>{ 'approve', 'rewrite', 'hold', 'reject' }, 'hold');
        String reason = PviJson.str(r.json, 'reason', '');
        if (d == 'rewrite' && left == 0) {
            // it wanted polish, not a block: ship a good, fact-checked script rather than miss the day
            Decimal overall = PviJson.num(critic, 'overall', 0);
            Boolean shippable = ep.Fact_OK__c && problems.isEmpty() && overall >= 7;
            d = shippable ? 'approve' : 'hold';
            reason = (shippable ? 'rewrite limit reached, good enough (' + overall + '/10): ' : 'rewrite limit reached: ') + reason;
        }
        if (d == 'approve' && !problems.isEmpty()) {
            d = left > 0 ? 'rewrite' : 'hold';
            reason = 'structural problems must be fixed: ' + problems[0];
        }
        if (d == 'approve' && !ep.Fact_OK__c) {
            d = 'hold';
            reason = 'facts not confirmed';
        }
        ep.Decision__c = d;
        ep.Decision_Reason__c = PviJson.cut(reason, 255);
        s.did = 'showrunner:' + d;
        if (d == 'approve') {
            ep.Status__c = 'Approved';
            ep.Feedback__c = null;
            insert new Topic_Memory__c(Name = PviJson.cut(ep.Topic__c, 80), Topic__c = ep.Topic__c, Tech__c = ep.Tech__c,
                Episode__c = ep.Id, Covered_On__c = Date.today(), Keywords__c = ep.Scam_Type__c);
            if (ep.Signal__c != null) {
                update new Scam_Signal__c(Id = ep.Signal__c, Status__c = 'Used');
            }
        } else if (d == 'rewrite') {
            ep.Status__c = 'Writing';
            ep.Rewrite_Count__c = used + 1;
            ep.Feedback__c = PviJson.cut('SHOWRUNNER: ' + PviJson.str(r.json, 'notes_for_writer', reason)
                + '\nCRITIC MUST FIX: ' + JSON.serialize(PviJson.arr(critic, 'must_fix'))
                + (problems.isEmpty() ? '' : '\nSTRUCTURE: ' + String.join(problems, '; ')), 16000);
            ep.Critic_JSON__c = null;
        } else if (d == 'hold') {
            ep.Status__c = 'Held';
        } else {
            ep.Status__c = 'Rejected';
        }
        appendLog(ep, 'Showrunner: ' + d + ' (' + reason + ')');
        update ep;
    }

    static void renderReview(Episode__c ep, Step s) {
        PviLlm.Result r = PviLlm.callJson('Showrunner', PviAgents.renderReviewPrompt(ep), ep.Id, null, 'render review');
        String d = PviJson.pick(PviJson.str(r.json, 'decision', ''), new Set<String>{ 'ready', 'rerender', 'rewrite', 'hold' }, 'hold');
        String reason = PviJson.str(r.json, 'reason', '');
        Integer renders = ep.Render_Attempts__c == null ? 0 : Integer.valueOf(ep.Render_Attempts__c);
        Integer used = ep.Rewrite_Count__c == null ? 0 : Integer.valueOf(ep.Rewrite_Count__c);
        if (d == 'rerender' && renders >= MAX_RENDERS) {
            d = 'hold';
            reason = 'render limit reached: ' + reason;
        }
        if (d == 'rewrite' && used >= MAX_REWRITES) {
            d = 'hold';
            reason = 'rewrite limit reached: ' + reason;
        }
        if (d == 'ready' && !ep.Craft_Pass__c) {
            d = 'hold';
            reason = 'craft QA failed: ' + reason;
        }
        ep.Decision__c = d == 'ready' ? 'ready' : (d == 'rerender' ? 'rerender' : d);
        ep.Decision_Reason__c = PviJson.cut(reason, 255);
        s.did = 'review:' + d;
        if (d == 'ready') {
            Playbook__c pb = PviGuard.playbook();
            if (pb != null && pb.Auto_Approve__c) {
                ep.Status__c = 'Approved';          // auto-approve: go straight to the final (Gemini) render
                ep.Final_Render__c = true;
                ep.Render_Attempts__c = 0;
            } else {
                ep.Status__c = 'Ready';             // preview ready: the owner's Approve triggers the final render
            }
        } else if (d == 'rerender') {
            ep.Status__c = 'Approved';
        } else if (d == 'rewrite') {
            ep.Status__c = 'Writing';
            ep.Rewrite_Count__c = used + 1;
            ep.Feedback__c = PviJson.cut('AFTER RENDER: ' + PviJson.str(r.json, 'notes_for_writer', reason), 16000);
        } else {
            ep.Status__c = 'Held';
        }
        appendLog(ep, 'Render review: ' + d + ' (' + reason + ')');
        update ep;
    }

    // ---------- strategist + cleanup ----------
    public static String strategist() {
        List<Map<String, Object>> perf = new List<Map<String, Object>>();
        for (Social_Post__c p : [
            SELECT Platform__c, Views__c, Likes__c, Comments__c, Shares__c, Saves__c, Avg_View_Pct__c, Posted_At__c,
                Episode__r.Kind__c, Episode__r.Topic__c, Episode__r.Hook__c, Episode__r.Score_Overall__c
            FROM Social_Post__c WHERE Status__c = 'Posted' AND Posted_At__c = LAST_N_DAYS:30 LIMIT 200
        ]) {
            perf.add(new Map<String, Object>{ 'platform' => p.Platform__c, 'views' => p.Views__c, 'likes' => p.Likes__c,
                'comments' => p.Comments__c, 'shares' => p.Shares__c, 'saves' => p.Saves__c, 'avg_view_pct' => p.Avg_View_Pct__c,
                'kind' => p.Episode__r.Kind__c, 'topic' => p.Episode__r.Topic__c, 'hook' => p.Episode__r.Hook__c,
                'critic_overall' => p.Episode__r.Score_Overall__c, 'posted' => p.Posted_At__c });
        }
        if (perf.isEmpty()) {
            PviLlm.log('Strategist', 'skipped', null, null, null, 'no posted Reels yet', null, null, 0);
            PviLlm.flush();
            return 'skipped: no posts yet';
        }
        PviLlm.Result r = PviLlm.callJson('Strategist', PviAgents.strategistPrompt(perf), null, null, perf.size() + ' posts');
        Playbook__c pb = PviGuard.playbook();
        Decimal mix = PviJson.num(r.json, 'scam_mix_pct', pb.Scam_Mix_Pct__c);
        pb.Scam_Mix_Pct__c = Math.max(0, Math.min(100, mix));
        pb.Strategy_Notes__c = PviJson.cut(PviJson.str(r.json, 'strategy_notes', pb.Strategy_Notes__c), 16000);
        pb.Agent_Updated__c = Datetime.now();
        List<Agent_Lesson__c> ls = new List<Agent_Lesson__c>();
        Set<String> agents = new Set<String>{ 'Scout', 'FactChecker', 'Writer', 'Critic', 'Showrunner', 'Strategist', 'All' };
        for (Object o : PviJson.arr(r.json, 'lessons')) {
            Map<String, Object> l = (Map<String, Object>) o;
            String a = PviJson.str(l, 'agent', 'All');
            Integer days = Integer.valueOf(PviJson.num(l, 'days_valid', 14));
            ls.add(new Agent_Lesson__c(Name = PviJson.cut(PviJson.str(l, 'lesson', ''), 80), Agent__c = agents.contains(a) ? a : 'All',
                Lesson__c = PviJson.cut(PviJson.str(l, 'lesson', ''), 4000), Evidence__c = PviJson.cut(PviJson.str(l, 'evidence', ''), 8000),
                Active__c = true, Expires__c = Date.today().addDays(Math.max(1, Math.min(90, days)))));
        }
        update pb;
        insert ls;
        PviLlm.flush();
        return 'strategy updated, ' + ls.size() + ' lessons';
    }

    /**
     * Nightly retention, so the 5 MB data limit (about 2 KB a record) holds for years.
     * Steady state is about 1,300 records (~2.6 MB). If storage still passes 70 %, every window halves.
     * Keeps: Characters, Sources, Playbook, Lessons, and any episode still on its way to posting.
     */
    public static Integer cleanup() {
        Integer f = storageTight() ? 2 : 1;
        Datetime now = Datetime.now();
        Integer n = 0;
        n += purge([SELECT Id FROM Agent_Run__c WHERE CreatedDate < :now.addDays(-14 / f) LIMIT 2000]);
        n += purge([SELECT Id FROM Login_Attempt__c WHERE CreatedDate < :now.addDays(-14 / f) LIMIT 2000]);
        n += purge([SELECT Id FROM Scam_Signal__c WHERE Status__c != 'Used' AND CreatedDate < :now.addDays(-14 / f) LIMIT 2000]);
        n += purge([SELECT Id FROM Scam_Signal__c WHERE Status__c = 'Used' AND CreatedDate < :now.addDays(-90 / f) LIMIT 2000]);
        n += purge([SELECT Id FROM Usage_Ledger__c WHERE CreatedDate < :now.addDays(-60 / f) LIMIT 2000]);
        n += purge([SELECT Id FROM Episode__c WHERE Status__c IN ('Held', 'Rejected', 'Failed', 'Planned', 'Writing', 'In Review')
            AND CreatedDate < :now.addDays(-30 / f) LIMIT 2000]);
        n += purge([SELECT Id FROM Episode__c WHERE Status__c = 'Posted' AND CreatedDate < :now.addDays(-120 / f) LIMIT 2000]);
        n += purge([SELECT Id FROM Social_Post__c WHERE CreatedDate < :now.addDays(-120 / f) LIMIT 2000]);
        n += purge([SELECT Id FROM Topic_Memory__c WHERE CreatedDate < :now.addDays(-180 / f) LIMIT 2000]);
        PviLlm.log('Cleanup', 'ok', null, null, null, 'deleted ' + n + ' old records' + (f > 1 ? ' (storage over 70 %: short windows)' : ''), null, null, 0);
        PviLlm.flush();
        return n;
    }

    /** True when org data storage is over 70 % used. */
    public static Boolean storageTight() {
        System.OrgLimit l = storageLimit();
        return l != null && l.getLimit() > 0 && l.getValue() * 10 > l.getLimit() * 7;
    }

    public static System.OrgLimit storageLimit() {
        try {
            return OrgLimits.getMap().get('DataStorageMB');
        } catch (Exception e) {
            return null;
        }
    }

    private static Integer purge(List<SObject> rows) {
        if (rows.isEmpty()) {
            return 0;
        }
        delete rows;
        Database.emptyRecycleBin(rows);   // deleted rows leave the recycle bin at once
        return rows.size();
    }
}
