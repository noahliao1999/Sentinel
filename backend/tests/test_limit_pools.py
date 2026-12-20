"""打板四池测试：东财榜单解析、本地日线近似、涨跌停自适应与百分比汇总。"""

from datetime import date
from unittest.mock import patch

import pandas as pd
from fastapi.testclient import TestClient

from backend.app.core.analysis import limit_pools, market
from backend.app.core.market_rules import limit_prices
from backend.app.main import app

client = TestClient(app)


def frame_for(day: date, rows: list[dict]) -> pd.DataFrame:
    records = []
    for row in rows:
        rec = {"trade_date": day, "ts_code": "", "open": 10.0, "high": 10.0,
               "low": 9.5, "close": 10.0, "pre_close": 10.0, "pct_chg": 0.0,
               "amount": 10000.0}
        rec.update(row)
        records.append(rec)
    return pd.DataFrame(records)


def _clean_caches():
    market._sealed_codes_cached.cache_clear()
    limit_pools._sealed_down_codes_cached.cache_clear()
    limit_pools._MEM_CACHE.clear()


def test_limit_prices_by_board_and_st():
    assert limit_prices(10.0, "000001.SZ") == (11.0, 9.0)
    assert limit_prices(10.03, "600000.SH") == (11.03, 9.03)
    assert limit_prices(10.0, "300001.SZ") == (12.0, 8.0)
    assert limit_prices(10.0, "688001.SH") == (12.0, 8.0)
    assert limit_prices(10.0, "830001.BJ") == (13.0, 7.0)
    # 主板 ST 5%；创业板 ST 仍是 20%
    assert limit_prices(10.0, "000001.SZ", "*ST测试") == (10.5, 9.5)
    assert limit_prices(10.0, "300001.SZ", "*ST测试") == (12.0, 8.0)


def test_flags_adaptive_st_and_chinext():
    from types import SimpleNamespace

    # 主板 ST 价格越过 5% 区间 → 按 10% 档位：0.79 为涨停价，最低 0.65 为跌停价（地天板）
    row = SimpleNamespace(ts_code="002501.SZ", name="*ST利源", open=0.70,
                          high=0.79, low=0.65, close=0.79, pre_close=0.72,
                          pct_chg=9.72)
    fl = limit_pools._flags(row)
    assert fl["up_lim"] == 0.79 and fl["down_lim"] == 0.65
    assert fl["up_sealed"] and not fl["one_word_up"]

    # 创业板 ST 低点触及 20% 跌停（1.31 * 0.8 = 1.05），收盘打开
    row2 = SimpleNamespace(ts_code="300338.SZ", name="*ST开元", open=1.33,
                           high=1.37, low=1.05, close=1.28, pre_close=1.31,
                           pct_chg=-2.29)
    fl2 = limit_pools._flags(row2)
    assert fl2["down_lim"] == 1.05
    assert fl2["broken_down"] and not fl2["down_sealed"]


