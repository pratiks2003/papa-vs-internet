/**
 * Quick structural check of a Writer script inside Salesforce (mirror of the key rules in pvi/script.py,
 * which stays authoritative at render time). Problems go back to the Writer as craft feedback.
 */
public with sharing class PviValidator {
    public static final Set<String> COMPONENTS = new Set<String>{
        'hook', 'scene', 'chat', 'sms', 'call', 'upi', 'website', 'email', 'notifications', 'split', 'diagram',
        'explain_title', 'explain', 'news', 'tip'
    };
    public static final Set<String> SPEAKERS = new Set<String>{
        'papa', 'mummy', 'chintu', 'bua', 'narrator', 'scammer', 'scammer_f'
    };
    // no story-length rules (owner: the story comes first); only a safety ceiling for the 90 s platform cap
    public static final Integer MAX_WORDS = 220;     // soft target for 90 s (owner: story and jokes may earn a few more)
    public static final Integer HARD_WORDS = 260;    // past this even the 1.25x speed-up cannot fit 90 s
    static final Set<String> CAST_KEYS = new Set<String>{ 'papa', 'mummy', 'chintu', 'bua' };

    public static List<String> validate(Map<String, Object> s) {
        List<String> e = new List<String>();
        if (s == null) {
            e.add('script is empty');
            return e;
        }
        String kind = PviJson.str(s, 'kind', '');
        if (kind != 'scam' && kind != 'explainer') {
            e.add('kind must be scam or explainer');
        }
        String hook = PviJson.str(s, 'hook', '');
        if (String.isBlank(hook)) {
            e.add('hook missing');
        } else if (hook.length() > 48) {
            e.add('hook too long (' + hook.length() + ' chars, max 48)');
        }
        Set<String> sceneIds = new Set<String>();
        Map<String, Set<String>> sceneCast = new Map<String, Set<String>>();
        Set<String> usedScenes = new Set<String>();
        List<Object> scenes = PviJson.arr(s, 'scenes');
        if (scenes.size() > 6) {
            e.add('too many scenes (max 6)');
        }
        for (Object o : scenes) {
            Map<String, Object> sc = o instanceof Map<String, Object> ? (Map<String, Object>) o : null;
            if (sc == null || String.isBlank(PviJson.str(sc, 'id', '')) || String.isBlank(PviJson.str(sc, 'action', ''))) {
                e.add('each scene needs id and action');
                continue;
            }
            sceneIds.add(PviJson.str(sc, 'id', ''));
            Set<String> castHere = new Set<String>();
            sceneCast.put(PviJson.str(sc, 'id', ''), castHere);
            for (Object c : PviJson.arr(sc, 'characters')) {
                castHere.add(String.valueOf(c));
                if (!PviJson.str(sc, 'action', '').contains('{' + String.valueOf(c) + '}')) {
                    e.add('scene ' + PviJson.str(sc, 'id', '') + ': action must mention {' + c + '}');
                }
            }
        }
        List<Object> beats = PviJson.arr(s, 'beats');
        if (beats.size() < 5) {
            e.add('need at least 5 beats');
        }
        Integer words = 0;
        Integer lineCount = 0;
        Set<String> kinds = new Set<String>();
        List<String> order = new List<String>();
        Boolean hasStop = false;
        Integer i = 0;
        for (Object o : beats) {
            Map<String, Object> b = o instanceof Map<String, Object> ? (Map<String, Object>) o : null;
            if (b == null) {
                e.add('beat ' + i + ' is not an object');
                i++;
                continue;
            }
            String c = PviJson.str(b, 'c', '');
            kinds.add(c);
            order.add(c);
            if (i == 0 && c != 'hook') {
                e.add('first beat must be the hook');
            }
            if (!COMPONENTS.contains(c)) {
                e.add('beat ' + i + ': unknown component ' + c);
            }
            if ((c == 'hook' || c == 'scene') && !sceneIds.contains(PviJson.str(b, 'scene', ''))) {
                e.add('beat ' + i + ': scene not defined');
            }
            List<Object> lines = PviJson.arr(b, 'lines');
            String sid = PviJson.str(b, 'scene', '');
            if (c == 'hook' || c == 'scene') {
                usedScenes.add(sid);
            }
            if (c == 'scene' && sceneCast.containsKey(sid)) {
                for (Object lo : lines) {
                    String who = lo instanceof Map<String, Object> ? PviJson.str((Map<String, Object>) lo, 'who', '') : '';
                    if (CAST_KEYS.contains(who) && !sceneCast.get(sid).contains(who)) {
                        e.add('beat ' + i + ': ' + who + ' speaks but is not drawn in scene ' + sid + ' (add them to its characters or move the line)');
                    }
                }
            }
            if (lines.isEmpty() && b.get('hold') == null) {
                e.add('beat ' + i + ' (' + c + '): needs lines or hold');
            }
            for (Object lo : lines) {
                Map<String, Object> ln = lo instanceof Map<String, Object> ? (Map<String, Object>) lo : null;
                String text = PviJson.str(ln, 'text', '');
                if (String.isBlank(text)) {
                    e.add('beat ' + i + ': empty line');
                    continue;
                }
                if (!SPEAKERS.contains(PviJson.str(ln, 'who', ''))) {
                    e.add('beat ' + i + ': unknown speaker ' + PviJson.str(ln, 'who', ''));
                }
                if (text.length() > 160) {
                    e.add('beat ' + i + ': line longer than 160 chars');
                }
                words += text.normalizeSpace().split(' ').size();
                lineCount++;
            }
            for (Object f : PviJson.arr(b, 'fx')) {
                if (String.valueOf(f).startsWith('stop')) {
                    hasStop = true;
                }
            }
            i++;
        }
        for (String sid : sceneIds) {
            if (!usedScenes.contains(sid)) {
                e.add('scene ' + sid + ' is never used: remove it (every scene costs image budget)');
            }
        }
        if (words > HARD_WORDS) {
            e.add('too many spoken words (' + words + '): over ' + HARD_WORDS + ' cannot fit 90 s even sped up; cut ' + (words - MAX_WORDS) + ' words');
        }
        if (!kinds.contains('explain')) {
            e.add('needs an explain beat');
        }
        if (kind == 'scam') {
            if (!kinds.contains('news')) {
                e.add('scam episode needs a news beat');
            }
            if (!kinds.contains('tip')) {
                e.add('scam episode needs a tip beat');
            }
            if (!hasStop) {
                e.add('scam episode needs fx stop@k');
            }
            // owner rule: the real case opens the reel (right after the hook) and the reel ends on the tip
            if (order.size() > 1 && order[1] != 'news') {
                e.add('the news beat (This really happened) must come right after the hook, not later');
            }
            if (!order.isEmpty() && order[order.size() - 1] != 'tip') {
                e.add('the last beat must be the tip');
            }
            Map<String, Object> n = PviJson.obj(s, 'news');
            if (String.isBlank(PviJson.str(n, 'url', '')) || String.isBlank(PviJson.str(n, 'date', ''))) {
                e.add('news needs date and url');
            }
        }
        Map<String, Object> seo = PviJson.obj(s, 'seo');
        if (String.isBlank(PviJson.str(seo, 'title', '')) || String.isBlank(PviJson.str(seo, 'caption', ''))) {
            e.add('seo needs title and caption');
        }
        return e;
    }

    /** Mechanical fix, no LLM needed: drop scenes no beat uses (they would only cost image budget). */
    public static void dropUnusedScenes(Map<String, Object> s) {
        if (s == null) {
            return;
        }
        Set<String> used = new Set<String>();
        for (Object o : PviJson.arr(s, 'beats')) {
            if (o instanceof Map<String, Object>) {
                used.add(PviJson.str((Map<String, Object>) o, 'scene', ''));
            }
        }
        List<Object> keep = new List<Object>();
        for (Object o : PviJson.arr(s, 'scenes')) {
            if (o instanceof Map<String, Object> && used.contains(PviJson.str((Map<String, Object>) o, 'id', ''))) {
                keep.add(o);
            }
        }
        s.put('scenes', keep);
    }

    /** Soft length note (owner rule): over the target is fine when the story and jokes earn it; never a blocker. */
    public static String lengthNote(Map<String, Object> s) {
        Integer w = wordCount(s);
        if (w <= MAX_WORDS) {
            return null;
        }
        return 'LENGTH (soft, not a blocker): ' + w + ' spoken words, ' + (w - MAX_WORDS) + ' over the ' + MAX_WORDS
            + '-word target for 90 s. Cut only words that do not serve the story, a joke or the explanation (repeated info, '
            + 'filler openers, lines that restate the screen). If every word earns its place, keep it.';
    }

    public static Integer wordCount(Map<String, Object> s) {
        Integer words = 0;
        for (Object o : PviJson.arr(s, 'beats')) {
            for (Object lo : PviJson.arr((Map<String, Object>) o, 'lines')) {
                words += PviJson.str((Map<String, Object>) lo, 'text', '').normalizeSpace().split(' ').size();
            }
        }
        return words;
    }
}
