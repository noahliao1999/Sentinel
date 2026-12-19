"""复权处理测试：除权跳空不再制造假信号 / 假止损。"""

from datetime import date

import pandas as pd

from backend.app.core.backtest.adjust import with_adjusted
from backend.app.core.backtest.engine import BacktestEngine
from backend.app.core.backtest.models import Position
from backend.app.core.strategy.params import RiskParams, StrategyParams


def _split_frame():
    """一只票前 5 天 20 元，第 6 天 10 送 10 除权：原始价腰斩，涨跌幅正常。"""
    rows = []
    start = date(2025, 1, 1)
    for i in range(5):
        rows.append({"ts_code": "X", "trade_date": start.replace(day=1 + i),
                     "open": 20.0, "high": 20.1, "low": 19.9, "close": 20.0,
                     "pre_close": 20.0, "pct_chg": 0.0})
    # 除权日：前收 10.0，收盘 10.6（真实涨 6%），原始价 20 -> 10.6（-47%）
    rows.append({"ts_code": "X", "trade_date": date(2025, 1, 6),
                 "open": 10.2, "high": 10.7, "low": 10.1, "close": 10.6,
                 "pre_close": 10.0, "pct_chg": 6.0})
    return pd.DataFrame(rows)


def test_adjusted_prices_continuous_across_split():
    df = _split_frame()
    out = with_adjusted(df)
    day_before = out.iloc[4]
    ex_day = out.iloc[5]
    assert abs(day_before["adj_close"] - 20.0) < 1e-6
    assert abs(ex_day["adj_close"] - 20.0 * 1.06) < 1e-6  # 复权连续
    assert abs(ex_day["adj_factor"] - 2.0) < 1e-6  # 10 送 10 因子翻倍
    # 当日最高/最低同乘因子，日内比例不变
    assert abs(ex_day["adj_high"] / ex_day["adj_low"] - 10.7 / 10.1) < 1e-9


def test_adjusted_falls_back_without_pct_chg():
    df = _split_frame().drop(columns=["pct_chg", "pre_close"])
    out = with_adjusted(df)
    assert out["adj_close"].tolist() == df["close"].tolist()
    assert (out["adj_factor"] == 1.0).all()


def test_engine_stop_loss_not_triggered_by_split_gap():
    """除权跳空不是亏损：复权后未跌破止损，应按到期卖出而不是被吓出局。"""
    df = _split_frame().copy()
    start = date(2025, 1, 7)
    df.loc[len(df)] = {"ts_code": "X", "trade_date": start, "open": 10.6,
                       "high": 10.9, "low": 10.5, "close": 10.8,
                       "pre_close": 10.6, "pct_chg": 1.89}
    df.loc[len(df)] = {"ts_code": "X", "trade_date": date(2025, 1, 8), "open": 10.8,
                       "high": 10.9, "low": 10.7, "close": 10.8,
                       "pre_close": 10.8, "pct_chg": 0.0}
    params = StrategyParams(risk=RiskParams(
        stop_loss_pct=5, take_profit_pct=100, max_hold_days=2,
        max_open_positions=1, min_days_between_entries=0,
        cooldown_days_after_loss=0, account_stop_pct=0,
    ))
    days = sorted(df["trade_date"])
    # 买入发生在除权前一日（index 4），持有跨越除权日
    result = BacktestEngine(params=params).run(df, passed={("X", days[4])})
    assert len(result.trades) == 1
    trade = result.trades[0]
    assert trade.exit_reason == "到期"  # 未因 47% 的原始价跳空误触止损
    assert trade.sell_price > 21.0  # 复权口径卖出价 ≈ 10.8 * 2
    assert 5.0 < trade.pnl_pct < 9.0  # 真实涨约 6.8%，而不是 -46%


def test_screen_batch_not_fooled_by_split_drawdown():
    """除权造成的"腰斩"不应被当成深度回撤信号。"""
    from backend.app.core.strategy.screen_batch import passed_set

    rows = []
    start = date(2025, 1, 1)
    # 前 30 天 20 元，第 31 天 10 送 10 除权到 10 元后小幅上涨
    for i in range(30):
        rows.append({"ts_code": "X", "trade_date": start.fromordinal(start.toordinal() + i),
                     "open": 20.0, "high": 20.0, "low": 20.0, "close": 20.0,
                     "pre_close": 20.0, "pct_chg": 0.0})
    for i in range(30, 70):
        d = start.fromordinal(start.toordinal() + i)
        prev = 20.0 if i == 30 else 10.0
        adj_prev = 20.0  # 除权后等同 20（复权后未跌）
        price = 10.0 + (i - 30) * 0.005
        pct = (10.0 + (i - 30) * 0.005) / (10.0 + (i - 31) * 0.005) - 1 if i > 30 else 0.0
        rows.append({"ts_code": "X", "trade_date": d, "open": price,
                     "high": price + 0.01, "low": price - 0.01, "close": price,
                     "pre_close": prev if i == 30 else price, "pct_chg": pct * 100})
    df = pd.DataFrame(rows)
    df.loc[df.index[30], "pct_chg"] = 0.0  # 除权日真实涨跌 0%

    # 参数只看"回撤 >= 35%"：若误用未复权价，除权后回撤 50% 会全部通过
    from backend.app.core.strategy.params import PositionParams, TrendParams
    params = StrategyParams(
        trend=TrendParams(ma_window=5, max_deviation_pct=100),
        position=PositionParams(min_drawdown_pct=35, max_recent_gain_pct=100,
                                gain_window=20, drawdown_window=0),
    )
    passed = {d for (_code, d) in passed_set(df, params)}
    # 除权后复权价一直在 20 附近横盘，不满足 35% 回撤
    assert all(not passed for i in range(30, 70))
