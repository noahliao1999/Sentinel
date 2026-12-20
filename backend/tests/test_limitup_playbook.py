"""明日打板预演计划测试：封板质量/阈值规则、三档情景、关键价位、排序与接口。"""

from datetime import date
from unittest.mock import patch

import pandas as pd
from fastapi.testclient import TestClient

from backend.app.api.v1 import analysis as analysis_api
from backend.app.core.analysis import limitup_playbook as pb
from backend.app.main import app

client = TestClient(app)


def _ctx(temp_score=40.0, temp_key="cool", promo=0.0, total=2):
    return {
        "temperature": {
            "available": True, "score": temp_score, "grade": "偏冷",
            "grade_key": temp_key, "change": -1.0,
        },
        "track_meta": {
            "available": True,
            "summary": {"promotion_rate": 20.0, "avg_open_pct": 3.0, "avg_pct": 1.8},
            "breakdown": {"boards": [{
                "key": "3+", "label": "3板+", "total": total,
                "promotion_rate": promo, "avg_open_pct": 6.63, "avg_pct": 4.97,
            }]},
        },
        "max_board": 3,
    }


def _item(**extra):
    base = {
        "code": "002045", "ts_code": "002045.SZ", "name": "国光电器",
        "industry": "元器件", "close": 13.46, "boards": 3, "one_word": True,
        "t_word": False, "open_times": 0, "first_time": "09:25:00",
        "last_time": "09:25:00", "fund_wan": 3499.3, "float_mv_yi": 75.62,
        "turnover_rate": 12.12, "amount_wan": 91656.4, "stat": "9天5板",
    }
    base.update(extra)
    return base


ODDS_OK = {
    "available": True, "prob_pct": 59.6, "raw_rate_pct": 63.1,
    "base_rate_pct": 21.9, "sample_count": 160, "level": "连板高度",
    "ci_low_pct": 55.4, "ci_high_pct": 70.2, "sample_warning": False,
}


def test_seal_ratio_and_grade_rules():
    assert pb.seal_ratio_pct(_item()) == 0.46
    assert pb.seal_ratio_pct(_item(fund_wan=None)) is None
    # 一字板恒为强封
    assert pb.seal_grade(_item()) == "strong"
    # 开板≥3 次 / 封单比<0.5% / 14:00 后首封 → 弱封
    assert pb.seal_grade(_item(one_word=False, fund_wan=9000, open_times=3,
                               first_time="09:35:00")) == "weak"
    assert pb.seal_grade(_item(one_word=False, fund_wan=300, float_mv_yi=100.0,
                               open_times=0, first_time="09:35:00")) == "weak"
    assert pb.seal_grade(_item(one_word=False, fund_wan=9000, open_times=0,
                               first_time="14:30:00")) == "weak"
    # 封单比≥2% 强封；封单比≥1% 且早盘首封且开板≤1 强封
    assert pb.seal_grade(_item(one_word=False, fund_wan=20000, float_mv_yi=100.0,
                               open_times=2, first_time="13:00:00")) == "strong"
    assert pb.seal_grade(_item(one_word=False, fund_wan=12000, float_mv_yi=100.0,
                               open_times=1, first_time="09:40:00")) == "strong"
    # 其余为一般
    assert pb.seal_grade(_item(one_word=False, fund_wan=8000, float_mv_yi=100.0,
                               open_times=1, first_time="10:30:00")) == "normal"
    # 东财字段全缺时无法判断
    assert pb.seal_grade({"one_word": False}) == ""


def test_thresholds_scale_by_board_and_limit_ratio():
    assert pb._thresholds({"boards": 1}, 0.10) == (3.0, -2.0)
    assert pb._thresholds({"boards": 2}, 0.10) == (4.0, -1.0)
    assert pb._thresholds({"boards": 3}, 0.10) == (5.0, 0.0)
    assert pb._thresholds({"boards": 3, "one_word": True}, 0.10) == (7.0, 1.0)
    # 20cm / 30cm / ST 按涨跌幅档位缩放
    assert pb._thresholds({"boards": 1}, 0.20) == (6.0, -4.0)
    assert pb._thresholds({"boards": 1}, 0.30) == (9.0, -6.0)
    assert pb._thresholds({"boards": 1}, 0.05) == (1.5, -1.0)


