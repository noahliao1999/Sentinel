"""选股筛选器单元测试。"""

from datetime import date, timedelta

import pandas as pd

from backend.app.core.strategy.filters import screen
from backend.app.core.strategy.params import StrategyParams, UniverseParams


def make_history(days=60, base=10.0, trend_up=True):
    rows = []
    start = date(2025, 1, 1)
    for i in range(days):
        price = base + (i * 0.1 if trend_up else -i * 0.1)
        rows.append({
            "trade_date": start + timedelta(days=i),
            "open": price, "high": price + 0.5, "low": price - 0.5, "close": price,
        })
    return pd.DataFrame(rows)


def test_screen_returns_five_stages():
    df = make_history()
    result = screen("000001.SZ", date(2025, 3, 1), df, StrategyParams(),
                    volume_ratio=1.5, turnover_pct=8.0)
    assert len(result.stages) == 5
    assert result.support > 0 and result.resistance > 0


def test_missing_volume_marked_unavailable():
    df = make_history()
    result = screen("000001.SZ", date(2025, 3, 1), df, StrategyParams(),
                    volume_ratio=None, turnover_pct=None)
    vol_stage = [s for s in result.stages if s.name == "有没有人买"][0]
    assert vol_stage.available is False
    assert "未验证" in vol_stage.reason  # 明确标注，不静默
    assert result.has_unverified is True
    # 数据不可得这一项本身不否决（整体是否被否决取决于其他阶段，如位置）
    assert vol_stage.passed is True


def test_volume_reject_when_cold():
    df = make_history()
    result = screen("000001.SZ", date(2025, 3, 1), df, StrategyParams(),
                    volume_ratio=0.5, turnover_pct=1.0)
    vol_stage = [s for s in result.stages if s.name == "有没有人买"][0]
    assert vol_stage.passed is False


def test_no_future_function():
    """截断到 day 的历史，与传入完整历史，筛选结果应一致。"""
    df = make_history()
    day = date(2025, 2, 1)
    truncated = df[df["trade_date"] <= day]
    params = StrategyParams()
    r1 = screen("000001.SZ", day, truncated, params, volume_ratio=1.5, turnover_pct=8.0)
    r2 = screen("000001.SZ", day, df, params, volume_ratio=1.5, turnover_pct=8.0)
    assert [s.passed for s in r1.stages] == [s.passed for s in r2.stages]


def test_ma_window_changes_screen_result():
    """均线周期是有效旋钮：长周期下被压制，短周期下通过（与批量筛选一致）。"""
    from backend.app.core.strategy.screen_batch import passed_set

    rows = []
    start = date(2025, 1, 1)
    # 前段高位 50，中段跌到 10，最近两天反弹到 14：短期均线站上，长期均线仍在上方
    for i in range(30):
        p = 50.0 if i < 20 else (10.0 if i < 28 else 14.0)
        rows.append({"ts_code": "X", "trade_date": start + timedelta(days=i),
                     "open": p, "high": p, "low": p, "close": p})
    df = pd.DataFrame(rows)
    day = df["trade_date"].max()

    from backend.app.core.strategy.params import TrendParams
    uni = UniverseParams(min_list_days=0)
    fast = StrategyParams(trend=TrendParams(ma_window=5, max_deviation_pct=30), universe=uni)
    slow = StrategyParams(trend=TrendParams(ma_window=20, max_deviation_pct=30), universe=uni)
    assert screen("X", day, df, fast).passed is True
    assert screen("X", day, df, slow).passed is False
    assert ("X", day) in passed_set(df, fast)
    assert ("X", day) not in passed_set(df, slow)


def test_drawdown_window_and_gain_window_are_effective():
    """回撤观察窗口与涨幅窗口都是真旋钮：换窗口会改变筛选结论。"""
    from backend.app.core.strategy.params import PositionParams, TrendParams

    rows = []
    start = date(2025, 1, 1)
    # 前 10 天 50，随后 15 天 20，最后 5 天从 20 涨到 24
    for i in range(30):
        if i < 10:
            p = 50.0
        elif i < 25:
            p = 20.0
        else:
            p = 20.0 + (i - 24) * 0.8
        rows.append({"ts_code": "X", "trade_date": start + timedelta(days=i),
                     "open": p, "high": p, "low": p, "close": p})
    df = pd.DataFrame(rows)
    day = df["trade_date"].max()

    trend = TrendParams(ma_window=20, max_deviation_pct=30)
    uni = UniverseParams(min_list_days=0)
    # 全部历史看回撤：50 -> 24 回撤 52%，位置合格
    full = StrategyParams(trend=trend, universe=uni, position=PositionParams(
        drawdown_window=0, min_drawdown_pct=35, gain_window=20, max_recent_gain_pct=20))
    # 只看近 5 天高点：最高就是 24，回撤 0%，位置不合格
    recent = StrategyParams(trend=trend, universe=uni, position=PositionParams(
        drawdown_window=5, min_drawdown_pct=35, gain_window=20, max_recent_gain_pct=20))
    assert screen("X", day, df, full).passed is True
    assert screen("X", day, df, recent).passed is False

    # 涨幅窗口：近 20 日从 20 到 24 涨 20% 超 10% 拒绝；只看近 3 日只涨约 7% 合格
    short_gain = StrategyParams(trend=trend, universe=uni, position=PositionParams(
        drawdown_window=0, min_drawdown_pct=35, gain_window=3, max_recent_gain_pct=10))
    long_gain = StrategyParams(trend=trend, universe=uni, position=PositionParams(
        drawdown_window=0, min_drawdown_pct=35, gain_window=20, max_recent_gain_pct=10))
    assert screen("X", day, df, short_gain).passed is True
    assert screen("X", day, df, long_gain).passed is False
