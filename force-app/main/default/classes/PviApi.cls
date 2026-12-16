/**
 * REST API for the GitHub factory. The factory only executes: it sends news, pumps the flow, renders what is
 * approved and reports facts back. Every decision stays in Salesforce.
 *
 *  POST /pvi/v1/signals        {signals:[...]}           upsert news found by the fetcher
 *  POST /pvi/v1/plan           {test:true}               make sure an episode is planned
 *  POST /pvi/v1/tick                                     run the next agent step in the background
 *  GET  /pvi/v1/status?id=                               episode status (for polling)
 *  GET  /pvi/v1/render/next                              claim the next approved episode to render
 *  POST /pvi/v1/render/result  {...}                     render facts (video, cover, QA, captions)
 *  GET  /pvi/v1/post/next?platform=Instagram             guarded: the episode to post now, or why not
 *                                    (only in the posting window after an HQ post time; &now=1 = owner's manual 'post now')
 *  POST /pvi/v1/post/result    {...}                     posting outcome
 *  POST /pvi/v1/metrics        {posts:[...]}             platform metrics
 *  GET  /pvi/v1/ledger?day=    POST /pvi/v1/ledger       usage ledger (Cloudflare Neurons, TTS, LLM)
 *  GET  /pvi/v1/config                                   characters' voices + posting flags
 */
