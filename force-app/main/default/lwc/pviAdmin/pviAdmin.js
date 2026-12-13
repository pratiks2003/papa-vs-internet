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
    @track list = [];
    @track runsList = [];
    @track ep;
    @track pb = {};
    notes = '';
    busy = false;
    toast;
    error;

    connectedCallback() {
        this.load();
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
            const o = await overview();
            const pb = o.playbook || {};
            const st = o.byStatus || {};
            this.ov = {
                ...o,
                statusRows: Object.keys(st).map((k) => ({ k, n: st[k] })),
                healthRows: (o.health || []).map((h, i) => ({ ...h, key: 'h' + i, cls: 'hl ' + h.level }))
            };
            this.pb = { ...pb };
            if (this.tab === 'test' || this.tab === 'episodes') {
                await this.loadList();
            }
            if (this.tab === 'health') {
                this.runsList = (await runs({ lim: 60 })).map((r) => ({
                    ...r, when: fmt(r.CreatedDate), epName: r.Episode__r ? r.Episode__r.Name : '',
                    cls: 'run ' + r.Status__c, secs: r.Duration_Ms__c ? Math.round(r.Duration_Ms__c / 100) / 10 + 's' : ''
                }));
            }
        } catch (e) {
            this.error = (e && e.body && e.body.message) || String(e);
        }
    }

    async loadList() {
        const rows = await episodes({ testOnly: this.tab === 'test', lim: 40 });
        this.list = rows.map((r) => ({
            ...r, when: fmt(r.CreatedDate), score: r.Score_Overall__c != null ? r.Score_Overall__c : '–',
            dur: r.Duration__c ? Math.round(r.Duration__c) + 's' : '', badge: 'badge ' + (r.Status__c || '').replace(' ', ''),
            hasCover: !!r.Cover_URL__c, flag: r.Voice_Fallback__c ? 'fallback voice' : (r.Craft_Pass__c ? '' : (r.Video_URL__c ? 'QA issues' : ''))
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
            const r = await episode({ id });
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
                canApprove: r.Status__c === 'Ready' && !r.Owner_Approved__c,
                approved: r.Owner_Approved__c,
                hasVideo: !!r.Video_URL__c,
                qaPass: qa.craft_pass ? 'yes' : 'no',
                voice: qa.primary_voice ? 'Gemini (primary)' : (r.Video_URL__c ? 'Kokoro (fallback: will be held)' : '')
            };
        } catch (err) {
            this.error = (err && err.body && err.body.message) || String(err);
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
        await this.act(() => approve({ id: this.ep.Id }), 'Approved. It can be posted when posting is ON.');
    }
    async doHold() {
        await this.act(() => hold({ id: this.ep.Id, reason: this.notes || 'held by owner' }), 'Held.');
    }
    async doRemake() {
        if (!this.notes) {
            this.toast = 'Write what to change first.';
            return;
        }
        await this.act(() => remake({ id: this.ep.Id, notes: this.notes }), 'Sent back to the writer with your notes.');
    }
    async doRequestTest() {
        await this.act(() => requestTest(), 'Test episode requested. The agents start now; the render follows on GitHub.');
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
            this.error = (e && e.body && e.body.message) || String(e);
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
        await this.act(() => savePlaybook({ f }), 'Playbook saved.');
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
