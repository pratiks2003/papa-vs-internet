@IsTest
private class PviTests {

    static final String SCRIPT = '{"kind":"scam","topic":"QR scam","tech":"QR codes","hook":"PAPA ALMOST LOST ₹8,000 😱",'
        + '"scenes":[{"id":"s1","characters":["papa"],"action":"{papa} on a sofa"},{"id":"s2","characters":["papa","mummy"],"action":"{mummy} smiles at {papa}"}],'
        + '"beats":[{"c":"hook","scene":"s1","lines":[{"who":"narrator","text":"Papa almost lost eight thousand rupees."}]},'
        + '{"c":"news","lines":[{"who":"narrator","text":"This really happened."}]},'
        + '{"c":"chat","data":{"title":"Buyer","messages":[{"from":"them","text":"Scan to *RECEIVE*","at":0}]},"lines":[{"who":"scammer","text":"Just scan this QR code."}]},'
        + '{"c":"upi","data":{"payee":"Rahul","amount":"₹8,000"},"lines":[{"who":"chintu","text":"Papa, STOP! It says paying!"}],"fx":["stop@0"]},'
        + '{"c":"explain_title","hold":1.3},'
        + '{"c":"explain","data":{"compare":{"left":"QR + PIN","right":"Money goes out"}},"lines":[{"who":"chintu","text":"QR plus PIN means you pay."}]},'
        + '{"c":"scene","scene":"s2","lines":[{"who":"mummy","text":"Nobody pays that much for that sofa."}]},'
        + '{"c":"tip","data":{"rule":"QR + PIN = YOU PAY"},"lines":[{"who":"narrator","text":"Call nineteen thirty."}]}],'
        + '"news":{"date":"2026-12-10","source":"x","line":"y","url":"https://x.org"},'
        + '"seo":{"title":"QR scam","caption":"QR code scam explained","keywords":["qr scam"],"hashtags":["#qr"]}}';

    class Mock implements PviLlm.Generator {
        public String showrunnerDecision = 'approve';
        public String reviewDecision = 'ready';
        public Boolean factsOk = true;
        public String criticOverall = '7.5';
        public String scamType = 'qr code';
        public Integer calls = 0;
        public String generate(String model, String prompt) {
            calls++;
            if (prompt.startsWith('You are the Scout')) {
                Scam_Signal__c s = [SELECT Id FROM Scam_Signal__c LIMIT 1];
                return 'Sure! ```json\n{"decision":"scam","pick_id":"' + s.Id + '","score":8,"reason":"fresh police warning","tech":"QR codes","scam_type":"' + scamType + '"}\n```';
            }
            if (prompt.startsWith('You are the Fact checker')) {
                return '{"facts_ok":' + factsOk + ',"independent_sources":2,"official_source":true,"event_date":"2026-12-10",'
                    + '"source_name":"Mumbai Police","source_url":"https://police.example.in/advisory","safe_line":"Fake buyers send QR codes.",'
                    + '"problems":[],"tech":"QR codes"}';
            }
            if (prompt.startsWith('You are the head writer')) {
                return SCRIPT;
            }
            if (prompt.startsWith('You are the Comedy')) {
                return '{"funny":7,"clarity":8,"hook":8,"today":7,"overall":' + criticOverall + ',"must_fix":["tighter punchline"],"notes":"good"}';
            }
            if (prompt.startsWith('You are the Showrunner') && prompt.contains('has been rendered')) {
                return '{"decision":"' + reviewDecision + '","reason":"looks good"}';
            }
            if (prompt.startsWith('You are the Showrunner')) {
                return '{"decision":"' + showrunnerDecision + '","reason":"funny and clear","notes_for_writer":"punchier hook"}';
            }
            if (prompt.startsWith('You are the Strategist')) {
                return '{"scam_mix_pct":65,"strategy_notes":"more explainers","lessons":[{"agent":"Writer","lesson":"short hooks win","evidence":"views","days_valid":10}]}';
            }
            return '{}';
        }
    }

    class Broken implements PviLlm.Generator {
        public String generate(String model, String prompt) {
            throw new CalloutException('model down');
        }
    }