def test_local_pools_classifies_four_pools_and_boards(tmp_path):
    day = date(2025, 4, 10)
    prev = date(2025, 4, 9)
    prev2 = date(2025, 4, 8)
    rows = [
        # A 一字涨停（昨日、前日都封板 → 3 连板）
        {"ts_code": "000001.SZ", "open": 11.0, "high": 11.0, "low": 11.0,
         "close": 11.0, "pre_close": 10.0, "pct_chg": 10.0},
        # B 开盘涨停后开板回封（T 字板）
        {"ts_code": "000002.SZ", "open": 11.0, "high": 11.0, "low": 10.2,
         "close": 11.0, "pre_close": 10.0, "pct_chg": 10.0},
        # C 触涨停后炸板
        {"ts_code": "000003.SZ", "open": 10.2, "high": 11.0, "low": 10.0,
         "close": 10.5, "pre_close": 10.0, "pct_chg": 5.0},
        # D 跌停封死
        {"ts_code": "000004.SZ", "open": 9.5, "high": 9.6, "low": 9.0,
         "close": 9.0, "pre_close": 10.0, "pct_chg": -10.0},
        # E 触跌停后打开（跌停炸板）
        {"ts_code": "000005.SZ", "open": 9.5, "high": 9.7, "low": 9.0,
         "close": 9.4, "pre_close": 10.0, "pct_chg": -6.0},
        # F 普通上涨
        {"ts_code": "000006.SZ", "open": 10.1, "high": 10.3, "low": 10.0,
         "close": 10.2, "pre_close": 10.0, "pct_chg": 2.0},
        # G 天地板（触涨停后封跌停）→ 只算跌停板
        {"ts_code": "000007.SZ", "open": 10.5, "high": 11.0, "low": 9.0,
         "close": 9.0, "pre_close": 10.0, "pct_chg": -10.0},
        # H 地天板（触跌停后封涨停）→ 只算涨停板
        {"ts_code": "000008.SZ", "open": 9.8, "high": 11.0, "low": 9.0,
         "close": 11.0, "pre_close": 10.0, "pct_chg": 10.0},
        # S 主板 ST 一字涨停（5%）
        {"ts_code": "600001.SH", "open": 10.5, "high": 10.5, "low": 10.5,
         "close": 10.5, "pre_close": 10.0, "pct_chg": 5.0},
        # N 创业板 20cm 炸板
        {"ts_code": "300001.SZ", "open": 10.8, "high": 12.0, "low": 10.5,
         "close": 11.2, "pre_close": 10.0, "pct_chg": 12.0},
    ]
    today = frame_for(day, rows)
    hist_prev = frame_for(prev, [
        {"ts_code": "000001.SZ", "open": 9.1, "high": 10.0, "low": 9.1,
         "close": 10.0, "pre_close": 9.09, "pct_chg": 10.0},
    ])
    hist_prev2 = frame_for(prev2, [
        {"ts_code": "000001.SZ", "open": 8.3, "high": 9.09, "low": 8.3,
         "close": 9.09, "pre_close": 8.26, "pct_chg": 10.0},
    ])
    names = {
        "000001.SZ": "测试A", "000002.SZ": "测试B", "000003.SZ": "测试C",
        "000004.SZ": "测试D", "000005.SZ": "测试E", "000006.SZ": "测试F",
        "000007.SZ": "测试G", "000008.SZ": "测试H",
        "600001.SH": "*ST测试S", "300001.SZ": "测试N",
    }
    industries = {code: "测试行业" for code in names}

    def fake_frame(d):
        return {day: today, prev: hist_prev, prev2: hist_prev2}.get(d, pd.DataFrame())

    frames = {day: today, prev: hist_prev, prev2: hist_prev2}
    with patch.object(market, "_day_frame", side_effect=lambda d: frames.get(d, pd.DataFrame())), \
         patch.object(market, "_trading_days_around", return_value=[day, prev, prev2]), \
         patch.object(market, "_load_industry", return_value=industries), \
         patch.object(market, "_name_map", return_value=names), \
         patch.object(limit_pools, "_fetch_eastmoney", return_value=None), \
         patch.object(limit_pools, "_cache_dir", return_value=tmp_path):
        _clean_caches()
        out = limit_pools.pools(day)

    assert out["source"] == "local_daily"
    assert not out["from_eastmoney"]
    zt = {x["ts_code"]: x for x in out["limit_up"]}
    assert set(zt) == {"000001.SZ", "000002.SZ", "000008.SZ", "600001.SH"}
    assert zt["000001.SZ"]["boards"] == 3
    assert zt["000001.SZ"]["one_word"] and zt["000001.SZ"]["open_times"] is None
    assert zt["000002.SZ"]["t_word"] and zt["000002.SZ"]["open_times"] == 1
    assert zt["600001.SH"]["one_word"]
    assert zt["000008.SZ"]["boards"] == 1

    assert {x["ts_code"] for x in out["broken_up"]} == {"000003.SZ", "300001.SZ"}
    assert {x["ts_code"] for x in out["limit_down"]} == {"000004.SZ", "000007.SZ"}
    assert [x["ts_code"] for x in out["broken_down"]] == ["000005.SZ"]
    assert out["broken_down"][0]["low_pct"] == -10.0

    s = out["summary"]
    assert s["limit_up"] == 4 and s["broken_up"] == 2
    assert s["limit_down"] == 2 and s["broken_down"] == 1
    assert s["up_sealed_rate"] == 66.7
    assert s["down_sealed_rate"] == 66.7
    assert s["one_word"] == 2 and s["one_word_rate"] == 50.0
    assert s["resume"] == 1 and s["resume_rate"] == 25.0
    assert s["multi_board"] == 1 and s["multi_board_rate"] == 25.0
    assert s["max_board"] == 3
    assert s["board_dist"] == {"1": 3, "2": 0, "3+": 1}


