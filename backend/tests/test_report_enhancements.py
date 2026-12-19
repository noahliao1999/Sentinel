"""回测增强测试：同日多候选明确排序、月度收益聚合。"""

from datetime import date

import pandas as pd

from backend.app.core.backtest.engine import BacktestEngine, BacktestResult, DailyEquity
from backend.app.core.backtest.metrics import monthly_returns
from backend.app.core.strategy.params import (
    PositionParams, RiskParams, StrategyParams, TrendParams, UniverseParams,
)
from backend.app.core.strategy.screen_batch import candidate_scores


def _bars():
    days = [date(2025, 3, 3), date(2025, 3, 4), date(2025, 3, 5)]
    rows = []
    for i, d in enumerate(days):
        # A：一路横盘，距高点回撤 0%
        rows.append({"ts_code": "000001.SZ", "trade_date": d, "open": 10.0,
                     "high": 10.0, "low": 9.8, "close": 10.0})
        # B：首日冲高到 20 后回落横盘，距高点回撤约 50%
        rows.append({"ts_code": "000002.SZ", "trade_date": d, "open": 10.0,
                     "high": 20.0 if i == 0 else 10.0, "low": 9.8, "close": 10.0})
    return pd.DataFrame(rows), days


def test_candidate_scores_ranks_deeper_drawdown_higher():
    df, days = _bars()
    target = days[-1]
    scores = candidate_scores(
        df, StrategyParams(),
        passed={("000001.SZ", target), ("000002.SZ", target)},
    )
    dd_a, _ = scores[("000001.SZ", target)]
    dd_b, _ = scores[("000002.SZ", target)]
    assert dd_a == 0.0
    assert dd_b > 40.0  # 20 → 10 回撤 50%


def _run_with_order(df: pd.DataFrame, target: date):
    params = StrategyParams(
        trend=TrendParams(long_term_up=False),
        position=PositionParams(min_drawdown_pct=0, max_recent_gain_pct=1000),
        risk=RiskParams(max_open_positions=1, position_size_pct=100,
                        max_hold_days=2, stop_loss_pct=50, take_profit_pct=50),
        universe=UniverseParams(exclude_st=False, min_list_days=0, min_amount_wan=0),
    )
    logs: list[str] = []
    eng = BacktestEngine(params=params)
    eng.run(df, passed={("000001.SZ", target), ("000002.SZ", target)},
            on_log=logs.append)
    return logs


def test_engine_picks_deeper_drawdown_regardless_of_row_order():
    df, days = _bars()
    # 增加一天让到期卖出能发生
    extra = date(2025, 3, 6)
    tail = pd.DataFrame([
        {"ts_code": "000001.SZ", "trade_date": extra, "open": 10.0, "high": 10.0,
         "low": 9.8, "close": 10.0},
        {"ts_code": "000002.SZ", "trade_date": extra, "open": 10.0, "high": 10.0,
         "low": 9.8, "close": 10.0},
    ])
    full = pd.concat([df, tail], ignore_index=True)
    target = days[-1]

    logs_ab = _run_with_order(full, target)
    logs_ba = _run_with_order(
        pd.concat([full.iloc[1::2], full.iloc[0::2]], ignore_index=True), target)

    for logs in (logs_ab, logs_ba):
        buys = [line for line in logs if "买入" in line]
        assert len(buys) == 1
        # 同日两只候选，按回撤更深优先 -> 选 000002.SZ
        assert "买入 000002.SZ" in buys[0]
        assert all("买入 000001.SZ" not in line for line in logs)


def test_monthly_returns_groups_by_month():
    curve = [
        DailyEquity(date(2025, 1, 30), 100000.0),
        DailyEquity(date(2025, 1, 31), 105000.0),
        DailyEquity(date(2025, 2, 3), 110000.0),
        DailyEquity(date(2025, 2, 28), 99000.0),
    ]
    result = BacktestResult(curve, [], 100000.0, 99000.0)
    months = monthly_returns(result)
    assert [m for m, _, _ in months] == ["2025-01", "2025-02"]
    assert abs(months[0][1] - 5.0) < 1e-9
    assert abs(months[0][2] - 105000.0) < 1e-9
    assert abs(months[1][1] - (99000.0 / 105000.0 - 1) * 100) < 1e-6
    assert abs(months[1][2] - 99000.0) < 1e-9
    assert monthly_returns(BacktestResult([], [], 100000.0, 100000.0)) == []