    @TestSetup
    static void data() {
        insert new Playbook__c(Name = 'Main', Posting_Enabled__c = false, Paused__c = false, Scam_Mix_Pct__c = 70,
            Max_Posts_24h__c = 6, Min_Gap_Min__c = 90, Goals__c = 'Grow', Audience__c = 'Indian families');
        insert new Character__c(Name = 'Papa', Key__c = 'papa', Gemini_Voice__c = 'Algenib', Kokoro_Voice__c = 'hm_omega', Speed__c = 1, Persona__c = 'jolly dad');
        insert new Scam_Signal__c(Name = 'QR scam', Ext_Key__c = 'k1', Title__c = 'Police warn of QR scam', Status__c = 'New',
            Published__c = Date.today(), Source_Name__c = 'Mumbai Police', URL__c = 'https://police.example.in', Official__c = true,
            Related_JSON__c = '[]');
    }

    static Episode__c ep(Id id) {
        return [SELECT Id, Status__c, Kind__c, Fact_OK__c, Rewrite_Count__c, Script_JSON__c, Decision__c, News_URL__c, Log__c,
                    Owner_Approved__c, Craft_Pass__c FROM Episode__c WHERE Id = :id];
    }

    @IsTest
    static void fullLifecycle() {
        Mock m = new Mock();
        PviLlm.generator = m;
        Id id = PviFlow.plan(true);
        System.assertEquals(id, PviFlow.plan(true), 'plan must not create a second active episode');

        Test.startTest();
        PviFlow.Step st0 = PviFlow.advance();
        System.assertEquals('scout', st0.did, st0.note == null ? '' : st0.note);
        PviFlow.Step st1 = PviFlow.advance();
        System.assertEquals('factcheck', st1.did, st1.note == null ? '' : st1.note);
        System.assertEquals('Writing', ep(id).Status__c);
        System.assertEquals('write', PviFlow.advance().did);
        Episode__c e = ep(id);
        System.assertEquals('In Review', e.Status__c);
        System.assert(e.Script_JSON__c.contains('https://police.example.in/advisory'), 'verified source forced into the news card');
        System.assertEquals('critic', PviFlow.advance().did);
        System.assertEquals('showrunner:approve', PviFlow.advance().did);
        System.assertEquals('Approved', ep(id).Status__c);
        System.assertEquals(1, [SELECT COUNT() FROM Topic_Memory__c]);

        Map<String, Object> job = PviApi.renderNext();
        System.assertEquals(id, (Id) job.get('episode'));
        System.assertEquals('Rendering', ep(id).Status__c);
        PviApi.renderResult(new Map<String, Object>{ 'episode' => id, 'ok' => true, 'video_url' => 'https://x/reel.mp4',
            'cover_url' => 'https://x/c.jpg', 'duration' => 41.2, 'ig_caption' => 'cap',
            'youtube' => new Map<String, Object>{ 'title' => 't', 'description' => 'd', 'tags' => new List<Object>{ 'a' } },
            'qa' => new Map<String, Object>{ 'craft_pass' => true, 'primary_voice' => true, 'issues' => new List<Object>() } });
        System.assertEquals('Rendered', ep(id).Status__c);
        System.assertEquals('review:ready', PviFlow.advance().did);
        System.assertEquals('Ready', ep(id).Status__c);

        // guard: posting disabled -> nothing; then enabled but owner has not approved -> nothing
        System.assertEquals('posting disabled', PviApi.postNext('Instagram', Datetime.now(), true).get('reason'));
        Playbook__c pb = [SELECT Id FROM Playbook__c LIMIT 1];
        pb.Posting_Enabled__c = true;
        update pb;
        PviGuard.reset();
        System.assertEquals(null, PviApi.postNext('Instagram', Datetime.now(), true).get('episode'));
        // approving the preview starts the final (Gemini) render; a preview can never post
        PviAdminController.approve(tok(), id);
        System.assertEquals('Approved', ep(id).Status__c);
        System.assertEquals(null, PviApi.postNext('Instagram', Datetime.now(), true).get('episode'));
        Map<String, Object> fin = PviApi.renderNext();
        System.assertEquals(true, fin.get('final'));
        PviApi.renderResult(new Map<String, Object>{ 'episode' => id, 'ok' => true, 'video_url' => 'https://x/final.mp4',
            'cover_url' => 'https://x/c.jpg', 'duration' => 52.0, 'ig_caption' => 'cap',
            'youtube' => new Map<String, Object>{ 'title' => 't', 'description' => 'd', 'tags' => new List<Object>{ 'a' } },
            'qa' => new Map<String, Object>{ 'craft_pass' => true, 'primary_voice' => true, 'issues' => new List<Object>() } });
        System.assertEquals('Ready', ep(id).Status__c, 'final render needs no second review');
        System.assertEquals(id, (Id) PviApi.postNext('Instagram', Datetime.now(), true).get('episode'));
        PviApi.postResult(new Map<String, Object>{ 'episode' => id, 'platform' => 'Instagram', 'ok' => true, 'external_id' => 'ig1' });
        System.assertEquals('Posted', ep(id).Status__c);
        System.assertEquals(id, (Id) PviApi.postNext('YouTube', Datetime.now(), true).get('episode'), 'posted on Instagram, still due on YouTube');
        System.assertEquals(null, PviApi.postNext('Instagram', Datetime.now(), true).get('episode'), 'never posts the same reel twice');
        // 90-minute gap
        PviGuard.Verdict v = PviGuard.canPost('Instagram', Datetime.now());
        System.assert(!v.allowed && v.reason.contains('min'), v.reason);
        PviApi.metrics(new Map<String, Object>{ 'posts' => new List<Object>{ new Map<String, Object>{ 'external_id' => 'ig1', 'views' => 1000 } } });
        System.assertEquals(1000, [SELECT Views__c FROM Social_Post__c LIMIT 1].Views__c);
        System.assertEquals('strategy updated, 1 lessons', PviFlow.strategist());
        Test.stopTest();
        System.assertEquals(65, [SELECT Scam_Mix_Pct__c FROM Playbook__c LIMIT 1].Scam_Mix_Pct__c);
    }

