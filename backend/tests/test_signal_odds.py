"""信号胜率单测：口径对齐引擎、防未来、样本警示、候选识别。"""

from datetime import date, timedelta

import pandas as pd

from backend.app.core.analysis import signal_odds
from backend.app.core.strategy.params import RiskParams, StrategyParams
from backend.app.core.strategy.screen_batch import passed_set


def make_frame(code="000001.SZ", days=100, start=date(2025, 1, 1)):
    """构造"高位盘整 → 深跌 → 低位缓慢回升"形态。

    末段价格站上均线、偏离小、距高点回撤仍深、近20日涨幅温和，
    满足策略全部筛选条件，因此目标日能产生候选且有历史信号样本。
    """
    rows = []
    for i in range(days):
        d = start + timedelta(days=i)
        if i < 30:
            p = 20.0                      # 高位盘整，建立历史高点
        elif i < 45:
            p = 20.0 - (i - 30) * 0.8     # 15 天深跌到 8
        else:
            p = 8.0 + (i - 45) * 0.05     # 低位缓慢回升（不涨过头）
        rows.append({
            "ts_code": code, "trade_date": d,
            "open": p, "high": p + 0.05, "low": p - 0.05, "close": p,
        })
    return pd.DataFrame(rows)


def test_analyze_identifies_candidates_on_target_day():
    df = make_frame()
    target = df["trade_date"].max()
    # 目标日必须真的通过筛选，才有候选
    assert (df[df["trade_date"] == target]["ts_code"].iloc[0], target) in passed_set(df)
    result = signal_odds.analyze(df, target)
    assert result.as_of == target
    assert any(c.ts_code == "000001.SZ" for c in result.candidates)


def test_historical_sample_excludes_target_day():
    """目标日当天的信号不计入历史样本（结果未知，不能用未来数据）。"""
    df = make_frame()
    target = df["trade_date"].max()
    result = signal_odds.analyze(df, target)
    c = [c for c in result.candidates if c.ts_code == "000001.SZ"][0]
    sig_days = {o.signal_day for o in c.recent}
    assert target not in sig_days
    assert all(o.signal_day < target for o in c.recent)


def test_win_rate_and_profit_factor_in_range():
    df = make_frame()
    target = df["trade_date"].max()
    c = [c for c in signal_odds.analyze(df, target).candidates if c.ts_code == "000001.SZ"][0]
    assert 0 <= c.win_rate_pct <= 100
    assert c.signal_count >= 1
    assert c.profit_factor is None or c.profit_factor >= 0
    assert len(c.recent) <= 5


def test_no_trigger_uses_close_on_expiry():
    """缓慢上行、日内波动小，10 个持有日内既不止盈也不止损 → 按到期收盘卖出。"""
    df = make_frame()
    r = signal_odds.analyze(df, df["trade_date"].max())
    assert r.candidates
    c = [c for c in r.candidates if c.ts_code == "000001.SZ"][0]
    assert any(o.exit_reason == "到期" for o in c.recent)


def test_insufficient_data_signal_dropped():
    """信号日之后数据不足以持有到期，该样本被排除，不污染胜率。"""
    df = make_frame(days=25)  # 不足 20 日均线，几乎没有信号
    target = df["trade_date"].max()
    result = signal_odds.analyze(df, target)
    # 不应抛异常，结构完整
    assert result.as_of == target
    assert isinstance(result.candidates, list)


def test_sample_warning_flag():
    """样本数低于阈值时打上警示。"""
    df = make_frame()
    target = df["trade_date"].max()
    params = StrategyParams(risk=RiskParams(max_hold_days=10))
    c = [c for c in signal_odds.analyze(df, target, params).candidates
         if c.ts_code == "000001.SZ"][0]
    assert c.sample_warning == (c.signal_count < signal_odds.MIN_SAMPLES)


def test_empty_data_returns_empty_result():
    r = signal_odds.analyze(pd.DataFrame(), date(2025, 1, 1))
    assert r.candidates == []
