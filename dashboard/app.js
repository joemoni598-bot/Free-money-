'use strict';
/* Kalshi Brain dashboard. No dependencies: canvas 2D + the recorder's JSON API. */
(() => {
  const $ = (id) => document.getElementById(id);
  const css = getComputedStyle(document.documentElement);
  const v = (n) => css.getPropertyValue(n).trim();
  const COL = {
    up: v('--up'), down: v('--down'), gold: v('--gold'), miss: v('--miss'), teal: v('--teal'),
    violet: v('--violet'), blue: v('--blue'), white: v('--white'), dim: v('--dim'), faint: v('--faint'),
    line: v('--line'), text: v('--text'),
  };
  const MONO = v('--mono');
  const TAU = Math.PI * 2;

  // ------------------------------------------------------------ formatting
  const usd = (x, d = 2) => x == null ? '—' :
    '$' + Number(x).toLocaleString('en-US', { minimumFractionDigits: d, maximumFractionDigits: d });
  const susd = (x, d = 2) => x == null ? '—' : (x >= 0 ? '+' : '−') + usd(Math.abs(x), d);
  const cents = (p) => p == null ? '—' : String(Math.round(p * 1000) / 10) + '¢';
  const pct = (x, d = 1) => x == null ? '—' : (x * 100).toFixed(d) + '%';
  const mmss = (s) => {
    s = Math.max(0, Math.floor(s));
    return String(Math.floor(s / 60)).padStart(2, '0') + ':' + String(s % 60).padStart(2, '0');
  };
  const esc = (s) => String(s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const clamp = (x, a, b) => Math.max(a, Math.min(b, x));

  const ETF = new Intl.DateTimeFormat('en-US', {
    timeZone: 'America/New_York', hourCycle: 'h23', year: 'numeric', month: '2-digit', day: '2-digit',
    hour: '2-digit', minute: '2-digit', second: '2-digit',
  });
  const MON = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  function etParts(ts) {
    const o = {};
    for (const p of ETF.formatToParts(new Date(ts * 1000))) o[p.type] = p.value;
    if (o.hour === '24') o.hour = '00';
    return o;
  }
  const etHM = (ts) => { const p = etParts(ts); return `${p.hour}:${p.minute}`; };
  const etHMS = (ts) => { const p = etParts(ts); return `${p.hour}:${p.minute}:${p.second}`; };
  const etDate = (ts) => { const p = etParts(ts); return `${MON[+p.month - 1]} ${+p.day}`; };
  const etTod = (ts) => { const p = etParts(ts); return (+p.hour * 3600 + +p.minute * 60 + +p.second) / 86400; };

  // ----------------------------------------------------------------- state
  let S = null;          // /api/state
  let W = [];            // /api/windows, prepared
  let wVersion = null;
  let G = null;          // /api/vault
  let offset = 0;        // server clock - browser clock
  let byNote = new Map();
  const now = () => Date.now() / 1000 + offset;

  async function getJSON(url) {
    const r = await fetch(url, { cache: 'no-store' });
    if (!r.ok) throw new Error(`${url}: HTTP ${r.status}`);
    return r.json();
  }

  function fit(canvas) {
    const dpr = Math.min(window.devicePixelRatio || 1, 2);
    const r = canvas.getBoundingClientRect();
    const w = Math.max(1, Math.round(r.width)), h = Math.max(1, Math.round(r.height));
    if (canvas.width !== Math.round(w * dpr) || canvas.height !== Math.round(h * dpr)) {
      canvas.width = Math.round(w * dpr); canvas.height = Math.round(h * dpr);
    }
    const ctx = canvas.getContext('2d');
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    return { ctx, w, h, dpr };
  }

  function prep(ws) {
    for (const w of ws) {
      const p = etParts(w.open_ts);
      w.day = `${p.year}-${p.month}-${p.day}`;
      w.tod = (+p.hour * 3600 + +p.minute * 60 + +p.second) / 86400;
      w.slot = Math.round(w.tod * 96) % 96;
      const end = w.settle_value ?? w.standin_close;
      w.end = end;
      w.move = (end != null && w.target != null) ? end - w.target : null;
      w.missed = !!(w.finalized_at && w.source === 'live' && !w.standin_result);
      w.agree = (w.kalshi_result && w.standin_result)
        ? ((w.kalshi_result === 'yes' ? 'up' : 'down') === w.standin_result) : null;
    }
    return ws;
  }
  const finalized = () => W.filter((w) => w.finalized_at);

  function describe(w) {
    const res = w.result ? w.result.toUpperCase() : 'PENDING';
    const lines = [
      `<b>${etDate(w.open_ts)} · ${etHM(w.open_ts)}–${etHM(w.close_ts)} ET</b> · <b style="color:${w.result === 'up' ? COL.up : w.result === 'down' ? COL.down : COL.dim}">${res}</b>`,
      `${usd(w.target)} → ${usd(w.end)} (${susd(w.move)})`,
      `yes at open ${w.yes_ask_open != null ? cents(w.yes_ask_open) : '—'}`,
    ];
    if (w.missed) lines.push(`<span style="color:${COL.miss}">stand-in missed (no last-minute samples)</span>`);
    else if (w.agree === false) lines.push(`<span style="color:${COL.down}">stand-in disagreed with Kalshi</span>`);
    if (w.source === 'backfill') lines.push('<span style="color:var(--dim)">backfilled: official result only</span>');
    return lines.join('<br>');
  }

  // --------------------------------------------------------------- tooltip
  const tip = $('tip');
  function showTip(x, y, html) {
    tip.innerHTML = html; tip.hidden = false;
    const r = tip.getBoundingClientRect();
    tip.style.left = clamp(x + 14, 8, window.innerWidth - r.width - 8) + 'px';
    tip.style.top = clamp(y + 14, 8, window.innerHeight - r.height - 8) + 'px';
  }
  const hideTip = () => { tip.hidden = true; };

  // ------------------------------------------------------------- polling
  async function poll() {
    try {
      const s = await getJSON('/api/state');
      offset = s.now - Date.now() / 1000;
      S = s;
      if (s.windows_version !== wVersion) {
        const d = await getJSON('/api/windows');
        W = prep(d.windows);
        wVersion = s.windows_version;
        byNote = new Map(W.filter((w) => w.note_path).map((w) => [w.note_path, w]));
        onWindows();
      }
      renderState();
    } catch (e) {
      setLive(false, 'NO CONNECTION');
    }
    setTimeout(poll, 1500);
  }

  async function pollVault() {
    try { G = await getJSON('/api/vault'); layoutSpiral(); renderVaultSide(); } catch (e) { /* retry later */ }
    setTimeout(pollVault, 30000);
  }

  function setLive(on, text) {
    const p = $('livePill');
    p.textContent = text; p.className = 'pill ' + (on ? 'on' : 'off');
  }

  // ------------------------------------------------------------ live state
  function renderState() {
    const s = S, L = s.latest, q = s.quote, cur = s.current, sb = s.scoreboard;
    $('demoBadge').hidden = !s.demo;
    $('series').textContent = s.series;
    document.title = s.demo ? 'Kalshi Brain (demo)' : 'Kalshi Brain';
    setLive(s.recorder_live, s.recorder_live ? 'RECORDER LIVE' : 'RECORDER OFFLINE');

    $('hdrBtc').textContent = L && L.standin != null ? usd(L.standin) : '—';
    const ch = s.change15;
    $('hdrChg').innerHTML = ch == null ? '&nbsp;' :
      `<span style="color:${ch >= 0 ? COL.up : COL.down}">${ch >= 0 ? '▲' : '▼'} ${susd(ch)}</span> in 15 min`;
    $('hdrTicker').textContent = cur ? cur.ticker : 'no open window';
    $('hdrYes').textContent = q ? cents(q.yes_ask) : '—';

    // current window
    if (cur) {
      $('curRange').textContent = `${etHM(cur.open_ts)} → ${etHM(cur.close_ts)} ET`;
      $('curTarget').textContent = usd(cur.target);
      $('curNow').textContent = L ? usd(L.standin) : '—';
      if (L && L.standin != null && cur.target != null) {
        const d = L.standin - cur.target;
        $('curDist').innerHTML = `<span style="color:${d >= 0 ? COL.up : COL.down}">${susd(d)} ${d >= 0 ? '▲ above' : '▼ below'}</span>`;
      } else $('curDist').textContent = '—';
    } else {
      $('curRange').textContent = 'between windows';
      ['curTarget', 'curNow', 'curDist'].forEach((id) => { $(id).textContent = '—'; });
    }
    if (q) {
      $('curYes').textContent = cents(q.yes_ask);
      $('curYesBA').textContent = `bid ${cents(q.yes_bid)} · ask ${cents(q.yes_ask)}`;
      $('curNo').textContent = cents(q.no_ask);
      $('curNoBA').textContent = `bid ${cents(q.no_bid)} · ask ${cents(q.no_ask)}`;
      $('curExplain').textContent = `Yes pays $1 if BTC's 60-second average at the close is at or above the target. ` +
        `At ${cents(q.yes_ask)}, the market puts Up at about ${Math.round(q.yes_ask * 100)}%.`;
    }
    const nf = L ? L.feeds : 0;
    $('feedsLive').textContent = `${nf}/3 FEEDS LIVE`;
    $('feedsLive').style.color = nf === 3 ? COL.teal : nf ? COL.miss : COL.down;

    // scoreboard
    $('sbWindows').textContent = sb.windows.toLocaleString('en-US');
    $('sbWindowsSub').textContent = `${sb.up} up · ${sb.down} down`;
    $('sbUp').textContent = pct(sb.up_pct);
    $('sbAgree').textContent = sb.agree_of ? pct(sb.agree / sb.agree_of) : '—';
    $('sbAgreeSub').textContent = sb.agree_of ? `${sb.agree} of ${sb.agree_of} windows${sb.missed ? ` · ${sb.missed} missed` : ''}` : 'waiting for settlements';
    $('sbGap').textContent = sb.gap_open == null ? '—' : susd(sb.gap_open);
    $('sbGapSub').textContent = `avg at open · ${sb.gap_close == null ? '—' : susd(sb.gap_close)} at close`;
    const goal = sb.goal_days, days = sb.days;
    $('pgLabel').textContent = `RECORDING PROGRESS (GOAL: ${goal} DAYS)`;
    $('pgDay').textContent = `Day ${Math.min(days, goal).toFixed(1)} of ${goal}`;
    $('pgBar').style.width = (100 * clamp(days / goal, 0, 1)).toFixed(1) + '%';
    let sub = days >= goal ? 'A full week recorded. Ready for Phase 2: model + backtest.'
      : `${sb.live_windows} windows recorded · ${(goal - days).toFixed(1)} days to go.`;
    if (sb.backfilled) sub += ` ${sb.backfilled} more backfilled (official results only).`;
    $('pgSub').textContent = sub;

    renderFresh();
    renderModel();
    renderEdges();
    drawLine();
  }

  // ------------------------------------------- final minute + lag meter
  const TOOL_VERDICT = {
    not_enough_data: ['NOT ENOUGH DATA YET', 'warn'], no_edge: ['NO EDGE', 'bad'], inconclusive: ['INCONCLUSIVE', 'warn'],
    one_sided: ['TREND BET ONLY', 'warn'], possible_edge: ['POSSIBLE EDGE', 'good'],
  };
  function toolTag(id, brief) {
    const [t, c] = brief ? (TOOL_VERDICT[brief.verdict] || ['NOT RUN YET', 'warn']) : ['NOT RUN YET', 'warn'];
    const el = $(id); el.textContent = t; el.className = 'tag ' + c;
  }
  function toolText(brief, what) {
    if (!brief) return `Not analyzed yet. After about a week of recording, run "py edges.py" (Mac: python3 edges.py), then restart the recorder.`;
    let t = brief.verdict_text || '';
    if (brief.trades) t += ` ${what}: ${brief.trades} trades on later windows, ${brief.per_contract_c >= 0 ? '+' : ''}${brief.per_contract_c.toFixed(2)}¢/contract (95% range ${brief.ci95_c[0].toFixed(1)} to ${brief.ci95_c[1].toFixed(1)}).`;
    return t + (brief.windows != null ? ` Based on ${brief.windows} recorded windows.` : '');
  }
  function renderEdges() {
    const E = S.edges;
    if (!E) { $('fmStatus').textContent = 'Off in dashboard-only mode.'; return; }
    const sig = E.signal || {}, fmB = E.final_minute, lagB = E.lag;
    toolTag('fmTag', fmB); toolTag('lagTag', lagB);
    $('fmVerdict').textContent = toolText(fmB, 'Final-minute rule');
    $('lagVerdict').textContent = toolText(lagB, 'Speed test');

    const L = sig.L;
    const locked = sig.locked || 0;
    $('fmLock').style.width = (locked * 100).toFixed(1) + '%';
    $('fmLockCap').textContent = L == null ? '—' : L > 60
      ? `The settlement average starts forming at 1:00 left (${mmss(L - 60)} from now).`
      : `${Math.round(locked * 100)}% of the settlement average is locked in · ${Math.max(0, Math.round(L))} s left`;
    $('fmAvg').textContent = sig.locked_avg != null ? usd(sig.locked_avg) : '—';
    $('fmProj').textContent = sig.projected != null ? usd(sig.projected) + (sig.err ? `  ± ${usd(sig.err, 0)} feed gap` : '') : '—';
    $('fmTarget').textContent = sig.target != null ? usd(sig.target) : '—';
    $('fmProbs').textContent = sig.fair != null ? `${pct(sig.fair)} · ${pct(sig.market)}` : '—';
    $('fmEdge').innerHTML = sig.best_ev != null
      ? `<span style="color:${sig.best_ev >= (sig.threshold || 0.02) ? COL.up : COL.dim}">${sig.best_side.toUpperCase()} ${c1(sig.best_ev)}</span>` : '—';
    const band = sig.band || [5, 25], th = Math.round((sig.threshold || 0.02) * 1000) / 10;
    const st = $('fmStatus'); st.className = 'sigbox idle';
    const msgs = {
      no_data: 'Waiting for live quotes…', warming_up: 'Collecting 20+ minutes of prices for the volatility estimate…',
      before_final_minute: `Watching. Final-minute paper trades happen ${band[1]}–${band[0]} s before the close.`,
      outside_band: `In the final minute. The rule trades only ${band[1]}–${band[0]} s before the close.`,
      closing: 'Last seconds of the window: no new trades.',
      no_gap: `No trade: best edge ${c1(sig.best_ev)} is below the ${th}¢ threshold.`,
    };
    if (sig.status === 'traded') { st.className = 'sigbox trade'; st.textContent = `Final-minute paper position: ${String(sig.traded_side).toUpperCase()} @ ${cents(sig.traded_price)}`; }
    else st.textContent = msgs[sig.status] || '—';

    const pp = E.paper;
    if (pp) {
      $('fmN').textContent = pp.trades; $('fmOpen').textContent = `${pp.open} open`;
      $('fmWin').textContent = pp.trades ? pct(pp.wins / pp.trades) : '—'; $('fmWinSub').textContent = `${pp.wins} of ${pp.trades}`;
      $('fmPnl').textContent = pp.trades ? (pp.pnl >= 0 ? '+' : '−') + usd(Math.abs(pp.pnl)) : '$0.00';
      $('fmPnl').style.color = pp.pnl > 0 ? COL.up : pp.pnl < 0 ? COL.down : COL.white;
      $('fmPer').textContent = pp.per_contract_c == null ? 'per contract —' : `${pp.per_contract_c >= 0 ? '+' : '−'}${Math.abs(pp.per_contract_c).toFixed(2)}¢ per contract`;
      $('fmTrades').innerHTML = pp.recent.slice(0, 5).map((t) =>
        `<div class="prow"><span>${etHMS(t.ts)}</span><span>${Math.round(t.secs_left)}s</span>` +
        `<span><span class="badge ${t.side === 'yes' ? 'up' : 'down'}">${t.side.toUpperCase()}</span></span>` +
        `<span class="r">${pct(t.side === 'yes' ? t.p_model : 1 - t.p_model)}</span><span class="r">${c1(t.edge)}</span>` +
        `<span class="r">${cents(t.price)}</span>` +
        (t.result == null ? '<span class="r">open</span>' : `<span class="r ${t.pnl >= 0 ? 'pos' : 'neg'}">${t.pnl >= 0 ? '+' : '−'}${usd(Math.abs(t.pnl))}</span>`) +
        '</div>').join('') || '<div class="empty-note">No final-minute paper trades yet.</div>';
    }

    $('lagGap').innerHTML = sig.gap != null
      ? `<span style="color:${Math.abs(sig.gap) >= 0.03 ? COL.gold : COL.text}">${c1(sig.gap)}</span>` : '—';
    const ready = lagB && lagB.verdict && lagB.verdict !== 'not_enough_data';
    $('lagLag').textContent = ready && lagB.lag_s != null ? `${lagB.lag_s >= 0 ? '+' : ''}${lagB.lag_s} s` : 'after about a week of recording';
    $('lagClose').textContent = ready && lagB.share_closed_5s != null ? pct(lagB.share_closed_5s, 0) : '—';
    $('lagTest').textContent = ready && lagB.trades ? `${lagB.per_contract_c >= 0 ? '+' : ''}${lagB.per_contract_c.toFixed(2)}¢/contract` : '—';
    drawLag(E.series || []);
  }

  function drawLag(pts) {
    const { ctx, w, h } = fit($('lagChart'));
    ctx.clearRect(0, 0, w, h);
    ctx.font = `10px ${MONO}`;
    if (pts.length < 3) { ctx.fillStyle = COL.dim; ctx.fillText('Waiting for live samples…', 8, h / 2); return; }
    const t1 = pts[pts.length - 1][0], t0 = t1 - 300;
    let lo = 1, hi = 0;
    for (const [, f, m] of pts) { lo = Math.min(lo, f, m); hi = Math.max(hi, f, m); }
    const pad = Math.max((hi - lo) * 0.15, 0.02); lo = Math.max(0, lo - pad); hi = Math.min(1, hi + pad);
    const padR = 44;
    const X = (t) => 4 + (t - t0) / 300 * (w - 8 - padR);
    const Y = (v) => 6 + (hi - v) / (hi - lo) * (h - 18);
    for (let i = 0; i <= 3; i++) {
      const v = lo + (hi - lo) * i / 3, y = Math.round(Y(v)) + 0.5;
      ctx.strokeStyle = COL.line; ctx.beginPath(); ctx.moveTo(4, y); ctx.lineTo(w - padR, y); ctx.stroke();
      ctx.fillStyle = COL.dim; ctx.fillText(Math.round(v * 100) + '%', w - padR + 6, y + 3);
    }
    const line = (k, color, width) => {
      ctx.strokeStyle = color; ctx.lineWidth = width; ctx.beginPath();
      pts.forEach((p, i) => (i ? ctx.lineTo(X(p[0]), Y(p[k])) : ctx.moveTo(X(p[0]), Y(p[k]))));
      ctx.stroke();
    };
    line(2, COL.gold, 1.6);
    line(1, COL.teal, 1.6);
    ctx.lineWidth = 1;
    ctx.fillStyle = COL.dim; ctx.fillText('−5 min', 4, h - 2); ctx.fillText('now', w - padR - 20, h - 2);
  }

  // --------------------------------------------------- model + paper trading
  const VERDICT = {
    no_edge: ['BACKTEST: NO EDGE', 'bad'], inconclusive: ['BACKTEST: INCONCLUSIVE', 'warn'],
    possible_edge: ['BACKTEST: POSSIBLE EDGE', 'good'], untested: ['NOT BACKTESTED YET', 'warn'],
    one_sided: ['BACKTEST: TREND BET ONLY', 'warn'],
  };
  const c1 = (x) => x == null ? '—' : (x >= 0 ? '+' : '−') + Math.abs(x * 100).toFixed(1) + '¢';
  function renderModel() {
    const sig = S.signal, st = S.strategy, pp = S.paper;
    if (!st) { $('sigStatus').textContent = 'Paper trader is off (dashboard-only mode).'; return; }
    const [vt, vc] = VERDICT[st.verdict] || VERDICT.untested;
    const vtag = $('verdictTag'); vtag.textContent = vt; vtag.className = 'tag ' + vc;
    const r = st.rule;
    $('ruleText').textContent = `Rule: ${r.model === 'blend' ? 'blend of model + market + momentum' : 'random-walk model'}; ` +
      `buy the cheap side when it is ≥ ${Math.round(r.edge * 100)}¢ underpriced after fees, ${r.band[0]}–${r.band[1]} s before close; one trade per window; hold to settlement.`;
    let vtext = st.verdict_text || '';
    const wf = st.wf || {};
    if (wf.trades) vtext += ` Walk-forward on ${st.data ? st.data.days + ' days of' : ''} real history: ${wf.trades} trades, ` +
      `${wf.per_contract_c >= 0 ? '+' : ''}${wf.per_contract_c.toFixed(2)}¢/contract (95% CI ${wf.ci95_c[0].toFixed(2)} to ${wf.ci95_c[1].toFixed(2)}).`;
    $('verdictText').textContent = vtext;

    const sb = $('sigStatus');
    sb.className = 'sigbox idle';
    if (!sig || sig.p_model == null) {
      const msg = { no_data: 'Waiting for live quotes…', warming_up: 'Collecting 20+ minutes of prices for the volatility estimate…',
        final_minute: 'Final minute: the settlement average is forming. No new trades.' };
      sb.textContent = msg[sig && sig.status] || 'Waiting…';
      ['mdlP', 'evYes', 'evNo', 'mdlSig'].forEach((id) => { $(id).textContent = '—'; });
      $('mktP').textContent = sig && sig.p_market != null ? pct(sig.p_market) : '—';
    } else {
      $('mdlP').textContent = pct(sig.p_model);
      $('mktP').textContent = pct(sig.p_market);
      $('mdlBar').style.width = (sig.p_model * 100).toFixed(1) + '%';
      $('mktTick').style.left = `calc(${(sig.p_market * 100).toFixed(1)}% - 1px)`;
      const ev = (x) => `<span style="color:${x >= r.edge ? COL.up : x >= 0 ? COL.text : COL.dim}">${c1(x)}</span>`;
      $('evYes').innerHTML = ev(sig.ev_yes);
      $('evNo').innerHTML = ev(sig.ev_no);
      $('mdlSig').textContent = sig.sigma ? usd(sig.sigma * 30, 0) : '—';
      const lines = {
        traded: () => { sb.className = 'sigbox trade'; return `Paper position this window: ${String(sig.traded_side).toUpperCase()} @ ${cents(sig.traded_price)}`; },
        waiting: () => `Outside the rule's time band (${r.band[0]}–${r.band[1]} s before close). Best now: ${sig.best_side.toUpperCase()} ${c1(sig.best_ev)}.`,
        no_edge: () => `No trade: best edge ${c1(sig.best_ev)} on ${sig.best_side.toUpperCase()} is below the ${Math.round(r.edge * 100)}¢ threshold.`,
      };
      sb.textContent = (lines[sig.status] || (() => sig.status))();
    }

    // paper results
    if (pp) {
      $('ppPnl').textContent = pp.trades ? (pp.pnl >= 0 ? '+' : '−') + usd(Math.abs(pp.pnl)) : '$0.00';
      $('ppPnl').style.color = pp.pnl > 0 ? COL.up : pp.pnl < 0 ? COL.down : COL.white;
      $('ppFees').textContent = `fees ${usd(pp.fees)}`;
      $('ppTrades').textContent = pp.trades;
      $('ppOpen').textContent = `${pp.open} open`;
      $('ppWin').textContent = pp.trades ? pct(pp.wins / pp.trades) : '—';
      $('ppWinSub').textContent = `${pp.wins} of ${pp.trades}`;
      $('ppPer').textContent = pp.per_contract_c == null ? '—' : (pp.per_contract_c >= 0 ? '+' : '−') + Math.abs(pp.per_contract_c).toFixed(2) + '¢';
      $('paperTag').textContent = st.demo ? 'SIMULATED MARKET' : 'FORWARD TEST · LIVE DATA';
      const head = '<div class="prow head"><span>TIME</span><span>WIN</span><span>SIDE</span><span class="r">MODEL</span><span class="r">EDGE</span><span class="r">PRICE</span><span class="r">RESULT</span></div>';
      const rows = pp.recent.map((t) => {
        const res = t.result == null ? '<span class="r">open</span>' :
          `<span class="r ${t.pnl >= 0 ? 'pos' : 'neg'}">${t.pnl >= 0 ? '+' : '−'}${usd(Math.abs(t.pnl))}</span>`;
        return `<div class="prow"><span>${etHMS(t.ts)}</span><span>${mmss(t.secs_left)}</span>` +
          `<span><span class="badge ${t.side === 'yes' ? 'up' : 'down'}">${t.side.toUpperCase()}</span></span>` +
          `<span class="r">${pct(t.side === 'yes' ? t.p_model : 1 - t.p_model)}</span><span class="r">${c1(t.edge)}</span>` +
          `<span class="r">${cents(t.price)}</span>${res}</div>`;
      });
      $('ptrades').innerHTML = rows.length ? head + rows.join('') : '<div class="empty-note">No paper trades yet. The rule only trades when it sees enough edge.</div>';
      drawEquity(pp.curve);
    }
  }

  function drawEquity(curve) {
    const { ctx, w, h } = fit($('equity'));
    ctx.clearRect(0, 0, w, h);
    ctx.font = `10px ${MONO}`;
    if (!curve || curve.length < 2) {
      ctx.fillStyle = COL.dim; ctx.fillText('Equity curve appears after two settled paper trades.', 6, h / 2);
      return;
    }
    const vals = curve.map((p) => p[1]);
    const lo = Math.min(0, ...vals), hi = Math.max(0, ...vals), span = (hi - lo) || 1;
    const X = (i) => 6 + i / (curve.length - 1) * (w - 70);
    const Y = (v) => 8 + (hi - v) / span * (h - 16);
    ctx.strokeStyle = COL.faint; ctx.setLineDash([3, 3]);
    ctx.beginPath(); ctx.moveTo(6, Y(0)); ctx.lineTo(w - 64, Y(0)); ctx.stroke(); ctx.setLineDash([]);
    const last = vals[vals.length - 1], c = last >= 0 ? COL.up : COL.down;
    ctx.strokeStyle = c; ctx.lineWidth = 1.6; ctx.beginPath();
    vals.forEach((v, i) => (i ? ctx.lineTo(X(i), Y(v)) : ctx.moveTo(X(i), Y(v))));
    ctx.stroke();
    ctx.fillStyle = c; ctx.fillText((last >= 0 ? '+' : '−') + usd(Math.abs(last)), w - 60, Y(last) + 3);
  }

  function tickClock() {
    const t = now();
    $('hdrClock').textContent = etHMS(t);
    const cur = S && S.current;
    if (cur) {
      const left = cur.close_ts - t;
      $('hdrLeft').textContent = mmss(left);
      $('curLeft').textContent = mmss(left);
      $('curBar').style.width = (100 * clamp((t - cur.open_ts) / (cur.close_ts - cur.open_ts), 0, 1)).toFixed(2) + '%';
    } else {
      $('hdrLeft').textContent = '--:--';
      $('curLeft').textContent = '--:--';
    }
  }

  const FEEDS = [['coinbase', 'Coinbase'], ['kraken', 'Kraken'], ['bitstamp', 'Bitstamp'], ['kalshi', 'Kalshi']];
  function ago(ts) {
    if (ts == null) return 'never';
    const s = Math.max(0, Math.round(now() - ts));
    return s < 120 ? `${s}s ago` : s < 7200 ? `${Math.round(s / 60)}m ago` : `${Math.round(s / 3600)}h ago`;
  }
  function renderFresh() {
    $('freshRows').innerHTML = FEEDS.map(([k, name]) => {
      const f = S.fresh[k] || {};
      const p = Math.round((f.pct || 0) * 100);
      const val = k === 'kalshi' ? `Yes ${cents(f.price)}` : usd(f.price);
      return `<div class="frow"><span class="n">${name}</span>` +
        `<div class="fbar"><span class="${p < 95 ? 'warn' : ''}" style="width:${p}%"></span></div>` +
        `<div class="v"><b>${val}</b><small>${p}% fresh · ${ago(f.last_ts)}</small></div></div>`;
    }).join('');
  }

  // ------------------------------------------------------------ BTC line
  let lineGeom = null;
  function drawLine() {
    const cv = $('line');
    const { ctx, w, h } = fit(cv);
    ctx.clearRect(0, 0, w, h);
    const line = (S && S.line) || [];
    ctx.font = `10px ${MONO}`;
    if (line.length < 2) {
      ctx.fillStyle = COL.dim; ctx.fillText('Waiting for price samples…', 12, 24);
      lineGeom = null; return;
    }
    const padR = 74, padB = 20, padT = 10, padL = 4;
    const t1 = line[line.length - 1][0], t0 = t1 - 1800;
    const wins = (S.chart_windows || []).filter((x) => x.target != null && x.close_ts > t0 && x.open_ts < t1);
    let lo = Infinity, hi = -Infinity;
    for (const [, p] of line) { lo = Math.min(lo, p); hi = Math.max(hi, p); }
    for (const x of wins) { lo = Math.min(lo, x.target); hi = Math.max(hi, x.target); }
    const pad = Math.max((hi - lo) * 0.12, 5); lo -= pad; hi += pad;
    const X = (t) => padL + (t - t0) / (t1 - t0) * (w - padL - padR);
    const Y = (p) => padT + (hi - p) / (hi - lo) * (h - padT - padB);

    // grid + right axis
    ctx.lineWidth = 1;
    for (let i = 0; i <= 4; i++) {
      const p = lo + (hi - lo) * i / 4, y = Math.round(Y(p)) + 0.5;
      ctx.strokeStyle = COL.line; ctx.beginPath(); ctx.moveTo(padL, y); ctx.lineTo(w - padR, y); ctx.stroke();
      ctx.fillStyle = COL.dim; ctx.fillText(Math.round(p).toLocaleString('en-US'), w - padR + 8, y + 3);
    }
    // window boundaries
    ctx.setLineDash([2, 4]);
    for (const x of wins) {
      if (x.open_ts <= t0) continue;
      const xx = Math.round(X(x.open_ts)) + 0.5;
      ctx.strokeStyle = COL.faint; ctx.beginPath(); ctx.moveTo(xx, padT); ctx.lineTo(xx, h - padB); ctx.stroke();
      ctx.fillStyle = COL.dim; ctx.fillText(etHM(x.open_ts), xx + 3, h - 6);
    }
    // targets
    ctx.setLineDash([5, 4]); ctx.strokeStyle = COL.gold; ctx.lineWidth = 1.2;
    for (const x of wins) {
      const y = Y(x.target);
      ctx.beginPath(); ctx.moveTo(X(Math.max(x.open_ts, t0)), y); ctx.lineTo(X(Math.min(x.close_ts, t1)), y); ctx.stroke();
    }
    ctx.setLineDash([]);

    // area + line
    const grad = ctx.createLinearGradient(0, padT, 0, h - padB);
    grad.addColorStop(0, COL.teal + '55'); grad.addColorStop(1, COL.teal + '00');
    ctx.beginPath();
    line.forEach(([t, p], i) => (i ? ctx.lineTo(X(t), Y(p)) : ctx.moveTo(X(t), Y(p))));
    ctx.lineTo(X(t1), h - padB); ctx.lineTo(X(line[0][0]), h - padB); ctx.closePath();
    ctx.fillStyle = grad; ctx.fill();
    ctx.beginPath();
    line.forEach(([t, p], i) => (i ? ctx.lineTo(X(t), Y(p)) : ctx.moveTo(X(t), Y(p))));
    ctx.strokeStyle = COL.teal; ctx.lineWidth = 1.6; ctx.shadowColor = COL.teal; ctx.shadowBlur = 8; ctx.stroke();
    ctx.shadowBlur = 0;

    // tags on the right axis
    const tagAt = (y, text, bg, fg) => {
      ctx.font = `bold 10px ${MONO}`;
      const tw = ctx.measureText(text).width + 10;
      const yy = clamp(y, padT + 8, h - padB - 8);
      ctx.fillStyle = bg; ctx.beginPath(); ctx.roundRect(w - padR + 2, yy - 8, Math.min(tw, padR - 4), 16, 3); ctx.fill();
      ctx.fillStyle = fg; ctx.fillText(text, w - padR + 7, yy + 3.5);
      ctx.font = `10px ${MONO}`;
    };
    const cur = wins.find((x) => x.open_ts <= t1 && x.close_ts > t1);
    if (cur) {
      tagAt(Y(cur.target), Math.round(cur.target).toLocaleString('en-US'), COL.gold, '#2a2000');
      const ox = X(Math.max(cur.open_ts, t0));
      ctx.font = `bold 9px ${MONO}`; ctx.fillStyle = COL.gold;
      ctx.fillText('TARGET', Math.min(ox + 4, w - padR - 50), Y(cur.target) - 5);
      ctx.font = `10px ${MONO}`;
    }
    const last = line[line.length - 1][1];
    tagAt(Y(last), Math.round(last).toLocaleString('en-US'), COL.up, '#04210f');
    ctx.fillStyle = COL.up; ctx.beginPath(); ctx.arc(X(t1), Y(last), 3, 0, TAU); ctx.fill();
    lineGeom = { X, Y, t0, t1, line, padR, w };
  }
  $('line').addEventListener('mousemove', (e) => {
    if (!lineGeom) return;
    const r = e.currentTarget.getBoundingClientRect();
    const x = e.clientX - r.left;
    const { X, line } = lineGeom;
    let best = null, bd = Infinity;
    for (const pt of line) { const d = Math.abs(X(pt[0]) - x); if (d < bd) { bd = d; best = pt; } }
    if (best && bd < 20) showTip(e.clientX, e.clientY, `<b>${usd(best[1])}</b><br>${etHMS(best[0])} ET`);
    else hideTip();
  });
  $('line').addEventListener('mouseleave', hideTip);

  // ------------------------------------------------------ windows-driven UI
  function onWindows() {
    const fin = finalized();
    $('brainCount').textContent = `${fin.length.toLocaleString('en-US')} WINDOWS`;
    buildBrain();
    renderCells(fin);
    renderSettle(fin);
    renderStrip(fin);
    layoutSpiral();
    renderVaultSide();
  }

  function moveText(w, d = 0) { return w.move == null ? '' : susd(w.move, d); }

  function renderStrip(fin) {
    const items = fin.slice(-16).reverse().map((w) => {
      const r = w.result || 'pending';
      const badge = r === 'up' ? '▲ UP' : r === 'down' ? '▼ DOWN' : '· ?';
      return `<span class="it">${etHM(w.open_ts)} <span class="badge ${r}">${badge}</span><b>${usd(w.target, 0)} → ${usd(w.end, 0)}</b></span>`;
    });
    $('strip').innerHTML = items.length ? items.join('') : '<span class="it">No finished windows yet. The first one closes within 15 minutes.</span>';
  }

  function renderCells(fin) {
    const last = fin.slice(-35).reverse();
    const cells = last.map((w) => {
      const r = w.result || 'pending';
      const arrow = r === 'up' ? '▲' : r === 'down' ? '▼' : '·';
      const ya = w.yes_ask_open != null ? Math.round(w.yes_ask_open * 100) + '¢' : '—';
      return `<div class="cell ${r}" data-note="${esc(w.note_path || '')}" data-ticker="${esc(w.ticker)}">` +
        `<div class="t"><span>${etHM(w.open_ts)}</span><span>${arrow}</span></div><b>${ya}</b>` +
        `<div class="m">${moveText(w)}</div></div>`;
    });
    while (cells.length < 35) cells.push('<div class="cell empty"></div>');
    $('cells').innerHTML = cells.join('');
  }
  $('cells').addEventListener('click', (e) => { const c = e.target.closest('.cell'); if (c && c.dataset.note) openNote(c.dataset.note); });
  $('cells').addEventListener('mousemove', (e) => {
    const c = e.target.closest('.cell[data-ticker]');
    const w = c && W.find((x) => x.ticker === c.dataset.ticker);
    if (w) showTip(e.clientX, e.clientY, describe(w)); else hideTip();
  });
  $('cells').addEventListener('mouseleave', hideTip);

  function renderSettle(fin) {
    const rows = fin.slice(-16).reverse().map((w) => {
      const r = w.result || 'pending';
      const badge = r === 'up' ? '▲ UP' : r === 'down' ? '▼ DOWN' : '?';
      let cls = 'wait', sym = '…', title = 'waiting for Kalshi to settle';
      if (w.missed) { cls = 'bad'; sym = '○'; title = 'stand-in missed (no last-minute samples)'; }
      else if (w.agree === true) { cls = 'ok'; sym = '✓'; title = 'stand-in agreed with Kalshi'; }
      else if (w.agree === false) { cls = 'bad'; sym = '✗'; title = 'stand-in disagreed with Kalshi'; }
      else if (w.source === 'backfill') { cls = 'wait'; sym = '–'; title = 'backfilled: no stand-in data'; }
      return `<div class="srow" data-note="${esc(w.note_path || '')}"><span class="tm">${etHM(w.open_ts)}</span>` +
        `<span><span class="badge ${r}">${badge}</span></span>` +
        `<span class="px">${usd(w.target, 0)} → ${usd(w.end, 0)} (${moveText(w, 0) || '—'})</span>` +
        `<span class="${cls}" title="${title}">${sym}</span></div>`;
    });
    $('settleRows').innerHTML = rows.length ? rows.join('') : '<div class="empty-note">Nothing settled yet.</div>';
  }
  $('settleRows').addEventListener('click', (e) => { const r = e.target.closest('.srow'); if (r && r.dataset.note) openNote(r.dataset.note); });

  // ------------------------------------------------------------ brain torus
  const brain = { spin: 0.6, tilt: 1.08, drag: null, pts: [], nd: 7, dayIdx: new Map(), items: [], geom: null, hover: null };
  const TUBE = 0.4;

  function buildBrain() {
    const fin = finalized();
    const days = [...new Set(W.map((w) => w.day))].sort();
    brain.nd = Math.max(7, days.length);
    brain.dayIdx = new Map(days.map((d, i) => [d, i]));
    const mv = fin.map((w) => Math.abs(w.move || 0)).sort((a, b) => a - b);
    const scale = mv.length ? Math.max(1, mv[Math.floor(mv.length * 0.9)]) : 100;
    brain.pts = fin.map((w) => ({
      w,
      u: TAU * w.slot / 96,
      v: TAU * brain.dayIdx.get(w.day) / brain.nd,
      len: 0.06 + 0.4 * Math.min(1.6, Math.abs(w.move || 0) / scale),
      color: w.missed ? COL.miss : w.result === 'up' ? COL.up : w.result === 'down' ? COL.down : COL.dim,
    }));
  }

  function torusPt(u, vv, out = 0) {
    const r = TUBE + out, k = 1 + r * Math.cos(vv);
    return [k * Math.cos(u), k * Math.sin(u), r * Math.sin(vv)];
  }
  function proj(p, g) {
    let [x, y, z] = p;
    const cs = Math.cos(brain.spin), sn = Math.sin(brain.spin);
    [x, y] = [x * cs - y * sn, x * sn + y * cs];
    const ct = Math.cos(brain.tilt), st = Math.sin(brain.tilt);
    [y, z] = [y * ct - z * st, y * st + z * ct];
    const f = g.D / (g.D - z);
    return [g.cx + x * f * g.s, g.cy + y * f * g.s, z];
  }

  function drawFeeds(ctx, w, h, g, t) {
    const L = S && S.latest, q = S && S.quote, fresh = S && S.fresh;
    const rows = [
      ['COINBASE', L && usd(L.coinbase), L && L.coinbase != null],
      ['KRAKEN', L && usd(L.kraken), L && L.kraken != null],
      ['BITSTAMP', L && usd(L.bitstamp), L && L.bitstamp != null],
      ['KALSHI BOOK', q && `Yes ${cents(q.yes_ask)}`, !!(fresh && fresh.kalshi && fresh.kalshi.last_ts && now() - fresh.kalshi.last_ts < 15)],
    ];
    const x0 = 112, tx = g.cx - g.s * 1.25, ty = g.cy;
    rows.forEach(([name, val, ok], i) => {
      const y = h * 0.2 + i * (h * 0.6 / (rows.length - 1));
      ctx.font = `9px ${MONO}`; ctx.fillStyle = COL.dim; ctx.fillText(name, 12, y - 4);
      ctx.font = `bold 11px ${MONO}`; ctx.fillStyle = ok ? COL.white : COL.faint; ctx.fillText(val || '—', 12, y + 10);
      const cx1 = (x0 + tx) / 2, cy1 = y;
      ctx.strokeStyle = 'rgba(150,170,190,.22)'; ctx.lineWidth = 1;
      ctx.beginPath(); ctx.moveTo(x0, y); ctx.quadraticCurveTo(cx1, cy1, tx, ty); ctx.stroke();
      ctx.fillStyle = ok ? COL.up : COL.faint;
      for (let k = 0; k < 5; k++) {
        const s = ((t / 2600) + k / 5 + i * 0.13) % 1;
        const bx = (1 - s) * (1 - s) * x0 + 2 * (1 - s) * s * cx1 + s * s * tx;
        const by = (1 - s) * (1 - s) * y + 2 * (1 - s) * s * cy1 + s * s * ty;
        ctx.globalAlpha = Math.sin(s * Math.PI) * (ok ? 0.95 : 0.4);
        ctx.beginPath(); ctx.arc(bx, by, 1.6, 0, TAU); ctx.fill();
      }
      ctx.globalAlpha = 1;
      ctx.fillStyle = ok ? COL.up : COL.faint; ctx.beginPath(); ctx.arc(x0, y, 2.5, 0, TAU); ctx.fill();
    });
  }

  function drawBrain(t) {
    const cv = $('brain');
    const { ctx, w, h } = fit(cv);
    ctx.clearRect(0, 0, w, h);
    const narrow = w < 620;
    const g = brain.geom = narrow
      ? { cx: w * 0.5, cy: h * 0.5, s: Math.min(w * 0.26, h * 0.36), D: 4 }
      : { cx: w * 0.63, cy: h * 0.5, s: Math.min(w * 0.19, h * 0.37), D: 4 };
    if (!narrow) drawFeeds(ctx, w, h, g, t);

    // wireframe: one dotted ring per day around the tube, plus meridians
    ctx.fillStyle = 'rgba(170,190,210,.20)';
    for (let j = 0; j < brain.nd; j++) {
      const vv = TAU * j / brain.nd;
      for (let i = 0; i < 96; i += 2) {
        const p = proj(torusPt(TAU * i / 96, vv), g);
        const a = 0.35 + 0.65 * clamp((p[2] + 1.4) / 2.8, 0, 1);
        ctx.globalAlpha = a * 0.9; ctx.fillRect(p[0] - 0.7, p[1] - 0.7, 1.4, 1.4);
      }
    }
    for (let i = 0; i < 24; i++) {
      const u = TAU * i / 24;
      for (let j = 0; j < 28; j++) {
        const p = proj(torusPt(u, TAU * j / 28), g);
        ctx.globalAlpha = 0.45 * (0.35 + 0.65 * clamp((p[2] + 1.4) / 2.8, 0, 1));
        ctx.fillRect(p[0] - 0.5, p[1] - 0.5, 1, 1);
      }
    }
    ctx.globalAlpha = 1;

    // spikes, back to front
    const items = brain.pts.map((p) => {
      const b = proj(torusPt(p.u, p.v), g), e = proj(torusPt(p.u, p.v, p.len), g);
      return { p, b, e, z: (b[2] + e[2]) / 2 };
    }).sort((a, b) => a.z - b.z);
    for (const it of items) {
      const a = 0.25 + 0.75 * clamp((it.z + 1.4) / 2.8, 0, 1);
      const hot = brain.hover === it.p;
      ctx.globalAlpha = hot ? 1 : a;
      ctx.strokeStyle = it.p.color; ctx.lineWidth = hot ? 2.2 : 1;
      ctx.beginPath(); ctx.moveTo(it.b[0], it.b[1]); ctx.lineTo(it.e[0], it.e[1]); ctx.stroke();
      ctx.fillStyle = it.p.color;
      ctx.beginPath(); ctx.arc(it.e[0], it.e[1], hot ? 3.4 : 1.5, 0, TAU); ctx.fill();
    }
    ctx.globalAlpha = 1;
    brain.items = items;

    // now
    const cur = S && S.current;
    if (cur) {
      const tn = now();
      const p = etParts(tn);
      const day = `${p.year}-${p.month}-${p.day}`;
      const di = brain.dayIdx.has(day) ? brain.dayIdx.get(day) : brain.dayIdx.size;
      const u = TAU * etTod(tn), vv = TAU * (di % brain.nd) / brain.nd;
      const b = proj(torusPt(u, vv), g), e = proj(torusPt(u, vv, 0.55), g);
      const pulse = 0.5 + 0.5 * Math.sin(t / 260);
      ctx.strokeStyle = COL.gold; ctx.lineWidth = 2; ctx.shadowColor = COL.gold; ctx.shadowBlur = 12;
      ctx.beginPath(); ctx.moveTo(b[0], b[1]); ctx.lineTo(e[0], e[1]); ctx.stroke();
      ctx.fillStyle = COL.gold; ctx.beginPath(); ctx.arc(e[0], e[1], 3 + 2 * pulse, 0, TAU); ctx.fill();
      ctx.shadowBlur = 0;
    }
    if (!brain.pts.length) {
      ctx.font = `11px ${MONO}`; ctx.fillStyle = COL.dim;
      ctx.fillText('Each finished 15-minute window becomes a spike on this ring.', narrow ? 12 : g.cx - 200, h - 14);
    }
  }

  function brainHit(e) {
    const r = $('brain').getBoundingClientRect();
    const x = e.clientX - r.left, y = e.clientY - r.top;
    let best = null, bd = 81;
    for (let i = brain.items.length - 1; i >= 0; i--) {
      const it = brain.items[i];
      const d = (it.e[0] - x) ** 2 + (it.e[1] - y) ** 2;
      if (d < bd) { bd = d; best = it.p; }
    }
    return best;
  }
  const bc = $('brain');
  bc.addEventListener('pointerdown', (e) => { brain.drag = { x: e.clientX, y: e.clientY, moved: false }; bc.setPointerCapture(e.pointerId); });
  bc.addEventListener('pointermove', (e) => {
    if (brain.drag) {
      const dx = e.clientX - brain.drag.x, dy = e.clientY - brain.drag.y;
      if (Math.abs(dx) + Math.abs(dy) > 2) brain.drag.moved = true;
      brain.spin += dx * 0.008; brain.tilt = clamp(brain.tilt + dy * 0.006, 0.25, 1.5);
      brain.drag.x = e.clientX; brain.drag.y = e.clientY;
      hideTip(); return;
    }
    brain.hover = brainHit(e);
    if (brain.hover) showTip(e.clientX, e.clientY, describe(brain.hover.w)); else hideTip();
  });
  bc.addEventListener('pointerup', (e) => {
    const d = brain.drag; brain.drag = null;
    if (d && !d.moved) { const p = brainHit(e); if (p && p.w.note_path) openNote(p.w.note_path); }
  });
  bc.addEventListener('pointerleave', () => { brain.hover = null; hideTip(); });

  // -------------------------------------------------------- vault spiral
  const sp = { nodes: [], adj: new Map(), layer: null, geom: null, hover: null, w: 0, h: 0 };
  const TYPE_COLOR = () => ({
    up: COL.up, down: COL.down, pending: COL.dim, day: COL.gold, series: COL.violet, recorder: COL.blue, yours: COL.white,
  });

  function layoutSpiral() {
    const cv = $('spiral');
    const r = cv.getBoundingClientRect();
    const w = Math.max(1, Math.round(r.width)), h = Math.max(1, Math.round(r.height));
    sp.w = w; sp.h = h;
    const R = Math.min(w, h) / 2 - 24, cx = w / 2, cy = h / 2;
    const rIn = R * 0.17, rOut = R * 0.9;
    const first = W[0];
    const t0 = first ? first.open_ts - first.tod * 86400 : now() - etTod(now()) * 86400;
    const tEnd = Math.max(now(), W.length ? W[W.length - 1].close_ts : 0);
    const span = Math.max(1, Math.ceil((tEnd - t0) / 86400));
    const pos = (ts, tod) => {
      const a = tod * TAU - Math.PI / 2, rad = rIn + (rOut - rIn) * clamp((ts - t0) / 86400 / span, 0, 1);
      return [cx + rad * Math.cos(a), cy + rad * Math.sin(a)];
    };
    sp.geom = { cx, cy, R, rIn, rOut, t0, span, pos, tEnd };
    const colors = TYPE_COLOR();
    const nodes = [];
    const dayStart = new Map();
    for (const wd of W) if (!dayStart.has(wd.day)) dayStart.set(wd.day, wd.open_ts - wd.tod * 86400);

    if (G && G.nodes) {
      let yi = 0;
      const yours = G.nodes.filter((n) => n.type === 'yours').length;
      const hubPos = { 'Up.md': [-1, 0], 'Down.md': [1, 0], 'KXBTC15M.md': [0, -1], 'Recorder.md': [0, 1] };
      G.nodes.forEach((n, i) => {
        let xy = null, size = 1.9, color = colors[n.type] || COL.white, win = null;
        if (n.id.startsWith('Windows/')) {
          win = byNote.get(n.id);
          if (win) { xy = pos(win.open_ts, win.tod); if (win.missed) color = COL.miss; }
        } else if (n.id.startsWith('Days/')) {
          const d = n.id.slice(5, -3), ds = dayStart.get(d);
          if (ds != null) { xy = pos(ds, 0); xy[1] -= 6; size = 3.2; }
        } else if (hubPos[n.id]) {
          const [hx, hy] = hubPos[n.id]; xy = [cx + hx * R * 0.07, cy + hy * R * 0.07]; size = 4.2;
        }
        if (!xy) {
          const a = TAU * (yi++ / Math.max(1, yours)) - Math.PI / 2 + 0.13;
          xy = [cx + R * 1.0 * Math.cos(a), cy + R * 1.0 * Math.sin(a)]; size = 3; color = COL.white;
        }
        nodes.push({ i, id: n.id, type: n.type, x: xy[0], y: xy[1], size, color, win });
      });
      const adj = new Map();
      for (const [a, b] of G.edges) {
        if (!adj.has(a)) adj.set(a, []); if (!adj.has(b)) adj.set(b, []);
        adj.get(a).push(b); adj.get(b).push(a);
      }
      sp.adj = adj;
    } else {
      W.filter((x) => x.note_path).forEach((wd, i) => {
        const [x, y] = pos(wd.open_ts, wd.tod);
        nodes.push({ i, id: wd.note_path, type: wd.result || 'pending', x, y, size: 1.9, color: wd.missed ? COL.miss : colors[wd.result || 'pending'], win: wd });
      });
      sp.adj = new Map();
    }
    sp.nodes = nodes;
    renderSpiralLayer();
  }

  function renderSpiralLayer() {
    const dpr = Math.min(window.devicePixelRatio || 1, 2);
    const { w, h } = sp, g = sp.geom;
    if (!g) return;
    const layer = sp.layer || document.createElement('canvas');
    layer.width = Math.round(w * dpr); layer.height = Math.round(h * dpr);
    const ctx = layer.getContext('2d');
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    ctx.clearRect(0, 0, w, h);

    // spiral guide
    ctx.strokeStyle = 'rgba(200,215,230,.07)'; ctx.lineWidth = 1; ctx.beginPath();
    for (let t = g.t0, k = 0; t <= g.t0 + g.span * 86400; t += 900, k++) {
      const [x, y] = g.pos(t, ((t - g.t0) / 86400) % 1);
      k ? ctx.lineTo(x, y) : ctx.moveTo(x, y);
    }
    ctx.stroke();
    // hour markers
    ctx.font = `9px ${MONO}`; ctx.textAlign = 'center';
    for (let hr = 0; hr < 24; hr++) {
      const a = hr / 24 * TAU - Math.PI / 2, rr = g.rOut + 12;
      const major = hr % 6 === 0;
      ctx.fillStyle = major ? COL.text : COL.faint;
      ctx.beginPath(); ctx.arc(g.cx + rr * Math.cos(a), g.cy + rr * Math.sin(a), major ? 2.4 : 1.4, 0, TAU); ctx.fill();
      if (major) { ctx.fillStyle = COL.dim; ctx.fillText(String(hr).padStart(2, '0'), g.cx + (rr + 13) * Math.cos(a), g.cy + (rr + 13) * Math.sin(a) + 3); }
    }
    ctx.textAlign = 'left';

    // links: windows to their Up/Down hub (faint), and every link touching your own notes
    const byIdx = new Map(sp.nodes.map((n) => [n.i, n]));
    for (const n of sp.nodes) {
      const nb = sp.adj.get(n.i);
      if (!nb) continue;
      for (const j of nb) {
        if (j < n.i) continue;
        const m = byIdx.get(j); if (!m) continue;
        const hubLink = (n.type === 'up' || n.type === 'down') && (m.id === 'Up.md' || m.id === 'Down.md' || n.id === 'Up.md' || n.id === 'Down.md');
        const yoursLink = n.type === 'yours' || m.type === 'yours';
        if (!hubLink && !yoursLink) continue;
        ctx.strokeStyle = yoursLink ? 'rgba(240,245,250,.28)' : (n.type === 'down' || m.type === 'down' ? 'rgba(255,77,97,.045)' : 'rgba(61,220,132,.045)');
        ctx.beginPath(); ctx.moveTo(n.x, n.y); ctx.lineTo(m.x, m.y); ctx.stroke();
      }
    }
    // nodes
    for (const n of sp.nodes) {
      ctx.fillStyle = n.color;
      if (n.size > 3) { ctx.shadowColor = n.color; ctx.shadowBlur = 8; }
      ctx.beginPath(); ctx.arc(n.x, n.y, n.size, 0, TAU); ctx.fill();
      ctx.shadowBlur = 0;
    }
    sp.layer = layer;
  }

  function drawSpiral(t) {
    const cv = $('spiral');
    const { ctx, w, h } = fit(cv);
    if (w !== sp.w || h !== sp.h || !sp.geom) layoutSpiral();
    const g = sp.geom;
    ctx.clearRect(0, 0, w, h);
    const tn = now(), a = etTod(tn) * TAU - Math.PI / 2;

    // sweep trail
    if (ctx.createConicGradient) {
      const cg = ctx.createConicGradient(a - 0.9, g.cx, g.cy);
      cg.addColorStop(0, 'rgba(255,216,77,0)');
      cg.addColorStop(0.143, 'rgba(255,216,77,.16)');
      cg.addColorStop(0.1432, 'rgba(255,216,77,0)');
      cg.addColorStop(1, 'rgba(255,216,77,0)');
      ctx.fillStyle = cg; ctx.beginPath(); ctx.arc(g.cx, g.cy, g.rOut + 4, 0, TAU); ctx.fill();
    }
    if (sp.layer) ctx.drawImage(sp.layer, 0, 0, w, h);

    // hover highlight
    if (sp.hover) {
      const byIdx = new Map(sp.nodes.map((n) => [n.i, n]));
      ctx.strokeStyle = 'rgba(52,227,196,.75)'; ctx.lineWidth = 1;
      for (const j of sp.adj.get(sp.hover.i) || []) {
        const m = byIdx.get(j); if (!m) continue;
        ctx.beginPath(); ctx.moveTo(sp.hover.x, sp.hover.y); ctx.lineTo(m.x, m.y); ctx.stroke();
      }
      ctx.strokeStyle = COL.white; ctx.lineWidth = 1.5;
      ctx.beginPath(); ctx.arc(sp.hover.x, sp.hover.y, sp.hover.size + 3, 0, TAU); ctx.stroke();
    }

    // now hand
    const [nx, ny] = g.pos(tn, etTod(tn));
    const pulse = 0.5 + 0.5 * Math.sin(t / 300);
    ctx.strokeStyle = COL.gold; ctx.lineWidth = 2; ctx.shadowColor = COL.gold; ctx.shadowBlur = 14;
    ctx.beginPath(); ctx.moveTo(g.cx, g.cy); ctx.lineTo(nx, ny); ctx.stroke();
    ctx.fillStyle = COL.gold; ctx.beginPath(); ctx.arc(nx, ny, 3.5 + 2.5 * pulse, 0, TAU); ctx.fill();
    ctx.shadowBlur = 0;
    if (!W.length) {
      ctx.font = `11px ${MONO}`; ctx.fillStyle = COL.dim; ctx.textAlign = 'center';
      ctx.fillText('Notes appear here as windows close.', g.cx, h - 8); ctx.textAlign = 'left';
    }
  }

  function spiralHit(e) {
    const r = $('spiral').getBoundingClientRect();
    const x = e.clientX - r.left, y = e.clientY - r.top;
    let best = null, bd = 64;
    for (const n of sp.nodes) { const d = (n.x - x) ** 2 + (n.y - y) ** 2; if (d < bd) { bd = d; best = n; } }
    return best;
  }
  const sc = $('spiral');
  sc.addEventListener('mousemove', (e) => {
    sp.hover = spiralHit(e);
    if (!sp.hover) return hideTip();
    const n = sp.hover;
    const deg = (sp.adj.get(n.i) || []).length;
    showTip(e.clientX, e.clientY, n.win ? describe(n.win) : `<b>${esc(n.id)}</b><br>${deg} linked notes`);
  });
  sc.addEventListener('mouseleave', () => { sp.hover = null; hideTip(); });
  sc.addEventListener('click', (e) => { const n = spiralHit(e); if (n) openNote(n.id); });

  function renderVaultSide() {
    const fin = finalized();
    const up = fin.filter((w) => w.result === 'up').length, down = fin.filter((w) => w.result === 'down').length;
    const days = new Set(W.map((w) => w.day)).size;
    const yours = G ? G.nodes.filter((n) => n.type === 'yours').length : 0;
    const last = fin.length ? fin[fin.length - 1].note_path : null;
    if (G) $('vaultTag').textContent = `${G.notes.toLocaleString('en-US')} NOTES · ${G.links.toLocaleString('en-US')} LINKS · OBSIDIAN VAULT`;
    $('vside').innerHTML = [
      ['NOTES', G ? G.notes.toLocaleString('en-US') : '—', G ? `${G.links.toLocaleString('en-US')} links` : ''],
      ['WINDOWS', fin.length.toLocaleString('en-US'), `${up} up · ${down} down`],
      ['DAYS', days, 'one loop each'],
      ['YOUR NOTES', yours, 'notes you wrote'],
      ['LAST SAVED', '', last ? esc(last) : '—'],
    ].map(([l, b, s]) => `<div><label>${l}</label>${b !== '' ? `<b>${b}</b>` : ''}<small>${s}</small></div>`).join('');
  }

  // ------------------------------------------------------------ note modal
  function inline(s) {
    return esc(s)
      .replace(/`([^`]+)`/g, '<code>$1</code>')
      .replace(/\*\*([^*]+)\*\*/g, '<b>$1</b>')
      .replace(/\[\[([^\]]+?)\]\]/g, (m, inner) => {
        const raw = inner.replace(/\\\|/g, '|');
        const [target, alias] = raw.split('|');
        const t = target.split('#')[0].trim();
        return `<span class="wl" data-link="${t}">${alias || t}</span>`;
      });
  }
  function renderMd(text) {
    let fm = '';
    if (text.startsWith('---\n')) {
      const end = text.indexOf('\n---', 4);
      if (end > 0) { fm = text.slice(4, end); text = text.slice(end + 4).replace(/^\n/, ''); }
    }
    const out = fm ? [`<div class="fm">${esc(fm)}</div>`] : [];
    const lines = text.split('\n');
    let table = null;
    const flush = () => { if (table) { out.push(`<table>${table.join('')}</table>`); table = null; } };
    for (const ln of lines) {
      if (/^\s*\|/.test(ln)) {
        if (/^\s*\|[\s\-:|]+\|\s*$/.test(ln)) continue;
        const cells = ln.trim().replace(/^\|/, '').replace(/\|$/, '').split(/(?<!\\)\|/);
        (table = table || []).push('<tr>' + cells.map((c) => `<td>${inline(c.trim())}</td>`).join('') + '</tr>');
        continue;
      }
      flush();
      if (ln.startsWith('<!-- kalshi-brain')) { out.push('<div class="marker">— your own notes below this line are kept when the recorder updates the note —</div>'); continue; }
      const hm = ln.match(/^(#{1,6})\s+(.*)$/);
      if (hm) { out.push(`<h3>${inline(hm[2])}</h3>`); continue; }
      if (/^\s*[-*]\s+/.test(ln)) { out.push(`<p>• ${inline(ln.replace(/^\s*[-*]\s+/, ''))}</p>`); continue; }
      if (ln.trim()) out.push(`<p>${inline(ln)}</p>`);
    }
    flush();
    return out.join('');
  }
  async function openNote(path) {
    if (!path) return;
    try {
      const d = await getJSON('/api/note?path=' + encodeURIComponent(path));
      $('noteTitle').textContent = d.path;
      $('noteObsidian').href = 'obsidian://open?path=' + encodeURIComponent(d.abs_path);
      $('noteBody').innerHTML = renderMd(d.content);
      $('modal').hidden = false;
      $('noteClose').focus();
    } catch (e) {
      showTip(window.innerWidth / 2 - 100, 80, `Could not open ${esc(path)}`);
      setTimeout(hideTip, 1800);
    }
  }
  $('noteBody').addEventListener('click', (e) => {
    const l = e.target.closest('.wl');
    if (l) openNote(l.dataset.link.endsWith('.md') ? l.dataset.link : l.dataset.link + '.md');
  });
  const closeModal = () => { $('modal').hidden = true; };
  $('noteClose').addEventListener('click', closeModal);
  $('modal').addEventListener('click', (e) => { if (e.target.id === 'modal') closeModal(); });
  document.addEventListener('keydown', (e) => { if (e.key === 'Escape') closeModal(); });

  // ---------------------------------------------------------------- loop
  function frame(t) {
    if (!brain.drag) brain.spin += 0.0016;
    drawBrain(t);
    drawSpiral(t);
    requestAnimationFrame(frame);
  }
  let resizeTimer = null;
  new ResizeObserver(() => {
    clearTimeout(resizeTimer);
    resizeTimer = setTimeout(() => { layoutSpiral(); if (S) drawLine(); }, 80);
  }).observe(document.querySelector('.grid'));

  $('signOut').hidden = ['localhost', '127.0.0.1', '[::1]'].includes(location.hostname);
  setInterval(tickClock, 250);
  tickClock();
  poll();
  pollVault();
  requestAnimationFrame(frame);
})();
