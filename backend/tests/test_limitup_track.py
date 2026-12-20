"""昨日涨停今日追踪测试：状态判定、均值/红盘率/晋级率口径与历史序列。"""

from datetime import date
from unittest.mock import patch

import pandas as pd
from fastapi.testclient import TestClient

from backend.app.api.v1 import analysis as analysis_api
from backend.app.core.analysis import limitup_track
from backend.app.main import app

client = TestClient(app)


def _frame(rows: list[dict]) -> pd.DataFrame:
    base = {"trade_date": date(2026, 12, 18), "open": 10.0, "high": 10.0,
            "low": 10.0, "close": 10.0, "pre_close": 10.0, "pct_chg": 0.0,
            "amount": 10000.0}
    records = []
    for r in rows:
        rec = dict(base)
        rec.update(r)
        records.append(rec)
    return pd.DataFrame(records)


def test_track_summary_and_status():
    day = date(2026, 12, 18)
    prev = date(2026, 12, 17)
    prev2 = date(2026, 12, 16)

    today = _frame([
        # A 昨日2板，今日继续封板 → 晋级3板
        {"ts_code": "000001.SZ", "pre_close": 10.0, "open": 10.95, "high": 11.0,
         "low": 10.9, "close": 11.0, "pct_chg": 10.0, "amount": 20000.0},
        # B 昨日首板，今日触板未封 → 炸板
        {"ts_code": "000002.SZ", "pre_close": 10.0, "open": 10.2, "high": 11.0,
         "low": 10.1, "close": 10.5, "pct_chg": 5.0, "amount": 15000.0},
        # C 昨日首板，今日跌停封死 → 跌停
        {"ts_code": "000003.SZ", "pre_close": 10.0, "open": 9.5, "high": 9.8,
         "low": 9.0, "close": 9.0, "pct_chg": -10.0, "amount": 9000.0},
        # E 昨日首板，今日普通红盘
        {"ts_code": "000005.SZ", "pre_close": 10.0, "open": 10.1, "high": 10.3,
         "low": 9.9, "close": 10.2, "pct_chg": 2.0, "amount": 11000.0},
    ])
    previous = _frame([
        {"ts_code": "000001.SZ", "close": 11.0, "high": 11.0, "low": 10.0,
         "open": 10.5, "pre_close": 10.0, "pct_chg": 10.0},
    ])

    pool = {
        "date": prev.isoformat(),
        "source": "eastmoney",
        "limit_up": [
            {"code": "000001", "ts_code": "000001.SZ", "name": "甲", "boards": 2,
             "one_word": False, "t_word": False, "open_times": 1, "industry": "测试"},
            {"code": "000002", "ts_code": "000002.SZ", "name": "乙", "boards": 1,
             "one_word": True, "t_word": False, "open_times": 0, "industry": "测试"},
            {"code": "000003", "ts_code": "000003.SZ", "name": "丙", "boards": 1,
             "one_word": False, "t_word": False, "open_times": 0, "industry": "测试"},
            {"code": "000004", "ts_code": "000004.SZ", "name": "丁", "boards": 1,
             "one_word": False, "t_word": False, "open_times": 0, "industry": "测试"},
            {"code": "000005", "ts_code": "000005.SZ", "name": "戊", "boards": 1,
             "one_word": False, "t_word": False, "open_times": 0, "industry": "测试"},
        ],
    }

    def fake_frame(d):
        if d == day:
            return today
        if d == prev:
            return previous
        return pd.DataFrame()

    with patch.object(limitup_track.market, "available_trading_days",
                      return_value=[prev2.isoformat(), prev.isoformat(), day.isoformat()]), \
         patch.object(limitup_track.market, "_day_frame", side_effect=fake_frame), \
         patch.object(limitup_track.market, "_name_map", return_value={}), \
         patch.object(limitup_track.market, "_load_industry", return_value={}), \
         patch.object(limitup_track.market, "_sealed_codes_cached",
                      return_value=frozenset({"000001.SZ"})), \
         patch.object(limitup_track.limit_pools, "pools", return_value=pool) as pools_call:
        out = limitup_track.track(day, history=5)

    pools_call.assert_called_once_with(prev, refresh=False)
    assert out["available"] and out["date"] == "2026-12-18" and out["prev_date"] == "2026-12-17"
    assert out["source"] == "eastmoney" and out["from_eastmoney"]
    s = out["summary"]
    assert s["total"] == 5 and s["traded"] == 4 and s["suspended"] == 1
    assert s["avg_pct"] == 1.75
    assert s["median_pct"] == 3.5
    assert s["red_count"] == 3 and s["red_rate"] == 75.0  # 含晋级/炸板中收红
    assert s["promoted_count"] == 1 and s["promotion_rate"] == 20.0
    assert s["broken_count"] == 1 and s["broken_rate"] == 20.0
    assert s["limit_down_count"] == 1 and s["limit_down_rate"] == 20.0
    assert s["big_drop_count"] == 1 and s["big_drop_rate"] == 25.0
    assert s["avg_open_pct"] == 1.88

    by_code = {x["code"]: x for x in out["items"]}
    assert by_code["000001"]["status"] == "promoted"
    assert by_code["000001"]["status_label"] == "晋级3板"
    assert by_code["000001"]["next_boards"] == 3
    assert by_code["000001"]["yesterday_type"] == "回封"
    assert by_code["000002"]["status"] == "broken" and by_code["000002"]["yesterday_type"] == "一字板"
    assert by_code["000003"]["status"] == "limit_down"
    assert by_code["000004"]["status"] == "suspended" and by_code["000004"]["today_pct"] is None
    assert by_code["000005"]["status"] == "up"
    # 排序：昨日连板数降序（2 板在前）
    assert out["items"][0]["code"] == "000001"

    # 分梯队/分封板类型拆解：首板 4 只（3 只有行情），2 板 1 只晋级
    bd = out["breakdown"]
    assert bd["boards"][0]["key"] == "1" and bd["boards"][0]["label"] == "首板"
    first = bd["boards"][0]
    assert first["total"] == 4 and first["traded"] == 3
    assert first["promoted_count"] == 0 and first["promotion_rate"] == 0.0
    assert first["avg_pct"] == -1.0 and first["red_rate"] == 66.7
    assert first["broken_count"] == 1
    second = bd["boards"][1]
    assert second["key"] == "2" and second["total"] == 1
    assert second["promoted_count"] == 1 and second["promotion_rate"] == 100.0
    assert second["avg_pct"] == 10.0 and second["avg_open_pct"] == 9.5
    types = {t["key"]: t for t in bd["types"]}
    assert types["one_word"]["total"] == 1 and types["one_word"]["broken_count"] == 1
    assert types["resume"]["total"] == 1 and types["resume"]["promotion_rate"] == 100.0
    assert types["normal"]["total"] == 3 and types["normal"]["avg_pct"] == -4.0
    assert types["normal"]["red_rate"] == 50.0

    # 历史序列：目标日沿用详情口径，历史日按本地封板近似
    assert len(out["history"]) == 2
    assert out["history"][0]["day"] == "2026-12-18"
    assert out["history"][0]["total"] == 5 and out["history"][0]["avg_pct"] == 1.75
    assert out["history"][1]["day"] == "2026-12-17"
    assert out["history"][1]["prev_day"] == "2026-12-16"