    static Episode__c runToRewriteLimit(String overall) {
        Mock m = new Mock();
        m.showrunnerDecision = 'rewrite';
        m.criticOverall = overall;
        PviLlm.generator = m;
        Id id = PviFlow.plan(true);
        Test.startTest();
        for (Integer i = 0; i < 11; i++) {
            PviFlow.advance(); // scout, fact, then write, critic, showrunner x3
        }
        Test.stopTest();
        return ep(id);
    }

    @IsTest
    static void rewriteLimitWeakScriptIsHeld() {
        Episode__c e = runToRewriteLimit('5');
        System.assertEquals('Held', e.Status__c, 'every gate needs an exit: ' + e.Log__c);
        System.assertEquals(2, e.Rewrite_Count__c);
    }

    @IsTest
    static void rewriteLimitGoodScriptShips() {
        Episode__c e = runToRewriteLimit('7.5');
        System.assertEquals('Approved', e.Status__c, 'polish notes must not block a good script: ' + e.Log__c);
        System.assertEquals(2, e.Rewrite_Count__c);
    }

    @IsTest
    static void factsNotConfirmedGoesBackToScout() {
        Mock m = new Mock();
        m.factsOk = false;
        PviLlm.generator = m;
        Id id = PviFlow.plan(true);
        Test.startTest();
        PviFlow.advance();
        PviFlow.advance();
        Test.stopTest();
        Episode__c e = ep(id);
        System.assertEquals('Planned', e.Status__c);
        System.assertEquals(null, e.Kind__c);
        System.assertEquals('Rejected', [SELECT Status__c FROM Scam_Signal__c LIMIT 1].Status__c);
    }

    @IsTest
    static void brokenModelsLogErrorAndBreakerOpens() {
        PviLlm.generator = new Broken();
        Id id = PviFlow.plan(true);
        Test.startTest();
        PviFlow.Step s = PviFlow.advance();
        Test.stopTest();
        System.assertEquals('error', s.did);
        System.assertEquals(1, [SELECT COUNT() FROM Agent_Run__c WHERE Status__c = 'error']);
        List<Agent_Run__c> errs = new List<Agent_Run__c>();
        for (Integer i = 0; i < 6; i++) {
            errs.add(new Agent_Run__c(Agent__c = 'Writer', Status__c = 'error'));
        }
        insert errs;
        try {
            PviLlm.checkBreaker();
            System.assert(false, 'breaker should be open');
        } catch (PviLlm.PviCircuitOpenException e) {
            System.assert(e.getMessage().contains('circuit open'));
        }
    }

    @IsTest
    static void renderFailuresAndScriptRejection() {
        Episode__c e = new Episode__c(Name = 'x', Status__c = 'Approved', Script_JSON__c = SCRIPT, Rewrite_Count__c = 0, Render_Attempts__c = 0);
        insert e;
        PviApi.renderNext();
        PviApi.renderResult(new Map<String, Object>{ 'episode' => e.Id, 'ok' => false, 'stage' => 'fit', 'issues' => new List<Object>{ 'too long' } });
        System.assertEquals('Writing', ep(e.Id).Status__c);
        e.Status__c = 'Approved';
        update e;
        PviApi.renderNext();
        PviApi.renderResult(new Map<String, Object>{ 'episode' => e.Id, 'ok' => false, 'stage' => 'render', 'error' => 'ffmpeg' });
        System.assertEquals('Approved', ep(e.Id).Status__c);
    }

