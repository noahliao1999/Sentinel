"""量化选股（下一交易日关注池）测试：画像口径、透明定级、排序、防未来、择时降级、接口。"""

from datetime import date, timedelta

import pandas as pd
from fastapi.testclient import TestClient

from backend.app.core.analysis import signal_odds
from backend.app.core.analysis import watchlist as wl
from backend.app.core.strategy.params import StrategyParams
from backend.app.main import app
from backend.app.services.watchlist_service import WatchlistService

client = TestClient(app)


def _frame(code="000001.SZ", days=120, start=date(2025, 1, 1), p0=None):
    """高位盘整 → 深跌 → 低位缓慢回升；目标日末行通过策略筛选。"""
    rows = []
    prev = None
    for i in range(days):
        d = start + timedelta(days=i)
        if p0 is not None:
            p = p0
        elif i < 30:
            p = 20.0
        elif i < 45:
            p = 20.0 - (i - 30) * 0.8
        else:
            p = 8.0 + (i - 45) * 0.05
        p = round(p, 2)
        pc = p if prev is None else prev
        rows.append({
            "ts_code": code, "trade_date": d, "open": p, "high": round(p + 0.05, 2),
            "low": round(p - 0.05, 2), "close": p, "pre_close": pc,
            "pct_chg": 0.0 if prev is None else round((p / prev - 1) * 100, 4),
            "amount": 50000.0,
        })
        prev = p
    return pd.DataFrame(rows)


def _multi_frame(codes):
    return pd.concat([_frame(code=code) for code in codes], ignore_index=True)


def _fake_analyze(stats: dict, target):
    """伪造 signal_odds.analyze 的返回：只控制历史统计，画像仍由真实行情计算。"""
    def _run(data, target_day, params=None, names=None, **kwargs):
        return signal_odds.SignalOddsResult(
            as_of=target_day,
            lookback_start=date(2025, 1, 1),
            lookback_end=target_day,
            min_samples=signal_odds.MIN_SAMPLES,
            candidates=list(stats.values()),
            baseline_win_rate_pct=45.0,
            baseline_count=100,
            baseline_expectancy_pct=1.0,
        )
    return _run


def _odds(code, n, win, pf):
    return signal_odds.CandidateOdds(
        ts_code=code, signal_count=n, win_rate_pct=win, avg_return_pct=2.0,
        avg_win_pct=6.0, avg_loss_pct=-3.0, profit_factor=pf, recent=[],
        sample_warning=n < signal_odds.MIN_SAMPLES,
        win_rate_ci_low_pct=win - 10, win_rate_ci_high_pct=min(100.0, win + 10),
        expectancy_pct=2.0, avg_hold_days=4.0,
    )


def test_build_watch_item_profile_and_levels():
    df = _frame()
    target = df["trade_date"].max()
    res = wl.build(df, target)
    assert res.as_of == target
    assert res.counts["total"] == len(res.items) == 1
    it = res.items[0]
    assert it.ts_code == "000001.SZ"
    assert it.close == 11.7
    # 画像与筛选口径一致：站上 MA20 且偏离 ≤8%、回撤 ≥35%、近 20 日涨幅 ≤20%
    assert it.ma_value is not None and it.ma_dev_pct is not None
    assert 0 < it.ma_dev_pct <= 8.0
    assert it.drawdown_pct is not None and it.drawdown_pct >= 35.0
    assert it.gain_pct is not None and it.gain_pct <= 20.0
    # 参考价位：止损/止盈按当前风控参数从收盘价推算；支撑/压力按近 N 日低/高点
    assert it.stop_price == round(it.close * (1 - 0.05), 2)
    assert it.take_price == round(it.close * (1 + 0.12), 2)
    assert it.support == round(float(df["low"].tail(20).min()), 2)
    assert it.resistance == round(float(df["high"].tail(20).max()), 2)
    assert it.grade_text == wl.GRADE_TEXT[it.grade]
    assert it.grade_reason
    assert any("回撤" in r for r in it.reasons)
    assert res.regime_enabled is False and res.regime_ok is True
    assert res.levels.max_hold_days == 10
    assert res.levels.take_profit_pct == 12.0


