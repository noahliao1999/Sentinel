"""滑点敏感性接口/服务测试：注入合成日线，不读真实文件。"""

from datetime import date

import pandas as pd
from fastapi.testclient import TestClient

from backend.app.core.strategy.params import (
    PositionParams, RiskParams, StrategyParams, TrendParams, UniverseParams,
)
from backend.app.main import app
from backend.app.services.backtest_service import BacktestService

client = TestClient(app)


class FakeData:
    def __init__(self, df: pd.DataFrame):
        self._df = df

    def daily(self, start, end, codes=None):
        return self._df

    def names(self):
        return {}


def _uptrend():
    rows = []
    start = date(2025, 1, 2)
    for i in range(30):
        d = date.fromordinal(start.toordinal() + i)
        base = 10.0 + i * 0.1
        rows.append({
            "ts_code": "000001.SZ", "trade_date": d,
            "open": base, "high": base + 0.1, "low": base - 0.1,
            "close": base, "pct_chg": 1.0,
        })
    return pd.DataFrame(rows)


def _loose_params():
    return StrategyParams(
        trend=TrendParams(long_term_up=False),
        position=PositionParams(min_drawdown_pct=0, max_recent_gain_pct=1000),
        risk=RiskParams(max_open_positions=1, position_size_pct=100,
                        max_hold_days=3, stop_loss_pct=50, take_profit_pct=50),
        universe=UniverseParams(exclude_st=False, min_list_days=0, min_amount_wan=0),
    )


def test_sensitivity_monotonic_in_slippage():
    svc = BacktestService(data_service=FakeData(_uptrend()))
    out = svc.sensitivity(date(2025, 1, 1), date(2025, 2, 28),
                          _loose_params(), slippages=[0.0, 0.1, 0.5])
    assert [s.slippage_pct for s in out.scenarios] == [0.0, 0.1, 0.5]
    assert out.base_slippage_pct == 0.05
    assert "滑点" in out.note
    rets = [s.total_return_pct for s in out.scenarios]
    assert rets[0] >= rets[1] >= rets[2]
    assert all(s.trade_count >= 1 for s in out.scenarios)
    assert len({s.trade_count for s in out.scenarios}) == 1  # 信号不随滑点变化
    assert rets[0] > rets[-1]  # 滑点放大确实侵蚀收益


def test_sensitivity_endpoint_validates_slippages():
    base = {"start": "2025-01-01", "end": "2025-12-31"}
    r1 = client.post("/api/v1/backtest/sensitivity",
                     json={**base, "slippages": [-0.1]})
    assert r1.status_code == 400
    r2 = client.post("/api/v1/backtest/sensitivity",
                     json={**base, "slippages": []})
    assert r2.status_code == 400
    r3 = client.post("/api/v1/backtest/sensitivity",
                     json={**base, "slippages": [0.1] * 11})
    assert r3.status_code == 400
