"""次日涨幅分布测试：涨跌分区、维度组合、小样本回退、接口校验。"""
from datetime import date, timedelta
from unittest.mock import patch

import pandas as pd
import pytest
from fastapi.testclient import TestClient

from backend.app.core.analysis import return_distribution as rd
from backend.app.api.v1 import stock_detail as detail_api
from backend.app.main import app

client = TestClient(app)


def _fake_frame(n_per_stock: int = 200) -> pd.DataFrame:
    """合成历史日线：次日涨幅与封板标记自洽。"""
    rows = []
    base = date(2026, 1, 1)
    for i in range(n_per_stock):
        day = base + timedelta(days=i)
        pct = float(i % 20 - 5)  # -5% ~ 14%
        rows.append({
            "ts_code": "000001.SZ", "trade_date": day.isoformat(),
            "pct_chg": pct, "next_sealed": i % 30 == 0,
            "next_pct": pct, "pct5": float(i % 25 - 5),
            "vol_ratio": 1.0 + (i % 5) * 0.4,
            "boards": (i % 4) + 1, "one_word": False, "t_word": False,
            "sealed_up": True, "touch_up": True,
            "sealed_down": False, "touch_down": False,
        })
    return pd.DataFrame(rows)


def _two_stock_frame() -> pd.DataFrame:
    """同状态下两只票历史结局差异明显，用于验证个股视角不再千股一面。"""
    rows = []
    base = date(2026, 1, 1)
    for code in ("000001.SZ", "000002.SZ"):
        for i in range(200):
            day = base + timedelta(days=i)
            if code == "000001.SZ":
                next_pct = [12.0, 6.0, 1.0, -2.0][i % 4]
                next_sealed = i % 4 == 0
            else:
                next_pct = [-5.0, -1.0, 2.0, -10.0][i % 4]
                next_sealed = False
            rows.append({
                "ts_code": code, "trade_date": day.isoformat(),
                "pct_chg": 9.9, "next_pct": next_pct, "next_sealed": next_sealed,
                "vol_ratio": 1.2, "pct5": 5.0, "boards": 1,
                "sealed_up": True, "touch_up": True,
                "sealed_down": False, "touch_down": False,
            })
    return pd.DataFrame(rows)


def test_stock_scope_differs_by_stock_and_market_scope_is_baseline():
    d = _two_stock_frame()
    with patch.object(rd, "_sample_frame", return_value=d):
        s1 = rd.distribution("000001", date(2026, 7, 1), [], scope="stock")
        s2 = rd.distribution("000002", date(2026, 7, 1), [], scope="stock")
        m1 = rd.distribution("000001", date(2026, 7, 1), [], scope="market")
        m2 = rd.distribution("000002", date(2026, 7, 1), [], scope="market")
    assert s1["scope_label"] == "个股历史" and s1["smoothed"] is True
    assert s1["stock_samples"] == s2["stock_samples"] > 0
    assert s1["up"]["prob_pct"] > m1["up"]["prob_pct"] > s2["up"]["prob_pct"]
    # 市场基准口径下同状态股票必然相同，这正是用户看到的 58.5% 来源
    assert m1["up"]["prob_pct"] == m2["up"]["prob_pct"]
    assert m1["up"]["prob_pct"] == m1["up"]["base_pct"]


def test_buckets_partition_and_up_down_sum():
    d = _fake_frame()
    buckets = rd._bucket_array(d)
    assert set(buckets) <= set(rd.BUCKETS) | {""}
    with patch.object(rd, "_sample_frame", return_value=d):
        out = rd.distribution("000001", date(2026, 7, 1), [])
    assert out["available"]
    up, down = out["up"], out["down"]
    assert abs(up["prob_pct"] + down["prob_pct"] - 100.0) < 0.3  # 四舍五入误差
    assert abs(sum(b["prob_pct"] for b in up["buckets"]) - up["prob_pct"]) < 0.2
    assert abs(sum(b["prob_pct"] for b in down["buckets"]) - down["prob_pct"]) < 0.2
    assert up["buckets"][-1]["label"] == "封板"
    assert down["buckets"][-1]["label"] == "9%+跌停"


def test_same_state_context_filters_history():
    """目标股当日封板/炸板时，样本只取同状态历史，不用全市场 50/50 基准。"""
    d = _fake_frame()
    d["sealed_up"] = [i % 10 < 8 for i in range(len(d))]
    d["touch_up"] = True
    target = d[d["trade_date"] == "2026-07-01"].iloc[0]  # i=181, 封板
    assert bool(target["sealed_up"])
    with patch.object(rd, "_sample_frame", return_value=d):
        sealed = rd.distribution("000001", date(2026, 7, 1), [])
    assert sealed["context"] == "limit_up"
    assert sealed["context_label"] == "涨停封板"
    assert sealed["samples"] == sealed["total_samples"] < len(d)
    assert "同状态真实样本" in sealed["note"]

    broken_day = d[d["trade_date"] == "2026-07-08"].iloc[0]  # i=188, 炸板
    assert not bool(broken_day["sealed_up"]) and bool(broken_day["touch_up"])
    with patch.object(rd, "_sample_frame", return_value=d):
        broken = rd.distribution("000001", date(2026, 7, 8), [])
    assert broken["context"] == "broken_up"
    assert broken["total_samples"] < sealed["total_samples"]


