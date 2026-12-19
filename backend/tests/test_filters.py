"""选股筛选器单元测试。"""

from datetime import date, timedelta

import pandas as pd

from backend.app.core.strategy.filters import screen
from backend.app.core.strategy.params import StrategyParams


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