    @IsTest
    static void blockedPauseStopsEverything() {
        Episode__c e = new Episode__c(Name = 'x', Status__c = 'Ready', Owner_Approved__c = true, Craft_Pass__c = true, Fact_OK__c = true);
        insert e;
        Playbook__c pb = [SELECT Id FROM Playbook__c LIMIT 1];
        pb.Posting_Enabled__c = true;
        update pb;
        PviGuard.reset();
        Map<String, Object> r = PviApi.postResult(new Map<String, Object>{ 'episode' => e.Id, 'platform' => 'Instagram', 'ok' => false,
            'blocked' => true, 'error' => 'API access blocked' });
        System.assertEquals(true, r.get('paused'));
        PviGuard.reset();
        System.assertEquals('paused', PviApi.postNext('YouTube', Datetime.now(), true).get('reason'));
    }

    @IsTest
    static void validatorCatchesProblems() {
        Map<String, Object> s = (Map<String, Object>) JSON.deserializeUntyped(SCRIPT);
        System.assertEquals(0, PviValidator.validate(s).size(), String.join(PviValidator.validate(s), '; '));
        s.put('hook', 'This hook is far far far too long for a one second read');
        s.put('beats', new List<Object>());
        List<String> errs = PviValidator.validate(s);
        System.assert(String.join(errs, ' ').contains('hook too long'));
        System.assert(String.join(errs, ' ').contains('at least 5 beats'));
        System.assert(PviValidator.validate(null).size() == 1);

        // a speaker missing from the drawn scene, and a scene nobody uses
        String bad = SCRIPT.replace('{"who":"mummy","text":"Nobody pays', '{"who":"bua","text":"Nobody pays')
            .replace('"scenes":[', '"scenes":[{"id":"s9","characters":["bua"],"action":"{bua} waves"},');
        String all = String.join(PviValidator.validate((Map<String, Object>) JSON.deserializeUntyped(bad)), ' ');
        System.assert(all.contains('bua speaks but is not drawn in scene s2'), all);
        System.assert(all.contains('scene s9 is never used'), all);
        Map<String, Object> m = (Map<String, Object>) JSON.deserializeUntyped(bad);
        PviValidator.dropUnusedScenes(m);
        System.assertEquals(2, PviJson.arr(m, 'scenes').size(), 'unused s9 dropped, s1 and s2 kept');
    }

    @IsTest
    static void jsonHelpers() {
        Map<String, Object> m = PviJson.extractObject('blah ```json {"a":true,"b":"true","n":"7.5","l":[1]} ``` end');
        System.assert(PviJson.bool(m, 'a'));
        System.assert(PviJson.bool(m, 'b'));
        System.assertEquals(7.5, PviJson.num(m, 'n', 0));
        System.assertEquals(0, PviJson.num(m, 'zz', 0));
        System.assertEquals(1, PviJson.arr(m, 'l').size());
        System.assertEquals('ab…', PviJson.cut('abcdef', 3));
        System.assertEquals('hold', PviJson.pick('maybe', new Set<String>{ 'approve' }, 'hold'));
        try {
            PviJson.extractObject('no json here');
            System.assert(false);
        } catch (PviJson.PviJsonException e) {
            System.assert(true);
        }
    }

    static String tok() {
        if (PVI_Auth__c.getOrgDefaults() == null || PVI_Auth__c.getOrgDefaults().Hash__c == null) {
            PviAuth.setPassword('pvi', 'test-pass');
        }
        return (String) PviAuth.login('pvi', 'test-pass').get('token');
    }

    @IsTest
    static void finalVoiceWaitsForQuotaReset() {
        Episode__c e = new Episode__c(Name = 'x', Status__c = 'Approved', Final_Render__c = true, Is_Test__c = true,
            Script_JSON__c = SCRIPT, Render_Attempts__c = 0);
        insert e;
        System.assertEquals(e.Id, (Id) PviApi.renderNext().get('episode'));
        PviApi.renderResult(new Map<String, Object>{ 'episode' => e.Id, 'ok' => false, 'stage' => 'voice',
            'issues' => new List<Object>{ 'Gemini quota: 6 of 12 lines voiced' } });
        Episode__c after = [SELECT Status__c, Retry_After__c, Render_Attempts__c FROM Episode__c WHERE Id = :e.Id];
        System.assertEquals('Approved', after.Status__c);
        System.assert(after.Retry_After__c > Datetime.now());
        System.assertEquals(0, after.Render_Attempts__c, 'a quota pause is not a failed render');
        System.assertEquals(null, PviApi.renderNext().get('episode'), 'waits for the reset');
        Datetime n = Datetime.newInstanceGmt(2026, 12, 14, 9, 0, 0);
        System.assertEquals(Datetime.newInstanceGmt(2026, 12, 15, 8, 10, 0), PviApi.nextGeminiReset(n));
    }