def _stock_dim_frame() -> pd.DataFrame:
    """同一只票：资金面档位与次日结局强相关，技术面不区分，验证维度切换产生差异。"""
    rows = []
    base = date(2026, 1, 1)
    for i in range(61):  # 60 例历史 + 1 例目标日
        vol = 2.0 if i % 2 == 0 else 1.0  # 放量 / 温和
        up = i % 2 == 0
        rows.append({
            "ts_code": "000001.SZ", "trade_date": (base + timedelta(days=i)).isoformat(),
            "pct_chg": 9.9, "next_pct": 12.0 if up else -3.0,
            "next_sealed": up, "vol_ratio": vol, "pct5": 10.0, "boards": 1,
            "one_word": False, "t_word": False, "sealed_up": True, "touch_up": True,
            "sealed_down": False, "touch_down": False,
        })
    return pd.DataFrame(rows)


def test_stock_scope_dimensions_change_distribution():
    """个股视角下资金面/技术面必须按个股历史同档重算，不能都回退成同一个数。"""
    d = _stock_dim_frame()
    day = date(2026, 3, 2)
    with patch.object(rd, "_sample_frame", return_value=d):
        plain = rd.distribution("000001", day, [])
        fund = rd.distribution("000001", day, ["fund"])
        tech = rd.distribution("000001", day, ["tech"])
        combo = rd.distribution("000001", day, ["fund", "tech"])
    assert plain["stock_samples"] == 60
    assert fund["smoothed"] and fund["shrunk"] is False
    assert fund["samples"] == 30  # 放量同档 30 例，不再被 60 例门槛回退
    assert tech["samples"] == 60
    assert fund["up"]["prob_pct"] > plain["up"]["prob_pct"] + 10
    assert fund["up"]["prob_pct"] > tech["up"]["prob_pct"] + 10
    assert combo["samples"] <= fund["samples"]


def test_dimension_combos_and_relax_fallback():
    d = _fake_frame()
    with patch.object(rd, "_sample_frame", return_value=d):
        single = rd.distribution("000001", date(2026, 7, 1), ["emotion"])
        combo = rd.distribution("000001", date(2026, 7, 1), ["emotion", "fund"])
        all_dims = rd.distribution("000001", date(2026, 7, 1), ["emotion", "fund", "tech"])
    # 组合是 AND 筛选：样本单调不增
    assert all_dims["samples"] <= combo["samples"] <= single["samples"]
    assert combo["dimension_label"] == "情绪面 + 资金面"
    assert len(combo["features"]) == 2
    assert len(all_dims["features"]) == 3

    # 市场基准口径极小样本：目标日行 + 少量历史（组合不足 60），逐级放宽后回退全样本
    target_row = d[d["trade_date"] == "2026-07-01"]
    assert not target_row.empty
    tiny = pd.concat([d.head(30), target_row], ignore_index=True)
    with patch.object(rd, "_sample_frame", return_value=tiny):
        small = rd.distribution("000001", date(2026, 7, 1), ["emotion", "fund"],
                                scope="market", lookback_days=100)
    assert small["available"] and small["shrunk"] is True
    assert "回退" in small["note"]


def test_api_validation_and_dimensions_param():
    r = client.get("/api/v1/analysis/stock/return-distribution")
    assert r.status_code == 422
    r = client.get("/api/v1/analysis/stock/return-distribution",
                   params={"code": "000001", "dimensions": "bad"})
    assert r.status_code == 400
    r = client.get("/api/v1/analysis/stock/return-distribution",
                   params={"code": "000001", "scope": "bad"})
    assert r.status_code == 400
    fake = {
        "available": True, "code": "000001.SZ", "date": "2026-12-18",
        "dimensions": ["fund", "tech"], "buckets": [], "note": "ok",
    }
    with patch.object(detail_api, "_latest_data_day", return_value=date(2026, 12, 18)), \
         patch.object(detail_api.dist_module, "distribution", return_value=fake) as mock:
        r = client.get("/api/v1/analysis/stock/return-distribution",
                       params={"code": "000001", "dimensions": "fund,tech"})
    assert r.status_code == 200 and r.json()["dimensions"] == ["fund", "tech"]
    assert mock.call_args.args[2] == ["fund", "tech"]
    assert mock.call_args.kwargs["scope"] == "stock"


def test_bucket_helpers_boundaries():
    assert rd._fund_bucket(0.5) == "缩量"
    assert rd._fund_bucket(1.2) == "温和"
    assert rd._fund_bucket(2.0) == "放量"
    assert rd._fund_bucket(4.0) == "巨量"
    assert rd._emotion_bucket(1) == "首板"
    assert rd._emotion_bucket(2) == "2板"
    assert rd._emotion_bucket(5) == "3板+"
