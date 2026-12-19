"""回测风险/质量指标与等权基准测试。"""

from datetime import date, timedelta

import pandas as pd

from backend.app.core.backtest import metrics as M
from backend.app.core.backtest.benchmark import compare_with_benchmark, equal_weight_index
from backend.app.core.backtest.engine import BacktestResult, DailyEquity
from backend.app.core.backtest.models import Trade


def _trade(pnl, pnl_pct, hold_days=3):
    return Trade(ts_code="X", buy_date=date(2025, 1, 1), sell_date=date(2025, 1, 2),
                 buy_price=10.0, sell_price=10.0, shares=100, pnl=pnl, pnl_pct=pnl_pct,
                 exit_reason="到期", hold_days=hold_days)


def _result(values, trades=None, initial=100.0):
    start = date(2025, 1, 1)
    curve = [DailyEquity(start + timedelta(days=i), float(v)) for i, v in enumerate(values)]
    final = float(values[-1]) if values else initial
    return BacktestResult(curve, trades or [], initial, final)


def test_max_drawdown_days_counts_peak_to_recovery():
    r = _result([100, 110, 99, 105, 112])
    assert abs(M.max_drawdown(r) - 10.0) < 1e-6
    assert M.max_drawdown_days(r) == 3  # 高点 index1 → 收复 index4
    # 未收复则算到区间结束
    assert M.max_drawdown_days(_result([100, 90, 95])) == 2


def test_annualized_return_uses_242_trading_days():
    values = [100 + i * (20.0 / 241) for i in range(242)]
    values[-1] = 120.0
    r = _result(values)
    assert abs(M.annualized_return(r) - 20.0) < 0.05


def test_volatility_sharpe_calmar():
    values = [100.0]
    for i in range(60):
        step = 1.004 if i % 2 == 0 else 1.006
        if i == 30:
            step = 0.97  # 制造一次回撤，卡玛才有分母
        values.append(values[-1] * step)
    r = _result(values)
    assert M.annualized_volatility(r) > 0
    assert M.sharpe_ratio(r) > 0
    assert M.calmar_ratio(r) > 0
    flat = _result([100, 100, 100])
    assert M.sharpe_ratio(flat) == 0.0 and M.calmar_ratio(flat) == 0.0


def test_trade_quality_metrics():
    trades = [
        _trade(100, 10.0, hold_days=5),
        _trade(-50, -5.0, hold_days=3),
        _trade(-20, -2.0, hold_days=2),
        _trade(30, 3.0, hold_days=4),
    ]
    r = _result([100, 106], trades)
    assert abs(M.win_rate(r) - 50.0) < 1e-6
    assert abs(M.profit_factor(r) - 130 / 70) < 1e-6
    assert abs(M.avg_win_pct(r) - 6.5) < 1e-6
    assert abs(M.avg_loss_pct(r) - (-3.5)) < 1e-6
    assert abs(M.payoff_ratio(r) - 6.5 / 3.5) < 1e-6
    assert abs(M.expectancy_pct(r) - 1.5) < 1e-6
    assert abs(M.avg_hold_days(r) - 3.5) < 1e-6
    assert M.max_consecutive_losses(r) == 2
    # 没有亏损单：利润因子/盈亏比不可计算（None）
    only_win = _result([100, 110], [_trade(50, 5.0)])
    assert M.profit_factor(only_win) is None and M.payoff_ratio(only_win) is None


def test_equal_weight_index_and_compare():
    rows = []
    d1, d2, d3 = date(2025, 1, 2), date(2025, 1, 3), date(2025, 1, 6)
    # 首日涨跌不计入（同 compare_with_benchmark 首日收盘为起点）
    for code, p1, p2, p3 in [("A", 10.0, -10.0, 0.0), ("B", 0.0, 10.0, 0.0)]:
        rows.append({"ts_code": code, "trade_date": d1, "pct_chg": p1})
        rows.append({"ts_code": code, "trade_date": d2, "pct_chg": p2})
        rows.append({"ts_code": code, "trade_date": d3, "pct_chg": p3})
    idx = equal_weight_index(pd.DataFrame(rows))
    assert len(idx) == 3
    assert abs(idx.iloc[0] - 1.0) < 1e-9
    # 第二日等权均值 (10 + -10)/2 = 0 → 指数不变
    assert abs(idx.iloc[-1] - 1.0) < 1e-9

    cmp = compare_with_benchmark(_result([100, 105]), idx)
    assert abs(cmp.benchmark_return_pct - 0.0) < 1e-6
    assert abs(cmp.strategy_return_pct - 5.0) < 1e-6
    assert cmp.outperformed is True and abs(cmp.excess_pct - 5.0) < 1e-6

    # 缺列/数据不足：返回空，不抛错
    assert equal_weight_index(pd.DataFrame()).empty
    assert equal_weight_index(pd.DataFrame({"trade_date": [d1]})).empty