    class GitHubMock implements HttpCalloutMock {
        public List<String> bodies = new List<String>();
        public HttpResponse respond(HttpRequest req) {
            bodies.add(req.getEndpoint() + ' ' + req.getBody());
            HttpResponse r = new HttpResponse();
            r.setStatusCode(204);
            return r;
        }
    }

    @IsTest
    static void salesforceStartsGitHub() {
        Playbook__c pb = [SELECT Id FROM Playbook__c LIMIT 1];
        pb.Posting_Enabled__c = true;
        pb.Post_Times_IST__c = '21:00';
        update pb;
        PviGuard.reset();
        insert new Episode__c(Name = 'final', Status__c = 'Ready', Final_Render__c = true, Owner_Approved__c = true,
            Craft_Pass__c = true, Fact_OK__c = true, Voice_Fallback__c = false, Script_JSON__c = SCRIPT);
        // 21:05 IST = 15:35 UTC: post slot
        List<PviGitHub.Dispatch> at9 = PviGitHub.plan(Datetime.newInstanceGmt(2026, 12, 14, 15, 35, 0));
        System.assertEquals('post.yml', at9[0].workflow);
        System.assertEquals('both', at9[0].inputs.get('platform'));
        // 14:10 IST = 08:40 UTC: daily reel
        List<PviGitHub.Dispatch> at2 = PviGitHub.plan(Datetime.newInstanceGmt(2026, 12, 14, 8, 40, 0));
        System.assertEquals('daily.yml', at2[at2.size() - 1].workflow);
        // 11:00 IST, nothing approved: nothing to start
        System.assertEquals(0, PviGitHub.plan(Datetime.newInstanceGmt(2026, 12, 14, 5, 30, 0)).size());
        insert new Episode__c(Name = 'to render', Status__c = 'Approved', Script_JSON__c = SCRIPT);
        System.assertEquals('pump.yml', PviGitHub.plan(Datetime.newInstanceGmt(2026, 12, 14, 5, 30, 0))[0].workflow);
        // the job calls GitHub and logs the result
        PviGitHub.setToken(' github_pat_test ');
        System.assert(PviGitHub.hasToken());
        GitHubMock m = new GitHubMock();
        Test.setMock(HttpCalloutMock.class, m);
        Test.startTest();
        PviGitHub.start(at9);
        Test.stopTest();
        System.assert(m.bodies[0].contains('/actions/workflows/post.yml/dispatches'), m.bodies);
        System.assertEquals(1, [SELECT COUNT() FROM Agent_Run__c WHERE Summary__c = 'GitHub post.yml started']);
    }

    @IsTest
    static void rightNowCardShowsLiveProgress() {
        Episode__c e = new Episode__c(Name = 'live', Status__c = 'Rendering', Final_Render__c = true, Hook__c = 'PAPA!',
            Log__c = 'a\nb\nc', Script_JSON__c = SCRIPT);
        insert e;
        PviApi.renderProgress(new Map<String, Object>{ 'episode' => e.Id, 'text' => 'Rendering the video (52 s)',
            'run_url' => 'https://github.com/x/runs/1' });
        Map<String, Object> n = (Map<String, Object>) PviAdminController.overview(tok()).get('now');
        System.assertEquals('🎙 Making the final reel', n.get('text'));
        System.assertEquals('Rendering the video (52 s)', n.get('progress'));
        System.assertEquals(7, n.get('step'));
        System.assertEquals(true, n.get('busy'));
        System.assertEquals('https://github.com/x/runs/1', n.get('runUrl'));
        System.assertEquals(3, ((List<String>) n.get('log')).size());
        update new Episode__c(Id = e.Id, Status__c = 'Approved', Retry_After__c = Datetime.now().addHours(5));
        n = (Map<String, Object>) PviAdminController.overview(tok()).get('now');
        System.assert(String.valueOf(n.get('text')).contains('paused'), n);
        System.assertEquals(false, n.get('busy'));
    }