def test_track_handles_no_previous_day():
    day = date(2026, 12, 18)
    with patch.object(limitup_track.market, "available_trading_days",
                      return_value=[day.isoformat()]):
        out = limitup_track.track(day, history=5)
    assert out["available"] is False
    assert "最早交易日" in out["note"]
    assert out["items"] == []


def test_track_uses_latest_available_day_when_holiday():
    prev = date(2026, 12, 17)
    day = date(2026, 12, 18)
    pool = {"source": "local_daily", "limit_up": []}
    with patch.object(limitup_track.market, "available_trading_days",
                      return_value=[prev.isoformat(), day.isoformat()]), \
         patch.object(limitup_track.market, "_day_frame", return_value=pd.DataFrame()), \
         patch.object(limitup_track.market, "_name_map", return_value={}), \
         patch.object(limitup_track.market, "_load_industry", return_value={}), \
         patch.object(limitup_track.market, "_sealed_codes_cached", return_value=frozenset()), \
         patch.object(limitup_track.limit_pools, "pools", return_value=pool):
        out = limitup_track.track(date(2026, 12, 20), history=3)
    # 周末查询回退到最近交易日 12-18，再回看 12-17
    assert out["available"] and out["date"] == "2026-12-18"
    assert out["prev_date"] == "2026-12-17"
    assert out["summary"]["total"] == 0
    assert out["summary"]["avg_pct"] is None


def test_track_api_endpoint():
    analysis_api._limitup_track_cached.cache_clear()
    sample = {
        "available": True, "date": "2026-12-18", "prev_date": "2026-12-17",
        "source": "local_daily", "summary": {"total": 1}, "items": [], "history": [],
    }
    with patch.object(analysis_api.limitup_track, "track", return_value=sample) as fn, \
         patch.object(analysis_api, "_latest_data_day", return_value=date(2026, 12, 18)):
        r = client.get("/api/v1/analysis/market/limitup-track?history=99")
        assert r.status_code == 200
        body = r.json()
        assert body["date"] == "2026-12-18"
        fn.assert_called_once_with(date(2026, 12, 18), history=30)
    analysis_api._limitup_track_cached.cache_clear()
