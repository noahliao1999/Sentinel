"""个股详情 + 次日涨停概率测试：口径一致、层次回退、防未来函数、接口。

概率必须用真实历史样本且不能偷看目标日结果，这里用合成日线注入验证统计逻辑。
"""

from datetime import date, timedelta
from unittest.mock import patch

import numpy as np
import pandas as pd
import pytest
from fastapi.testclient import TestClient

from backend.app.core.market_rules import limit_status
from backend.app.core.analysis import next_limit as nl
from backend.app.main import app

client = TestClient(app)


def _frame(rows: list[dict]) -> pd.DataFrame:
    base = {"open": 10.0, "high": 10.0, "low": 9.5, "close": 10.0,
            "pre_close": 9.1, "pct_chg": 0.0, "amount": 100000.0,
            "touch_up": False, "sealed_down": False}
    out = []
    for r in rows:
        d = dict(base)
        d.update(r)
        out.append(d)
    return pd.DataFrame(out)


def test_vectorized_flags_match_limit_status():
    """向量化封板判定必须与统一口径逐行一致（含 ST、创业、北交）。"""
    rows = [
        dict(ts_code="000001.SZ", name="", pre_close=10.0, open=11.0, high=11.0, low=10.5, close=11.0),
        dict(ts_code="300001.SZ", name="", pre_close=10.0, open=12.0, high=12.0, low=11.0, close=12.0),
        dict(ts_code="600001.SH", name="ST测试", pre_close=10.0, open=10.5, high=10.5, low=10.0, close=10.5),
        dict(ts_code="000002.SZ", name="", pre_close=10.0, open=10.0, high=11.0, low=10.0, close=10.4),
    ]
    df = _frame(rows)
    names = {r["ts_code"]: r["name"] for r in rows}
    fl = nl._flags(df, names)
    for i, r in enumerate(rows):
        st = limit_status(r["pre_close"], r["high"], r["low"], r["close"],
                          r["ts_code"], r["name"], open_price=r["open"])
        assert bool(fl["sealed_up"][i]) == bool(st["sealed_up"])
        assert bool(fl["one_word"][i]) == bool(st["one_word_up"])


def test_wilson_interval_bounds():
    lo, hi = nl._wilson(18, 20)
    assert 0 <= lo <= 90 < hi <= 100
    assert nl._wilson(0, 0) == (0.0, 100.0)


def test_odds_hierarchical_backoff_and_no_future():
    """同档样本不足时回退到连板层；目标日结局绝不进入样本。"""
    days = [date(2026, 1, 1) + timedelta(days=i) for i in range(60)]
    rows = []
    # 40 个历史封板样本：首板/普通/温和，次日封板 10/40=25%
    for i, d in enumerate(days[:40]):
        rows.append(dict(ts_code=f"{300000+i}.SZ", trade_date=d.isoformat(),
                         sealed_up=True, touch_up=True, next_sealed=(i < 10), boards=1,
                         one_word=False, t_word=False, vol_ratio=1.2,
                         pct_chg=10.0, close=11.0, open=10.1, high=11.0, low=10.0,
                         amount=100000.0))
    # 目标股：3板一字，与小样本同档（一字3板仅 2 例）→ 必须回退到「连板」
    for i in range(2):
        rows.append(dict(ts_code=f"{400000+i}.SZ", trade_date=days[41+i].isoformat(),
                         sealed_up=True, touch_up=True, next_sealed=True, boards=3,
                         one_word=True, t_word=False, vol_ratio=1.2,
                         pct_chg=10.0, close=11.0, open=11.0, high=11.0, low=11.0,
                         amount=100000.0))
    rows.append(dict(ts_code="002045.SZ", trade_date=days[-1].isoformat(),
                     sealed_up=True, touch_up=True, next_sealed=True,  # 目标日结局故意设为 True
                     boards=3, one_word=True, t_word=False, vol_ratio=1.2,
                     pct_chg=10.0, close=11.0, open=11.0, high=11.0, low=11.0,
                     amount=100000.0))
    df = pd.DataFrame(rows)
    with patch.object(nl, "_table", return_value=df):
        odds = nl._odds(df, "002045.SZ", days[-1].isoformat())
    assert odds["available"]
    # 同档只有 2 例 < MIN_SAMPLES → 回退，绝不采用 100% 的 2 例
    assert odds["level"] != "连板高度×封板形态×量能"
    # 目标日那行被排除：样本总数 = 40 + 2 = 42
    assert odds["total_samples"] == 42
    assert odds["sample_count"] >= nl.MIN_SAMPLES
    assert 0 < odds["prob_pct"] < 100
    assert odds["ci_low_pct"] <= odds["raw_rate_pct"] <= odds["ci_high_pct"]


