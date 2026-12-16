import { LightningElement, track } from 'lwc';
import overview from '@salesforce/apex/PviAdminController.overview';
import episodes from '@salesforce/apex/PviAdminController.episodes';
import episode from '@salesforce/apex/PviAdminController.episode';
import approve from '@salesforce/apex/PviAdminController.approve';
import hold from '@salesforce/apex/PviAdminController.hold';
import remake from '@salesforce/apex/PviAdminController.remake';
import requestTest from '@salesforce/apex/PviAdminController.requestTest';
import savePlaybook from '@salesforce/apex/PviAdminController.savePlaybook';
import runs from '@salesforce/apex/PviAdminController.runs';
import login from '@salesforce/apex/PviAdminController.login';
import check from '@salesforce/apex/PviAdminController.check';

const KEY = 'pviAdminToken';
function readToken() {
    try { return window.localStorage.getItem(KEY) || ''; } catch (e) { return ''; }
}
function saveToken(t) {
    try { if (t) window.localStorage.setItem(KEY, t); else window.localStorage.removeItem(KEY); } catch (e) { /* private mode */ }
}

const TABS = [
    { key: 'today', label: 'Today' },
    { key: 'test', label: 'Test reels' },
    { key: 'episodes', label: 'Episodes' },
    { key: 'playbook', label: 'Playbook' },
    { key: 'health', label: 'Health' }
];

