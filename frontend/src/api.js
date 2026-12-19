/* API 请求封装：所有后端调用集中在此，Flutter 端日后照此实现即可。 */

const BASE = '';  // 同源部署；若前后端分离可改成 'http://localhost:8000'

async function request(path, options = {}) {
  const res = await fetch(BASE + path, {
    headers: { 'Content-Type': 'application/json' },
    ...options,
  });
  if (!res.ok) {
    let detail = res.statusText;
    try { detail = (await res.json()).detail || detail; } catch (_) {}
    throw new Error(detail);
  }
  return res.json();
}

export const api = {
  health: () => request('/health'),
  getToken: () => request('/api/v1/config/token'),
  saveToken: (token) => request('/api/v1/config/token', {
    method: 'PUT', body: JSON.stringify({ token }),
  }),
  dataStatus: () => request('/api/v1/data/status'),
  dataCheck: (start, end) => request(`/api/v1/data/check?start=${start}&end=${end}`),
  startPull: (payload) => request('/api/v1/data/pull', {
    method: 'POST', body: JSON.stringify(payload),
  }),
  pullStatus: (taskId) => request(`/api/v1/data/pull/${taskId}`),
  strategyParams: () => request('/api/v1/strategy/params'),
  runBacktest: (payload) => request('/api/v1/backtest/run', {
    method: 'POST', body: JSON.stringify(payload),
  }),
  startBacktest: (payload) => request('/api/v1/backtest/start', {
    method: 'POST', body: JSON.stringify(payload),
  }),
  backtestStatus: (taskId) => request(`/api/v1/backtest/status/${taskId}`),
  backtestReport: (taskId) => request(`/api/v1/backtest/report/${taskId}`),
  signalOddsDays: () => request('/api/v1/analysis/signal-odds/days'),
  signalOdds: (payload) => request('/api/v1/analysis/signal-odds', {
    method: 'POST', body: JSON.stringify(payload),
  }),
};