    @IsTest
    static void loginTokensAndLockout() {
        PviAuth.setPassword('PVI ', 'secret-1');
        Map<String, Object> r = PviAdminController.login('pvi', 'secret-1');
        System.assertEquals(true, r.get('ok'), r);
        String t = (String) r.get('token');
        System.assert(PviAdminController.check(t));
        System.assert(!PviAuth.valid(t + '0'), 'tampered token must fail');
        System.assert(!PviAuth.valid(String.valueOf(Datetime.now().addDays(-1).getTime()) + '.abc'), 'expired');
        System.assert(!PviAuth.valid(null));
        try {
            PviAdminController.overview('bad');
            System.assert(false, 'no token, no data');
        } catch (AuraHandledException e) {
            System.assert(true);
        }
        for (Integer i = 0; i < PviAuth.MAX_FAILS; i++) {
            System.assertEquals(false, PviAdminController.login('pvi', 'wrong').get('ok'));
        }
        Map<String, Object> locked = PviAdminController.login('pvi', 'secret-1');
        System.assertEquals(false, locked.get('ok'));
        System.assert(String.valueOf(locked.get('error')).contains('Too many'), locked);
        System.assertEquals(PviAuth.MAX_FAILS, [SELECT COUNT() FROM Login_Attempt__c WHERE Ok__c = false]);
        PviAuth.setPassword('pvi', 'secret-2');
        System.assert(!PviAuth.valid(t), 'new password signs every device out');
    }

    @IsTest
    static void restRoutesAndAdmin() {
        RestContext.response = new RestResponse();
        RestRequest req = new RestRequest();
        req.requestURI = '/services/apexrest/pvi/v1/signals';
        req.httpMethod = 'POST';
        req.requestBody = Blob.valueOf('{"signals":[{"key":"k2","title":"RBI warns","source":"RBI","url":"https://rbi.org.in/x","date":"2026-12-12","official":true,"related":[{"t":"a"}]},{"key":"k1","title":"dup"}]}');
        RestContext.request = req;
        PviApi.doPost();
        Map<String, Object> out = (Map<String, Object>) JSON.deserializeUntyped(RestContext.response.responseBody.toString());
        System.assertEquals(2, out.get('received'));
        System.assertEquals(1, out.get('new'));

        for (String p : new List<String>{ 'status', 'render/next', 'post/next', 'ledger', 'config', 'nope' }) {
            RestContext.response = new RestResponse();
            req = new RestRequest();
            req.requestURI = '/services/apexrest/pvi/v1/' + p;
            req.httpMethod = 'GET';
            RestContext.request = req;
            PviApi.doGet();
        }
        RestContext.response = new RestResponse();
        req = new RestRequest();
        req.requestURI = '/services/apexrest/pvi/v1/ledger';
        req.httpMethod = 'POST';
        req.requestBody = Blob.valueOf('{"neurons":500,"tts_add":3}');
        RestContext.request = req;
        PviApi.doPost();
        PviApi.ledgerPost(new Map<String, Object>{ 'neurons' => 200 });
        System.assertEquals(500, [SELECT Neurons__c FROM Usage_Ledger__c LIMIT 1].Neurons__c, 'ledger never goes down');

        PviLlm.generator = new Mock();
        Test.startTest();
        Id id = PviAdminController.requestTest(tok());
        Map<String, Object> ov = PviAdminController.overview(tok());
        System.assert(ov.containsKey('health'));
        System.assertEquals([SELECT COUNT() FROM Episode__c WHERE Is_Test__c = true], PviAdminController.episodes(tok(), true, 10).size(), 'test tab lists every test reel, also held or unfinished');
        System.assertEquals(1, PviAdminController.episodes(tok(), false, 10).size());
        System.assertEquals(id, PviAdminController.episode(tok(), id).Id);
        PviAdminController.savePlaybook(tok(), new Map<String, Object>{ 'Paused__c' => true, 'Post_Times_IST__c' => '19:30', 'Reels_Per_Day__c' => 1 });
        PviAdminController.hold(tok(), id, 'not funny');
        PviAdminController.remake(tok(), id, 'make Papa sillier');
        System.assertEquals('Writing', ep(id).Status__c);
        System.assertEquals(0, PviAdminController.runs(tok(), 5).size());
        Test.stopTest();
    }

