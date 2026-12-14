/**
 * Salesforce-side clock (GitHub cron is unreliable). Apex cron runs in the scheduling user's time zone, so IST
 * targets are converted to that zone (istCron) at scheduling time.
 *
 *  PviScheduler.scheduleAll();   // tick every 30 min, strategist daily 06:00 IST, cleanup 03:00 IST
 */
public with sharing class PviScheduler implements Schedulable {
    private String mode;

    public PviScheduler(String mode) {
        this.mode = mode;
    }

    public void execute(SchedulableContext ctx) {
        if (mode == 'tick') {
            System.enqueueJob(new PviFlowJob(4));
            PviGitHub.start(PviGitHub.plan(Datetime.now()));   // post slot, daily reel, renders: Salesforce starts GitHub
        } else if (mode == 'strategy') {
            System.enqueueJob(new PviStrategyJob());
        } else if (mode == 'cleanup') {
            PviFlow.cleanup();
        }
    }

    public static void scheduleAll() {
        for (CronTrigger ct : [SELECT Id FROM CronTrigger WHERE CronJobDetail.Name LIKE 'PVI %']) {
            System.abortJob(ct.Id);
        }
        System.schedule('PVI tick :00', '0 0 * * * ?', new PviScheduler('tick'));
        System.schedule('PVI tick :30', '0 30 * * * ?', new PviScheduler('tick'));
        System.schedule('PVI strategist 06:00 IST', istCron(6, 0), new PviScheduler('strategy'));
        System.schedule('PVI cleanup 03:00 IST', istCron(3, 0), new PviScheduler('cleanup'));
    }

    /** Daily cron in the running user's time zone for a wall-clock time in IST (Asia/Kolkata, UTC+5:30). */
    public static String istCron(Integer hour, Integer minute) {
        Integer istOffsetMin = TimeZone.getTimeZone('Asia/Kolkata').getOffset(Datetime.now()) / 60000;
        Datetime utc = Datetime.newInstanceGmt(Date.today(), Time.newInstance(hour, minute, 0, 0)).addMinutes(-istOffsetMin);
        String tz = UserInfo.getTimeZone().getID();
        return '0 ' + Integer.valueOf(utc.format('m', tz)) + ' ' + Integer.valueOf(utc.format('H', tz)) + ' * * ?';
    }
}
