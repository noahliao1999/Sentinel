"""预演规则验证测试：标签分组、次日结果统计、东财缓存加成与接口。"""

from datetime import date
from unittest.mock import patch

import pandas as pd
from fastapi.testclient import TestClient

from backend.app.api.v1 import analysis as analysis_api
from backend.app.core.analysis import playbook_review as pr
from backend.app.main import app

client = TestClient(app)

DAYS = ["2026-12-10", "2026-12-11", "2026-12-14", "2026-12-15"]


def _row(ts, day, close, sealed=False, touch=False, down=False, one_word=False,
         t_word=False, boards=1, open_=None):
    return {
        "ts_code": ts, "trade_date": day,
        "open": close if open_ is None else open_,
        "high": close, "low": close, "close": close,
        "pre_close": close, "pct_chg": 0.0,
        "sealed_up": sealed, "touch_up": touch or sealed, "sealed_down": down,
        "one_word": one_word, "t_word": t_word, "boards": boards,
    }


def _frame() -> pd.DataFrame:
    rows = [
        # d1 涨停：A 首板（次日 +10% 晋级，且成为 d2 涨停）；B 2 板一字（次日 +3% 炸板）
        _row("000001.SZ", DAYS[0], 10.0, sealed=True, boards=1),
        _row("000002.SZ", DAYS[0], 20.0, sealed=True, one_word=True, boards=2),
        # d2：A 晋级 2 板；B 触板炸板；C 一字首板（次日 +10% 晋级）
        _row("000001.SZ", DAYS[1], 11.0, sealed=True, boards=2),
        _row("000002.SZ", DAYS[1], 20.6, touch=True, boards=1),
        _row("300001.SZ", DAYS[1], 30.0, sealed=True, one_word=True, boards=1),
        # d3：A 次日跌停（-10%）；C 次日涨停（+10%）；当日 C 2 板、B 首板
        _row("000001.SZ", DAYS[2], 9.9, down=True, boards=1),
        _row("300001.SZ", DAYS[2], 33.0, sealed=True, boards=2),
        _row("000002.SZ", DAYS[2], 22.66, sealed=True, boards=1),
        # d4（目标日）：C 次日 -3.33%；B 次日 +1.5% 炸板；自身结果不参与验证
        _row("000002.SZ", DAYS[3], 23.0, touch=True, boards=1),
        _row("000001.SZ", DAYS[3], 9.5, boards=1),
        _row("300001.SZ", DAYS[3], 31.9, boards=1),
    ]
    return pd.DataFrame(rows)


TEMP = {
    DAYS[0]: {"available": True, "score": 40.0, "grade": "偏冷", "grade_key": "cool"},
    DAYS[1]: {"available": True, "score": 65.0, "grade": "活跃", "grade_key": "warm"},
    DAYS[2]: {"available": True, "score": 20.0, "grade": "冰点", "grade_key": "ice"},
    DAYS[3]: {"available": True, "score": 30.0, "grade": "偏冷", "grade_key": "cool"},
}


def _run(day=date(2026, 12, 15), window=20, cached=None, odds=None):
    with patch.object(pr.market, "available_trading_days", return_value=DAYS), \
         patch.object(pr, "_load_table", return_value=_frame()), \
         patch.object(pr, "_temp_map", return_value=TEMP), \
         patch.object(pr, "_odds_for_day", return_value=odds or {}), \
         patch.object(pr, "_cached_pool_items",
                      side_effect=lambda d: (cached or {}).get(d.isoformat(), {})), \
         patch.object(pr.market, "_name_map", return_value={}), \
         patch.object(pr.market, "_load_industry", return_value={}):
        return pr.review(day, window=window)


def test_review_overall_and_outcomes():
    out = _run()
    assert out["available"] is True
    assert out["days"] == 3 and out["start"] == DAYS[0] and out["end"] == DAYS[2]
    assert out["stock_days"] == 6
    overall = out["overall"]
    # 6 条次日结果：+10、+3、-10、+10、-3.33、+1.5
    assert overall["total"] == 6 and overall["quoted"] == 6
    assert overall["avg_pct"] == 1.86
    assert overall["median_pct"] == 2.25
    assert overall["red_rate"] == 66.7
    assert overall["promotion_rate"] == 33.3
    assert overall["broken_rate"] == 33.3
    assert overall["limit_down_rate"] == 16.7
    assert overall["big_drop_rate"] == 16.7
    # 目标日 d4 自身结果不参与验证（只有 3 个验证日、6 条样本）
    assert len(out["daily"]) == 3
    d1 = out["daily"][0]
    assert d1["date"] == DAYS[0] and d1["next_date"] == DAYS[1]
    assert d1["total"] == 2 and d1["avg_pct"] == 6.5
    assert d1["promotion_rate"] == 50.0
    d3 = out["daily"][2]
    assert d3["date"] == DAYS[2] and d3["next_date"] == DAYS[3]
    assert d3["avg_pct"] == -0.92 and d3["promotion_rate"] == 0.0