def test_plan_one_word_high_board():
    item = _item()
    plan = pb._build_plan(item, _ctx(), ODDS_OK,
                          {"count": 2, "max_boards": 3, "one_word": 0})
    assert plan["setup"] == "one_word_high" and plan["setup_label"] == "一字高标"
    assert plan["bias"] == "focus" and plan["bias_label"] == "重点"
    # 数值仓位上限（占总资产百分比，供一键建仓按真实账户资金计算股数）：偏冷档重点股 ≤2 成 = 20%
    assert plan["max_position_pct"] == 20 and plan["max_position_text"] == "≤2成"
    assert plan["seal_grade"] == "strong" and plan["seal_ratio_pct"] == 0.46
    # 竞价阈值与金额参考线（昨日成交额的 5%）
    auc = plan["auction"]
    assert auc["strong_open_pct"] == 7.0 and auc["neutral_open_pct"] == 1.0
    assert auc["ref_amount_wan"] == 4582.8
    labels = [w["label"] for w in auc["watch"]]
    assert labels == ["竞价涨幅", "竞价金额", "板块联动", "同梯队", "封板质量"]
    assert "3板+" in auc["watch"][3]["detail"] and "0.0%" in auc["watch"][3]["detail"]
    # 三档情景：强 / 中 / 弱，持仓与空仓分开给动作
    sc = {s["key"]: s for s in plan["scenarios"]}
    assert set(sc) == {"strong", "neutral", "weak"}
    assert sc["strong"]["position"] == "≤2成"
    assert "回封确认" in sc["strong"]["entry"]
    assert "一字开板" in sc["weak"]["condition"]
    assert "止损" in sc["weak"]["hold"] and "12.79" in sc["weak"]["hold"]
    # 关键价位：13.46 涨停 14.81 / 跌停 12.11 / 止损 -5% = 12.79
    lv = plan["levels"]
    assert lv["limit_up"] == 14.81 and lv["limit_down"] == 12.11
    assert lv["defense"] == 13.46 and lv["stop_loss"] == 12.79 and lv["stop_pct"] == -5.0
    # 风控：一字提示 + 3板+ 晋级率低
    risks = " ".join(plan["risks"])
    assert "一字板" in risks and "晋级率仅 0.0%" in risks
    assert plan["odds"]["prob_pct"] == 59.6 and plan["odds"]["available"]


def test_plan_20cm_stop_and_threshold():
    item = _item(
        code="300001", ts_code="300001.SZ", name="创业测试", close=10.0,
        boards=1, one_word=False, t_word=False, open_times=0,
        first_time="09:35:00", fund_wan=2000.0, float_mv_yi=20.0,
        amount_wan=10000.0, stat="",
    )
    plan = pb._build_plan(item, _ctx(), None, {"count": 1, "max_boards": 1})
    assert plan["setup"] == "first_strong"
    assert plan["auction"]["strong_open_pct"] == 6.0
    assert plan["auction"]["neutral_open_pct"] == -4.0
    # 20cm 涨停价 12.00、止损 -8% = 9.20
    lv = plan["levels"]
    assert lv["limit_up"] == 12.0 and lv["limit_down"] == 8.0
    assert lv["stop_pct"] == -8.0 and lv["stop_loss"] == 9.2
    assert any("20cm" in r for r in plan["risks"])
    # 无概率数据时降级不报错
    assert plan["odds"]["available"] is False
    # 无行业共振提示
    assert "仅 1 只涨停" in plan["auction"]["watch"][2]["detail"]


