/* Papa vs Internet render engine. Plays window.TIMELINE (built by pvi/director.py) deterministically:
   renderAt(t) draws the exact frame for time t. Components are data-driven; no per-episode HTML. */
(() => {
const TL = window.TIMELINE;
const W = 1080, H = 1920;
const WHO = {
  papa: ['PAPA', '#ffb347'], mummy: ['MUMMY', '#7ef0b0'], chintu: ['CHINTU', '#6ad1ff'], bua: ['BUA JI', '#d9a6ff'],
  narrator: ['', '#ffffff'], scammer: ['SCAMMER', '#ff8a80'], scammer_f: ['SCAMMER', '#ff8a80'],
};
const clamp = (x, a = 0, b = 1) => Math.max(a, Math.min(b, x));
const ease = x => 1 - Math.pow(1 - clamp(x), 3);
const back = x => { x = clamp(x); const c = 1.9; return 1 + (c + 1) * Math.pow(x - 1, 3) + c * Math.pow(x - 1, 2); };
const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({'&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;'}[c]));
// *word* marks the key word (it can be circled by fx circle)
const rich = s => esc(s).replace(/\*([^*]+)\*/g, '<span class="kw">$1</span>');
const plain = s => String(s ?? '').replace(/\*/g, '');
const el = (tag, cls, html) => { const e = document.createElement(tag); if (cls) e.className = cls; if (html != null) e.innerHTML = html; return e; };
const $ = (root, sel) => root.querySelector(sel);
const fmtDate = d => { const m = ['JAN','FEB','MAR','APR','MAY','JUN','JUL','AUG','SEP','OCT','NOV','DEC'];
  const [y, mo, da] = String(d).split('-'); return `${+da} ${m[+mo - 1]} ${y}`; };
// deterministic fake QR (pattern only; never a real payable code)
function qrSvg(seed) {
  let s = 0; for (const ch of String(seed)) s = (s * 31 + ch.charCodeAt(0)) >>> 0;
  const n = 25, cell = 16; let r = '';
  const rnd = () => { s = (s * 1103515245 + 12345) >>> 0; return (s >>> 16) & 1; };
  const finder = (x, y) => `<rect x="${x*cell}" y="${y*cell}" width="${7*cell}" height="${7*cell}" fill="#000"/><rect x="${(x+1)*cell}" y="${(y+1)*cell}" width="${5*cell}" height="${5*cell}" fill="#fff"/><rect x="${(x+2)*cell}" y="${(y+2)*cell}" width="${3*cell}" height="${3*cell}" fill="#000"/>`;
  for (let y = 0; y < n; y++) for (let x = 0; x < n; x++) {
    const inF = (x < 8 && y < 8) || (x > n - 9 && y < 8) || (x < 8 && y > n - 9);
    if (!inF && rnd()) r += `<rect x="${x*cell}" y="${y*cell}" width="${cell}" height="${cell}"/>`;
  }
  return `<svg viewBox="0 0 ${n*cell} ${n*cell}" width="100%" height="100%"><rect width="100%" height="100%" fill="#fff"/>${r}${finder(0,0)}${finder(n-7,0)}${finder(0,n-7)}</svg>`;
}

/* ---------------- components: (beat) -> {root, update(lt)} ---------------- */
const C = {};

C.scene = (b, i) => {
  const root = el('div', 'cam');
  const img = el('div', 'img'); img.style.backgroundImage = `url(scenes/${b.scene}.png)`;
  root.append(img, el('div', 'shade'));
  let stk = null;
  if (b.sticker_src) { stk = el('img', 'sticker'); stk.src = b.sticker_src; root.append(stk); }
  const dir = [[0, -50, 1.04, 1.16], [-30, 0, 1.12, 1.02], [30, 40, 1.02, 1.12], [0, 60, 1.15, 1.05]][i % 4];
  return { root, update(lt) {
    const k = clamp(lt / b.dur);
    img.style.transform = `translate(${(dir[0]*k).toFixed(1)}px,${(dir[1]*k).toFixed(1)}px) scale(${(dir[2]+(dir[3]-dir[2])*k).toFixed(4)})`;
    if (stk) stk.style.transform = `scale(${back((lt - 0.3) / 0.35).toFixed(3)}) rotate(${(4*Math.sin(lt*3)).toFixed(1)}deg)`;
  }};
};

C.hook = (b, i) => {
  const s = C.scene(b, i);
  const txt = el('div', 'hooktxt');
  const words = esc(TL.hook).replace(/(₹\s?[\d,]+|\d[\d,]*\s?(?:LAKH|CRORE|K)?)/gi, '<span class="y">$1</span>');
  txt.innerHTML = words;
  s.root.append(txt);
  return { root: s.root, update(lt) {
    s.update(lt);
    const a = back((lt - 0.08) / 0.32);
    txt.style.transform = `scale(${a.toFixed(3)}) rotate(${(-2 + 2*ease(lt/0.4)).toFixed(2)}deg)`;
  }};
};

function chatLike(b, opts) {
  const d = b.data;
  const root = el('div', 'cam');
  const app = el('div', 'app');
  const bar = el('div', 'bar');
  const avHtml = d.avatar_src ? `<img src="${esc(d.avatar_src)}">` : `<span class="emo">${esc(d.avatar || plain(d.title).slice(0, 1))}</span>`;
  bar.innerHTML = `<div class="av">${avHtml}</div><div><div class="nm">${esc(d.title)}</div><div class="st">${esc(d.status || (opts.sms ? '' : 'online'))}</div></div>`;
  const body = el('div', 'body');
  const items = d.messages || [];
  const nodes = items.map((m, j) => {
    const me = m.from === 'me';
    const n = el('div', `msg ${me ? 'me' : 'them'}${m.kind === 'qr' ? ' qr' : ''}`);
    let h = '';
    if (opts.group && !me && m.from) { const w = WHO[m.from] || [m.from, '#555']; h += `<div class="who" style="color:${w[1] === '#ffffff' ? '#555' : shade(w[1])}">${esc(w[0] || m.from)}</div>`; }
    if (m.kind === 'qr') h += `<div class="qrbox">${qrSvg(d.title + j)}</div>`;
    h += `<div>${rich(m.text).replace(/(https?:\/\/\S+|[a-z0-9-]+\.(?:in|com|xyz|top|online|site|info|net|co)\S*)/gi, '<span class="link">$1</span>')}</div>`;
    if (m.card) h += `<div class="card">${rich(m.card)}</div>`;
    h += `<div class="tm">${esc(m.time || '')}${me ? ' ✓✓' : ''}</div>`;
    n.innerHTML = h; n.style.display = 'none'; body.append(n); return n;
  });
  const typing = el('div', 'typing', '<i></i><i></i><i></i>'); typing.style.display = 'none'; body.append(typing);
  app.append(bar, body);
  let input = null;
  if (!opts.sms) { input = el('div', 'input', '<div class="box"></div><div class="send">➤</div>'); app.append(input); }
  root.append(app);
  return { root, update(lt) {
    let typingOn = false, typed = '';
    items.forEach((m, j) => {
      const t = m.t ?? 0, n = nodes[j];
      if (lt >= t) { n.style.display = 'block'; n.style.transform = `scale(${back((lt - t) / 0.28).toFixed(3)})`; }
      else {
        n.style.display = 'none';
        if (m.from !== 'me' && lt >= t - 0.7) typingOn = true;
        if (m.from === 'me' && lt >= t - 0.8) typed = plain(m.text).slice(0, Math.floor(plain(m.text).length * clamp((lt - (t - 0.8)) / 0.7)));
      }
    });
    body.append(typing); // keep typing dots last
    typing.style.display = typingOn ? 'flex' : 'none';
    if (typingOn) typing.querySelectorAll('i').forEach((d2, k) => d2.style.transform = `translateY(${(-10 * Math.max(0, Math.sin(lt * 9 - k))).toFixed(1)}px)`);
    if (input) $(input, '.box').innerHTML = esc(typed) + (typed ? '<span class="caret"></span>' : '<span style="color:#aaa">Message</span>');
    const st = $(bar, '.st'); if (st && !opts.sms) st.textContent = typingOn ? 'typing…' : (d.status || 'online');
  }};
}
function shade(hex) { // darker text colour for group-chat names on white
  const n = parseInt(hex.slice(1), 16); const f = .62;
  return `rgb(${((n >> 16) & 255) * f | 0},${((n >> 8) & 255) * f | 0},${(n & 255) * f | 0})`;
}
C.chat = b => chatLike(b, { group: !!b.data.group });
C.sms = b => { const r = chatLike({ ...b, data: { ...b.data, title: b.data.sender || b.data.title || 'VM-ALERTS', avatar: b.data.avatar || '✉️' } }, { sms: true });
  r.root.classList.add('sms'); return r; };

C.call = b => {
  const d = b.data, root = el('div', 'cam');
  const c = el('div', 'call');
  c.innerHTML = `<div class="ring"></div><div class="who"><div class="ava emo">${esc(d.icon || '🏦')}</div><div class="nm">${esc(d.caller)}</div>
    <div class="no">${esc(d.number || '+91 98•••• ••721')}</div><div class="st"></div></div>
    <div class="btns"><i style="background:#e53935" class="emo">📵</i><i style="background:#43a047" class="emo">📞</i></div>`;
  root.append(c);
  const pick = (b.lines[0] ? b.lines[0].t0 : 0.8);
  return { root, update(lt) {
    const ringing = lt < pick, r = (lt * 1.6) % 1;
    const ring = $(c, '.ring'); ring.style.transform = `scale(${(1 + r * .8).toFixed(3)})`; ring.style.opacity = ringing ? (1 - r).toFixed(2) : 0;
    $(c, '.st').textContent = ringing ? 'Incoming call…' : `On call · 00:${String(Math.max(0, Math.floor(lt - pick))).padStart(2, '0')}`;
    $(c, '.ava').style.transform = ringing ? `rotate(${(10 * Math.sin(lt * 40)).toFixed(1)}deg)` : '';
  }};
};

C.upi = b => {
  const d = b.data, root = el('div', 'cam'), u = el('div', 'upi');
  const collect = d.mode === 'collect';
  u.innerHTML = `<div class="sheet"><div class="lbl">${collect ? 'COLLECT REQUEST' : rich(d.label || '*PAYING*')}</div>
    <div class="payee">${esc(d.payee)}</div><div class="vpa">${esc(d.vpa || '')}</div>
    <div class="amt">${esc(d.amount)}</div><div class="note">${rich(d.note || '')}</div>
    ${collect ? `<div class="btnrow"><b style="background:#e5e7eb">Decline</b><b style="background:#16a34a;color:#fff"><span class="kw">PAY</span></b></div>` : ''}
    <div class="pin">ENTER UPI PIN</div><div class="dots">${'<i></i>'.repeat(6)}</div></div>`;
  root.append(u);
  const dots = [...u.querySelectorAll('.dots i')];
  return { root, update(lt) {
    const stop = (b.fx.find(f => f.fx === 'stop') || {}).t ?? 1e9;
    const k = Math.floor(clamp((Math.min(lt, stop) - d.pin_t) / 1.2) * (d.stop_at_dots ?? 4));
    dots.forEach((x, j) => x.classList.toggle('on', j < k));
    $(u, '.sheet').style.transform = `translateY(${(400 * (1 - ease(lt / 0.4))).toFixed(0)}px)`;
  }};
};

C.website = b => {
  const d = b.data, root = el('div', 'cam'), w = el('div', 'browser');
  const url = esc(d.url).replace(esc(d.bad || '§§'), m => `<span class="bad">${m}</span>`);
  w.innerHTML = `<div class="urlbar"><div class="u"><span class="emo">${d.secure === false ? '⚠️' : '🔒'}</span>${url}</div></div>
    <div class="page"><div class="brandhdr" style="background:${esc(d.color || '#1565c0')}">${rich(d.title)}</div>
    ${(d.fields || []).map(f => `<div class="field"><label>${esc(f.label || f)}</label><div class="in"></div></div>`).join('')}
    <div class="go">${rich(d.button || 'Submit')}</div></div>`;
  root.append(w);
  const ins = [...w.querySelectorAll('.in')];
  return { root, update(lt) {
    (d.fields || []).forEach((f, j) => {
      const v = plain(f.value || ''); const t0 = 0.6 + j * 1.1;
      ins[j].textContent = v.slice(0, Math.floor(v.length * clamp((lt - t0) / 0.8)));
    });
  }};
};

C.email = b => {
  const d = b.data, root = el('div', 'cam'), m = el('div', 'mail');
  m.innerHTML = `<div class="sub">${rich(d.subject)}</div><div class="from"><div class="av">${esc(plain(d.sender).slice(0, 1))}</div>
    <div><b>${esc(d.sender)}</b><br>${esc(d.address || '')}</div></div><div class="txt">${rich(d.body)}</div>`;
  root.append(m);
  return { root, update(lt) { m.style.transform = `translateY(${(60 * (1 - ease(lt / 0.5))).toFixed(0)}px)`; } };
};

C.notifications = b => {
  const d = b.data, root = el('div', 'cam'), l = el('div', 'lock');
  l.innerHTML = `<div class="clock">${esc(d.clock || '9:41')}</div><div class="date">${esc(d.date || '')}</div><div class="notes"></div>`;
  const notes = $(l, '.notes');
  const ns = (d.items || []).map(it => { const n = el('div', 'note', `<div class="ap">${esc(it.app || '')}</div><b>${rich(it.title || '')}</b>${rich(it.text || '')}`);
    n.style.display = 'none'; notes.append(n); return n; });
  root.append(l);
  return { root, update(lt) { (d.items || []).forEach((it, j) => { const on = lt >= (it.t ?? 0);
    ns[j].style.display = on ? 'block' : 'none'; if (on) ns[j].style.transform = `translateY(${(-80 * (1 - back((lt - it.t) / .35))).toFixed(0)}px)`; }); } };
};

C.split = b => {
  const d = b.data, root = el('div', 'cam'), s = el('div', 'split');
  const ph = d.phone || {}, otpAt = b.lines[ph.otp_at ?? 1] ? b.lines[ph.otp_at ?? 1].t0 : b.dur * 0.4;
  const screen = (on) => `<div class="bank"><b>${esc(ph.app || '🏦 MyBank')}</b><div class="bal">Balance<b>${esc(on.debited ? (ph.after || '₹1,204') : (ph.balance || '₹51,203'))}</b></div>
    ${on.otp ? `<div class="otpn">💬 ${rich(ph.otp_text || 'OTP for ₹49,999 is *482913*. Do not share.')}</div>` : ''}
    ${on.debited ? `<div class="otpn" style="background:#ffebee">🚨 <b>${esc(ph.debit_text || '₹49,999 DEBITED')}</b></div>` : ''}</div>`;
  s.innerHTML = `<div class="lbl2" style="left:60px;top:170px">${esc((d.laptop || {}).label || "SCAMMER'S LAPTOP 😈")}</div><div class="live">● ${esc((d.laptop || {}).badge || 'SCREEN SHARED')}</div>
    <div class="lap"><div class="scr" id="lapS"></div></div><div class="lapbase"></div>
    <div class="lbl2" style="left:60px;top:940px">${esc(ph.label || "PAPA'S PHONE")}</div><div class="ph" id="phS"></div><div class="eye emo">👀</div>`;
  root.append(s);
  const lap = $(s, '#lapS'), phs = $(s, '#phS'), eye = $(s, '.eye');
  const debAt = ph.debit_at != null && b.lines[ph.debit_at] ? b.lines[ph.debit_at].t0 : 1e9;
  return { root, update(lt) {
    const st = { otp: lt >= otpAt, debited: lt >= debAt };
    const h = screen(st); if (phs.innerHTML !== h) { phs.innerHTML = h; lap.innerHTML = h; }
    eye.style.transform = `scale(${st.otp ? back((lt - otpAt) / .3).toFixed(3) : 0})`;
  }};
};

C.diagram = b => {
  const d = b.data, root = el('div', 'cam'), g = el('div', 'diag');
  const nodes = d.nodes || [], n = nodes.length;
  // zig-zag layout down the screen
  const pos = nodes.map((nd, j) => [n <= 3 ? 540 : (j % 2 ? 760 : 320), 400 + j * (800 / Math.max(1, n - 1))]);
  let svg = `<svg width="${W}" height="${H}" style="position:absolute;inset:0">`;
  for (let j = 0; j < n - 1; j++) svg += `<line x1="${pos[j][0]}" y1="${pos[j][1]}" x2="${pos[j+1][0]}" y2="${pos[j+1][1]}" stroke="#2f4180" stroke-width="10" stroke-dasharray="20 16"/>`;
  svg += '</svg>';
  g.innerHTML = `<div class="dtitle">${esc(d.title || '')}</div>` + svg + nodes.map((nd, j) =>
    `<div class="node" style="left:${pos[j][0]}px;top:${pos[j][1]}px"><div class="ico">${esc(nd.icon || '⚙️')}</div><div class="t">${rich(nd.label)}</div></div>`).join('')
    + `<div class="packet emo">${esc(d.packet || '₹')}</div>`;
  root.append(g);
  const ns = [...g.querySelectorAll('.node')], pk = $(g, '.packet'), st = d.step_t || [];
  return { root, update(lt) {
    let k = 0; st.forEach((t, j) => { if (lt >= t) k = j; });
    ns.forEach((x, j) => { x.classList.toggle('on', j === k); x.style.opacity = j <= k ? 1 : .35;
      x.style.transform = `translate(-50%,-50%) scale(${j === k ? (1 + .08 * back((lt - st[j]) / .3)).toFixed(3) : 1})`; });
    const a = pos[Math.max(0, k - 1)], z = pos[k], f = ease((lt - (st[k] || 0)) / 0.5);
    pk.style.left = (a[0] + (z[0] - a[0]) * f).toFixed(0) + 'px'; pk.style.top = (a[1] + (z[1] - a[1]) * f).toFixed(0) + 'px';
  }};
};

C.explain_title = b => {
  const root = el('div', 'cam'), e = el('div', 'eli');
  e.innerHTML = `${b.data.sticker_src ? `<img src="${esc(b.data.sticker_src)}">` : '<div class="emo" style="font-size:160px">👓</div>'}
    <div class="t1">EXPLAIN LIKE<br>I'M PAPA</div><div class="t2">${esc(b.data.sub || 'by Chintu')}</div>`;
  root.append(e);
  return { root, update(lt) { $(e, '.t1').style.transform = `scale(${back(lt / .35).toFixed(3)}) rotate(-3deg)`; } };
};

C.explain = b => {
  const d = b.data, root = el('div', 'cam'), e = el('div', 'explain');
  const cp = d.compare || {};
  e.innerHTML = `<div class="cmp"><div class="side"><div class="ico emo">${esc(cp.left_icon || '📱')}</div><div class="t">${rich(cp.left || '')}</div></div>
    <div class="eq">=</div><div class="side"><div class="ico emo">${esc(cp.right_icon || '🪟')}</div><div class="t">${rich(cp.right || '')}</div></div></div>
    <div class="points">${(d.points || []).map(p => `<div class="pt"><span class="ico emo">${esc(p.icon || '👉')}</span><span>${rich(p.text)}</span></div>`).join('')}</div>`;
  root.append(e);
  const sides = [...e.querySelectorAll('.side')], eq = $(e, '.eq'), pts = [...e.querySelectorAll('.pt')];
  const L = b.lines;
  return { root, update(lt) {
    sides[0].style.transform = `scale(${back((lt - .1) / .35).toFixed(3)})`;
    const rt = L[0] ? L[0].t0 + (L[0].t1 - L[0].t0) * .45 : .8;
    eq.style.transform = `scale(${back((lt - rt + .2) / .3).toFixed(3)})`;
    sides[1].style.transform = `scale(${back((lt - rt) / .35).toFixed(3)})`;
    (d.points || []).forEach((p, j) => { const at = L[p.at ?? j + 1] ? L[p.at ?? j + 1].t0 : rt + 1 + j;
      pts[j].style.opacity = lt >= at ? 1 : 0; pts[j].style.transform = `translateX(${(-80 * (1 - back((lt - at) / .3))).toFixed(0)}px)`; });
  }};
};

C.news = b => {
  const n = TL.news || {}, root = el('div', 'cam'), c = el('div', 'cards');
  c.innerHTML = `<div class="real">THIS REALLY HAPPENED</div><div class="c" style="margin-top:44px"><div class="d"><span class="emo">📰</span> ${esc(fmtDate(n.date))}</div>
    <div class="p">${rich(n.line)}</div><div class="src">Source: ${esc(n.source)} · link in caption</div></div>`;
  root.append(c);
  return { root, update(lt) { $(c, '.real').style.transform = `scale(${back(lt / .35).toFixed(3)})`;
    $(c, '.c').style.transform = `translateY(${(120 * (1 - ease((lt - .2) / .4))).toFixed(0)}px)`; $(c, '.c').style.opacity = ease((lt - .2) / .3).toFixed(2); } };
};

C.tip = b => {
  const d = b.data, root = el('div', 'cam'), c = el('div', 'cards');
  c.innerHTML = `<div class="c tipc"><div class="h">${rich(d.rule)}</div><div class="p">${rich(d.sub || '')}${d.sub ? '<br>' : ''}Cheated? <span class="emo">📞</span> <b style="color:#ffe14d">1930</b> · cybercrime.gov.in</div></div>
    <div class="cta">${esc(d.cta || 'Send this to your Papa')} <span class="emo">👇</span></div>`;
  root.append(c);
  return { root, update(lt) { $(c, '.c').style.transform = `scale(${(.7 + .3 * back(lt / .35)).toFixed(3)})`;
    $(c, '.cta').style.opacity = ease((lt - Math.max(1.2, b.dur - 2.4)) / .4).toFixed(2); } };
};

/* ---------------- engine ---------------- */
const stage = document.getElementById('stage');
const FULL = new Set(['hook', 'scene', 'news', 'tip', 'explain_title']);
const beats = TL.beats.map((b, i) => {
  const wrap = el('div', 'beat' + (FULL.has(b.c) ? '' : ' screen')); const comp = (C[b.c] || C.scene)(b, i);
  wrap.append(comp.root); stage.append(wrap); return { b, wrap, comp };
});
const cap = document.getElementById('cap'), red = document.getElementById('red'), stamp = document.getElementById('stamp'),
  circ = document.getElementById('circ'), flash = document.getElementById('flash'), spk = document.getElementById('spk');
const NO_CAP = new Set(['hook', 'news', 'tip', 'explain_title']);
let lastSpk = '';

window.renderAt = (t) => {
  let cur = beats.length - 1;
  for (let i = 0; i < beats.length; i++) if (t >= beats[i].b.start) cur = i;
  const B = beats[cur], b = B.b, lt = t - b.start;
  beats.forEach((x, i) => x.wrap.style.display = i === cur ? 'block' : 'none');
  B.comp.update(lt);
  // camera fx
  let sc = 1, tx = 0, ty = 0, redA = 0, stampOn = null, circleOn = null;
  for (const f of b.fx) {
    const ft = lt - f.t; if (ft < 0) continue;
    if (f.fx === 'punch') sc *= 1 + .12 * ease(ft / .25);
    if (f.fx === 'zoom') sc *= 1 + .07 * clamp(ft / (b.dur - f.t));
    if (f.fx === 'shake' && ft < .45) { tx += 18 * Math.sin(ft * 70) * (1 - ft / .45); ty += 10 * Math.cos(ft * 55) * (1 - ft / .45); }
    if (f.fx === 'red') redA = Math.max(redA, .32 * ease(ft / .25));
    if (f.fx === 'stop') { stampOn = ft; redA = Math.max(redA, .28 * ease(ft / .2)); }
    if (f.fx === 'circle') circleOn = ft;
  }
  B.comp.root.style.transform = `translate(${tx.toFixed(1)}px,${ty.toFixed(1)}px) scale(${sc.toFixed(4)})`;
  red.style.opacity = redA.toFixed(3);
  stamp.style.display = stampOn != null ? 'block' : 'none';
  if (stampOn != null) stamp.firstChild.style.transform = `rotate(-8deg) scale(${(2.2 - 1.2 * back(stampOn / .25)).toFixed(3)})`;
  if (stampOn != null) stamp.style.opacity = (1 - ease((stampOn - 1.8) / .35)).toFixed(2);
  // circle the key word
  circ.innerHTML = '';
  if (circleOn != null) {
    const kw = B.comp.root.querySelector('.kw');
    if (kw && kw.offsetParent) {
      const r = kw.getBoundingClientRect(), pad = 26, len = 2400, k = ease(circleOn / .45);
      circ.innerHTML = `<svg width="${W}" height="${H}"><ellipse cx="${r.left + r.width / 2}" cy="${r.top + r.height / 2}" rx="${r.width / 2 + pad}" ry="${r.height / 2 + pad}"
        fill="none" stroke="#ff1744" stroke-width="12" stroke-linecap="round" stroke-dasharray="${len}" stroke-dashoffset="${(len * (1 - k)).toFixed(0)}" transform="rotate(-4 ${r.left + r.width / 2} ${r.top + r.height / 2})"/></svg>`;
    }
  }
  // subtitles (karaoke word highlight) + speaking bubble with waveform
  cap.innerHTML = ''; let speaking = null;
  for (const ln of b.lines) if (lt >= ln.t0 - .05 && lt <= ln.t1 + .3) speaking = ln;
  if (speaking && !NO_CAP.has(b.c)) {
    const [who, col] = speaking.label ? [speaking.label, (WHO[speaking.who] || WHO.narrator)[1]] : (WHO[speaking.who] || WHO.narrator);
    const words = plain(speaking.text).split(/\s+/), prog = clamp((lt - speaking.t0) / Math.max(.3, speaking.t1 - speaking.t0));
    const lit = Math.ceil(words.length * prog);
    const k = back((lt - speaking.t0) / .25);
    cap.innerHTML = (who ? `<div class="who" style="background:${col};transform:scale(${k.toFixed(3)})">${esc(who)}</div>` : '')
      + `<div class="t">${words.map((w, j) => `<span class="w${j < lit ? ' on' : ''}">${esc(w)}</span>`).join(' ')}</div>`;
  }
  const showSpk = speaking && speaking.sticker_src && !['hook', 'scene', 'news', 'tip', 'explain_title'].includes(b.c);
  spk.style.display = showSpk ? 'block' : 'none';
  cap.style.left = showSpk ? '250px' : '60px'; cap.style.right = showSpk ? '40px' : '60px';
  if (showSpk) {
    const key = speaking.sticker_src;
    if (key !== lastSpk) { spk.querySelector('.face').innerHTML = key.startsWith('emoji:') ? `<div class="av emo">${esc(key.slice(6))}</div>` : `<img src="${esc(key)}">`; lastSpk = key; }
    spk.style.transform = `scale(${back((lt - speaking.t0) / .25).toFixed(3)})`;
    const on = lt <= speaking.t1;
    spk.querySelectorAll('#wave i').forEach((x, j) => x.style.height = (on ? 10 + 36 * Math.abs(Math.sin(lt * 13 + j * 1.7)) : 8).toFixed(0) + 'px');
  }
  // flash on every cut
  const fl = lt < .12 && cur > 0 ? 1 - lt / .12 : 0;
  flash.style.opacity = (fl * .45).toFixed(2);
};
window.END = TL.END; window.CUES = TL.CUES; window.VO = TL.VO;
document.fonts.ready.then(() => {
  const imgs = [...document.images].filter(i => !i.complete).map(i => new Promise(r => { i.onload = i.onerror = r; }));
  const bgs = TL.beats.filter(b => b.scene).map(b => new Promise(r => { const im = new Image(); im.onload = im.onerror = r; im.src = `scenes/${b.scene}.png`; }));
  return Promise.all([...imgs, ...bgs]);
}).then(() => { window.renderAt(0); window.ready = true; });
})();