@RestResource(urlMapping='/pvi/v1/*')
global with sharing class PviApi {

    @HttpGet
    global static void doGet() {
        RestRequest req = RestContext.request;
        String path = route(req);
        Map<String, Object> out;
        if (path == 'status') {
            out = status(req.params.get('id'));
        } else if (path == 'render/next') {
            out = renderNext();
        } else if (path == 'post/next') {
            out = postNext(req.params.get('platform'), Datetime.now(), req.params.get('now') == '1');
        } else if (path == 'ledger') {
            out = ledgerGet(req.params.get('day'));
        } else if (path == 'config') {
            out = config();
        } else {
            out = new Map<String, Object>{ 'error' => 'unknown path ' + path };
            RestContext.response.statusCode = 404;
        }
        respond(out);
    }

    @HttpPost
    global static void doPost() {
        RestRequest req = RestContext.request;
        String path = route(req);
        Map<String, Object> body = req.requestBody == null || req.requestBody.size() == 0 ? new Map<String, Object>()
            : (Map<String, Object>) JSON.deserializeUntyped(req.requestBody.toString());
        Map<String, Object> out;
        if (path == 'signals') {
            out = signals(body);
        } else if (path == 'plan') {
            out = new Map<String, Object>{ 'episode' => PviFlow.plan(body.get('test') == null ? true : PviJson.bool(body, 'test')) };
        } else if (path == 'tick') {
            out = tick();
        } else if (path == 'render/result') {
            out = renderResult(body);
        } else if (path == 'render/progress') {
            out = renderProgress(body);
        } else if (path == 'post/result') {
            out = postResult(body);
        } else if (path == 'metrics') {
            out = metrics(body);
        } else if (path == 'ledger') {
            out = ledgerPost(body);
        } else {
            out = new Map<String, Object>{ 'error' => 'unknown path ' + path };
            RestContext.response.statusCode = 404;
        }
        respond(out);
    }

    static String route(RestRequest req) {
        return req.requestURI.substringAfter('/pvi/v1/').substringBefore('?').removeEnd('/');
    }

    static void respond(Map<String, Object> out) {
        RestContext.response.addHeader('Content-Type', 'application/json');
        RestContext.response.responseBody = Blob.valueOf(JSON.serialize(out));
    }

    // ---------- signals ----------
    public static Map<String, Object> signals(Map<String, Object> body) {
        List<Scam_Signal__c> rows = new List<Scam_Signal__c>();
        for (Object o : PviJson.arr(body, 'signals')) {
            Map<String, Object> m = (Map<String, Object>) o;
            String key = PviJson.str(m, 'key', null);
            if (String.isBlank(key)) {
                continue;
            }
            Scam_Signal__c s = new Scam_Signal__c(Ext_Key__c = PviJson.cut(key, 255),
                Name = PviJson.cut(PviJson.str(m, 'title', key), 80), Title__c = PviJson.cut(PviJson.str(m, 'title', ''), 255),
                Summary__c = PviJson.cut(PviJson.str(m, 'summary', ''), 8000), Source_Name__c = PviJson.cut(PviJson.str(m, 'source', ''), 255),
                URL__c = PviJson.cut(PviJson.str(m, 'url', null), 255), Official__c = PviJson.bool(m, 'official'),
                Kind__c = PviJson.pick(PviJson.str(m, 'kind', 'scam'), new Set<String>{ 'scam', 'tech' }, 'scam'),
                Cluster_Key__c = PviJson.cut(PviJson.str(m, 'cluster', ''), 255),
                Related_JSON__c = PviJson.cut(JSON.serialize(PviJson.arr(m, 'related')), 32000));
            try {
                s.Published__c = Date.valueOf(PviJson.str(m, 'date', String.valueOf(Date.today())));
            } catch (Exception e) {
                s.Published__c = Date.today();
            }
            rows.add(s);
        }
        // keep the status of signals we already know (don't reset Used/Rejected to New)
        Set<String> keys = new Set<String>();
        for (Scam_Signal__c s : rows) {
            keys.add(s.Ext_Key__c);
        }
        Set<String> known = new Set<String>();
        for (Scam_Signal__c s : [SELECT Ext_Key__c FROM Scam_Signal__c WHERE Ext_Key__c IN :keys]) {
            known.add(s.Ext_Key__c);
        }
        for (Scam_Signal__c s : rows) {
            if (!known.contains(s.Ext_Key__c)) {
                s.Status__c = 'New';
            }
        }
        Database.upsert(rows, Scam_Signal__c.Ext_Key__c, false);
        return new Map<String, Object>{ 'received' => rows.size(), 'new' => rows.size() - known.size() };
    }

    // ---------- flow ----------
    public static Map<String, Object> tick() {
        if (UserInfo.getUserType() == 'Guest') {
            // admin-site visitors can't run the AI agents: the 30-minute scheduler (runs as the owner) picks it up
            return new Map<String, Object>{ 'queued' => false, 'scheduled' => true };
        }
        Integer running = [SELECT COUNT() FROM AsyncApexJob WHERE ApexClass.Name = 'PviFlowJob' AND Status IN ('Queued', 'Preparing', 'Processing', 'Holding')];
        if (running == 0) {
            System.enqueueJob(new PviFlowJob(4));
        }
        return new Map<String, Object>{ 'queued' => running == 0, 'already_running' => running > 0 };
    }

    public static Map<String, Object> status(String id) {
        List<Episode__c> rows = String.isBlank(id)
            ? [SELECT Id, Name, Status__c, Decision__c, Decision_Reason__c, Kind__c, CreatedDate, Retry_After__c FROM Episode__c ORDER BY CreatedDate DESC LIMIT 1]
            : [SELECT Id, Name, Status__c, Decision__c, Decision_Reason__c, Kind__c, CreatedDate, Retry_After__c FROM Episode__c WHERE Id = :id];
        if (rows.isEmpty()) {
            return new Map<String, Object>{ 'error' => 'not found' };
        }
        Episode__c e = rows[0];
        Integer running = [SELECT COUNT() FROM AsyncApexJob WHERE ApexClass.Name = 'PviFlowJob' AND Status IN ('Queued', 'Preparing', 'Processing', 'Holding')];
        return new Map<String, Object>{ 'id' => e.Id, 'name' => e.Name, 'status' => e.Status__c, 'decision' => e.Decision__c,
            'reason' => e.Decision_Reason__c, 'kind' => e.Kind__c, 'flow_running' => running > 0,
            'created_ist' => e.CreatedDate.format('yyyy-MM-dd', 'Asia/Kolkata'),
            'render_waiting' => e.Retry_After__c != null && e.Retry_After__c > Datetime.now() };
    }

    // ---------- render ----------
    public static Map<String, Object> renderNext() {
        Datetime now = Datetime.now();
        List<Episode__c> rows = [SELECT Id, Name, Script_JSON__c, Render_Attempts__c, Is_Test__c, Final_Render__c FROM Episode__c
                                 WHERE Status__c = 'Approved' AND (Retry_After__c = null OR Retry_After__c <= :now) LIMIT 1 FOR UPDATE];
        if (rows.isEmpty()) {
            return new Map<String, Object>{ 'episode' => null };
        }
        Episode__c e = rows[0];
        e.Status__c = 'Rendering';
        e.Render_Attempts__c = (e.Render_Attempts__c == null ? 0 : e.Render_Attempts__c) + 1;
        update e;
        return new Map<String, Object>{ 'episode' => e.Id, 'name' => e.Name, 'attempt' => e.Render_Attempts__c,
            'is_test' => e.Is_Test__c, 'final' => e.Final_Render__c, 'script' => JSON.deserializeUntyped(e.Script_JSON__c), 'voices' => voices() };
    }

    /** The factory reports each stage so the admin site can show it live. */
    public static Map<String, Object> renderProgress(Map<String, Object> b) {
        Episode__c e = new Episode__c(Id = PviJson.str(b, 'episode', null), Progress__c = PviJson.cut(PviJson.str(b, 'text', ''), 255),
            Progress_At__c = Datetime.now());
        if (String.isNotBlank(PviJson.str(b, 'run_url', null))) {
            e.Run_URL__c = PviJson.cut(PviJson.str(b, 'run_url', null), 255);
        }
        update e;
        return new Map<String, Object>{ 'ok' => true };
    }

    /** Gemini free quota resets at midnight Pacific (08:00 UTC in winter, 07:00 in summer): use 08:10 UTC. */
    public static Datetime nextGeminiReset(Datetime now) {
        Datetime t = Datetime.newInstanceGmt(now.dateGmt(), Time.newInstance(8, 10, 0, 0));
        return t > now ? t : t.addDays(1);
    }

    public static Map<String, Object> renderResult(Map<String, Object> b) {
        Episode__c e = [SELECT Id, Log__c, Rewrite_Count__c, Status__c, Final_Render__c, Render_Attempts__c FROM Episode__c
                        WHERE Id = :PviJson.str(b, 'episode', null)];
        Boolean ok = PviJson.bool(b, 'ok');
        String stage = PviJson.str(b, 'stage', '');
        Map<String, Object> qa = PviJson.obj(b, 'qa');
        e.Run_URL__c = PviJson.cut(PviJson.str(b, 'run_url', null), 255);
        e.Progress__c = null;
        if (ok) {
            e.Video_URL__c = PviJson.cut(PviJson.str(b, 'video_url', null), 255);
            e.Cover_URL__c = PviJson.cut(PviJson.str(b, 'cover_url', null), 255);
            e.Duration__c = PviJson.num(b, 'duration', null);
            e.QA_JSON__c = PviJson.cut(JSON.serialize(b.get('qa')), 32000);
            e.Craft_Pass__c = PviJson.bool(qa, 'craft_pass');
            e.Voice_Fallback__c = !PviJson.bool(qa, 'primary_voice');
            e.IG_Caption__c = PviJson.cut(PviJson.str(b, 'ig_caption', null), 4000);
            Map<String, Object> yt = PviJson.obj(b, 'youtube');
            e.YT_Title__c = PviJson.cut(PviJson.str(yt, 'title', null), 255);
            e.YT_Description__c = PviJson.cut(PviJson.str(yt, 'description', null), 6000);
            e.YT_Tags__c = PviJson.cut(JSON.serialize(PviJson.arr(yt, 'tags')), 2000);
            e.Retry_After__c = null;
            if (e.Final_Render__c) {
                // final render: same approved script, now with Gemini voices. No second review needed: QA decides.
                Boolean good = e.Craft_Pass__c && !e.Voice_Fallback__c;
                e.Status__c = good ? 'Ready' : 'Held';
                e.Decision__c = good ? 'ready' : 'hold';
                e.Decision_Reason__c = good ? 'Final voice done: posts at the next slot' : 'Final render failed QA: owner must look';
            } else {
                e.Status__c = 'Rendered';
            }
            PviFlow.appendLog(e, (e.Final_Render__c ? 'Final render' : 'Preview render') + ': ' + e.Duration__c + 's, craft_pass=' + e.Craft_Pass__c + ', issues=' + JSON.serialize(PviJson.arr(qa, 'issues')));
        } else if (stage == 'voice') {
            // final voice ran out of Gemini quota: wait for the reset (lines already made are cached, not re-bought)
            e.Status__c = 'Approved';
            e.Render_Attempts__c = Math.max(0, (e.Render_Attempts__c == null ? 1 : e.Render_Attempts__c) - 1);
            e.Retry_After__c = nextGeminiReset(Datetime.now());
            e.Decision_Reason__c = 'Gemini voice quota used up: final voice resumes after the daily reset';
            PviFlow.appendLog(e, 'Final voice paused until ' + e.Retry_After__c.formatGmt('yyyy-MM-dd HH:mm') + ' UTC: '
                + JSON.serialize(PviJson.arr(b, 'issues')));
        } else if (stage == 'validate' || stage == 'fit') {
            e.Final_Render__c = false;
            // script problem found by the factory: back to the writer (counts as a rewrite)
            Integer used = e.Rewrite_Count__c == null ? 0 : Integer.valueOf(e.Rewrite_Count__c);
            String issues = JSON.serialize(PviJson.arr(b, 'issues'));
            if (used >= PviFlow.MAX_REWRITES) {
                e.Status__c = 'Held';
                e.Decision_Reason__c = PviJson.cut('factory: ' + issues, 255);
            } else {
                e.Status__c = 'Writing';
                e.Rewrite_Count__c = used + 1;
                e.Feedback__c = PviJson.cut('STRUCTURE (from the render factory): ' + issues, 16000);
            }
            PviFlow.appendLog(e, 'Factory rejected the script at ' + stage + ': ' + issues);
        } else {
            e.Status__c = 'Approved';  // infrastructure error: the factory may retry (render attempts are counted)
            PviFlow.appendLog(e, 'Render failed: ' + PviJson.cut(PviJson.str(b, 'error', ''), 500));
            if ([SELECT Render_Attempts__c FROM Episode__c WHERE Id = :e.Id].Render_Attempts__c >= PviFlow.MAX_RENDERS) {
                e.Status__c = 'Held';
                e.Decision_Reason__c = 'render failed ' + PviFlow.MAX_RENDERS + ' times';
            }
        }
        update e;
        return new Map<String, Object>{ 'status' => e.Status__c };
    }

    // ---------- posting (guarded) ----------
    public static Map<String, Object> postNext(String platform) {
        return postNext(platform, Datetime.now(), false);
    }

    /** now: the time to judge; manual: the owner's deliberate 'post now' (skips only the time window, never the guard). */
    public static Map<String, Object> postNext(String platform, Datetime now, Boolean manual) {
        String p = String.isBlank(platform) ? 'Instagram' : platform;
        PviGuard.Verdict g = PviGuard.canPost(p, now);
        if (!g.allowed) {
            return new Map<String, Object>{ 'episode' => null, 'reason' => g.reason };
        }
        if (manual != true && !PviGuard.inPostWindow(now)) {
            return new Map<String, Object>{ 'episode' => null, 'reason' => 'not posting time: waits for ' + PviGuard.playbook().Post_Times_IST__c + ' IST' };
        }
        Set<Id> done = new Set<Id>();
        for (Social_Post__c sp : [SELECT Episode__c FROM Social_Post__c WHERE Platform__c = :p AND Status__c IN ('Posted', 'Queued')]) {
            done.add(sp.Episode__c);
        }
        for (Episode__c e : [SELECT Id, Name, Status__c, Owner_Approved__c, Craft_Pass__c, Fact_OK__c, Voice_Fallback__c, Final_Render__c,
                                 Scheduled_For__c, Video_URL__c, Cover_URL__c, IG_Caption__c, YT_Title__c, YT_Description__c, YT_Tags__c
                             FROM Episode__c WHERE Status__c IN ('Ready', 'Posted') ORDER BY Scheduled_For__c NULLS LAST, CreatedDate LIMIT 20]) {
            if (done.contains(e.Id)) {
                continue;
            }
            PviGuard.Verdict v = PviGuard.episodeOk(e);
            if (v.allowed) {
                return new Map<String, Object>{ 'episode' => e.Id, 'video_url' => e.Video_URL__c, 'cover_url' => e.Cover_URL__c,
                    'ig_caption' => e.IG_Caption__c, 'yt_title' => e.YT_Title__c, 'yt_description' => e.YT_Description__c,
                    'yt_tags' => e.YT_Tags__c == null ? new List<Object>() : JSON.deserializeUntyped(e.YT_Tags__c) };
            }
        }
        return new Map<String, Object>{ 'episode' => null, 'reason' => 'nothing approved and ready' };
    }

    public static Map<String, Object> postResult(Map<String, Object> b) {
        Boolean ok = PviJson.bool(b, 'ok');
        Boolean blocked = PviJson.bool(b, 'blocked');
        Social_Post__c sp = new Social_Post__c(Episode__c = PviJson.str(b, 'episode', null),
            Name = PviJson.cut(PviJson.str(b, 'platform', '') + ' ' + Datetime.now().format('yyyy-MM-dd HH:mm'), 80),
            Platform__c = PviJson.str(b, 'platform', 'Instagram'), Status__c = ok ? 'Posted' : (blocked ? 'Blocked' : 'Failed'),
            External_Id__c = PviJson.cut(PviJson.str(b, 'external_id', null), 255), Permalink__c = PviJson.cut(PviJson.str(b, 'permalink', null), 255),
            Posted_At__c = ok ? Datetime.now() : null, Error__c = PviJson.cut(PviJson.str(b, 'error', null), 255));
        insert sp;
        if (blocked) {
            // "API access blocked": stop every posting path at once; the owner un-pauses after fixing the token
            Playbook__c pb = PviGuard.playbook();
            pb.Paused__c = true;
            update pb;
        }
        if (ok) {
            update new Episode__c(Id = sp.Episode__c, Status__c = 'Posted', Posted_At__c = Datetime.now(), Is_Test__c = false);
        }
        return new Map<String, Object>{ 'post' => sp.Id, 'paused' => blocked };
    }

    public static Map<String, Object> metrics(Map<String, Object> b) {
        Map<String, Map<String, Object>> byId = new Map<String, Map<String, Object>>();
        for (Object o : PviJson.arr(b, 'posts')) {
            Map<String, Object> m = (Map<String, Object>) o;
            byId.put(PviJson.str(m, 'external_id', ''), m);
        }
        List<Social_Post__c> rows = [SELECT Id, External_Id__c FROM Social_Post__c WHERE External_Id__c IN :byId.keySet()];
        for (Social_Post__c sp : rows) {
            Map<String, Object> m = byId.get(sp.External_Id__c);
            sp.Views__c = PviJson.num(m, 'views', null);
            sp.Likes__c = PviJson.num(m, 'likes', null);
            sp.Comments__c = PviJson.num(m, 'comments', null);
            sp.Shares__c = PviJson.num(m, 'shares', null);
            sp.Saves__c = PviJson.num(m, 'saves', null);
            sp.Avg_View_Pct__c = PviJson.num(m, 'avg_view_pct', null);
            sp.Watch_Time_Min__c = PviJson.num(m, 'watch_time_min', null);
            sp.Metrics_At__c = Datetime.now();
        }
        update rows;
        return new Map<String, Object>{ 'updated' => rows.size() };
    }

    // ---------- ledger + config ----------
    public static Map<String, Object> ledgerGet(String day) {
        String d = String.isBlank(day) ? Datetime.now().formatGmt('yyyy-MM-dd') : day;
        List<Usage_Ledger__c> rows = [SELECT Neurons__c, TTS_Calls__c, LLM_Calls__c FROM Usage_Ledger__c WHERE Day_Key__c = :d];
        return rows.isEmpty() ? new Map<String, Object>{ 'day' => d, 'neurons' => 0, 'tts' => 0 }
            : new Map<String, Object>{ 'day' => d, 'neurons' => rows[0].Neurons__c, 'tts' => rows[0].TTS_Calls__c };
    }

    public static Map<String, Object> ledgerPost(Map<String, Object> b) {
        String d = PviJson.str(b, 'day', Datetime.now().formatGmt('yyyy-MM-dd'));
        List<Usage_Ledger__c> rows = [SELECT Id, Neurons__c, TTS_Calls__c FROM Usage_Ledger__c WHERE Day_Key__c = :d];
        Usage_Ledger__c u = rows.isEmpty() ? new Usage_Ledger__c(Name = d, Day_Key__c = d, Neurons__c = 0, TTS_Calls__c = 0) : rows[0];
        // never go down: the larger of what we know and what the factory reports
        u.Neurons__c = Math.max(u.Neurons__c == null ? 0 : u.Neurons__c, PviJson.num(b, 'neurons', 0));
        u.TTS_Calls__c = (u.TTS_Calls__c == null ? 0 : u.TTS_Calls__c) + PviJson.num(b, 'tts_add', 0);
        upsert u;
        return new Map<String, Object>{ 'day' => d, 'neurons' => u.Neurons__c };
    }

    public static Map<String, Object> voices() {
        Map<String, Object> out = new Map<String, Object>();
        for (Character__c c : [SELECT Key__c, Gemini_Voice__c, Kokoro_Voice__c, Speed__c, Persona__c FROM Character__c]) {
            out.put(c.Key__c, new Map<String, Object>{ 'gemini' => c.Gemini_Voice__c, 'kokoro' => c.Kokoro_Voice__c,
                'speed' => c.Speed__c == null ? 1.0 : c.Speed__c, 'persona' => c.Persona__c });
        }
        return out;
    }

    public static Map<String, Object> config() {
        Playbook__c pb = PviGuard.playbook();
        return new Map<String, Object>{ 'voices' => voices(), 'posting_enabled' => pb != null && pb.Posting_Enabled__c,
            'paused' => pb == null || pb.Paused__c, 'test_requested' => pb != null && pb.Test_Requested__c };
    }
}