def test_playbook_orders_by_bias_and_uses_no_future_flags():
    day = date(2026, 12, 18)
    pool = {
        "date": "2026-12-18", "source": "eastmoney",
        "summary": {
            "limit_up": 3, "broken_up": 1, "limit_down": 1, "broken_down": 0,
            "up_sealed_rate": 75.0, "one_word": 1, "one_word_rate": 33.3,
            "max_board": 3, "board_dist": {"1": 2, "2": 0, "3+": 1},
        },
        "limit_up": [
            _item(code="000001", ts_code="000001.SZ", name="高标甲",
                  industry="通信", close=10.0, amount_wan=50000.0),
            # 首板弱封：开板 5 次 + 尾盘首封 + 封单极薄 → 回避
            _item(code="000002", ts_code="000002.SZ", name="弱封乙",
                  industry="化工", close=10.0, boards=1, one_word=False,
                  t_word=False, open_times=5, first_time="14:30:00",
                  last_time="14:55:00", fund_wan=100.0, float_mv_yi=100.0,
                  amount_wan=5000.0, stat="1板"),
            # 首板一般封板：无加分也无减分 → 观察
            _item(code="600001", ts_code="600001.SH", name="普通丙",
                  industry="机械", close=10.0, boards=1, one_word=False,
                  t_word=False, open_times=1, first_time="10:30:00",
                  last_time="10:30:00", fund_wan=8000.0, float_mv_yi=100.0,
                  amount_wan=8000.0, stat="1板"),
        ],
    }
    track = {
        "available": True, "date": "2026-12-18", "prev_date": "2026-12-17",
        "summary": {"promotion_rate": 20.0, "avg_open_pct": 1.0, "avg_pct": 1.5,
                    "red_rate": 50.0, "broken_rate": 20.0,
                    "limit_down_rate": 0.0, "big_drop_rate": 0.0},
        "breakdown": {"boards": [{
            "key": "1", "label": "首板", "total": 10, "promotion_rate": 20.0,
            "avg_pct": 1.5, "avg_open_pct": 1.0, "red_rate": 50.0,
        }]},
    }
    temp = {"available": True, "score": 40.0, "grade": "偏冷",
            "grade_key": "cool", "change": -1.0}
    with patch.object(pb.market, "available_trading_days", return_value=[day.isoformat()]), \
         patch.object(pb.limit_pools, "pools", return_value=pool) as pools_call, \
         patch.object(pb.limitup_track, "track", return_value=track) as track_call, \
         patch.object(pb.market_temperature, "snapshot", return_value=temp) as temp_call, \
         patch.object(pb.next_limit, "_table", return_value=pd.DataFrame()):
        out = pb.playbook(day)

    pools_call.assert_called_once_with(day, refresh=False)
    track_call.assert_called_once_with(day, history=1, refresh=False)
    # 市场温度覆盖项与打板四池同源（涨停含炸板、跌停含跌停炸板）
    override = temp_call.call_args.kwargs["today_override"]
    assert override == {"limit_up": 4, "sealed_up": 3, "broken": 1,
                        "limit_down": 1, "max_board": 3}
    assert out["available"] and len(out["plans"]) == 3
    assert [p["code"] for p in out["plans"]] == ["000001", "600001", "000002"]
    assert [p["bias"] for p in out["plans"]] == ["focus", "watch", "avoid"]
    assert out["counts"] == {"focus": 1, "watch": 1, "avoid": 1}
    assert out["market"]["position"]["cap"] == "≤2成"
    assert "偏冷" in out["market"]["summary"]
    assert "track_meta" not in out["market"] and "max_board" not in out["market"]
    weak = out["plans"][2]
    assert any("封板偏弱" in r for r in weak["risks"])
    assert any("开板 5 次" in r for r in weak["risks"])
    assert weak["scenarios"][0]["position"] == "0成（只观察）"
    assert "回避" in weak["scenarios"][0]["entry"]


def test_playbook_empty_pool_and_missing_day():
    with patch.object(pb.market, "available_trading_days", return_value=[]):
        out = pb.playbook(date(2026, 12, 18))
    assert out["available"] is False and out["plans"] == []
    with patch.object(pb.market, "available_trading_days",
                      return_value=["2026-12-18"]), \
         patch.object(pb.limit_pools, "pools",
                      return_value={"source": "local_daily", "limit_up": []}):
        out = pb.playbook(date(2026, 12, 18))
    assert out["available"] is False and "涨停板为空" in out["note"]


def test_playbook_api_endpoint_and_code_filter():
    analysis_api._limitup_playbook_cached.cache_clear()
    sample = {
        "available": True, "date": "2026-12-18", "plans": [
            {"code": "002045", "name": "国光电器", "bias": "focus"},
            {"code": "000586", "name": "汇源通信", "bias": "watch"},
        ], "market": {}, "note": "预演说明",
    }
    with patch.object(analysis_api.limitup_playbook, "playbook", return_value=sample), \
         patch.object(analysis_api, "_latest_data_day", return_value=date(2026, 12, 18)):
        r = client.get("/api/v1/analysis/market/limitup-playbook")
        assert r.status_code == 200
        assert len(r.json()["plans"]) == 2
        r = client.get("/api/v1/analysis/market/limitup-playbook?code=002045.SZ")
        body = r.json()
        assert body["plan"]["code"] == "002045" and len(body["plans"]) == 1
        assert "plan" not in sample  # 不污染缓存对象
        r = client.get("/api/v1/analysis/market/limitup-playbook?code=999999")
        body = r.json()
        assert body["plan"] is None and body["plans"] == []
        assert "不在 2026-12-18 涨停板池中" in body["note"]
    analysis_api._limitup_playbook_cached.cache_clear()


def test_cap_pct_by_bias_and_temperature():
    assert pb._cap_pct("focus", "ice") == 10
    assert pb._cap_pct("focus", "cool") == 20
    assert pb._cap_pct("focus", "warm") == 30
    assert pb._cap_pct("focus", "hot") == 20
    assert pb._cap_pct("focus", "") == 10
    assert pb._cap_pct("watch", "warm") == 10
    assert pb._cap_pct("avoid", "warm") == 0
