/**
 * Salesforce starts the factory's GitHub Actions runs (GitHub's own cron skipped runs, e.g. the 21:00 post).
 * The 30-minute tick asks plan() what is due; Job makes the workflow_dispatch calls.
 * Token: a fine-grained GitHub token limited to this repo with Actions read/write. Set with PviGitHub.setToken.
 */
public without sharing class PviGitHub {
    public static final String REPO = 'pratiks2003/papa-vs-internet';
    public static final Integer DAILY_IST_MIN = 14 * 60;      // 14:00 IST, after the Gemini quota reset
    public static final Integer SLOT_MIN = 30;                 // the tick runs every 30 minutes

    public static void setToken(String token) {
        PVI_Auth__c a = PVI_Auth__c.getOrgDefaults();
        if (a == null || a.Id == null) {
            a = new PVI_Auth__c(SetupOwnerId = UserInfo.getOrganizationId());
        }
        a.GH_Token__c = token == null ? null : token.trim();
        upsert a;
    }

    public static Boolean hasToken() {
        PVI_Auth__c a = PVI_Auth__c.getOrgDefaults();
        return a != null && String.isNotBlank(a.GH_Token__c);
    }

    /** What GitHub should run now: [workflow file, inputs]. */
    public static List<Dispatch> plan(Datetime now) {
        List<Dispatch> out = new List<Dispatch>();
        Integer m = Integer.valueOf(now.format('H', 'Asia/Kolkata')) * 60 + Integer.valueOf(now.format('m', 'Asia/Kolkata'));
        Playbook__c pb = PviGuard.playbook();
        // post slot: only if something can actually post (the guard decides again inside the run)
        if (pb != null && String.isNotBlank(pb.Post_Times_IST__c)) {
            for (String slot : pb.Post_Times_IST__c.split(',')) {
                Integer sm = minutes(slot);
                if (sm != null && m >= sm && m < sm + SLOT_MIN
                        && (PviApi.postNext('Instagram', now, false).get('episode') != null || PviApi.postNext('YouTube', now, false).get('episode') != null)) {
                    out.add(new Dispatch('post.yml', new Map<String, Object>{ 'platform' => 'both' }));
                    break;
                }
            }
        }
        // daily reel (the run itself skips if today's episode already exists)
        if (m >= DAILY_IST_MIN && m < DAILY_IST_MIN + SLOT_MIN) {
            out.add(new Dispatch('daily.yml', new Map<String, Object>{ 'test' => 'true', 'if_needed' => 'true' }));
        } else if (renderDue(now)) {
            out.add(new Dispatch('pump.yml', new Map<String, Object>()));
        }
        return out;
    }

    public static Boolean renderDue(Datetime now) {
        return [SELECT COUNT() FROM Episode__c WHERE Status__c = 'Approved' AND (Retry_After__c = null OR Retry_After__c <= :now)] > 0;
    }

    static Integer minutes(String hhmm) {
        List<String> p = hhmm.trim().split(':');
        if (p.size() != 2 || !p[0].trim().isNumeric() || !p[1].trim().isNumeric()) {
            return null;
        }
        return Integer.valueOf(p[0].trim()) * 60 + Integer.valueOf(p[1].trim());
    }

    public static Integer dispatch(Dispatch d) {
        HttpRequest req = new HttpRequest();
        req.setEndpoint('https://api.github.com/repos/' + REPO + '/actions/workflows/' + d.workflow + '/dispatches');
        req.setMethod('POST');
        req.setHeader('Authorization', 'Bearer ' + PVI_Auth__c.getOrgDefaults().GH_Token__c);
        req.setHeader('Accept', 'application/vnd.github+json');
        req.setHeader('X-GitHub-Api-Version', '2022-11-28');
        req.setHeader('User-Agent', 'pvi-salesforce');
        req.setTimeout(20000);
        req.setBody(JSON.serialize(new Map<String, Object>{ 'ref' => 'main', 'inputs' => d.inputs }));
        HttpResponse res = new Http().send(req);
        return res.getStatusCode();
    }

    /** Fire-and-forget from triggers, the tick or the admin site. */
    public static void start(List<Dispatch> ds) {
        if (!ds.isEmpty() && hasToken() && Limits.getQueueableJobs() < Limits.getLimitQueueableJobs()) {
            System.enqueueJob(new Job(ds));
        }
    }

    public class Dispatch {
        public String workflow;
        public Map<String, Object> inputs;
        public Dispatch(String workflow, Map<String, Object> inputs) {
            this.workflow = workflow;
            this.inputs = inputs;
        }
    }

    public class Job implements Queueable, Database.AllowsCallouts {
        List<Dispatch> ds;
        public Job(List<Dispatch> ds) {
            this.ds = ds;
        }
        public void execute(QueueableContext ctx) {
            List<Agent_Run__c> log = new List<Agent_Run__c>();
            for (Dispatch d : ds) {
                Integer code;
                String err;
                try {
                    code = dispatch(d);
                } catch (Exception e) {
                    err = e.getMessage();
                }
                Boolean ok = code == 204;
                log.add(new Agent_Run__c(Summary__c = PviJson.cut('GitHub ' + d.workflow + ' ' + (ok ? 'started' : 'NOT started'), 255),
                    Status__c = ok ? 'ok' : 'error', Error__c = ok ? null : PviJson.cut('HTTP ' + code + ' ' + err, 255)));
            }
            insert log;
        }
    }
}
