/** Daily Strategist run (needs callouts, so it runs as a queueable from the scheduler). */
public with sharing class PviStrategyJob implements Queueable, Database.AllowsCallouts {
    public void execute(QueueableContext ctx) {
        PviFlow.strategist();
    }
}
