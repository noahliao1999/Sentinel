"""市场温度测试：八维度加权、分档、权重归一、当日覆盖、历史防未来、接口集成。"""
from unittest.mock import patch

import pandas as pd
from fastapi.testclient import TestClient

from backend.app.api.v1 import analysis as analysis_api
from backend.app.core.analysis import market_temperature as temp
from backend.app.main import app

client = TestClient(app)


def _row(day: str = "2026-12-18", **kw) -> dict:
    base = {
        "day": day, "up": 4000, "down": 1000, "breadth_pct": 80.0, "avg_pct": 1.2,
        "limit_up": 95, "sealed_up": 90, "broken": 5, "broken_rate": 5.0,
        "limit_down": 0, "premium_pct": 3.0, "max_board": 6,
        "above_ma": True, "idx_avg_pct": 1.5,
        "amount_yi": 15000.0, "amount_ratio": 1.25,
        "main_net_yi": 120.0, "main_net_pct": 3.0,
    }
    base.update(kw)
    return base


def _fake_local(day_iso: str, history: int):
    rows = [
        _row("2026-12-17", breadth_pct=45.0, avg_pct=-0.2, limit_up=40,
             sealed_up=30, broken=10, limit_down=8, premium_pct=0.5, max_board=3,
             above_ma=True, amount_yi=10000.0, amount_ratio=0.95),
        _row("2026-12-18"),
    ]
    return {"date": "2026-12-18", "rows": rows}


def _fake_series(day_iso: str):
    return {
        "index_pct": {"2026-12-17": -0.1, "2026-12-18": 1.5},
        "fund": {
            "2026-12-17": {"net_yi": -50.0, "net_pct": -1.2},
            "2026-12-18": {"net_yi": 120.0, "net_pct": 3.0},
        },
        "index_available": True, "fund_available": True,
    }


def test_score_row_strong_and_weak_grades():
    dims, score, covered = temp._score_row(_row())
    assert covered == 100 and len(dims) == 8
    assert [d["key"] for d in dims] == [
        "breadth", "structure", "seal", "height", "premium", "volume", "flow", "trend"]
    assert sum(d["weight"] for d in dims) == 100
    assert all(d["available"] for d in dims)
    assert score is not None and score >= 85
    assert temp._grade(score) == ("过热", "hot")

    weak = _row(breadth_pct=15.0, limit_up=10, sealed_up=2, broken=18, limit_down=20,
                premium_pct=-3.0, max_board=1, amount_ratio=0.6,
                main_net_pct=-4.0, idx_avg_pct=-2.0, above_ma=False)
    _, weak_score, _ = temp._score_row(weak)
    assert weak_score is not None and weak_score < 30
    assert temp._grade(weak_score) == ("冰点", "ice")

    mid = _row(breadth_pct=50.0, limit_up=60, sealed_up=50, broken=10,
               limit_down=5, premium_pct=0.5, max_board=3, amount_ratio=1.0,
               main_net_pct=0.0, idx_avg_pct=0.0, above_ma=True)
    _, mid_score, _ = temp._score_row(mid)
    assert 30 <= mid_score < 85


def test_missing_dimensions_renormalize_without_fabricating():
    dims, score, covered = temp._score_row(_row(
        amount_yi=None, amount_ratio=None, main_net_pct=None, main_net_yi=None))
    by_key = {d["key"]: d for d in dims}
    assert by_key["volume"]["available"] is False and by_key["volume"]["score"] is None
    assert by_key["flow"]["available"] is False and by_key["flow"]["value"] == "—"
    assert covered == 100 - 14 - 12
    # 用其余可用维度按权重归一，分数仍在 0-100
    avail = [d for d in dims if d["available"]]
    expect = round(sum(d["score"] * d["weight"] for d in avail) / covered, 1)
    assert score == expect and 0 <= score <= 100


def test_index_trend_falls_back_to_local_equal_weight():
    dims, _, _ = temp._score_row(_row(idx_avg_pct=None, avg_pct=-0.7, above_ma=True))
    trend = {d["key"]: d for d in dims}["trend"]
    assert trend["available"] is True
    assert "等权涨跌幅 -0.7%" in trend["value"] and "缺失降级" in trend["value"]


def test_amount_ratio_uses_only_prior_20_days():
    values = [100.0] * 20 + [150.0, 900.0]
    s = pd.Series(values, index=[f"d{i}" for i in range(len(values))])
    ratios = temp._amount_ratios(s)
    assert ratios["d20"] == 1.5
    # 后面一天出现 900 的巨量，不影响前面任何一天的比值（无未来函数）
    partial = temp._amount_ratios(s.iloc[:21])
    for k, v in partial.items():
        assert ratios[k] == v


def test_snapshot_override_applies_only_to_target_day(monkeypatch):
    monkeypatch.setattr(temp, "_local_daily", _fake_local)
    monkeypatch.setattr(temp, "_market_series", _fake_series)
    base = temp.snapshot("2026-12-18", history=20)
    assert base["available"] is True and base["date"] == "2026-12-18"
    assert len(base["history"]) == 2
    assert base["weights_covered"] == 100
    assert base["dimensions"][1]["value"] == "涨停 95 / 跌停 0"

    override = {"limit_up": 30, "sealed_up": 20, "broken": 10,
                "limit_down": 15, "max_board": 2}
    adj = temp.snapshot("2026-12-18", history=20, today_override=override)
    assert adj["dimensions"][1]["value"] == "涨停 30 / 跌停 15"
    assert adj["dimensions"][2]["value"] == "封板率 66.7%（炸板 10 家）"
    assert adj["score"] < base["score"]
    # 历史序列中前一日不受目标日覆盖影响
    assert adj["history"][0] == base["history"][0]
    assert adj["history"][-1]["day"] == "2026-12-18"