def test_grade_rules_are_transparent():
    kw = dict(signal_count=10, min_samples=5, win_rate_ci_low_pct=55.0,
              expectancy_pct=2.0)
    g, reason = wl.grade_for(sealed_up=True, sample_warning=False, win_rate_pct=80,
                             profit_factor=2.0, regime_ok=True, **kw)
    assert g == wl.GRADE_OBSERVE and "涨停封板" in reason

    g, reason = wl.grade_for(sealed_up=False, sample_warning=True, win_rate_pct=80,
                             profit_factor=2.0, regime_ok=True, signal_count=2,
                             min_samples=5, win_rate_ci_low_pct=55.0,
                             expectancy_pct=2.0)
    assert g == wl.GRADE_OBSERVE and "样本不足" in reason

    # 重点：样本≥8、胜率≥60%、期望>0、盈亏比≥1.2、置信下界≥50%
    g, reason = wl.grade_for(sealed_up=False, sample_warning=False, win_rate_pct=60,
                             profit_factor=1.2, regime_ok=True, **kw)
    assert g == wl.GRADE_FOCUS
    assert "赢面较高" in reason and "置信下界" in reason

    # 全胜（没有亏损样本）按盈亏比无穷处理，样本达标时可进重点
    g, _ = wl.grade_for(sealed_up=False, sample_warning=False, win_rate_pct=100,
                        profit_factor=None, regime_ok=True, **kw)
    assert g == wl.GRADE_FOCUS

    # 胜率 60% 但盈亏比 1.1 < 1.2 → 赢面一般 → 关注
    g, _ = wl.grade_for(sealed_up=False, sample_warning=False, win_rate_pct=60,
                        profit_factor=1.1, regime_ok=True, **kw)
    assert g == wl.GRADE_WATCH

    # 赢面较高但大盘择时未走强 → 降为关注
    g, reason = wl.grade_for(sealed_up=False, sample_warning=False, win_rate_pct=70,
                             profit_factor=2.0, regime_ok=False, **kw)
    assert g == wl.GRADE_WATCH and "择时" in reason

    # 样本只有 5 次（< 8）即使全胜也不进重点，降为关注
    g, reason = wl.grade_for(sealed_up=False, sample_warning=False, win_rate_pct=100,
                             profit_factor=None, regime_ok=True, signal_count=5,
                             min_samples=5, win_rate_ci_low_pct=56.6,
                             expectancy_pct=9.0)
    assert g == wl.GRADE_WATCH and "样本" in reason

    # 置信下界不足 50%（小样本）→ 不进重点；但 ≥40% 可列关注
    g, _ = wl.grade_for(sealed_up=False, sample_warning=False, win_rate_pct=65,
                        profit_factor=2.0, regime_ok=True, signal_count=10,
                        min_samples=5, win_rate_ci_low_pct=45.0,
                        expectancy_pct=2.0)
    assert g == wl.GRADE_WATCH

    # 置信下界不足 40% → 观察
    g, reason = wl.grade_for(sealed_up=False, sample_warning=False, win_rate_pct=55,
                             profit_factor=2.0, regime_ok=True, signal_count=10,
                             min_samples=5, win_rate_ci_low_pct=35.0,
                             expectancy_pct=2.0)
    assert g == wl.GRADE_OBSERVE and "置信下界" in reason

    # 期望不为正 → 观察
    g, reason = wl.grade_for(sealed_up=False, sample_warning=False, win_rate_pct=55,
                             profit_factor=1.5, regime_ok=True, signal_count=10,
                             min_samples=5, win_rate_ci_low_pct=45.0,
                             expectancy_pct=-0.3)
    assert g == wl.GRADE_OBSERVE and "期望" in reason

    g, _ = wl.grade_for(sealed_up=False, sample_warning=False, win_rate_pct=40,
                        profit_factor=1.0, regime_ok=True, **kw)
    assert g == wl.GRADE_OBSERVE


