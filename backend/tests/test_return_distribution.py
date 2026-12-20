"""次日涨幅分布测试：区间口径、维度同档、小样本回退、接口校验。"""
from datetime import date, timedelta
from unittest.mock import patch

import numpy as np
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
        })
    return pd.DataFrame(rows)


def test_buckets_partition_and_sum_to_hundred():
    d = _fake_frame()
    buckets = rd._bucket_array(d)
    assert set(buckets) <= set(rd.BUCKETS) | {""}
    with patch.object(rd, "_sample_frame", return_value=d):
        out = rd.distribution("000001", date(2026, 7, 1), "all")
    assert out["available"]
    total = sum(b["prob_pct"] for b in out["buckets"])
    assert abs(total - 100.0) < 0.3  # 四舍五入误差
    assert out["buckets"][-1]["label"] == "封板"


def test_dimension_features_and_shrink_fallback():
    d = _fake_frame()
    # 情绪面同档样本充足（boards 分布均匀），应返回 specific feature
    with patch.object(rd, "_sample_frame", return_value=d):
        emo = rd.distribution("000001", date(2026, 7, 1), "emotion")
    assert emo["available"] and emo["dimension"] == "emotion"
    assert emo["samples"] > 0 and emo["feature"]["label"] in ("首板", "2板", "3板+")

    # 极小样本：目标日行 + 少量历史（同档不足 60），回退全样本并标记
    target_row = d[d["trade_date"] == "2026-07-01"]
    assert not target_row.empty
    tiny = pd.concat([d.head(30), target_row], ignore_index=True)
    with patch.object(rd, "_sample_frame", return_value=tiny):
        small = rd.distribution("000001", date(2026, 7, 1), "emotion", lookback_days=100)
    assert small["available"]
    assert small["shrunk"] is True
    assert "回退" in small["note"]


def test_distribution_api_validation_and_success():
    r = client.get("/api/v1/analysis/stock/return-distribution")
    assert r.status_code == 422
    r = client.get("/api/v1/analysis/stock/return-distribution",
                   params={"code": "000001", "dimension": "bad"})
    assert r.status_code == 400
    fake = {
        "available": True, "code": "000001.SZ", "date": "2026-12-18",
        "dimension": "fund", "buckets": [], "note": "ok",
    }
    with patch.object(detail_api, "_latest_data_day", return_value=date(2026, 12, 18)), \
         patch.object(detail_api.dist_module, "distribution", return_value=fake):
        r = client.get("/api/v1/analysis/stock/return-distribution",
                       params={"code": "000001", "dimension": "fund"})
    assert r.status_code == 200 and r.json()["dimension"] == "fund"


def test_bucket_helpers_boundaries():
    assert rd._fund_bucket(0.5) == "缩量"
    assert rd._fund_bucket(1.2) == "温和"
    assert rd._fund_bucket(2.0) == "放量"
    assert rd._fund_bucket(4.0) == "巨量"
    assert rd._emotion_bucket(1) == "首板"
    assert rd._emotion_bucket(2) == "2板"
    assert rd._emotion_bucket(5) == "3板+"
