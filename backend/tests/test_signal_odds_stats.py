"""出手胜率统计严谨性测试：Wilson 区间 / 期望 / 平均持有 / 全市场基准。"""

from datetime import date, timedelta

import pandas as pd

from backend.app.core.analysis import signal_odds


def _dip_frame(code):
    """高位盘整→深跌→低位缓慢回升，目标日通过筛选的形态。"""
    rows = []
    start = date(2025, 1, 1)
    for i in range(100):
        d = start + timedelta(days=i)
        if i < 30:
            p = 20.0
        elif i < 45:
            p = 20.0 - (i - 30) * 0.8
        else:
            p = 8.0 + (i - 45) * 0.05
        rows.append({"ts_code": code, "trade_date": d, "open": p,
                     "high": p + 0.05, "low": p - 0.05, "close": p})
    return pd.DataFrame(rows)


def test_wilson_interval_known_values():
    low, high = signal_odds.wilson_interval(5, 10)
    assert abs(low - 23.66) < 0.1 and abs(high - 76.34) < 0.1
    low1, high1 = signal_odds.wilson_interval(1, 1)
    assert abs(low1 - 20.65) < 0.1 and abs(high1 - 100.0) < 0.01
    low0, high0 = signal_odds.wilson_interval(0, 1)
    assert low0 == 0.0 and high0 < 100.0
    assert signal_odds.wilson_interval(0, 0) == (0.0, 100.0)


def test_ci_expectancy_hold_and_baseline():
    df = pd.concat([_dip_frame("000001.SZ"), _dip_frame("000002.SZ")],
                   ignore_index=True)
    target = df["trade_date"].max()
    r = signal_odds.analyze(df, target)

    assert r.candidates
    c = [x for x in r.candidates if x.ts_code == "000001.SZ"][0]
    assert c.signal_count >= 1
    # 期望收益 = 平均每次收益率；CI 包含点估计；持有天数在合理范围
    assert abs(c.expectancy_pct - c.avg_return_pct) < 1e-9
    assert c.win_rate_ci_low_pct <= c.win_rate_pct <= c.win_rate_ci_high_pct
    assert 0 < c.avg_hold_days <= 10 + 1  # max_hold_days=10，含跌停顺延余量
    # 全市场基准：至少覆盖候选股自身的历史信号
    assert r.baseline_count >= c.signal_count
    assert 0.0 <= r.baseline_win_rate_pct <= 100.0
    assert r.baseline_expectancy_pct == r.baseline_expectancy_pct  # 非 NaN


def test_single_sample_ci_is_wide_not_falsely_confident():
    """只有 1 次样本时，"100% 胜率"必须带上很宽的不确定性区间。"""
    df = _dip_frame("000001.SZ")
    target = df["trade_date"].max()
    r = signal_odds.analyze(df, target)
    c = r.candidates[0]
    if c.signal_count == 1:
        assert c.win_rate_ci_low_pct < 30.0  # 下界很低，不能当成稳定的 100%
        assert c.win_rate_ci_high_pct >= 99.0
    assert c.sample_warning is (c.signal_count < signal_odds.MIN_SAMPLES)
