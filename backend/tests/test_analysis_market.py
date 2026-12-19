"""涨停/连板与板块龙头衍生逻辑测试：注入假日线，不读真实文件。"""

from datetime import date
from unittest.mock import patch

import pandas as pd
from fastapi.testclient import TestClient

from backend.app.core.analysis import market
from backend.app.main import app

client = TestClient(app)


def frame_for(day: date, rows: list[dict]) -> pd.DataFrame:
    base = {"open": 10.0, "high": 10.0, "low": 9.0, "close": 10.0,
            "pre_close": 9.0, "change": 1.0, "pct_chg": 11.11,
            "vol": 1000.0, "amount": 10000.0}
    records = []
    for row in rows:
        rec = dict(base)
        rec.update(row)
        rec["trade_date"] = day
        records.append(rec)
    return pd.DataFrame(records)


def test_limit_threshold_by_board():
    assert market._limit_threshold("000001.SZ") == 9.8
    assert market._limit_threshold("600000.SH") == 9.8
    assert market._limit_threshold("300001.SZ") == 19.8
    assert market._limit_threshold("688001.SH") == 19.8
    assert market._limit_threshold("430001.BJ") == 29.8
    assert market._limit_threshold("000001.SZ", "ST某某") == 4.8


def test_is_limit_up_requires_sealed():
    # 涨幅达标即算涨停候选；封板判断（close==high）在 limitup_list 里做
    assert market._is_limit_up(10.0, "000001.SZ")
    assert not market._is_limit_up(8.0, "000001.SZ")
    assert market._is_limit_up(20.0, "300001.SZ")
    assert not market._is_limit_up(15.0, "300001.SZ")


def test_limitup_list_detects_sealed_and_boards():
    day = date(2025, 3, 3)
    prev = date(2025, 2, 28)
    today = frame_for(day, [
        {"ts_code": "000001.SZ", "pct_chg": 10.0, "close": 10.0, "high": 10.0, "amount": 500000},
        {"ts_code": "000002.SZ", "pct_chg": 10.01, "close": 10.0, "high": 10.2, "amount": 900000},  # 未封板
        {"ts_code": "000003.SZ", "pct_chg": 4.0},
    ])
    history = frame_for(prev, [
        {"ts_code": "000001.SZ", "pct_chg": 10.0, "close": 9.0, "high": 9.0},
    ])

    def fake_frame(d):
        return today if d == day else (history if d == prev else pd.DataFrame())

    with patch.object(market, "_day_frame", side_effect=fake_frame), \
         patch.object(market, "_trading_days_around", return_value=[day, prev]), \
         patch.object(market, "_load_industry", return_value={"000001.SZ": "银行"}), \
         patch.object(market, "_name_map", return_value={"000001.SZ": "测试A"}):
        result = market.limitup_list(day)

    assert result["count"] == 1  # 只有 000001 封板
    item = result["items"][0]
    assert item["ts_code"] == "000001.SZ"
    assert item["boards"] == 2  # 昨日也涨停
    assert item["first_limit_day"] == prev.isoformat()
    assert item["industry"] == "银行"


def test_leaders_list_groups_by_industry():
    day = date(2025, 3, 3)
    df = frame_for(day, [
        {"ts_code": "000001.SZ", "pct_chg": 9.0, "amount": 100000},
        {"ts_code": "000002.SZ", "pct_chg": 5.0, "amount": 200000},
        {"ts_code": "000003.SZ", "pct_chg": 1.0},
        {"ts_code": "600001.SH", "pct_chg": 8.0},
        {"ts_code": "600002.SH", "pct_chg": 7.0},
        {"ts_code": "600003.SH", "pct_chg": 6.0},
    ])
    industries = {
        "000001.SZ": "银行", "000002.SZ": "银行", "000003.SZ": "银行",
        "600001.SH": "医药", "600002.SH": "医药", "600003.SH": "医药",
    }
    with patch.object(market, "_day_frame", return_value=df), \
         patch.object(market, "_load_industry", return_value=industries), \
         patch.object(market, "_name_map", return_value={"000001.SZ": "龙头A"}):
        result = market.leaders_list(day)

    assert result["count"] == 2
    # 按行业均涨幅排序：医药 (8+7+6)/3=7.0 > 银行 (9+5+1)/3=5.0
    assert result["sectors"][0]["industry"] == "医药"
    assert result["sectors"][0]["leader"]["ts_code"] == "600001.SH"
    assert result["sectors"][0]["avg_pct_chg"] == 7.0
    bank = next(s for s in result["sectors"] if s["industry"] == "银行")
    assert bank["leader"]["ts_code"] == "000001.SZ"
    assert bank["avg_pct_chg"] == 5.0


def test_api_defaults_to_latest_day():
    """不传 day 时应回退到最近数据日，不再报 NameError。"""
    with patch("backend.app.api.v1.analysis._latest_data_day", return_value=date(2026, 12, 18)), \
         patch.object(market, "limitup_list", return_value={"date": "2026-12-18", "count": 0, "items": [], "note": ""}), \
         patch.object(market, "leaders_list", return_value={"date": "2026-12-18", "count": 0, "sectors": [], "note": ""}):
        r1 = client.get("/api/v1/analysis/market/limitup")
        r2 = client.get("/api/v1/analysis/market/leaders")
    assert r1.status_code == 200 and r1.json()["date"] == "2026-12-18"
    assert r2.status_code == 200 and r2.json()["date"] == "2026-12-18"
