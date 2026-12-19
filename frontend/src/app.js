/* Sentinel H5 主逻辑：六步一条直线走完。 */

import { api } from './api.js';
import { renderReport } from './result.js';
import { renderOdds, bindOddsControls } from './odds.js';

const TOKEN_KEY = 'sentinel_token';
let tokenCache = '';     // 本机服务端保存的 Token，跨浏览器/端口共享
let paramsTree = null;   // 从后端取回的参数结构
let reportCache = null;
let oddsDaysCache = null;  // 可选的目标交易日列表

const steps = [
  { key: 'token', name: '1. 填 Token' },
  { key: 'pull', name: '2. 拉数据' },
  { key: 'strategy', name: '3. 定策略' },
  { key: 'backtest', name: '4. 跑回测' },
  { key: 'result', name: '5. 看结果' },
  { key: 'odds', name: '6. 看出手胜率' },
];

function el(id) { return document.getElementById(id); }

function layout() {
  const tabs = steps.map((s, i) =>
    `<div class="step-tab ${i === 0 ? 'active' : ''}" data-step="${s.key}" id="tab-${s.key}">${s.name}</div>`
  ).join('');
  const panels = steps.map((s, i) =>
    `<div class="card panel ${i === 0 ? 'active' : ''}" id="panel-${s.key}"></div>`
  ).join('');
  el('app').innerHTML = `
    <div class="container">
      <header><h1>Sentinel 哨兵</h1><p>长期趋势股研究工具 · 用历史数据验证你的策略能不能赚钱</p></header>
      <div class="steps">${tabs}</div>
      ${panels}
    </div>`;
  steps.forEach(s => el(`tab-${s.key}`).onclick = () => goto(s.key));
}

function goto(key) {
  steps.forEach(s => {
    el(`tab-${s.key}`).classList.toggle('active', s.key === key);
    el(`panel-${s.key}`).classList.toggle('active', s.key === key);
  });
}

function showError(panel, msg) {
  panel.innerHTML = `<p class="error">出错了：${msg}</p>`;
}