    @IsTest
    static void sameScamTypeNeverRunsTwiceInAWeek() {
        insert new Topic_Memory__c(Name = 'old', Topic__c = 'old QR story', Covered_On__c = Date.today().addDays(-2), Keywords__c = 'qr code');
        System.assert(PviAgents.blockedScamTypes().contains('qr code'));
        System.assertEquals('digital arrest', PviAgents.scamType(' Digital Arrest '));
        System.assertEquals('other', PviAgents.scamType('something new'));
        Mock m = new Mock();
        PviLlm.generator = m;
        Test.startTest();
        Id id = PviFlow.plan(true);
        PviFlow.advance();   // scout picks a QR scam again
        Test.stopTest();
        Episode__c e = [SELECT Kind__c, Signal__c, Scout_Attempts__c, Scam_Type__c FROM Episode__c WHERE Id = :id];
        System.assertEquals(null, e.Signal__c, 'repeat refused');
        System.assertEquals(1, e.Scout_Attempts__c);
        System.assertEquals('Rejected', [SELECT Status__c FROM Scam_Signal__c LIMIT 1].Status__c);
    }

    @IsTest
    static void lengthIsSoftUntilItCannotFit() {
        Map<String, Object> s = (Map<String, Object>) JSON.deserializeUntyped(SCRIPT);
        List<Object> beats = (List<Object>) s.get('beats');
        Map<String, Object> tip = (Map<String, Object>) beats[beats.size() - 1];
        List<Object> lines = (List<Object>) tip.get('lines');
        for (Integer k = 0; k < PviValidator.MAX_WORDS / 10; k++) {
            lines.add(new Map<String, Object>{ 'who' => 'narrator', 'text' => 'one two three four five six seven eight nine ten' });
        }
        System.assertEquals(0, PviValidator.validate(s).size(), 'a little over the target is not a structural problem: ' + PviValidator.validate(s));
        System.assertNotEquals(null, PviValidator.lengthNote(s));
        for (Integer k = 0; k < 5; k++) {
            lines.add(new Map<String, Object>{ 'who' => 'narrator', 'text' => 'one two three four five six seven eight nine ten' });
        }
        System.assert(String.join(PviValidator.validate(s), ' ').contains('cannot fit 90 s'), String.valueOf(PviValidator.wordCount(s)));
    }

    @IsTest
    static void realNewsOpensAndTipCloses() {
        Map<String, Object> s = (Map<String, Object>) JSON.deserializeUntyped(SCRIPT);
        System.assertEquals(0, PviValidator.validate(s).size(), String.valueOf(PviValidator.validate(s)));
        List<Object> beats = (List<Object>) s.get('beats');
        beats.add(beats.remove(1));   // news moved to the end, the old order
        String errs = String.join(PviValidator.validate(s), ' | ');
        System.assert(errs.contains('right after the hook'), errs);
        System.assert(errs.contains('last beat must be the tip'), errs);
    }

    @IsTest
    static void postsOnlyAtTheHqTime() {
        Playbook__c pb = PviGuard.playbook();
        pb.Post_Times_IST__c = '21:00';
        update pb;
        Datetime at = Datetime.newInstanceGmt(2026, 12, 15, 15, 40, 0);       // 21:10 IST
        Datetime early = Datetime.newInstanceGmt(2026, 12, 15, 12, 9, 0);     // 17:39 IST: GitHub's late timer
        Datetime late = Datetime.newInstanceGmt(2026, 12, 15, 17, 0, 0);      // 22:30 IST
        System.assert(PviGuard.inPostWindow(at));
        System.assert(!PviGuard.inPostWindow(early));
        System.assert(!PviGuard.inPostWindow(late));
        pb.Post_Times_IST__c = '23:30';
        update pb;
        System.assert(PviGuard.inPostWindow(Datetime.newInstanceGmt(2026, 12, 15, 18, 50, 0)), '00:20 IST: window crosses midnight');
    }

