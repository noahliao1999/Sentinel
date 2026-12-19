/* 结果渲染：把回测报告画成指标卡、收益曲线、交易明细、大盘对比。 */

const fmt = (n, d = 2) => (n === null || n === undefined) ? '-' : Number(n).toFixed(d);

function metricCard(name, value, cls = '') {
  return `<div class="metric"><div class="value ${cls}">${value}</div><div class="name">${name}</div></div>`;
}

/* 用原生 SVG 画收益曲线，不依赖图表库，离线可用 */
function renderCurve(points) {
  if (!points || points.length < 2) return '<p class="loading">暂无收益曲线数据</p>';
  const w = 800, h = 220, pad = 16;
  const values = points.map(p => p.equity);
  const min = Math.min(...values), max = Math.max(...values);
  const span = (max - min) || 1;
  const x = i => pad + i * (w - pad * 2) / (points.length - 1);
  const y = v => h - pad - (v - min) / span * (h - pad * 2);
  const line = points.map((p, i) => `${i ? 'L' : 'M'}${x(i).toFixed(1)},${y(p.equity).toFixed(1)}`).join(' ');
  const area = `${line} L${x(points.length - 1).toFixed(1)},${h - pad} L${x(0).toFixed(1)},${h - pad} Z`;
  return `<div class="chart-wrap"><svg class="chart" viewBox="0 0 ${w} ${h}" preserveAspectRatio="none">
    <path d="${area}" fill="#eaf1ff" stroke="none"/>
    <path d="${line}" fill="none" stroke="#2f6fed" stroke-width="2"/>
    <text x="${pad}" y="${pad + 10}" font-size="11" fill="#8a9099">最高 ${fmt(max, 0)}</text>
    <text x="${pad}" y="${h - pad}" font-size="11" fill="#8a9099">最低 ${fmt(min, 0)}</text>
  </svg></div>`;
}

function renderTrades(trades) {
  if (!trades || !trades.length) return '<p class="loading">本次回测没有产生交易</p>';
  const rows = trades.map(t => {
    const profit = t.pnl > 0;
    return `<tr>
      <td>${t.ts_code}</td><td>${t.buy_date}</td><td>${t.sell_date}</td>
      <td class="num">${fmt(t.buy_price)}</td><td class="num">${fmt(t.sell_price)}</td>
      <td class="num">${t.shares}</td>
      <td class="num ${profit ? 'up-text' : 'down-text'}">${profit ? '+' : ''}${fmt(t.pnl)}</td>
      <td class="num ${profit ? 'up-text' : 'down-text'}">${profit ? '+' : ''}${fmt(t.pnl_pct)}%</td>
      <td>${t.exit_reason}</td>
    </tr>`;
  }).join('');
  return `<table><thead><tr>
    <th>股票</th><th>买入日</th><th>卖出日</th><th>买入价</th><th>卖出价</th>
    <th>股数</th><th>盈亏(元)</th><th>收益率</th><th>卖出原因</th>
  </tr></thead><tbody>${rows}</tbody></table>`;
}

function renderBenchmark(bench) {
  if (!bench) return '<p class="note">暂无沪深300数据，未做大盘对比</p>';
  const win = bench.outperformed;
  return `<p>同期沪深300涨跌 <strong>${fmt(bench.benchmark_return_pct)}%</strong>，
    策略收益 <strong>${fmt(bench.strategy_return_pct)}%</strong>，
    超额 <strong class="${win ? 'up-text' : 'down-text'}">${win ? '+' : ''}${fmt(bench.excess_pct)}%</strong>
    — ${win ? '跑赢了大盘' : '没有跑赢大盘'}</p>`;
}

export function renderReport(report) {
  const m = report.metrics;
  const retCls = m.total_return_pct >= 0 ? 'up' : 'down';
  const sign = m.total_return_pct >= 0 ? '+' : '';
  const cards = [
    metricCard('总收益率', `${sign}${fmt(m.total_return_pct)}%`, retCls),
    metricCard('胜率', `${fmt(m.win_rate_pct)}%`),
    metricCard('最大回撤', `${fmt(m.max_drawdown_pct)}%`),
    metricCard('交易笔数', m.trade_count),
  ].join('');
  return `
    <div class="metrics">${cards}</div>
    <h3 style="font-size:15px;margin:8px 0">收益曲线</h3>
    ${renderCurve(report.equity_curve)}
    <h3 style="font-size:15px;margin:20px 0 8px">跟大盘比一比</h3>
    ${renderBenchmark(report.benchmark)}
    <h3 style="font-size:15px;margin:20px 0 8px">每一笔交易</h3>
    ${renderTrades(report.trades)}
    <p class="note">收益率已扣除佣金、印花税和滑点。红=赚钱，绿=亏钱（A股习惯）。</p>
  `;
}
