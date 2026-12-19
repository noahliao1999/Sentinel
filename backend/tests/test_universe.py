"""股票池过滤测试：ST / 次新 / 低成交额按同一口径作用于单票诊断与批量筛选。"""

from datetime import date, timedelta

import pandas as pd

from backend.app.core.strategy.filters import screen
from backend.app.core.strategy.params import (
    PositionParams, StrategyParams, TrendParams, UniverseParams,
)
from backend.app.core.strategy.screen_batch import passed_set


def make_trend_frame(code="000001.SZ", days=80, amount=50000.0):
    """先深跌再缓慢回升的形态，满足趋势+位置筛选。amount 单位千元。"""
    rows = []
    start = date(2025, 1, 1)
    for i in range(days):
        if i < 25:
            p = 20.0
        elif i < 45:
            p = 20.0 - (i - 25) * 0.6  # 跌到 8
        else:
            p = 8.0 + (i - 45) * 0.02
        rows.append({
            "ts_code": code, "trade_date": start + timedelta(days=i),
            "open": p, "high": p + 0.05, "low": p - 0.05, "close": p,
            "amount": amount,
        })
    return pd.DataFrame(rows)


def _params(**uni):
    base = dict(exclude_st=True, min_list_days=60, min_amount_wan=3000.0)
    base.update(uni)
    return StrategyParams(
        trend=TrendParams(ma_window=20, max_deviation_pct=30),
        position=PositionParams(min_drawdown_pct=30, max_recent_gain_pct=20),
        universe=UniverseParams(**base),
    )


def test_st_excluded_when_names_given():
    df = make_trend_frame(days=90)
    assert passed_set(df, _params(), names={"000001.SZ": "ST某某"}) == set()
    assert passed_set(df, _params(exclude_st=False), names={"000001.SZ": "ST某某"})
    # 无名称数据时不臆断为 ST（保持旧行为）
    assert passed_set(df, _params())


def test_min_list_days_excludes_new_listings():
    df = make_trend_frame(days=90)
    passed = passed_set(df, _params(min_list_days=80))
    days = sorted(df["trade_date"])
    assert all((code_d >= days[79]) for (_, code_d) in passed)  # 第 80 根 K 线起
    assert ("000001.SZ", days[78]) not in passed
    assert ("000001.SZ", days[79]) in passed


def test_min_amount_excludes_illiquid_days():
    df = make_trend_frame(days=90, amount=20000.0)  # 2 亿? 实际 20000 千元 = 2000 万元
    assert passed_set(df, _params(min_amount_wan=3000.0)) == set()
    assert passed_set(df, _params(min_amount_wan=1000.0))  # 门槛降低后恢复
    assert passed_set(df, _params(min_amount_wan=0))  # 关闭


def test_screen_reports_universe_reason_and_matches_batch():
    df = make_trend_frame(days=90)
    day = df["trade_date"].max()
    params = _params()
    # ST：screen 与 batch 都不通过，原因写进 reasons
    r = screen("000001.SZ", day, df, params, name="*ST某某")
    assert r.passed is False
    assert any("股票池过滤" in x for x in r.reasons)
    assert len(r.stages) == 5  # 仍是五阶段展示，股票池作为额外否决项
    # 低成交额
    low = make_trend_frame(days=90, amount=5000.0)  # 500 万元
    r2 = screen("000001.SZ", day, low, params)
    assert r2.passed is False and any("成交额" in x for x in r2.reasons)
    # 合格时通过且与 batch 一致
    r3 = screen("000001.SZ", day, df, params)
    assert r3.passed is True and ("000001.SZ", day) in passed_set(df, params)