def test_sorted_by_grade_then_win_rate(monkeypatch):
    codes = ["000001.SZ", "000002.SZ", "000003.SZ"]
    df = _multi_frame(codes)
    target = df["trade_date"].max()
    stats = {
        "000001.SZ": _odds("000001.SZ", 10, 70.0, 2.0),   # 重点
        "000002.SZ": _odds("000002.SZ", 8, 55.0, 1.5),    # 关注
        "000003.SZ": _odds("000003.SZ", 2, 100.0, None),  # 样本不足 → 观察
    }
    monkeypatch.setattr(wl.signal_odds, "analyze", _fake_analyze(stats, target))
    res = wl.build(df, target)
    assert [x.ts_code for x in res.items] == codes
    assert [x.grade for x in res.items] == [wl.GRADE_FOCUS, wl.GRADE_WATCH, wl.GRADE_OBSERVE]
    assert res.counts == {"total": 3, "focus": 1, "watch": 1, "observe": 1, "solid": 2, "pool": 2}


def test_regime_filter_downgrades_focus(monkeypatch):
    df = _frame()
    target = df["trade_date"].max()
    params = StrategyParams()
    params.universe.regime_filter = True
    stats = {"000001.SZ": _odds("000001.SZ", 10, 70.0, 2.0)}
    monkeypatch.setattr(wl.signal_odds, "analyze", _fake_analyze(stats, target))
    monkeypatch.setattr(wl, "regime_map", lambda data, window: {target: False})
    res = wl.build(df, target, params)
    assert res.regime_enabled is True and res.regime_ok is False
    assert "下方" in res.regime_note
    assert res.items[0].grade == wl.GRADE_WATCH
    assert "择时" in res.items[0].grade_reason

    monkeypatch.setattr(wl, "regime_map", lambda data, window: {target: True})
    res2 = wl.build(df, target, params)
    assert res2.regime_ok is True and res2.items[0].grade == wl.GRADE_FOCUS


def test_no_future_data_after_target():
    df = _frame()
    target = df["trade_date"].max()
    base = wl.build(df, target)
    # 目标日之后追加暴跌行情（模拟未来数据），结果不得改变
    last = float(df["close"].iloc[-1])
    rows = list(df.to_dict("records"))
    prev = last
    for k in range(1, 6):
        p = round(last * (0.7 ** k), 2)
        rows.append({
            "ts_code": "000001.SZ", "trade_date": target + timedelta(days=k),
            "open": p, "high": p, "low": p, "close": p, "pre_close": prev,
            "pct_chg": round((p / prev - 1) * 100, 4), "amount": 50000.0,
        })
        prev = p
    future = wl.build(pd.DataFrame(rows), target)
    a, b = base.items[0], future.items[0]
    assert (a.ts_code, a.close, a.grade, a.win_rate_pct, a.signal_count) == \
        (b.ts_code, b.close, b.grade, b.win_rate_pct, b.signal_count)
    assert (a.drawdown_pct, a.gain_pct, a.ma_dev_pct) == \
        (b.drawdown_pct, b.gain_pct, b.ma_dev_pct)


def test_empty_candidates_explained():
    # 只有 8 天数据：均线历史不足，不会有候选；应给出说明而不是报错
    short = _frame(days=8)
    target = short["trade_date"].max()
    res = wl.build(short, target)
    assert res.items == []
    assert res.counts["total"] == 0
    assert "没有通过策略筛选" in res.note


def test_service_maps_report(monkeypatch):
    df = _frame()
    target = df["trade_date"].max()

    class _FakeData:
        def daily(self, start, end, codes=None):
            return df

        def names(self):
            return {"000001.SZ": "测试股"}

    monkeypatch.setattr("backend.app.services.watchlist_service.market._load_industry",
                        lambda: {"000001.SZ": "半导体"})
    report = WatchlistService(_FakeData()).run(target, None, 365)
    assert report.as_of == target
    assert report.counts.total == 1
    item = report.items[0]
    assert item.name == "测试股" and item.industry == "半导体"
    assert report.levels.stop_loss_pct == 5.0
    assert report.levels.take_profit_pct == 12.0
    assert "下一交易日" in report.note


def test_api_rejects_short_lookback():
    resp = client.post("/api/v1/analysis/watchlist", json={"lookback_days": 30})
    assert resp.status_code == 400
    assert "回溯区间" in resp.json()["detail"]