def test_odds_batch_matches_single_and_handles_missing():
    """批量概率（打板预演用）必须与单只 _odds 逐字段一致，缺行情时降级。"""
    days = [date(2026, 1, 1) + timedelta(days=i) for i in range(50)]
    rows = []
    for i, d in enumerate(days[:40]):
        rows.append(dict(ts_code=f"{300000+i}.SZ", trade_date=d.isoformat(),
                         sealed_up=True, touch_up=True, next_sealed=(i % 2 == 0),
                         boards=1, one_word=False, t_word=False, vol_ratio=1.2,
                         pct_chg=10.0, close=11.0, open=10.1, high=11.0, low=10.0,
                         amount=100000.0))
    target = days[-1].isoformat()
    rows.append(dict(ts_code="002045.SZ", trade_date=target, sealed_up=True,
                     touch_up=True, next_sealed=True, boards=2, one_word=False,
                     t_word=False, vol_ratio=2.5, pct_chg=10.0, close=11.0,
                     open=10.1, high=11.0, low=10.0, amount=100000.0))
    rows.append(dict(ts_code="600000.SH", trade_date=target, sealed_up=True,
                     touch_up=True, next_sealed=True, boards=3, one_word=True,
                     t_word=False, vol_ratio=0.6, pct_chg=10.0, close=11.0,
                     open=11.0, high=11.0, low=11.0, amount=100000.0))
    df = pd.DataFrame(rows)
    codes = ["002045.SZ", "600000.SH", "000001.SZ"]
    batch = nl.odds_batch(df, codes, target)
    for code in codes[:2]:
        assert batch[code] == nl._odds(df, code, target)
    assert batch["000001.SZ"]["available"] is False
    assert "无本地行情" in batch["000001.SZ"]["note"]


def test_detail_accepts_bare_code_and_stats():
    days = [date(2026, 1, 1) + timedelta(days=i) for i in range(30)]
    rows = []
    for d in days:
        rows.append(dict(ts_code="000001.SZ", trade_date=d.isoformat(),
                         sealed_up=False, touch_up=False, next_sealed=False, boards=0,
                         one_word=False, t_word=False, vol_ratio=1.0,
                         pct_chg=1.0, close=10.0, open=9.9, high=10.1, low=9.8,
                         amount=100000.0))
    df = pd.DataFrame(rows)
    with patch.object(nl, "_table", return_value=df), \
         patch.object(nl.market, "_name_map", return_value={"000001.SZ": "测试A"}), \
         patch.object(nl.market, "_load_industry", return_value={"000001.SZ": "银行"}), \
         patch.object(nl, "_pool_detail", return_value={"available": False}):
        out = nl.detail("000001", days[-1])
    assert out["available"]
    assert out["code"] == "000001.SZ"
    assert out["name"] == "测试A"
    assert out["industry"] == "银行"
    assert len(out["bars"]) == 30
    assert out["stats"]["pct_5d"] is not None
    assert out["odds"]["available"] is False  # 无历史封板样本


def test_pool_detail_maps_board_item_and_degrades():
    """榜单细节并入详情：命中池子返回封板时间/封单额/统计；未命中降级。"""
    snap = {
        "source": "eastmoney", "from_eastmoney": True,
        "limit_up": [{
            "ts_code": "002045.SZ", "first_time": "09:25:00", "last_time": "09:25:00",
            "fund_wan": 3499.3, "amount_wan": 91656.4, "stat": "9天5板",
            "turnover_rate": 12.1, "open_times": 0, "boards": 3, "days": None,
            "float_mv_yi": 75.62,
        }],
        "broken_up": [], "limit_down": [], "broken_down": [],
    }
    with patch("backend.app.core.analysis.limit_pools.pools", return_value=snap):
        out = nl._pool_detail("002045.SZ", date(2026, 12, 18))
    assert out["available"] and out["pool"] == "涨停板"
    assert out["first_time"] == "09:25:00"
    assert out["fund_wan"] == 3499.3 and out["stat"] == "9天5板"
    assert out["fund_ratio_pct"] == 0.46 and out["float_mv_yi"] == 75.62
    assert out["note"] == "来自东方财富盘后榜单"

    with patch("backend.app.core.analysis.limit_pools.pools", return_value=snap):
        miss = nl._pool_detail("600000.SH", date(2026, 12, 18))
    assert miss["available"] is False

    with patch("backend.app.core.analysis.limit_pools.pools", side_effect=RuntimeError("down")):
        fail = nl._pool_detail("002045.SZ", date(2026, 12, 18))
    assert fail["available"] is False


def test_detail_api_validation():
    r = client.get("/api/v1/analysis/stock/detail")
    assert r.status_code == 422  # code 必填
    r = client.get("/api/v1/analysis/stock/detail", params={"code": "000001", "lookback": 1})
    assert r.status_code == 400
    with patch("backend.app.api.v1.stock_detail._latest_data_day", return_value=date(2026, 12, 18)), \
         patch.object(nl, "detail", return_value={"code": "000001.SZ", "available": True, "date": "2026-12-18"}):
        r = client.get("/api/v1/analysis/stock/detail", params={"code": "000001"})
    assert r.status_code == 200 and r.json()["available"]