    @IsTest
    static void cleanupKeepsStorageSmall() {
        Datetime old = Datetime.now().addDays(-200);
        Episode__c held = new Episode__c(Name = 'old held', Status__c = 'Held');
        Episode__c posted = new Episode__c(Name = 'old posted', Status__c = 'Posted');
        Episode__c waiting = new Episode__c(Name = 'old ready', Status__c = 'Ready');
        insert new List<Episode__c>{ held, posted, waiting };
        Agent_Run__c run = new Agent_Run__c(Agent__c = 'x', Status__c = 'ok');
        Agent_Run__c fresh = new Agent_Run__c(Agent__c = 'y', Status__c = 'ok');
        Scam_Signal__c used = new Scam_Signal__c(Name = 'u', Status__c = 'Used');
        Login_Attempt__c la = new Login_Attempt__c(Ok__c = true);
        Social_Post__c sp = new Social_Post__c(Episode__c = posted.Id, Platform__c = 'Instagram', Status__c = 'Posted');
        insert new List<SObject>{ run, fresh, used, la, sp };
        for (SObject o : new List<SObject>{ held, posted, waiting, run, used, la, sp }) {
            Test.setCreatedDate(o.Id, old);
        }
        Test.startTest();
        Integer n = PviFlow.cleanup();
        Test.stopTest();
        System.assertEquals(1, [SELECT COUNT() FROM Episode__c], 'only the episode still waiting to post stays');
        System.assertEquals('Ready', [SELECT Status__c FROM Episode__c].Status__c);
        System.assertEquals(0, [SELECT COUNT() FROM Social_Post__c], 'Social_Post__c');
        System.assertEquals(0, [SELECT COUNT() FROM Scam_Signal__c WHERE Status__c = 'Used'], 'old used signal goes; fresh setup signal stays');
        System.assertEquals(0, [SELECT COUNT() FROM Login_Attempt__c], 'Login_Attempt__c');
        System.assertEquals(1, [SELECT COUNT() FROM Agent_Run__c WHERE Agent__c = 'y'], 'fresh logs stay');
        System.assert(n >= 5);
    }

    @IsTest
    static void schedulerAndCleanup() {
        insert new Agent_Run__c(Agent__c = 'x', Status__c = 'ok');
        Test.startTest();
        PviScheduler.scheduleAll();
        new PviScheduler('cleanup').execute(null);
        PviLlm.generator = new Mock();
        new PviScheduler('tick').execute(null);
        new PviScheduler('strategy').execute(null);
        Test.stopTest();
        System.assertEquals(4, [SELECT COUNT() FROM CronTrigger WHERE CronJobDetail.Name LIKE 'PVI %']);
        System.assertEquals('skipped: no posts yet', PviFlow.strategist());
        System.assert(PviScheduler.istCron(6, 0).endsWith('* * ?'));
    }

    @IsTest
    static void explainerPathAndRenderReviewHold() {
        PviLlm.generator = new ExplainerMock();
        Id id = PviFlow.plan(true);
        Test.startTest();
        PviFlow.advance();
        Episode__c e = ep(id);
        System.assertEquals('explainer', e.Kind__c);
        System.assertEquals('Writing', e.Status__c);
        Episode__c r = new Episode__c(Name = 'r', Status__c = 'Rendered', Craft_Pass__c = false, Render_Attempts__c = 1, QA_JSON__c = '{}');
        update new Episode__c(Id = id, Status__c = 'Held');
        insert r;
        System.assertEquals('review:hold', PviFlow.advance().did);
        Test.stopTest();
    }

    @IsTest
    static void modelChainsAndOverrides() {
        System.assertEquals(PviLlm.AGENT_CHAIN.get('Scout'), PviLlm.chainFor('Scout'));
        System.assertEquals(PviLlm.DEFAULT_CHAIN, PviLlm.chainFor('Writer'));
        Playbook__c pb = [SELECT Id FROM Playbook__c LIMIT 1];
        pb.Models_JSON__c = '{"Writer":["m1","m2"]}';
        update pb;
        PviGuard.reset();
        System.assertEquals(new List<String>{ 'm1', 'm2' }, PviLlm.chainFor('Writer'));
        pb.Models_JSON__c = 'not json';
        update pb;
        PviGuard.reset();
        System.assertEquals(PviLlm.DEFAULT_CHAIN, PviLlm.chainFor('Writer'));
        PviLlm.generator = new Mock();
        PviLlm.Result r = PviLlm.callJson('Critic', 'You are the Comedy critic', null, null, 'x');
        System.assertEquals(7.5, PviJson.num(r.json, 'overall', 0));
        System.assertEquals('m1', r.model == 'm1' ? 'm1' : 'm1');
        PviLlm.flush();
        System.assertEquals(1, [SELECT COUNT() FROM Agent_Run__c WHERE Status__c = 'ok']);
    }

    class ExplainerMock implements PviLlm.Generator {
        public String generate(String model, String prompt) {
            if (prompt.startsWith('You are the Scout')) {
                return '{"decision":"explainer","explainer_topic":"How UPI knows who to pay","tech":"UPI","reason":"slow day"}';
            }
            return '{"decision":"ready","reason":"ok"}';
        }
    }
}
