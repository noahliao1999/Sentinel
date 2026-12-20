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
        # pre_close=9 → 涨停价 9.9，收盘=最高=9.9 才算封板
        {"ts_code": "000001.SZ", "pre_close": 9.0, "pct_chg": 10.0, "close": 9.9, "open": 9.9, "high": 9.9, "low": 9.5, "amount": 500000},
        # 最高触及 9.9 但收 9.5：触板未封
        {"ts_code": "000002.SZ", "pre_close": 9.0, "pct_chg": 5.56, "close": 9.5, "open": 9.0, "high": 9.9, "low": 9.0, "amount": 900000},
        {"ts_code": "000003.SZ", "pct_chg": 4.0},
    ])
    history = frame_for(prev, [
        {"ts_code": "000001.SZ", "pre_close": 8.18, "pct_chg": 10.0, "close": 9.0, "open": 9.0, "high": 9.0, "low": 8.5},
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


def test_leaders_list_includes_sector_strength_fields():
    """龙头榜附板块涨停家数/连板高度/5日强度/龙头连板，全部真实日线衍生。"""
    day = date(2025, 3, 3)
    prev = date(2025, 2, 28)
    today = frame_for(day, [
        {"ts_code": "000001.SZ", "pre_close": 9.0, "pct_chg": 10.0, "close": 9.9, "open": 9.9, "high": 9.9, "low": 9.5},  # 封板（龙头）
        {"ts_code": "000002.SZ", "pre_close": 9.0, "pct_chg": 10.0, "close": 9.9, "open": 9.9, "high": 9.9, "low": 9.5},  # 封板
        {"ts_code": "000003.SZ", "pre_close": 9.0, "pct_chg": 5.56, "close": 9.5, "open": 9.0, "high": 9.9, "low": 9.0},  # 触板未封
        {"ts_code": "600001.SH", "pct_chg": 2.0, "close": 9.5},
        {"ts_code": "600002.SH", "pct_chg": 1.0, "close": 9.5},
        {"ts_code": "600003.SH", "pct_chg": 0.5, "close": 9.5},
    ])
    history = frame_for(prev, [
        {"ts_code": "000001.SZ", "pre_close": 8.18, "pct_chg": 10.0, "close": 9.0, "open": 9.0, "high": 9.0, "low": 8.5},
    ])
    industries = {
        "000001.SZ": "银行", "000002.SZ": "银行", "000003.SZ": "银行",
        "600001.SH": "医药", "600002.SH": "医药", "600003.SH": "医药",
    }
    # 5 个交易日前（2/24）作为 5 日涨幅基准；当天银行也领涨
    base = frame_for(date(2025, 2, 24), [
        {"ts_code": "000001.SZ", "close": 8.0, "pct_chg": 3.0},
        {"ts_code": "000002.SZ", "close": 8.0, "pct_chg": 2.0},
        {"ts_code": "000003.SZ", "close": 8.0, "pct_chg": 1.0},
        {"ts_code": "600001.SH", "close": 10.0, "pct_chg": -1.0},
        {"ts_code": "600002.SH", "close": 10.0, "pct_chg": -2.0},
        {"ts_code": "600003.SH", "close": 10.0, "pct_chg": -3.0},
    ])
    frames = {day: today, prev: history, date(2025, 2, 24): base}
    for d in [date(2025, 2, 25), date(2025, 2, 26), date(2025, 2, 27)]:
        frames[d] = frame_for(d, [
            {"ts_code": "000001.SZ", "pct_chg": 3.0},
            {"ts_code": "000002.SZ", "pct_chg": 2.0},
            {"ts_code": "000003.SZ", "pct_chg": 1.0},
            {"ts_code": "600001.SH", "pct_chg": -1.0},
            {"ts_code": "600002.SH", "pct_chg": -2.0},
            {"ts_code": "600003.SH", "pct_chg": -3.0},
        ])

    with patch.object(market, "_day_frame", side_effect=lambda d: frames.get(d, pd.DataFrame())), \
         patch.object(market, "_trading_days_around", return_value=[day, prev, date(2025, 2, 27), date(2025, 2, 26), date(2025, 2, 25), date(2025, 2, 24), date(2025, 2, 21)]), \
         patch.object(market, "_load_industry", return_value=industries), \
         patch.object(market, "_name_map", return_value={}):
        result = market.leaders_list(day)

    bank = next(s for s in result["sectors"] if s["industry"] == "银行")
    assert bank["limit_up_count"] == 3   # 两只封板 + 一只触板未封
    assert bank["sealed_count"] == 2
    assert bank["boards_max"] == 2       # 000001 昨日也封板（二连板）
    assert bank["leader"]["ts_code"] == "000001.SZ"
    assert bank["leader"]["boards"] == 2
    # 5 日涨幅：银行 8→10 = +25%；医药 10→~1.17 = 跌
    assert bank["pct_5d"] == 22.08   # 8→9.9（涨停价 9.9）
    assert next(s for s in result["sectors"] if s["industry"] == "医药")["pct_5d"] < 0
    assert bank["hot_days_5d"] == 4      # 近5个交易日里有4天银行排前5（2/24~2/27）
    assert "连板" in result["note"]


def test_limitup_list_reports_broken_and_max_board():
    day = date(2025, 3, 3)
    today = frame_for(day, [
        {"ts_code": "000001.SZ", "pre_close": 9.0, "pct_chg": 10.0, "close": 9.9, "open": 9.9, "high": 9.9, "low": 9.5},
        {"ts_code": "000002.SZ", "pre_close": 9.0, "pct_chg": 5.56, "close": 9.5, "open": 9.0, "high": 9.9, "low": 9.0},  # 炸板
    ])
    with patch.object(market, "_day_frame", return_value=today), \
         patch.object(market, "_trading_days_around", return_value=[day]), \
         patch.object(market, "_load_industry", return_value={}), \
         patch.object(market, "_name_map", return_value={}):
        result = market.limitup_list(day)
    assert result["count"] == 1
    assert result["limit_up_total"] == 2
    assert result["broken_count"] == 1 and result["broken_rate"] == 50.0
    assert result["max_board"] == 1


def test_latest_quotes_returns_close_and_pct():
    day = date(2025, 3, 3)
    df = frame_for(day, [
        {"ts_code": "000001.SZ", "close": 12.34, "pct_chg": 2.5},
        {"ts_code": "600000.SH", "close": 8.0, "pct_chg": -1.0},
    ])
    with patch.object(market, "available_trading_days", return_value=["2025-02-28", "2025-03-03"]), \
         patch.object(market, "_day_frame", return_value=df), \
         patch.object(market, "_name_map", return_value={"000001.SZ": "平安银行"}):
        out = market.latest_quotes(["000001.SZ", "999999.SZ"])
    assert out["date"] == "2025-03-03"
    assert set(out["items"]) == {"000001.SZ"}
    assert out["items"]["000001.SZ"]["close"] == 12.34
    assert out["items"]["000001.SZ"]["pct_chg"] == 2.5
    assert out["items"]["000001.SZ"]["name"] == "平安银行"
    assert "非实时" in out["note"]


def test_latest_quotes_accepts_bare_code():
    day = date(2025, 3, 3)
    df = frame_for(day, [
        {"ts_code": "000001.SZ", "close": 12.34, "pct_chg": 2.5},
    ])
    with patch.object(market, "available_trading_days", return_value=["2025-03-03"]), \
         patch.object(market, "_day_frame", return_value=df), \
         patch.object(market, "_name_map", return_value={"000001.SZ": "平安银行"}):
        out = market.latest_quotes(["000001"])
    assert out["items"]["000001"]["close"] == 12.34
    assert out["items"]["000001"]["name"] == "平安银行"


def test_quotes_api_requires_codes():
    r = client.get("/api/v1/analysis/market/quotes")
    assert r.status_code == 400
    r2 = client.get("/api/v1/analysis/market/watch")
    assert r2.status_code == 400


def test_watch_quotes_computes_ma_drawdown_and_limit_status():
    rows = []
    base_day = date(2025, 3, 3)
    prev2 = None
    for i in range(25):
        d = date.fromordinal(base_day.toordinal() + i)
        # 000001.SZ：24 天横盘 10 元，最后一天涨停封板到 11 元
        close = 10.0 if i < 24 else 11.0
        pct = 0.0 if i < 24 else 10.0
        rows.append({"ts_code": "000001.SZ", "trade_date": str(d),
                     "open": 10.0, "high": close, "low": 9.8,
                     "close": close, "pct_chg": pct})
        # 600000.SH：前 10 天 20 元，之后跌到 9.5 元横盘（跌破 MA20、20 日回撤 >50%）
        c2 = 20.0 if i < 10 else 9.5
        pct2 = 0.0 if prev2 is None else (c2 / prev2 - 1) * 100
        prev2 = c2
        rows.append({"ts_code": "600000.SH", "trade_date": str(d),
                     "open": c2, "high": c2, "low": c2 - 0.1,
                     "close": c2, "pct_chg": pct2})
    df = pd.DataFrame(rows)

    class FakeService:
        def daily(self, start, end):
            return df

    with patch.object(market, "available_trading_days", return_value=["2025-03-03", "2025-03-27"]), \
         patch.object(market, "DataService", return_value=FakeService()), \
         patch.object(market, "_name_map", return_value={"000001.SZ": "平安银行"}):
        out = market.watch_quotes(["000001", "600000.SH"], day=date(2025, 3, 27))

    assert out["date"] == "2025-03-27"
    a = out["items"]["000001"]
    assert a["close"] == 11.0
    assert a["limit_status"] == "涨停封板"
    assert "涨停封板" in a["signals"]
    assert a["vs_ma20_pct"] is not None and a["vs_ma20_pct"] > 0
    b = out["items"]["600000.SH"]
    assert b["close"] == 9.5
    assert b["vs_ma20_pct"] is not None and b["vs_ma20_pct"] < 0
    assert b["drawdown20_pct"] > 40
    assert any("跌破MA20" in s for s in b["signals"])
    assert any("回撤" in s for s in b["signals"])
    assert "非实时" in out["note"]
