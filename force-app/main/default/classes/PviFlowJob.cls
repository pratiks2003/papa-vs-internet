/** Runs up to N flow steps, one agent decision per transaction (DE chain depth limit is 5). */
public with sharing class PviFlowJob implements Queueable, Database.AllowsCallouts {
    private Integer remaining;

    public PviFlowJob(Integer steps) {
        remaining = steps;
    }

    public void execute(QueueableContext ctx) {
        PviFlow.Step s = PviFlow.advance();
        Boolean progressed = s.did != 'nothing' && s.did != 'waiting' && s.did != 'error';
        Boolean waitForFactory = s.status == 'Approved' || s.status == 'Rendering' || s.status == 'Ready'
            || s.status == 'Held' || s.status == 'Rejected';
        if (progressed && !waitForFactory && remaining > 1 && !Test.isRunningTest()) {
            System.enqueueJob(new PviFlowJob(remaining - 1));
        }
    }
}