def test_eastmoney_pools_enrichment_and_cache(tmp_path):
    day = date(2026, 12, 18)
    local = frame_for(day, [
        # 国光电器：一字板 13.46，涨跌停价 12.24 * 1.1 = 13.46
        {"ts_code": "002045.SZ", "open": 13.46, "high": 13.46, "low": 13.46,
         "close": 13.46, "pre_close": 12.24, "pct_chg": 9.97, "amount": 916563.5},
        # 汇源通信：普通回封
        {"ts_code": "000586.SZ", "open": 11.5, "high": 12.39, "low": 11.4,
         "close": 12.39, "pre_close": 11.26, "pct_chg": 10.04, "amount": 300000.0},
        # 首开股份：炸板
        {"ts_code": "600376.SH", "open": 3.55, "high": 3.84, "low": 3.5,
         "close": 3.72, "pre_close": 3.49, "pct_chg": 6.59, "amount": 500000.0},
        # 金科股份：一字跌停（0.57 * 0.9 = 0.51）
        {"ts_code": "000656.SZ", "open": 0.51, "high": 0.51, "low": 0.51,
         "close": 0.51, "pre_close": 0.57, "pct_chg": -10.53, "amount": 1000000.0},
        # 福星股份：跌停回封（开板 16 次）
        {"ts_code": "000926.SZ", "open": 0.9, "high": 0.93, "low": 0.86,
         "close": 0.86, "pre_close": 0.96, "pct_chg": -10.42, "amount": 156203.9},
        # 跌停炸板：盘中触跌停 9.0 后打开收 9.3（东财无此池，本地近似）
        {"ts_code": "000001.SZ", "open": 9.5, "high": 9.6, "low": 9.0,
         "close": 9.3, "pre_close": 10.0, "pct_chg": -7.0, "amount": 20000.0},
    ])
    names = {
        "002045.SZ": "国光电器", "000586.SZ": "汇源通信", "600376.SH": "首开股份",
        "000656.SZ": "金科股份", "000926.SZ": "福星股份", "000001.SZ": "平安银行",
    }
    industries = {code: "测试行业" for code in names}
    em = {
        "zt": [
            {"c": "002045", "n": "国光电器", "p": 13460, "zdp": 9.97,
             "amount": 916563536, "ltsz": 7562270591.7, "hs": 12.12, "lbc": 3,
             "fbt": 92500, "lbt": 92500, "fund": 34993267, "zbc": 0,
             "hybk": "消费电子", "zttj": {"days": 9, "ct": 5}},
            {"c": "000586", "n": "汇源通信", "p": 12390, "zdp": 10.04,
             "amount": 300000000, "ltsz": 5000000000, "hs": 10.0, "lbc": 2,
             "fbt": 93003, "lbt": 144851, "fund": 24084000, "zbc": 5,
             "hybk": "通信设备", "zttj": {"days": 3, "ct": 3}},
        ],
        "zb": [
            {"c": "600376", "n": "首开股份", "p": 3720, "ztp": 3840, "zdp": 6.59,
             "amount": 500000000, "ltsz": 30000000000, "hs": 8.0, "fbt": 93008,
             "zbc": 7, "zttj": {"days": 5, "ct": 4}, "hybk": "房地产开"},
        ],
        "dt": [
            {"c": "000656", "n": "金科股份", "p": 510, "zdp": -10.53,
             "amount": 1000000000, "ltsz": 20000000000, "hs": 5.0,
             "fund": 1468284000, "lbt": 92500, "days": 5, "oc": 0,
             "hybk": "房地产开"},
            {"c": "000926", "n": "福星股份", "p": 860, "zdp": -10.42,
             "amount": 156203961, "ltsz": 1352959864.7, "hs": 11.5,
             "fund": 9440332, "lbt": 141754, "days": 2, "oc": 16,
             "hybk": "房地产开"},
        ],
    }
    with patch.object(market, "_day_frame", return_value=local), \
         patch.object(market, "_trading_days_around", return_value=[day]), \
         patch.object(market, "_load_industry", return_value=industries), \
         patch.object(market, "_name_map", return_value=names), \
         patch.object(limit_pools, "_fetch_eastmoney", return_value=em) as fetch, \
         patch.object(limit_pools, "_cache_dir", return_value=tmp_path):
        _clean_caches()
        out = limit_pools.pools(day)

        assert out["source"] == "eastmoney" and out["from_eastmoney"]
        zt = {x["ts_code"]: x for x in out["limit_up"]}
        assert len(zt) == 2
        g = zt["002045.SZ"]
        assert g["boards"] == 3 and g["one_word"] and g["open_times"] == 0
        assert g["first_time"] == "09:25:00" and g["fund_wan"] == 3499.3
        assert g["limit_price"] == 13.46 and g["stat"] == "9天5板"
        h = zt["000586.SZ"]
        assert h["open_times"] == 5 and h["last_time"] == "14:48:51"
        assert not h["one_word"] and not h["t_word"]

        zb = out["broken_up"]
        assert len(zb) == 1
        assert zb[0]["open_times"] == 7 and zb[0]["limit_price"] == 3.84
        assert zb[0]["first_time"] == "09:30:08" and zb[0]["stat"] == "5天4板"

        dt = {x["ts_code"]: x for x in out["limit_down"]}
        assert len(dt) == 2
        assert dt["000656.SZ"]["days"] == 5 and dt["000656.SZ"]["one_word"]
        assert dt["000656.SZ"]["open_times"] == 0
        assert dt["000926.SZ"]["days"] == 2 and dt["000926.SZ"]["open_times"] == 16
        assert not dt["000926.SZ"]["one_word"]

        # 跌停炸板由本地日线算：只含平安银行
        assert [x["ts_code"] for x in out["broken_down"]] == ["000001.SZ"]
        assert out["broken_down"][0]["low_pct"] == -10.0

        s = out["summary"]
        assert s["limit_up"] == 2 and s["broken_up"] == 1
        assert s["limit_down"] == 2 and s["broken_down"] == 1
        assert s["up_sealed_rate"] == 66.7 and s["down_sealed_rate"] == 66.7
        assert s["one_word"] == 1 and s["one_word_rate"] == 50.0
        assert s["resume"] == 1 and s["resume_rate"] == 50.0
        assert s["multi_board"] == 2 and s["multi_board_rate"] == 100.0
        assert s["max_board"] == 3

        # 第二次（清内存缓存后）走磁盘缓存，不再请求东财
        _clean_mem_only()
        fetch.reset_mock()
        again = limit_pools.pools(day)
        assert fetch.call_count == 0
        assert again["source"] == "eastmoney"
        assert len(again["limit_up"]) == 2


