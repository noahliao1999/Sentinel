"""个股三维分析（资金/技术/情绪）测试。"""
from datetime import date

import numpy as np
import pandas as pd
import pytest

from backend.app.core.analysis import stock_factors as sf


def _df():
    """可控的合成日线：40 个交易日，末日放量封板一字。"""
    rows = []
    base = date(2026, 1, 5)
    from datetime import timedelta
    for i in range(40):
        pre = 10.0 + i * 0.1
        is_last = i == 39
        op = pre
        hi = round(pre * 1.10, 2) if is_last else round(pre * 1.03, 2)
        lo = round(pre * 0.98, 2)
        cl = hi if is_last else round(pre * 1.01, 2)
        rows.append({
            "ts_code": "000001.SZ",
            "trade_date": (base + timedelta(days=i)).isoformat(),
            "open": op, "high": hi, "low": lo, "close": cl,
            "pre_close": pre,
            "pct_chg": round((cl / pre - 1) * 100, 2),
            "amount": 100000.0 * (2.0 if is_last else 1.0),
            "vol_ratio": 2.0 if is_last else 1.0,
            "sealed_up": is_last,
            "touch_up": is_last,
            "sealed_down": False,
            "one_word": False,
            "t_word": False,
            "boards": 1 if is_last else 0,
        })
    return pd.DataFrame(rows)


def test_score_mapping():
    assert sf._score(0.5, 0.0, 1.0) == 50.0
    assert sf._score(None, 0.0, 1.0) is None
    assert sf._score(float("nan"), 0.0, 1.0) is None
    assert sf._score(-1, 0.0, 1.0) == 0.0
    assert sf._score(2, 0.0, 1.0) == 100.0


def test_level_thresholds():
    assert sf._level(80) == "偏强"
    assert sf._level(60) == "中性偏强"
    assert sf._level(45) == "中性"
    assert sf._level(20) == "偏弱"
    assert sf._level(None) == "数据不足"


def test_dims_have_scores_and_items(monkeypatch):
    df = _df()
    monkeypatch.setattr(sf, "next_limit_table", lambda *a, **k: df)
    monkeypatch.setattr(sf.market, "_name_map", lambda: {"000001.SZ": "测试股"})
    monkeypatch.setattr(sf.market, "_load_industry", lambda: {"000001.SZ": "银行"})
    r = sf.analyze("000001", date(2026, 2, 13))
    assert r["available"] is True
    dims = r["dimensions"]
    assert [d["name"] for d in dims] == ["资金面", "技术面", "情绪面"]
    for d in dims:
        assert 0 <= d["score"] <= 100
        assert d["level"] in ("偏强", "中性偏强", "中性", "中性偏弱", "偏弱")
        assert d["items"]
        for it in d["items"]:
            assert it["score"] is None or 0 <= it["score"] <= 100
    assert 0 <= r["overall"] <= 100


def test_one_word_close_acceptance_full(monkeypatch):
    """一字板（high==low）收盘承接应为满分，而非除零后的 0。"""
    df = _df()
    # 末日改成严格一字：开高低收都在涨停价
    last = df.iloc[-1]
    df.loc[df.index[-1], "low"] = last["close"]
    df.loc[df.index[-1], "high"] = last["close"]
    monkeypatch.setattr(sf, "next_limit_table", lambda *a, **k: df)
    monkeypatch.setattr(sf.market, "_name_map", lambda: {})
    monkeypatch.setattr(sf.market, "_load_industry", lambda: {})
    r = sf.analyze("000001", date(2026, 2, 13))
    fund = r["dimensions"][0]
    acc = next(it for it in fund["items"] if it["name"] == "收盘承接")
    assert acc["score"] == 100.0


def test_no_future_data(monkeypatch):
    """三维分析只使用目标日及之前数据：给未来日塞极端值不应改变结果。"""
    df = _df()
    monkeypatch.setattr(sf, "next_limit_table", lambda *a, **k: df)
    monkeypatch.setattr(sf.market, "_name_map", lambda: {})
    monkeypatch.setattr(sf.market, "_load_industry", lambda: {})
    r1 = sf.analyze("000001", date(2026, 2, 13))

    df2 = df.copy()
    future = df.iloc[-1].copy()
    future["trade_date"] = "2030-01-01"
    future["close"] = 99999.0
    future["high"] = 99999.0
    df2 = pd.concat([df2, pd.DataFrame([future])], ignore_index=True)
    monkeypatch.setattr(sf, "next_limit_table", lambda *a, **k: df2)
    r2 = sf.analyze("000001", date(2026, 2, 13))
    assert r1["overall"] == r2["overall"]


def test_unavailable_on_missing_code(monkeypatch):
    df = _df()
    monkeypatch.setattr(sf, "next_limit_table", lambda *a, **k: df)
    r = sf.analyze("999999", date(2026, 2, 13))
    assert r["available"] is False