function fmt(dt) {
    if (!dt) return '';
    try {
        return new Date(dt).toLocaleString('en-IN', { timeZone: 'Asia/Kolkata', day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit' });
    } catch (e) {
        return dt;
    }
}

const STEPS = ['News', 'Story', 'Facts', 'Script', 'Review', 'Preview', 'Your OK', 'Final voice', 'Ready', 'Posted'];

function ago(dt) {
    if (!dt) return '';
    const s = Math.max(0, Math.round((Date.now() - new Date(dt).getTime()) / 1000));
    if (s < 60) return 'just now';
    if (s < 3600) return Math.round(s / 60) + ' min ago';
    return Math.round(s / 3600) + ' h ago';
}

function nextAt(hhmmList) {
    // next IST wall-clock time from "21:00, 13:00" -> "9:00 PM today/tomorrow"
    const nowIst = new Date(Date.now() + (330 + new Date().getTimezoneOffset()) * 60000);
    const mins = nowIst.getHours() * 60 + nowIst.getMinutes();
    const slots = (hhmmList || '').split(',').map((x) => x.trim()).filter((x) => /^\d{1,2}:\d{2}$/.test(x))
        .map((x) => Number(x.split(':')[0]) * 60 + Number(x.split(':')[1])).sort((a, b) => a - b);
    if (!slots.length) return '';
    const next = slots.find((m) => m > mins);
    const m = next !== undefined ? next : slots[0];
    const h = Math.floor(m / 60), mm = String(m % 60).padStart(2, '0');
    return (h % 12 || 12) + ':' + mm + (h < 12 ? ' AM' : ' PM') + (next !== undefined ? ' today' : ' tomorrow');
}

function parse(s) {
    try {
        return s ? JSON.parse(s) : null;
    } catch (e) {
        return null;
    }
}

export default class PviAdmin extends LightningElement {
    tab = 'today';
    @track ov;
    @track now;
    @track list = [];
    @track runsList = [];
    @track ep;
    @track pb = {};
    notes = '';
    busy = false;
    toast;
    error;
    token = '';
    loggedIn = false;
    checking = true;
    loginError;

    disconnectedCallback() {
        clearInterval(this._timer);
    }

    get nowCls() { return 'card now' + (this.now && this.now.busy ? ' busy' : ''); }

    autoRefresh() {
        clearInterval(this._timer);
        if (this.now && this.now.busy) {
            // eslint-disable-next-line @lwc/lwc/no-async-operation
            this._timer = setInterval(() => {
                if (this.tab === 'today' && !this.ep && !this.busy) this.load();
            }, 20000);
        }
    }

    async connectedCallback() {
        this.token = readToken();
        if (this.token) {
            try {
                this.loggedIn = await check({ token: this.token });
            } catch (e) {
                this.loggedIn = false;
            }
        }
        this.checking = false;
        if (this.loggedIn) {
            this.load();
        }
    }

    get showLogin() { return !this.checking && !this.loggedIn; }

    async doLogin(e) {
        if (e && e.preventDefault) e.preventDefault();
        const u = this.template.querySelector('input[data-login="u"]');
        const p = this.template.querySelector('input[data-login="p"]');
        this.loginError = undefined;
        this.busy = true;
        try {
            const r = await login({ username: u ? u.value : '', password: p ? p.value : '' });
            if (r && r.ok) {
                this.token = r.token;
                saveToken(r.token);
                this.loggedIn = true;
                if (p) p.value = '';
                await this.load();
            } else {
                this.loginError = (r && r.error) || 'Login failed.';
            }
        } catch (err) {
            this.loginError = (err && err.body && err.body.message) || String(err);
        }
        this.busy = false;
    }

    onLoginKey(e) {
        if (e.key === 'Enter') this.doLogin();
    }

    logout() {
        saveToken('');
        this.token = '';
        this.loggedIn = false;
        this.ep = undefined;
        this.ov = undefined;
    }

    fail(e) {
        const msg = (e && e.body && e.body.message) || String(e);
        if (msg.indexOf('LOGIN_REQUIRED') >= 0) {
            this.logout();
            this.loginError = 'Please sign in again.';
        } else {
            this.error = msg;
        }
    }

    renderedCallback() {
        // textareas are uncontrolled: fill them once per playbook load
        if (this.isPlaybook && this._filledFor !== this.pb.Id) {
            const g = this.template.querySelector('textarea[data-field="Goals__c"]');
            const a = this.template.querySelector('textarea[data-field="Audience__c"]');
            if (g && a) {
                g.value = this.pb.Goals__c || '';
                a.value = this.pb.Audience__c || '';
                this._filledFor = this.pb.Id;
            }
        }
        const n = this.template.querySelector('textarea.notes:not(.tall)');
        if (n && !this.notes && n.value) {
            n.value = '';
        }
    }

    get tabs() {
        return TABS.map((t) => ({ ...t, cls: 'tab' + (t.key === this.tab ? ' on' : '') }));
    }
    get isToday() { return this.tab === 'today' && !this.ep; }
    get isTest() { return this.tab === 'test' && !this.ep; }
    get isEpisodes() { return this.tab === 'episodes' && !this.ep; }
    get isPlaybook() { return this.tab === 'playbook' && !this.ep; }
    get isHealth() { return this.tab === 'health' && !this.ep; }
    get hasList() { return this.list && this.list.length > 0; }

    async load() {
        this.error = undefined;
        try {
            const o = await overview({ token: this.token });
            const pb = o.playbook || {};
            const st = o.byStatus || {};
            this.ov = {
                ...o,
                statusRows: Object.keys(st).map((k) => ({ k, n: st[k] })),
                healthRows: (o.health || []).map((h, i) => ({ ...h, key: 'h' + i, cls: 'hl ' + h.level }))
            };
            this.pb = { ...pb };
            const n = o.now || {};
            const stepNo = n.step || 0;
            this.now = {
                ...n,
                updatedAgo: ago(n.progressAt && n.status === 'Rendering' ? n.progressAt : n.updated),
                hasProgress: !!n.progress, hasRun: !!n.runUrl, hasDetail: !!n.detail,
                logRows: (n.log || []).map((t, i) => ({ key: 'n' + i, t })),
                steps: STEPS.map((label, i) => ({ key: 's' + i, label,
                    cls: 'st ' + (stepNo === 0 ? '' : (i < stepNo ? 'done' : (i === stepNo ? 'cur' : ''))) })),
                nextPost: nextAt(pb.Post_Times_IST__c), nextReel: nextAt('14:00'),
                postingOn: pb.Posting_Enabled__c && !pb.Paused__c
            };
            this.autoRefresh();
            if (this.tab === 'test' || this.tab === 'episodes') {
                await this.loadList();
            }
            if (this.tab === 'health') {
                this.runsList = (await runs({ token: this.token, lim: 60 })).map((r) => ({
                    ...r, when: fmt(r.CreatedDate), epName: r.Episode__r ? r.Episode__r.Name : '',
                    cls: 'run ' + r.Status__c, secs: r.Duration_Ms__c ? Math.round(r.Duration_Ms__c / 100) / 10 + 's' : ''
                }));
            }
        } catch (e) {
            this.fail(e);
        }
    }

    async loadList() {
        const rows = await episodes({ token: this.token, testOnly: this.tab === 'test', lim: 40 });
        this.list = rows.map((r) => ({
            ...r, when: fmt(r.CreatedDate), score: r.Score_Overall__c != null ? r.Score_Overall__c : '–',
            dur: r.Duration__c ? Math.round(r.Duration__c) + 's' : '', badge: 'badge ' + (r.Status__c || '').replace(' ', ''),
            hasCover: !!r.Cover_URL__c,
            title: r.Hook__c || r.Name,
            flag: !r.Video_URL__c ? (r.Status__c === 'Held' || r.Status__c === 'Rejected' || r.Status__c === 'Failed'
                ? '⏸ ' + r.Status__c + ': ' + (r.Decision_Reason__c || 'see details') : '⏳ being made (' + r.Status__c + ')') : (r.Final_Render__c ? (r.Voice_Fallback__c ? 'final voice failed' : '🎙 final voice')
                : '👀 preview (draft voice)') + (r.Craft_Pass__c ? '' : ' · QA issues')
        }));
    }

    selectTab(e) {
        this.tab = e.currentTarget.dataset.key;
        this._filledFor = undefined;
        this.ep = undefined;
        this.load();
    }

    async open(e) {
        const id = e.currentTarget.dataset.id;
        this.busy = true;
        try {
            const r = await episode({ token: this.token, id });
            const script = parse(r.Script_JSON__c) || {};
            const critic = parse(r.Critic_JSON__c) || {};
            const qa = parse(r.QA_JSON__c) || {};
            const beats = (script.beats || []).map((b, i) => ({
                key: 'b' + i, c: b.c,
                lines: (b.lines || []).map((l, j) => ({ key: 'l' + i + '-' + j, who: (l.label || l.who || '').toUpperCase(), text: (l.text || '').replace(/\*/g, '') }))
            }));
            this.ep = {
                ...r, when: fmt(r.CreatedDate), beats, critic, qa,
                mustFix: (critic.must_fix || []).map((t, i) => ({ key: 'm' + i, t })),
                issues: (qa.issues || []).map((t, i) => ({ key: 'q' + i, t })),
                tags: parse(r.YT_Tags__c) || [],
                tagText: (parse(r.YT_Tags__c) || []).join(', '),
                logLines: (r.Log__c || '').split('\n').reverse().map((t, i) => ({ key: 'g' + i, t })),
                canApprove: r.Status__c === 'Ready' && (!r.Final_Render__c || !r.Owner_Approved__c),
                approveLabel: r.Final_Render__c ? 'Approve for posting' : 'Approve → add the final voice',
                approved: r.Owner_Approved__c,
                stageNote: r.Final_Render__c
                    ? (r.Status__c === 'Approved' || r.Status__c === 'Rendering'
                        ? (r.Retry_After__c ? 'Final voice paused: Gemini quota used up. It resumes by itself after ' + fmt(r.Retry_After__c) + '.'
                            : 'Making the final voice now (about 5–15 min).')
                        : (r.Status__c === 'Ready' && r.Owner_Approved__c ? 'Final reel approved: it posts at the next slot when Posting is on.' : ''))
                    : (r.Video_URL__c ? 'Preview with the free draft voice. Approve it to make the final reel with Gemini voices.' : ''),
                stageCls: 'hl ' + (r.Final_Render__c && r.Status__c === 'Ready' ? 'ok' : 'info'),
                hasVideo: !!r.Video_URL__c,
                qaPass: qa.craft_pass ? 'yes' : 'no',
                voice: !r.Video_URL__c ? '' : (r.Final_Render__c ? (qa.primary_voice ? 'Gemini (final)' : 'final voice failed') : 'free draft voice (preview)')
            };
        } catch (err) {
            this.fail(err);
        }
        this.busy = false;
    }

    back() {
        this.ep = undefined;
        this.load();
    }

    onNotes(e) {
        this.notes = e.target.value;
    }

    async doApprove() {
        const fin = this.ep.Final_Render__c;
        await this.act(() => approve({ token: this.token, id: this.ep.Id }), fin
            ? 'Approved. It posts at the next slot when Posting is on.'
            : 'Approved. The final voice is being made now (about 5–15 min); then it can post.');
    }
    async doHold() {
        await this.act(() => hold({ token: this.token, id: this.ep.Id, reason: this.notes || 'held by owner' }), 'Held.');
    }
    async doRemake() {
        if (!this.notes) {
            this.toast = 'Write what to change first.';
            return;
        }
        await this.act(() => remake({ token: this.token, id: this.ep.Id, notes: this.notes }), 'Sent back to the writer with your notes. The agents pick it up within 30 minutes.');
    }
    async doRequestTest() {
        await this.act(() => requestTest({ token: this.token }), 'Test episode requested. The agents start within 30 minutes; the render follows on GitHub.');
    }

    async act(fn, msg) {
        this.busy = true;
        try {
            await fn();
            this.toast = msg;
            this.notes = '';
            if (this.ep) {
                await this.open({ currentTarget: { dataset: { id: this.ep.Id } } });
            } else {
                await this.load();
            }
        } catch (e) {
            this.fail(e);
        }
        this.busy = false;
    }

    onPb(e) {
        const f = e.target.dataset.field;
        this.pb = { ...this.pb, [f]: e.target.type === 'checkbox' ? e.target.checked : e.target.value };
    }

    async doSavePlaybook() {
        const f = {};
        ['Paused__c', 'Posting_Enabled__c', 'Auto_Approve__c', 'Post_Times_IST__c', 'Reels_Per_Day__c', 'Goals__c', 'Audience__c'].forEach((k) => {
            if (this.pb[k] !== undefined) f[k] = this.pb[k];
        });
        await this.act(() => savePlaybook({ token: this.token, f }), 'Playbook saved.');
    }

    async copy(e) {
        const text = e.currentTarget.dataset.text || '';
        try {
            await navigator.clipboard.writeText(text);
            this.toast = 'Copied.';
        } catch (err) {
            this.toast = 'Copy not allowed here: long-press the text instead.';
        }
    }

    closeToast() {
        this.toast = undefined;
    }
}
