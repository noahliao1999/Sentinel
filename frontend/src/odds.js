/* 出手胜率渲染：今日候选股 + 每只票历史同类信号的胜率/盈亏比/最近出手。 */

const fmt = (n, d = 1) => (n === null || n === undefined) ? '-' : Number(n).toFixed(d);
const PAGE = 40;  // 一次展示多少只，避免候选过多撑爆页面

let onlySolid = true;   // 默认只看样本充足的
let limit = PAGE;
let current = null;     // 当前报告

function verdict(c) {
  /* 给一个大白话结论：好不好出手，用户自己拍板。 */
  if (c.sample_warning) return { text: '样本太少，仅供参考', cls: 'warn' };
  if (c.win_rate_pct >= 60 && (c.profit_factor === null || c.profit_factor >= 1.2)) {
    return { text: '历史赢面较高', cls: 'good' };
  }
  if (c.win_rate_pct >= 50) return { text: '赢面一般', cls: 'mid' };
  return { text: '历史赢面偏低', cls: 'bad' };
}

function recentLines(c) {
  if (!c.recent || !c.recent.length) return '<div class="odds-recent">暂无已完成的出手</div>';
  return c.recent.map(o => {
    const up = o.pnl_pct > 0;
    return `<div class="odds-recent-item">
      <span>${o.signal_day} → ${o.sell_day}</span>
      <span class="${up ? 'up-text' : 'down-text'}">${up ? '+' : ''}${fmt(o.pnl_pct)}% · ${o.exit_reason}</span>
    </div>`;
  }).join('');
}

function candidateCard(c) {
  const v = verdict(c);
  const wrCls = c.win_rate_pct >= 50 ? 'up-text' : 'down-text';
  const pf = c.profit_factor === null ? '全胜' : fmt(c.profit_factor, 2);
  const avgCls = c.avg_return_pct >= 0 ? 'up-text' : 'down-text';
  return `<div class="odds-card">
    <div class="odds-head">
      <div class="odds-code">${c.ts_code}
        <span class="odds-verdict ${v.cls}">${v.text}</span>
      </div>
      <div class="odds-win ${wrCls}">${fmt(c.win_rate_pct)}%<small>历史胜率</small></div>
    </div>
    <div class="odds-stats">
      <div><span>${c.signal_count}</span>历史出手次数</div>
      <div><span>${pf}</span>盈亏比</div>
      <div><span class="${avgCls}">${c.avg_return_pct >= 0 ? '+' : ''}${fmt(c.avg_return_pct)}%</span>平均每次</div>
      <div><span>+${fmt(c.avg_win_pct)}% / ${fmt(c.avg_loss_pct)}%</span>平均赚 / 平均亏</div>
    </div>
    <div class="odds-recent-wrap"><div class="odds-recent-title">最近几次出手</div>${recentLines(c)}</div>
  </div>`;
}

function draw() {
  const out = document.getElementById('odds-out');
  if (!out || !current) return;
  let list = current.candidates;
  const solidCount = list.filter(c => !c.sample_warning).length;
  if (onlySolid) list = list.filter(c => !c.sample_warning);
  const shown = list.slice(0, limit);

  const boxes = document.getElementById('odds-solid-count');
  if (boxes) boxes.textContent = `样本充足 ${solidCount} 只 / 全部 ${current.candidate_count} 只`;

  document.getElementById('odds-list').innerHTML =
    shown.length
      ? shown.map(candidateCard).join('')
      : '<p class="loading">这个筛选条件下没有候选股，试试关掉「只看样本充足」。</p>';

  const more = document.getElementById('odds-more');
  if (more) {
    more.style.display = limit < list.length ? '' : 'none';
    more.textContent = `再显示 ${Math.min(PAGE, list.length - limit)} 只（还有 ${list.length - limit} 只）`;
  }
}

export function renderOdds(report) {
  current = report;
  onlySolid = true;
  limit = PAGE;
  const solidCount = report.candidates.filter(c => !c.sample_warning).length;
  return `
    <div class="metrics">
      <div class="metric"><div class="value">${report.candidate_count}</div><div class="name">今日候选股</div></div>
      <div class="metric"><div class="value">${solidCount}</div><div class="name">其中样本充足</div></div>
      <div class="metric"><div class="value">${report.as_of}</div><div class="name">出手参考日</div></div>
    </div>
    <p class="hint">当天符合策略的票，按历史胜率从高到低排。「历史胜率」= 这只票过去出现同类买入信号后，按当前止盈止损规则模拟的结果，不含这一次本身。买不买你自己定。</p>
    <div class="odds-toolbar">
      <label class="odds-check"><input type="checkbox" id="odds-only-solid" ${onlySolid ? 'checked' : ''}> 只看样本充足（≥${report.min_samples} 次）</label>
      <span class="odds-count" id="odds-solid-count"></span>
    </div>
    <div class="odds-list" id="odds-list"></div>
    <div style="text-align:center"><button class="ghost" id="odds-more">更多</button></div>
    <p class="note">收益已扣佣金、印花税和滑点。红=赚钱，绿=亏钱（A股习惯）。样本少的票胜率参考价值有限；历史不代表未来，不构成投资建议。</p>
  `;
}

/* 绑定筛选/展开事件；需在 renderOdds 生成的 HTML 插入页面后调用 */
export function bindOddsControls() {
  const cb = document.getElementById('odds-only-solid');
  if (cb) cb.onchange = () => {
    onlySolid = cb.checked;
    limit = PAGE;
    draw();
  };
  const more = document.getElementById('odds-more');
  if (more) more.onclick = () => {
    limit += PAGE;
    draw();
  };
  draw();
}
