/**
 * Backend for the owner's admin site (public LWR site with its own login).
 * Site visitors have no data access, so this runs in system mode and every action first checks the signed
 * login token (PviAuth.require). Without a valid token nothing is read or changed.
 */
public without sharing class PviAdminController {

    @AuraEnabled
    public static Map<String, Object> login(String username, String password) {
        return PviAuth.login(username, password);
    }

    @AuraEnabled
    public static Boolean check(String token) {
        return PviAuth.valid(token);
    }


    @AuraEnabled(cacheable=false)
    public static Map<String, Object> overview(String token) {
        PviAuth.require(token);
        PviGuard.reset();
        Playbook__c pb = PviGuard.playbook();
        Map<String, Integer> byStatus = new Map<String, Integer>();
        for (AggregateResult ar : [SELECT Status__c s, COUNT(Id) n FROM Episode__c GROUP BY Status__c]) {
            byStatus.put(String.valueOf(ar.get('s')), Integer.valueOf(ar.get('n')));
        }
        String day = Datetime.now().formatGmt('yyyy-MM-dd');
        List<Usage_Ledger__c> led = [SELECT Neurons__c, TTS_Calls__c FROM Usage_Ledger__c WHERE Day_Key__c = :day];
        Datetime since = Datetime.now().addHours(-24);
        Integer llmToday = [SELECT COUNT() FROM Agent_Run__c WHERE CreatedDate >= :since AND Model__c != null];
        Integer newSignals = [SELECT COUNT() FROM Scam_Signal__c WHERE Status__c = 'New'];
        Integer posted24 = [SELECT COUNT() FROM Social_Post__c WHERE Status__c = 'Posted' AND Posted_At__c >= :since];
        return new Map<String, Object>{
            'playbook' => pb, 'byStatus' => byStatus, 'neuronsToday' => led.isEmpty() ? 0 : led[0].Neurons__c,
            'ttsToday' => led.isEmpty() ? 0 : led[0].TTS_Calls__c, 'llmCalls24h' => llmToday, 'newSignals' => newSignals,
            'posted24h' => posted24, 'health' => health(), 'postInstagram' => PviGuard.canPost('Instagram', Datetime.now()).reason,
            'postYouTube' => PviGuard.canPost('YouTube', Datetime.now()).reason, 'now' => now(pb)
        };
    }

    /** "Right now": the latest episode in plain words, its step, and live factory progress. */
    public static Map<String, Object> now(Playbook__c pb) {
        List<Episode__c> rows = [SELECT Id, Name, Hook__c, Status__c, Final_Render__c, Owner_Approved__c, Retry_After__c, Progress__c,
                                    Progress_At__c, Run_URL__c, Log__c, LastModifiedDate, Decision_Reason__c, Rewrite_Count__c
                                 FROM Episode__c ORDER BY LastModifiedDate DESC LIMIT 1];
        if (rows.isEmpty()) {
            return new Map<String, Object>{ 'text' => 'Nothing yet. The next reel starts at 2:00 PM.', 'busy' => false, 'step' => 0 };
        }
        Episode__c e = rows[0];
        Boolean agents = [SELECT COUNT() FROM AsyncApexJob WHERE ApexClass.Name = 'PviFlowJob'
                          AND Status IN ('Queued', 'Preparing', 'Processing', 'Holding')] > 0;
        Boolean auto = pb != null && pb.Auto_Approve__c;
        Boolean waiting = e.Retry_After__c != null && e.Retry_After__c > Datetime.now();
        String s = e.Status__c, text, detail = '';
        Integer step = 0;
        Boolean busy = true;
        if (s == 'Planned') {
            text = '🔎 Picking today\'s story from the news'; step = 1;
        } else if (s == 'Writing') {
            text = '✍️ Writing the script' + (e.Rewrite_Count__c > 0 ? ' (rewrite ' + e.Rewrite_Count__c + ')' : ''); step = 3;
        } else if (s == 'In Review') {
            text = '🧐 Critic and showrunner are reviewing the script'; step = 4;
        } else if (s == 'Approved' && waiting) {
            text = '⏸ Final voice paused: the free Gemini quota is used up'; step = 7; busy = false;
            detail = 'It resumes by itself after the daily reset.';
        } else if (s == 'Approved') {
            text = e.Final_Render__c ? '🎙 Starting the final reel with Gemini voices' : '🎬 Starting the preview reel'; step = e.Final_Render__c ? 7 : 5;
            detail = 'GitHub picks it up within a few minutes.';
        } else if (s == 'Rendering') {
            text = e.Final_Render__c ? '🎙 Making the final reel' : '🎬 Making the preview reel'; step = e.Final_Render__c ? 7 : 5;
        } else if (s == 'Rendered') {
            text = '🧐 The showrunner is checking the reel'; step = 5;
        } else if (s == 'Ready' && !e.Final_Render__c) {
            text = '👀 Preview ready: watch it and tap Approve'; step = 6; busy = false;
        } else if (s == 'Ready') {
            text = (e.Owner_Approved__c || auto) ? '✅ Final reel ready: it posts at the next slot' : '✅ Final reel ready: tap Approve to post';
            step = 8; busy = false;
        } else if (s == 'Posted') {
            text = '📣 Posted'; step = 10; busy = false;
        } else if (s == 'Held') {
            text = '✋ Held: it needs you'; busy = false; detail = e.Decision_Reason__c;
        } else {
            text = s; busy = false; detail = e.Decision_Reason__c;
        }
        if (busy && (s == 'Planned' || s == 'Writing' || s == 'In Review') && !agents) {
            detail = 'Waiting for the AI agents to start (within a few minutes).';
        }
        List<String> lines = String.isBlank(e.Log__c) ? new List<String>() : e.Log__c.split('\n');
        List<String> last = new List<String>();
        for (Integer i = lines.size() - 1; i >= 0 && last.size() < 4; i--) {
            if (String.isNotBlank(lines[i])) {
                last.add(lines[i]);
            }
        }
        return new Map<String, Object>{ 'id' => e.Id, 'name' => e.Name, 'hook' => e.Hook__c, 'status' => s, 'text' => text,
            'detail' => detail, 'busy' => busy, 'step' => step, 'agents' => agents,
            'progress' => s == 'Rendering' ? e.Progress__c : null, 'progressAt' => e.Progress_At__c,
            'updated' => e.LastModifiedDate, 'runUrl' => e.Run_URL__c, 'retryAfter' => e.Retry_After__c, 'log' => last };
    }

    /** Start the GitHub factory now (pump runs the agents as the integration user, then renders). */
    static void startFactory() {
        PviGitHub.start(new List<PviGitHub.Dispatch>{ new PviGitHub.Dispatch('pump.yml', new Map<String, Object>()) });
    }

    /** Things that need the owner, in plain words. */
    public static List<Map<String, String>> health() {
        List<Map<String, String>> out = new List<Map<String, String>>();
        Datetime since = Datetime.now().addHours(-24);
        Integer errs = [SELECT COUNT() FROM Agent_Run__c WHERE Status__c = 'error' AND CreatedDate >= :since];
        if (errs > 0) {
            out.add(new Map<String, String>{ 'level' => 'warn', 'text' => errs + ' agent errors in the last 24 h (see Health)' });
        }
        Integer held = [SELECT COUNT() FROM Episode__c WHERE Status__c = 'Held'];
        if (held > 0) {
            out.add(new Map<String, String>{ 'level' => 'warn', 'text' => held + ' episode(s) held: open Episodes to decide' });
        }
        Integer ready = [SELECT COUNT() FROM Episode__c WHERE Status__c = 'Ready' AND Owner_Approved__c = false];
        if (ready > 0) {
            out.add(new Map<String, String>{ 'level' => 'info', 'text' => ready + ' reel(s) ready for your review' });
        }
        Playbook__c pb = PviGuard.playbook();
        if (pb != null && pb.Paused__c) {
            out.add(new Map<String, String>{ 'level' => 'warn', 'text' => 'Posting is PAUSED' });
        }
        Integer blocked = [SELECT COUNT() FROM Social_Post__c WHERE Status__c = 'Blocked' AND CreatedDate = LAST_N_DAYS:7];
        if (blocked > 0) {
            out.add(new Map<String, String>{ 'level' => 'error', 'text' => 'Meta said "API access blocked": make a fresh system-user token, then un-pause' });
        }
        Integer signals = [SELECT COUNT() FROM Scam_Signal__c WHERE CreatedDate = LAST_N_DAYS:2];
        if (signals == 0) {
            out.add(new Map<String, String>{ 'level' => 'warn', 'text' => 'No news fetched in 2 days: check the GitHub "Daily" workflow' });
        }
        if (!PviGitHub.hasToken()) {
            out.add(new Map<String, String>{ 'level' => 'warn', 'text' => 'GitHub trigger not set up: posts and renders rely on GitHub\'s own timer, which skips runs' });
        }
        Integer ghErr = [SELECT COUNT() FROM Agent_Run__c WHERE Status__c = 'error' AND Summary__c LIKE 'GitHub %' AND CreatedDate >= :since];
        if (ghErr > 0) {
            out.add(new Map<String, String>{ 'level' => 'error', 'text' => ghErr + ' GitHub start(s) failed in 24 h: the GitHub token may have expired' });
        }
        System.OrgLimit st = PviFlow.storageLimit();
        if (st != null && st.getLimit() > 0 && st.getValue() * 10 > st.getLimit() * 8) {
            out.add(new Map<String, String>{ 'level' => 'warn', 'text' => 'Salesforce storage ' + st.getValue() + ' of ' + st.getLimit() + ' MB used: nightly cleanup is on short windows' });
        }
        if (out.isEmpty()) {
            out.add(new Map<String, String>{ 'level' => 'ok', 'text' => 'All good. Nothing needs you.' });
        }
        return out;
    }

    @AuraEnabled(cacheable=false)
    public static List<Episode__c> episodes(String token, Boolean testOnly, Integer lim) {
        PviAuth.require(token);
        Integer n = lim == null ? 30 : Math.min(lim, 100);
        if (testOnly == true) {
            return [SELECT Id, Name, Status__c, Kind__c, Hook__c, Score_Overall__c, Duration__c, Video_URL__c, Cover_URL__c,
                        Craft_Pass__c, Voice_Fallback__c, Decision__c, Decision_Reason__c, Owner_Approved__c, Final_Render__c, CreatedDate
                    FROM Episode__c WHERE Is_Test__c = true ORDER BY CreatedDate DESC LIMIT :n];   // all test reels, also held or still being made
        }
        return [SELECT Id, Name, Status__c, Kind__c, Hook__c, Score_Overall__c, Duration__c, Video_URL__c, Cover_URL__c,
                    Craft_Pass__c, Voice_Fallback__c, Decision__c, Decision_Reason__c, Owner_Approved__c, Final_Render__c, CreatedDate
                FROM Episode__c ORDER BY CreatedDate DESC LIMIT :n];
    }

    @AuraEnabled(cacheable=false)
    public static Episode__c episode(String token, Id id) {
        PviAuth.require(token);
        return [SELECT Id, Name, Status__c, Kind__c, Topic__c, Tech__c, Hook__c, Script_JSON__c, Critic_JSON__c, Fact_JSON__c,
                    Score_Funny__c, Score_Clarity__c, Score_Hook__c, Score_Overall__c, Decision__c, Decision_Reason__c,
                    Rewrite_Count__c, Render_Attempts__c, Video_URL__c, Cover_URL__c, Run_URL__c, Duration__c, Craft_Pass__c,
                    QA_JSON__c, Voice_Fallback__c, IG_Caption__c, YT_Title__c, YT_Description__c, YT_Tags__c, Is_Test__c,
                    Owner_Approved__c, Final_Render__c, Retry_After__c, Log__c, News_Date__c, News_Source__c, News_URL__c, Feedback__c, CreatedDate
                FROM Episode__c WHERE Id = :id];
    }

    @AuraEnabled
    public static void approve(String token, Id id) {
        PviAuth.require(token);
        Episode__c e = [SELECT Id, Status__c, Final_Render__c FROM Episode__c WHERE Id = :id];
        if (e.Final_Render__c) {
            update new Episode__c(Id = id, Owner_Approved__c = true);
        } else {
            // approving a preview starts the final render with Gemini voices (the only Gemini use)
            update new Episode__c(Id = id, Owner_Approved__c = true, Final_Render__c = true, Status__c = 'Approved',
                Render_Attempts__c = 0, Retry_After__c = null);
            startFactory();
        }
    }

    @AuraEnabled
    public static void hold(String token, Id id, String reason) {
        PviAuth.require(token);
        update new Episode__c(Id = id, Status__c = 'Held', Owner_Approved__c = false,
            Decision_Reason__c = PviJson.cut('Owner: ' + reason, 255));
    }

    /** Owner asks for a remake with notes: back to the writer (resets the rewrite budget for this episode). */
    @AuraEnabled
    public static void remake(String token, Id id, String notes) {
        PviAuth.require(token);
        update new Episode__c(Id = id, Status__c = 'Writing', Owner_Approved__c = false, Rewrite_Count__c = 0, Final_Render__c = false,
            Critic_JSON__c = null, Feedback__c = PviJson.cut('OWNER NOTES (top priority): ' + notes, 16000));
        PviApi.tick();
        startFactory();
    }

    @AuraEnabled
    public static Id requestTest(String token) {
        PviAuth.require(token);
        Id ep = PviFlow.plan(true);
        PviApi.tick();
        startFactory();
        return ep;
    }

    @AuraEnabled
    public static void savePlaybook(String token, Map<String, Object> f) {
        PviAuth.require(token);
        Playbook__c pb = PviGuard.playbook();
        if (f.containsKey('Paused__c')) pb.Paused__c = (Boolean) f.get('Paused__c');
        if (f.containsKey('Posting_Enabled__c')) pb.Posting_Enabled__c = (Boolean) f.get('Posting_Enabled__c');
        if (f.containsKey('Auto_Approve__c')) pb.Auto_Approve__c = (Boolean) f.get('Auto_Approve__c');
        if (f.containsKey('Post_Times_IST__c')) pb.Post_Times_IST__c = PviJson.cut(String.valueOf(f.get('Post_Times_IST__c')), 100);
        if (f.containsKey('Reels_Per_Day__c')) pb.Reels_Per_Day__c = Decimal.valueOf(String.valueOf(f.get('Reels_Per_Day__c')));
        if (f.containsKey('Goals__c')) pb.Goals__c = String.valueOf(f.get('Goals__c'));
        if (f.containsKey('Audience__c')) pb.Audience__c = String.valueOf(f.get('Audience__c'));
        update pb;
    }

    @AuraEnabled(cacheable=false)
    public static List<Agent_Run__c> runs(String token, Integer lim) {
        PviAuth.require(token);
        Integer n = lim == null ? 40 : Math.min(lim, 200);
        return [SELECT Id, Name, Agent__c, Status__c, Model__c, Summary__c, Error__c, Duration_Ms__c, Episode__r.Name, CreatedDate
                FROM Agent_Run__c ORDER BY CreatedDate DESC LIMIT :n];
    }
}
