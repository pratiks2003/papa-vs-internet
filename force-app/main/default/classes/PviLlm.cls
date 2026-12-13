/**
 * LLM access for the agents via the Einstein Models API, with a model fallback chain, a circuit breaker
 * and run logging. Callouts happen before any DML; logs are buffered and flushed by the caller (flush()).
 */
public with sharing class PviLlm {
    public class PviCircuitOpenException extends Exception {}
    public class PviLlmException extends Exception {}

    public interface Generator {
        String generate(String model, String prompt);
    }

    public class ModelsApiGenerator implements Generator {
        public String generate(String model, String prompt) {
            aiplatform.ModelsAPI.createGenerations_Request req = new aiplatform.ModelsAPI.createGenerations_Request();
            req.modelName = model;
            aiplatform.ModelsAPI_GenerationRequest body = new aiplatform.ModelsAPI_GenerationRequest();
            body.prompt = prompt;
            req.body = body;
            aiplatform.ModelsAPI.createGenerations_Response res = new aiplatform.ModelsAPI().createGenerations(req);
            return res.Code200.generation.generatedText;
        }
    }

    @TestVisible
    public static Generator generator = new ModelsApiGenerator();

    public static final Integer BREAKER_ERRORS = 6;
    public static final List<String> DEFAULT_CHAIN = new List<String>{
        'sfdc_ai__DefaultBedrockAnthropicClaude45Sonnet', 'sfdc_ai__DefaultGPT41', 'sfdc_ai__DefaultVertexAIGemini25Flash001'
    };
    public static final Map<String, List<String>> AGENT_CHAIN = new Map<String, List<String>>{
        'Scout' => new List<String>{ 'sfdc_ai__DefaultGPT41', 'sfdc_ai__DefaultBedrockAnthropicClaude45Sonnet' },
        'FactChecker' => new List<String>{ 'sfdc_ai__DefaultGPT41', 'sfdc_ai__DefaultBedrockAnthropicClaude45Sonnet' }
    };

    private static List<Agent_Run__c> pending = new List<Agent_Run__c>();

    public class Result {
        public String text;
        public String model;
        public Map<String, Object> json;
    }

    /** Models for an agent: Playbook.Models_JSON__c override ({"Writer":["model",...]}) else defaults. */
    public static List<String> chainFor(String agent) {
        Playbook__c pb = PviGuard.playbook();
        if (pb != null && String.isNotBlank(pb.Models_JSON__c)) {
            try {
                Map<String, Object> m = (Map<String, Object>) JSON.deserializeUntyped(pb.Models_JSON__c);
                if (m.get(agent) instanceof List<Object>) {
                    List<String> out = new List<String>();
                    for (Object o : (List<Object>) m.get(agent)) {
                        out.add(String.valueOf(o));
                    }
                    if (!out.isEmpty()) {
                        return out;
                    }
                }
            } catch (Exception e) {
                System.debug(LoggingLevel.WARN, 'bad Models_JSON__c: ' + e.getMessage());
            }
        }
        return AGENT_CHAIN.containsKey(agent) ? AGENT_CHAIN.get(agent) : DEFAULT_CHAIN;
    }

    public static void checkBreaker() {
        Datetime since = Datetime.now().addMinutes(-60);
        Integer errs = [SELECT COUNT() FROM Agent_Run__c WHERE Status__c = 'error' AND CreatedDate >= :since];
        if (errs >= BREAKER_ERRORS) {
            throw new PviCircuitOpenException('LLM circuit open: ' + errs + ' errors in the last hour; waiting 60 min');
        }
    }

    /** Call the agent's model chain and parse a JSON object. Logs one Agent_Run (buffered). */
    public static Result callJson(String agent, String prompt, Id episodeId, Id signalId, String summary) {
        checkBreaker();
        Long t0 = System.currentTimeMillis();
        String lastErr = '';
        for (String model : chainFor(agent)) {
            try {
                String text = generator.generate(model, prompt);
                Result r = new Result();
                r.text = text;
                r.model = model;
                r.json = PviJson.extractObject(text);
                log(agent, 'ok', episodeId, signalId, model, summary, text, null, System.currentTimeMillis() - t0);
                return r;
            } catch (Exception e) {
                lastErr = model + ': ' + e.getMessage();
            }
        }
        log(agent, 'error', episodeId, signalId, null, summary, null, lastErr, System.currentTimeMillis() - t0);
        throw new PviLlmException(PviJson.cut('All models failed for ' + agent + ' (' + lastErr + ')', 250));
    }

    public static void log(String agent, String status, Id episodeId, Id signalId, String model, String summary,
                           String output, String error, Long ms) {
        pending.add(new Agent_Run__c(Agent__c = agent, Status__c = status, Episode__c = episodeId, Signal__c = signalId,
            Model__c = model, Summary__c = PviJson.cut(summary, 255), Output__c = PviJson.cut(output, 32000),
            Error__c = PviJson.cut(error, 255), Duration_Ms__c = ms));
    }

    public static void flush() {
        if (!pending.isEmpty()) {
            List<Agent_Run__c> rows = pending;
            pending = new List<Agent_Run__c>();
            insert rows;
        }
    }
}