/* 步骤1：Token */
async function renderToken() {
  const panel = el('panel-token');
  // 从本机服务读取；服务不可用时退回浏览器本地，保证页面仍能操作
  try { tokenCache = (await api.getToken()).token || ''; } catch (_) { tokenCache = ''; }
  let saved = tokenCache;
  if (!saved) {
    saved = localStorage.getItem(TOKEN_KEY) || '';
    if (saved) { try { await api.saveToken(saved); tokenCache = saved; } catch (_) {} }
  }
  const safeValue = saved.replace(/"/g, '&quot;');
  panel.innerHTML = `
    <h2>第一步：填 Tushare Token</h2>
    <p class="hint">只需填一次，保存在这台电脑的 ~/vigil-data/token.txt（仅本人可读）。换浏览器或端口也能读到，不会上传到外部服务器。</p>
    <label>Tushare Token</label>
    <input type="password" id="token-input" value="${safeValue}" placeholder="粘贴你的 Tushare Token">
    <div><button id="save-token">保存并下一步</button></div>
    <p class="note">没有 Token？到 tushare.pro 注册后，在个人主页获取。</p>`;
  if (saved) el('tab-token').classList.add('done');
  el('save-token').onclick = async () => {
    const value = el('token-input').value.trim();
    if (!value) { alert('请先填写 Token'); return; }
    try {
      await api.saveToken(value);
      tokenCache = value;
      localStorage.setItem(TOKEN_KEY, value);  // 兼容旧数据与无服务场景
    } catch (e) {
      showError(panel, '保存失败：' + e.message);
      return;
    }
    el('tab-token').classList.add('done');
    renderPull();
    goto('pull');
  };
}

/* 步骤2：选年限拉数据 */
async function renderPull() {
  const panel = el('panel-pull');
  let status = { available_years: [] };
  try { status = await api.dataStatus(); } catch (e) { /* 首次可能为空 */ }
  panel.innerHTML = `
    <h2>第二步：拉取历史数据</h2>
    <p class="hint">选一个时间范围，把这段时间的全市场日线拉下来。数据存在你自己的电脑上，不进项目。</p>
    <label>选择时间范围</label>
    <select id="years">
      <option value="1">最近 1 年</option>
      <option value="3">最近 3 年</option>
      <option value="5" selected>最近 5 年</option>
      <option value="10">最近 10 年</option>
    </select>
    <div><button id="start-pull">开始拉取</button></div>
    <div class="progress-bar"><div class="progress-fill" id="pull-fill"></div></div>
    <div class="status-line" id="pull-status">
      ${status.available_years.length ? '已有数据年份：' + status.available_years.join('、') : '还没有数据，先拉一次吧'}
    </div>`;
  el('start-pull').onclick = async () => {
    const token = tokenCache || localStorage.getItem(TOKEN_KEY);
    if (!token) { alert('请先填 Token'); return; }
    const btn = el('start-pull');
    btn.disabled = true;
    try {
      const task = await api.startPull({ token, years: Number(el('years').value) });
      pollPull(task.task_id, btn);
    } catch (e) {
      showError(panel, e.message);
      btn.disabled = false;
    }
  };
}

function pollPull(taskId, btn) {
  const tick = async () => {
    try {
      const s = await api.pullStatus(taskId);
      const pct = s.total ? Math.round(s.done / s.total * 100) : 0;
      el('pull-fill').style.width = pct + '%';
      el('pull-status').textContent = `${s.message}（${pct}%）`;
      if (s.status === 'done') {
        el('tab-pull').classList.add('done');
        btn.disabled = false;
        renderStrategy();
        goto('strategy');
        return;
      }
      if (s.status === 'error') {
        showError(el('panel-pull'), s.error || s.message);
        btn.disabled = false;
        return;
      }
    } catch (e) {
      showError(el('panel-pull'), e.message);
      btn.disabled = false;
      return;
    }
    setTimeout(tick, 1000);
  };
  tick();
}

/* 步骤3：五阶段参数表 */
async function renderStrategy() {
  const panel = el('panel-strategy');
  panel.innerHTML = '<p class="loading">正在加载参数表…</p>';
  try {
    const data = await api.strategyParams();
    paramsTree = {};
    const html = data.groups.map(group => {
      paramsTree[group.key] = {};
      const fields = group.fields.map(f => {
        paramsTree[group.key][f.key] = f.value;
        let input;
        if (f.type === 'bool') {
          input = `<input type="checkbox" data-group="${group.key}" data-key="${f.key}" ${f.value ? 'checked' : ''}>`;
        } else {
          const step = f.type === 'int' ? '1' : '0.1';
          input = `<input type="number" step="${step}" value="${f.value}" data-group="${group.key}" data-key="${f.key}">`;
        }
        return `<div class="param"><div class="param-label">${f.label}<small>${f.type === 'bool' ? '开/关' : '改数字'}</small></div>${input}</div>`;
      }).join('');
      return `<div class="stage"><h3>${group.name}</h3>${fields}</div>`;
    }).join('');
    panel.innerHTML = `
      <h2>第三步：定策略</h2>
      <p class="hint">已经帮你填好了推荐值。每项都用大白话说明，你只看得懂就行，改数字也可以。</p>
      ${html}
      <div><button id="save-strategy">保存设置，下一步</button></div>`;
    panel.querySelectorAll('input').forEach(input => {
      input.onchange = () => {
        const { group, key } = input.dataset;
        paramsTree[group][key] = input.type === 'checkbox' ? input.checked : Number(input.value);
      };
    });
    el('save-strategy').onclick = () => {
      el('tab-strategy').classList.add('done');
      renderBacktest();
      goto('backtest');
    };
  } catch (e) {
    showError(panel, e.message);
  }
}

/* 步骤4：跑回测（后台任务 + 实时进度/日志） */
function renderBacktest() {
  const panel = el('panel-backtest');
  panel.innerHTML = `
    <h2>第四步：跑回测</h2>
    <p class="hint">选一段时间，用刚才的策略在这段历史上模拟买卖，看看能赚多少。跑的过程中能看到实时进度。</p>
    <div class="row">
      <div><label>开始日期</label><input type="text" id="bt-start" value="2025-01-01" placeholder="YYYY-MM-DD"></div>
      <div><label>结束日期</label><input type="text" id="bt-end" value="2025-12-31" placeholder="YYYY-MM-DD"></div>
    </div>
    <div><button id="run-bt">开始回测</button></div>
    <div class="progress-bar"><div class="progress-fill" id="bt-fill"></div></div>
    <div id="bt-status" class="status-line">还没开始。点上面的按钮开始回测。</div>
    <div class="log-box" id="bt-logs"></div>`;
  el('run-bt').onclick = async () => {
    const btn = el('run-bt');
    btn.disabled = true;
    const status = el('bt-status');
    const logs = el('bt-logs');
    const fill = el('bt-fill');
    logs.innerHTML = '';
    fill.style.width = '0%';
    status.textContent = '正在提交回测任务…';
    try {
      const task = await api.startBacktest({
        start: el('bt-start').value.trim(),
        end: el('bt-end').value.trim(),
        params: paramsTree,
      });
      status.textContent = '任务已提交，正在准备…';
      await pollBacktest(task.task_id, btn, status, logs, fill);
    } catch (e) {
      status.innerHTML = `<span class="error">回测失败：${e.message}</span>`;
      btn.disabled = false;
    }
  };
}

async function pollBacktest(taskId, btn, status, logs, fill) {
  let lastLogCount = 0;
  for (;;) {
    const s = await api.backtestStatus(taskId);
    const pct = s.total ? Math.round(s.done / s.total * 100) : 0;
    fill.style.width = pct + '%';
    status.textContent = `${s.message}${s.total ? '（' + pct + '%）' : ''}`;

    // 追加新日志（只渲染增量，保留滚动到底部）
    if (s.logs.length !== lastLogCount) {
      s.logs.slice(lastLogCount).forEach(line => {
        const row = document.createElement('div');
        row.textContent = line;
        if (line.includes('完成')) row.className = 'log-done';
        logs.appendChild(row);
      });
      lastLogCount = s.logs.length;
      logs.scrollTop = logs.scrollHeight;
    }

    if (s.status === 'error') {
      status.innerHTML = `<span class="error">回测失败：${s.error || s.message}</span>`;
      btn.disabled = false;
      return;
    }
    if (s.status === 'done') {
      reportCache = await api.backtestReport(taskId);
      fill.style.width = '100%';
      el('tab-backtest').classList.add('done');
      btn.disabled = false;
      renderResult();
      goto('result');
      return;
    }
    await new Promise(resolve => setTimeout(resolve, 500));
  }
}

/* 步骤5：看结果 */
function renderResult() {
  const panel = el('panel-result');
  if (!reportCache) {
    panel.innerHTML = '<p class="loading">还没有回测结果，先去上一步跑一次。</p>';
    return;
  }
  panel.innerHTML = `<h2>第五步：回测结果</h2>
    <p class="hint">这是历史模拟结果，不代表未来收益，也不构成投资建议。</p>
    ${renderReport(reportCache)}`;
  el('tab-result').classList.add('done');
}

/* 步骤6：出手胜率 —— 今天符合策略的票，历史上这类信号赢面多大 */
async function renderOddsStep() {
  const panel = el('panel-odds');
  panel.innerHTML = `
    <h2>第六步：看出手胜率</h2>
    <p class="hint">想出手前先看一眼：当天符合策略的票，历史上出现同类买入信号后，按当前止盈止损规则模拟的赢面。结论摆出来，买不买你自己定。</p>
    <div class="row">
      <div><label>出手参考日</label>
        <select id="odds-day"><option value="">加载中…</option></select>
      </div>
      <div><label>回看多久</label>
        <select id="odds-lookback">
          <option value="730">最近 2 年</option>
          <option value="1095" selected>最近 3 年</option>
          <option value="1825">最近 5 年</option>
        </select>
      </div>
    </div>
    <div><button id="run-odds">计算出手胜率</button></div>
    <div id="odds-status" class="status-line">默认用数据最近交易日，也可以自己选一天。</div>
    <div id="odds-out"></div>`;

  // 加载可选交易日（失败不致命，留空由后端用最近交易日）
  try {
    oddsDaysCache = await api.signalOddsDays();
    const sel = el('odds-day');
    const days = oddsDaysCache.days || [];
    sel.innerHTML = days.length
      ? days.slice().reverse().map(d => `<option value="${d}" ${d === oddsDaysCache.latest ? 'selected' : ''}>${d}${d === oddsDaysCache.latest ? '（最近）' : ''}</option>`).join('')
      : '<option value="">（用最近交易日）</option>';
  } catch (_) {
    el('odds-day').innerHTML = '<option value="">（用最近交易日）</option>';
  }

  el('run-odds').onclick = async () => {
    const btn = el('run-odds');
    const status = el('odds-status');
    const out = el('odds-out');
    btn.disabled = true;
    out.innerHTML = '';
    status.textContent = '正在计算历史同类信号的胜率…';
    try {
      const day = el('odds-day').value || null;
      const report = await api.signalOdds({
        day,
        params: paramsTree,
        lookback_days: Number(el('odds-lookback').value),
      });
      status.textContent = `已完成：参考日 ${report.as_of}，共 ${report.candidate_count} 只候选股`;
      out.innerHTML = renderOdds(report);
      bindOddsControls();
      el('tab-odds').classList.add('done');
    } catch (e) {
      status.innerHTML = `<span class="error">计算失败：${e.message}</span>`;
    } finally {
      btn.disabled = false;
    }
  };
}

/* 启动 */
layout();
renderToken();
renderPull();
renderStrategy();
renderBacktest();
renderResult();
renderOddsStep();
