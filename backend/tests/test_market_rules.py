"""交易规则与撮合真实性测试：封板不可买卖、跳空止损按开盘价。"""

from datetime import date, timedelta

import pandas as pd

from backend.app.core.backtest.costs import CostConfig
from backend.app.core.backtest.engine import BacktestEngine
from backend.app.core.backtest.models import Position
from backend.app.core.market_rules import (
    is_limit_down, is_limit_up, is_sealed_limit_down, is_sealed_limit_up,
    limit_threshold,
)
from backend.app.core.strategy.params import RiskParams, StrategyParams


def test_limit_threshold_by_board_and_st():
    assert limit_threshold("000001.SZ") == 9.8
    assert limit_threshold("300001.SZ") == 19.8
    assert limit_threshold("688001.SH") == 19.8
    assert limit_threshold("430001.BJ") == 29.8
    assert limit_threshold("000001.SZ", "*ST某某") == 4.8


def test_sealed_limit_up_and_down():
    assert is_limit_up(10.0, "000001.SZ") and is_limit_up(20.0, "300001.SZ")
    assert is_limit_down(-10.0, "000001.SZ")
    assert is_sealed_limit_up(10.0, high=11.0, close=11.0, ts_code="000001.SZ")
    # 涨停但没封住（收盘低于最高）→ 不算封板，可以买
    assert not is_sealed_limit_up(10.0, high=11.0, close=10.8, ts_code="000001.SZ")
    assert is_sealed_limit_down(-10.0, low=9.0, close=9.0, ts_code="000001.SZ")
    assert not is_sealed_limit_down(-10.0, low=9.0, close=9.2, ts_code="000001.SZ")
    # ST 5% 封板
    assert is_sealed_limit_up(5.0, 5.5, 5.5, "000001.SZ", "ST某某")
    # 缺涨跌幅数据（合成测试）返回 False
    assert not is_sealed_limit_up(None, 11.0, 11.0, "000001.SZ")


def _loose_risk(**kw):
    base = dict(stop_loss_pct=50, take_profit_pct=100, max_hold_days=1,
                max_open_positions=1, min_days_between_entries=0,
                cooldown_days_after_loss=0, account_stop_pct=0)
    base.update(kw)
    return RiskParams(**base)


def test_sealed_limit_up_blocks_buy_at_close():
    """信号日涨停封板：按收盘价买不到，只能次日再买。"""
    start = date(2025, 1, 1)
    rows = [
        # 买入信号日：涨停封板（收盘=最高=11）
        {"ts_code": "X", "trade_date": start, "open": 10.5, "high": 11.0,
         "low": 10.4, "close": 11.0, "pct_chg": 10.0},
        # 次日正常
        {"ts_code": "X", "trade_date": start + timedelta(days=1), "open": 11.0,
         "high": 11.2, "low": 10.9, "close": 11.1, "pct_chg": 0.91},
        {"ts_code": "X", "trade_date": start + timedelta(days=2), "open": 11.1,
         "high": 11.2, "low": 11.0, "close": 11.1, "pct_chg": 0.0},
    ]
    df = pd.DataFrame(rows)
    days = sorted(df["trade_date"])
    passed = {("X", days[0]), ("X", days[1])}
    params = StrategyParams(risk=_loose_risk())
    result = BacktestEngine(params=params).run(df, passed=passed)
    assert len(result.trades) == 1
    assert result.trades[0].buy_date == days[1]  # 封板日没买成，次日才买


def test_sealed_limit_down_blocks_sell_then_gap_fills_at_open():
    """跌停封死卖不掉顺延；顺延当日跳空低开，止损按开盘价成交而非止损价。"""
    start = date(2025, 1, 1)
    rows = [
        {"ts_code": "X", "trade_date": start, "open": 10.0, "high": 10.1,
         "low": 9.9, "close": 10.0, "pct_chg": 0.0},
        # 跌停封死：收盘=最低=9.0，卖不出
        {"ts_code": "X", "trade_date": start + timedelta(days=1), "open": 9.0,
         "high": 9.0, "low": 9.0, "close": 9.0, "pct_chg": -10.0},
        # 次日跳空低开到 8.6，继续下跌
        {"ts_code": "X", "trade_date": start + timedelta(days=2), "open": 8.6,
         "high": 8.8, "low": 8.4, "close": 8.5, "pct_chg": -5.56},
    ]
    df = pd.DataFrame(rows)
    days = sorted(df["trade_date"])
    params = StrategyParams(risk=_loose_risk(stop_loss_pct=5, max_hold_days=100))
    result = BacktestEngine(params=params).run(df, passed={("X", days[0])})
    assert len(result.trades) == 1
    trade = result.trades[0]
    assert trade.sell_date == days[2]  # 跌停日卖不出，顺延
    expected = 8.6 * (1 - CostConfig().slippage_pct / 100.0)
    assert abs(trade.sell_price - expected) < 1e-3  # 按开盘价成交，不是 9.5 止损价


def test_gap_down_stop_loss_fills_at_open():
    eng = BacktestEngine()
    pos = Position(ts_code="000001.SZ", buy_date=date(2025, 1, 2), buy_price=10.0,
                   shares=1000, stop_loss_price=9.5, take_profit_price=11.2)
    bar = pd.Series({"open": 9.0, "high": 9.1, "low": 8.8, "close": 8.9})
    reason, price = eng._check_exit(pos, bar)
    assert reason == "止损"
    assert abs(price - 9.0 * (1 - 0.05 / 100.0)) < 1e-6  # 跳空按开盘价，而非 9.5


def test_signal_odds_skips_sealed_limit_up_signal():
    """信号日涨停封板：出手胜率模拟里该信号不成立。"""
    from backend.app.core.analysis.signal_odds import _simulate_one
    days = [date(2025, 1, 1), date(2025, 1, 2)]
    out = _simulate_one(
        0, days, [10.5, 11.0], [11.0, 11.2], [10.4, 10.9], [11.0, 11.1],
        _loose_risk(), CostConfig(), pct=[10.0, 0.9], ts_code="X",
    )
    assert out is None
