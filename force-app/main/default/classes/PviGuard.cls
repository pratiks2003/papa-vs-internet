/**
 * Posting guard: the ONE gate every posting path goes through (Instagram, YouTube, Facebook).
 * Pause switch, owner approval, max posts per 24 h and minimum gap. Unsent once posted while "paused"
 * through a side path — so there is no other path.
 */
public without sharing class PviGuard {
    public static final Integer DEFAULT_MAX_24H = 6;
    public static final Integer DEFAULT_GAP_MIN = 90;

    @TestVisible
    private static Playbook__c cached;

    public static Playbook__c playbook() {
        if (cached == null) {
            List<Playbook__c> rows = [
                SELECT Id, Name, Posting_Enabled__c, Paused__c, Auto_Approve__c, Post_Times_IST__c, Reels_Per_Day__c,
                    Scam_Mix_Pct__c, Max_Posts_24h__c, Min_Gap_Min__c, Goals__c, Audience__c, Strategy_Notes__c,
                    Models_JSON__c, Test_Requested__c, Agent_Updated__c
                FROM Playbook__c ORDER BY CreatedDate LIMIT 1
            ];
            cached = rows.isEmpty() ? null : rows[0];
        }
        return cached;
    }

    public static void reset() {
        cached = null;
    }

    public class Verdict {
        public Boolean allowed = false;
        public String reason;
        public Verdict(Boolean ok, String why) {
            allowed = ok;
            reason = why;
        }
    }

    /** Can anything be posted right now on this platform? */
    public static Verdict canPost(String platform, Datetime now) {
        Playbook__c pb = playbook();
        if (pb == null) {
            return new Verdict(false, 'no playbook');
        }
        if (pb.Paused__c) {
            return new Verdict(false, 'paused');
        }
        if (!pb.Posting_Enabled__c) {
            return new Verdict(false, 'posting disabled');
        }
        Integer maxPosts = pb.Max_Posts_24h__c == null ? DEFAULT_MAX_24H : Integer.valueOf(pb.Max_Posts_24h__c);
        Integer gap = pb.Min_Gap_Min__c == null ? DEFAULT_GAP_MIN : Integer.valueOf(pb.Min_Gap_Min__c);
        maxPosts = Math.min(maxPosts, DEFAULT_MAX_24H);   // hard ceiling from the owner's rules
        gap = Math.max(gap, DEFAULT_GAP_MIN);
        Datetime dayAgo = now.addHours(-24);
        List<Social_Post__c> recent = [
            SELECT Posted_At__c FROM Social_Post__c
            WHERE Platform__c = :platform AND Status__c = 'Posted' AND Posted_At__c >= :dayAgo
            ORDER BY Posted_At__c DESC
        ];
        if (recent.size() >= maxPosts) {
            return new Verdict(false, 'max ' + maxPosts + ' posts per 24h reached');
        }
        if (!recent.isEmpty() && recent[0].Posted_At__c.addMinutes(gap) > now) {
            return new Verdict(false, 'less than ' + gap + ' min since last post');
        }
        return new Verdict(true, 'ok');
    }

    public static final Integer POST_WINDOW_MIN = 75;   // a slot stays open this long (GitHub can start late)

    /** True from each HQ post time (IST) until POST_WINDOW_MIN later. A late GitHub timer outside it posts nothing. */
    public static Boolean inPostWindow(Datetime now) {
        Playbook__c pb = playbook();
        if (pb == null || String.isBlank(pb.Post_Times_IST__c)) {
            return false;
        }
        Integer m = Integer.valueOf(now.format('H', 'Asia/Kolkata')) * 60 + Integer.valueOf(now.format('m', 'Asia/Kolkata'));
        for (String slot : pb.Post_Times_IST__c.split(',')) {
            List<String> hm = slot.trim().split(':');
            if (hm.size() != 2 || !hm[0].trim().isNumeric() || !hm[1].trim().isNumeric()) {
                continue;
            }
            Integer sm = Integer.valueOf(hm[0].trim()) * 60 + Integer.valueOf(hm[1].trim());
            Integer d = Math.mod(m - sm + 1440, 1440);   // minutes since the slot, across midnight
            if (d < POST_WINDOW_MIN) {
                return true;
            }
        }
        return false;
    }

    /** May this episode be posted (owner approval, QA, not a fallback voice)? */
    public static Verdict episodeOk(Episode__c e) {
        Playbook__c pb = playbook();
        if (e.Status__c != 'Ready' && e.Status__c != 'Posted') {   // Posted: may still be due on the other platform
            return new Verdict(false, 'episode not ready');
        }
        if (!e.Owner_Approved__c && !(pb != null && pb.Auto_Approve__c)) {
            return new Verdict(false, 'waiting for owner approval');
        }
        if (!e.Craft_Pass__c || !e.Fact_OK__c) {
            return new Verdict(false, 'QA or facts not passed');
        }
        if (!e.Final_Render__c) {
            return new Verdict(false, 'preview only: approve it to make the final voice');
        }
        if (e.Voice_Fallback__c) {
            return new Verdict(false, 'fallback voice used');
        }
        if (e.Scheduled_For__c != null && e.Scheduled_For__c > Datetime.now()) {
            return new Verdict(false, 'scheduled later');
        }
        return new Verdict(true, 'ok');
    }
}
