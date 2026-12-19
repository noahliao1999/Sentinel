"""回测引擎单元测试：重点验证卖出触发口径与成本计入。"""

from datetime import date

import pandas as pd

from backend.app.core.backtest.costs import CostConfig, buy_cost, sell_cost
from backend.app.core.backtest.engine import BacktestEngine
from backend.app.core.backtest.models import Position
from backend.app.core.strategy.params import RiskParams, StrategyParams


def make_position(buy=10.0):
    return Position(
        ts_code="000001.SZ", buy_date=date(2025, 1, 2), buy_price=buy, shares=1000,
        stop_loss_price=9.5, take_profit_price=11.2,
    )


def test_take_profit_triggered_by_high():
    eng = BacktestEngine()
    bar = pd.Series({"high": 11.5, "low": 10.1, "close": 11.0})
    reason, price = eng._check_exit(make_position(), bar)
    assert reason == "止盈"
    assert price < 11.2  # 扣了滑点


def test_stop_loss_triggered_by_low():
    eng = BacktestEngine()
    bar = pd.Series({"high": 10.2, "low": 9.4, "close": 9.6})
    reason, price = eng._check_exit(make_position(), bar)
    assert reason == "止损"


def test_same_day_both_triggers_conservative_stop_first():
    """同日最高触及止盈、最低触及止损 —— 必须保守按止损先。"""
    eng = BacktestEngine()
    bar = pd.Series({"high": 12.0, "low": 9.0, "close": 10.0})
    reason, price = eng._check_exit(make_position(), bar)
    assert reason == "止损"


def test_no_trigger_returns_none():
    eng = BacktestEngine()
    bar = pd.Series({"high": 10.5, "low": 9.8, "close": 10.1})
    reason, _ = eng._check_exit(make_position(), bar)
    assert reason is None


def test_max_hold_days_exit():
    params = StrategyParams(risk=RiskParams(max_hold_days=3))
    eng = BacktestEngine(params=params)
    pos = make_position()
    pos.hold_days = 3
    bar = pd.Series({"high": 10.5, "low": 9.8, "close": 10.1})
    reason, _ = eng._check_exit(pos, bar)
    assert reason == "到期"


def test_cost_breakdown():
    cfg = CostConfig()
    b = buy_cost(100000, cfg)
    s = sell_cost(100000, cfg)
    assert b.stamp_tax == 0.0           # 买入无印花税
    assert abs(b.commission - 30.0) < 1e-6   # 万三
    assert abs(s.stamp_tax - 100.0) < 1e-6   # 千一
    assert s.total > b.total


def test_end_to_end_runs_without_error():
    """端到端：构造一段日线，跑通回测，权益曲线非空。"""
    rows = []
    start = date(2025, 1, 1)
    for i in range(40):
        d = date.fromordinal(start.toordinal() + i)
        base = 8.0 + i * 0.05
        rows.append({
            "ts_code": "000001.SZ", "trade_date": d,
            "open": base, "high": base + 0.3, "low": base - 0.3, "close": base,
        })
    df = pd.DataFrame(rows)
    result = BacktestEngine().run(df)
    assert len(result.equity_curve) == 40
    assert result.final_equity > 0