def test_review_dimensions_cover_all_samples():
    out = _run()
    dims = {d["key"]: d for d in out["dimensions"]}
    assert list(dims) == ["bias", "setup", "seal_grade", "boards", "temperature"]
    for key in ("bias", "setup", "boards", "temperature"):
        total = sum(g["total"] for g in dims[key]["groups"])
        assert total == 6, (key, total)
    # 历史日无东财字段：仅一字板计强封，其余不计
    grade_groups = {g["key"]: g for g in dims["seal_grade"]["groups"]}
    assert set(grade_groups) <= {"strong", "normal", "weak"}
    assert grade_groups["strong"]["total"] == 2  # B 在 d1、C 在 d2 为一字板
    # 优先级分组只含固定三档，样本不足时结论为 insufficient
    bias_keys = [g["key"] for g in dims["bias"]["groups"]]
    assert set(bias_keys) <= {"focus", "watch", "avoid"}
    assert out["summary"]["verdict_key"] == "insufficient"
    assert "样本仍偏少" in out["summary"]["verdict"]
    assert "不构成投资建议" in out["note"]


def test_review_uses_eastmoney_cache_for_seal_grade():
    cached = {
        DAYS[0]: {
            "000001": {
                "code": "000001", "ts_code": "000001.SZ", "name": "甲",
                "industry": "元器件", "boards": 1, "one_word": False,
                "t_word": False, "open_times": 0, "first_time": "09:35:00",
                "last_time": "09:35:00", "fund_wan": 20000.0,
                "float_mv_yi": 100.0, "amount_wan": 50000.0,
            }
        }
    }
    out = _run(cached=cached)
    dims = {d["key"]: d for d in out["dimensions"]}
    grades = {g["key"]: g for g in dims["seal_grade"]["groups"]}
    assert grades["strong"]["total"] == 3  # 两只一字 + A 东财封单比 2%
    assert grades["strong"]["avg_pct"] is not None
    # 其余 3 只无东财字段，不计入封板强度
    assert sum(g["total"] for g in dims["seal_grade"]["groups"]) == 3


def test_review_insufficient_days():
    with patch.object(pr.market, "available_trading_days", return_value=["2026-12-15"]), \
         patch.object(pr, "_load_table",
                      return_value=_frame()[_frame()["trade_date"] == "2026-12-15"]):
        out = pr.review(date(2026, 12, 15), window=5)
    assert out["available"] is False
    assert "至少需要两个交易日" in out["note"]


def test_outcome_fields():
    nrow = {"open": 10.5, "close": 11.0, "sealed_up": True, "touch_up": True,
            "sealed_down": False}
    out = pr._outcome(10.0, nrow)
    assert round(out["pct"], 2) == 10.0 and round(out["open_pct"], 2) == 5.0
    assert out["promo"] is True and out["broken"] is False
    broken = pr._outcome(10.0, {"open": 10.0, "close": 10.2, "sealed_up": False,
                                "touch_up": True, "sealed_down": False})
    assert broken["broken"] is True and broken["promo"] is False
    assert broken["big_drop"] is False
    bad = pr._outcome(10.0, {"open": 9.5, "close": 9.4, "sealed_up": False,
                             "touch_up": False, "sealed_down": True})
    assert bad["limit_down"] is True and bad["big_drop"] is True
    assert pr._outcome(None, nrow) is None
    assert pr._outcome(10.0, None) is None


def test_buckets_for_prev_day_promotion():
    prev_df = pd.DataFrame(
        [
            {"sealed_up": True, "boards": 1},
            {"sealed_up": True, "boards": 1},
            {"sealed_up": True, "boards": 2},
            {"sealed_up": False, "boards": 1},
        ],
        index=["A", "B", "C", "D"],
    )
    today_df = pd.DataFrame(
        [{"sealed_up": True}, {"sealed_up": False}, {"sealed_up": True}],
        index=["A", "B", "C"],
    )
    out = pr._buckets_for(prev_df, today_df)
    assert out["1"]["total"] == 2 and out["1"]["promotion_rate"] == 50.0
    assert out["2"]["total"] == 1 and out["2"]["promotion_rate"] == 100.0
    assert pr._buckets_for(None, today_df) == {}


def test_review_api_endpoint_and_window_clamp():
    analysis_api._limitup_review_cached.cache_clear()
    sample = {"available": True, "date": "2026-12-18", "days": 20,
              "dimensions": [], "daily": [], "summary": {}, "note": "验证说明"}
    with patch.object(analysis_api.playbook_review, "review", return_value=sample) as m, \
         patch.object(analysis_api, "_latest_data_day", return_value=date(2026, 12, 18)):
        r = client.get("/api/v1/analysis/market/limitup-review?day=2026-12-18&window=100")
        assert r.status_code == 200
        assert r.json()["days"] == 20
        assert m.call_args.kwargs["window"] == 40  # 超出范围截断到 40
        r = client.get("/api/v1/analysis/market/limitup-review?day=2026-12-18&window=1")
        assert m.call_args.kwargs["window"] == 5
    analysis_api._limitup_review_cached.cache_clear()