def test_snapshot_degrades_when_local_data_missing(monkeypatch):
    def boom(day_iso, history):
        raise ValueError("没有可用日线数据")
    monkeypatch.setattr(temp, "_local_daily", boom)
    out = temp.snapshot("2026-12-18")
    assert out["available"] is False
    assert "没有可用日线数据" in out["note"]
    assert out["dimensions"] == [] and out["history"] == []


def _full_sm():
    return {
        "limit_up": 67, "sealed_up": 50, "broken": 17, "broken_rate": 25.4,
        "limit_down": 5, "max_board": 3, "up": 1600, "down": 3700,
        "breadth_pct": 30.4, "premium_pct": 1.2, "regime": "on",
        "regime_note": "情绪偏强", "source": "local_daily",
    }


def test_temperature_api_uses_pool_override(monkeypatch):
    monkeypatch.setattr(temp, "_local_daily", _fake_local)
    monkeypatch.setattr(temp, "_market_series", _fake_series)
    monkeypatch.setattr(analysis_api, "_sentiment_cached", lambda d, r, m: _full_sm())
    r = client.get("/api/v1/analysis/market/temperature",
                   params={"day": "2026-12-18", "history": 10})
    assert r.status_code == 200
    d = r.json()
    assert d["available"] is True and d["date"] == "2026-12-18"
    assert len(d["dimensions"]) == 8
    # 当日涨停/跌停/封板/连板与打板四池同源覆盖本地近似值
    assert d["dimensions"][1]["value"] == "涨停 67 / 跌停 5"
    assert d["dimensions"][3]["value"] == "最高 3 板"
    assert d["grade"] in ("冰点", "偏冷", "活跃", "过热")
    assert d["rule"] and d["history"]


def test_macro_api_includes_temperature_dimension(monkeypatch):
    snap = {
        "date": "2026-12-18",
        "indices": {"available": True, "indices": [], "volume": {}},
        "funds": {"available": False, "main_flow": None,
                  "northbound": {"available": False, "note": "x"},
                  "margin": {"available": False, "note": "y"}},
        "overseas": {"available": True, "indices": [], "treasury": {"available": False}, "note": "n"},
    }
    fake_news = {"available": True, "items": [], "note": "n"}
    fake_fed = {"available": True, "items": [], "latest_event": None, "note": "n"}
    monkeypatch.setattr(analysis_api.market_macro, "macro_snapshot", lambda d: snap)
    monkeypatch.setattr(analysis_api.news_service, "macro_news", lambda d: fake_news)
    monkeypatch.setattr(analysis_api.news_service, "fed_news", lambda d: fake_fed)
    monkeypatch.setattr(analysis_api, "_sentiment_cached", lambda d, r, m: _full_sm())
    monkeypatch.setattr(temp, "_local_daily", _fake_local)
    monkeypatch.setattr(temp, "_market_series", _fake_series)
    r = client.get("/api/v1/analysis/market/macro", params={"day": "2026-12-18"})
    assert r.status_code == 200
    d = r.json()
    assert d["temperature"]["available"] is True
    assert d["temperature"]["score"] == d["temperature"]["score"]
    assert d["dimensions"]["市场温度"] is True
    assert d["temperature"]["dimensions"][1]["value"] == "涨停 67 / 跌停 5"


def test_ai_review_macro_focus_without_stock_code(monkeypatch):
    from backend.app.api.v1 import ai_review as review_api

    class FakeResponse:
        status_code = 200
        text = ""

        def json(self):
            return {"choices": [{"message": {"content": "市场温度偏冷，控制仓位。"}}]}

    ctx = {
        "大盘宏观": {"市场温度": {"总分": 42.2, "分档": "偏冷",
                                 "分项": [{"名称": "市场广度", "得分": 17.3}]}},
        "个股消息面": {"可用": False, "新闻": []},
        "大盘消息面": {"可用": True, "新闻": []},
        "美联储与海外消息面": {"可用": True, "新闻": []},
        "说明": "测试",
    }
    with patch.object(review_api.llm_store, "load_config", return_value={
            "base_url": "https://api.example.com/v1", "api_key": "sk-secret",
            "model": "gpt-4o-mini"}), \
         patch.object(review_api, "_context_payload", return_value=ctx), \
         patch.object(review_api.next_limit, "detail", side_effect=AssertionError("不应查询个股")), \
         patch.object(review_api.httpx, "post", return_value=FakeResponse()) as post:
        r = client.post("/api/v1/analysis/stock/ai-review", json={
            "focus": "macro", "day": "2026-12-18",
        })
    assert r.status_code == 200
    body = r.json()
    assert body["available"] and body["focus"] == "macro" and body["code"] is None
    assert body["date"] == "2026-12-18"
    assert body["content"] == "市场温度偏冷，控制仓位。"
    messages = post.call_args.kwargs["json"]["messages"]
    assert "宏观策略研究员" in messages[0]["content"]
    assert "市场温度" in messages[0]["content"]
    assert "42.2" in messages[1]["content"] and "偏冷" in messages[1]["content"]
