/**
 * Defensive JSON helpers for model output. Decisions are read only from typed fields (booleans, enums),
 * never from free-text wording.
 */
public with sharing class PviJson {
    public class PviJsonException extends Exception {}

    /** Extract the first JSON object from model text (tolerates ```json fences and chatter around it). */
    public static Map<String, Object> extractObject(String text) {
        if (String.isBlank(text)) {
            throw new PviJsonException('empty model output');
        }
        String t = text.trim();
        Integer s = t.indexOf('{');
        Integer e = t.lastIndexOf('}');
        if (s < 0 || e <= s) {
            throw new PviJsonException('no JSON object in model output');
        }
        Object parsed = JSON.deserializeUntyped(t.substring(s, e + 1));
        if (!(parsed instanceof Map<String, Object>)) {
            throw new PviJsonException('model output is not a JSON object');
        }
        return (Map<String, Object>) parsed;
    }

    public static String str(Map<String, Object> m, String k, String dflt) {
        Object v = m == null ? null : m.get(k);
        return v == null ? dflt : String.valueOf(v);
    }

    public static Decimal num(Map<String, Object> m, String k, Decimal dflt) {
        Object v = m == null ? null : m.get(k);
        if (v == null) {
            return dflt;
        }
        try {
            return Decimal.valueOf(String.valueOf(v));
        } catch (Exception ex) {
            return dflt;
        }
    }

    /** Only a real JSON boolean true (or the string "true") counts as true. */
    public static Boolean bool(Map<String, Object> m, String k) {
        Object v = m == null ? null : m.get(k);
        if (v instanceof Boolean) {
            return (Boolean) v;
        }
        return v != null && String.valueOf(v).trim().toLowerCase() == 'true';
    }

    public static List<Object> arr(Map<String, Object> m, String k) {
        Object v = m == null ? null : m.get(k);
        return v instanceof List<Object> ? (List<Object>) v : new List<Object>();
    }

    public static Map<String, Object> obj(Map<String, Object> m, String k) {
        Object v = m == null ? null : m.get(k);
        return v instanceof Map<String, Object> ? (Map<String, Object>) v : new Map<String, Object>();
    }

    /** Text(255) and other limits: truncate before writing (a long hold reason once caused HTTP 400). */
    public static String cut(String s, Integer n) {
        if (s == null) {
            return null;
        }
        return s.length() <= n ? s : s.left(n - 1) + '…';
    }

    public static String pick(String value, Set<String> allowed, String dflt) {
        String v = value == null ? '' : value.trim().toLowerCase();
        return allowed.contains(v) ? v : dflt;
    }
}