def _clean_mem_only():
    market._sealed_codes_cached.cache_clear()
    limit_pools._sealed_down_codes_cached.cache_clear()
    limit_pools._MEM_CACHE.clear()


def test_limitpools_api_defaults_and_refresh():
    with patch("backend.app.api.v1.analysis._latest_data_day", return_value=date(2026, 12, 18)), \
         patch.object(limit_pools, "pools", return_value={"date": "2026-12-18"}) as m:
        r1 = client.get("/api/v1/analysis/market/limitpools")
        r2 = client.get("/api/v1/analysis/market/limitpools?refresh=true")
    assert r1.status_code == 200 and r1.json()["date"] == "2026-12-18"
    assert r2.status_code == 200
    assert m.call_args_list[0].args[0] == date(2026, 12, 18)
    assert m.call_args_list[0].kwargs["refresh"] is False
    assert m.call_args_list[1].kwargs["refresh"] is True


def test_sentiment_shares_same_counts_as_limit_pools():
    """情绪面板的涨停/跌停/连板家数必须与打板四池同源，页面上不能出现两套数字。"""
    from backend.app.api.v1.analysis import _sentiment_cached

    day = date(2026, 12, 18)
    pools = {"date": day.isoformat(), "source": "eastmoney", "note": "测试",
             "summary": {"limit_up": 50, "broken_up": 17,
                         "limit_down": 12, "broken_down": 12,
                         "up_sealed_rate": 74.6, "down_sealed_rate": 50.0,
                         "max_board": 3, "board_dist": {"1": 40, "2": 8, "3+": 2}}}
    fake_sentiment = {
        "date": day.isoformat(), "note": "orig", "limit_up": 64, "sealed_up": 58,
        "limit_down": 25, "sealed_down": 19, "broken": 6, "broken_rate": 9.4,
        "max_board": 3, "board_dist": {"1": 47, "2": 9, "3+": 2},
        "recent": [{"day": day.isoformat(), "limit_up": 64, "sealed_up": 58,
                    "broken": 6, "broken_rate": 9.4, "limit_down": 25}],
    }
    with patch("backend.app.api.v1.analysis.sentiment.compute",
               return_value=dict(fake_sentiment)), \
         patch("backend.app.api.v1.analysis.limit_pools.pools", return_value=pools):
        _sentiment_cached.cache_clear()
        out = _sentiment_cached(day.isoformat(), 3, 20)

    assert out["sealed_up"] == 50 and out["limit_up"] == 67
    assert out["broken"] == 17 and out["broken_rate"] == 25.4
    assert out["sealed_down"] == 12 and out["limit_down"] == 24
    assert out["board_dist"] == {"1": 40, "2": 8, "3+": 2}
    assert out["pool_source"] == "eastmoney"
    assert out["recent"][-1]["sealed_up"] == 50
    _sentiment_cached.cache_clear()
