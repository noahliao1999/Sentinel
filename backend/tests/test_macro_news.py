"""大盘宏观与公开资讯测试：防未来函数、降级不编造、接口组装。"""
from datetime import date
from unittest.mock import patch

import httpx
import pytest
from fastapi.testclient import TestClient

from backend.app.api.v1 import analysis as analysis_api
from backend.app.core.analysis import market_macro
from backend.app.main import app
from backend.app.services import news_service

client = TestClient(app)


def test_news_filters_future_and_dedup(monkeypatch):
    rows = [
        {"time": "2026-12-18 22:00:00", "title": "当日新闻", "content": "摘要A",
         "mediaName": "证券时报", "url": "u1"},
        {"time": "2026-12-19 09:00:00", "title": "未来新闻", "content": "摘要B",
         "mediaName": "x", "url": "u2"},
        {"time": "2026-12-18 22:00:00", "title": "当日新闻", "content": "重复",
         "mediaName": "x", "url": "u3"},
    ]
    monkeypatch.setattr(news_service, "_search", lambda *a, **k: rows)
    news_service.stock_news.cache_clear()
    out = news_service.stock_news("002119", "2026-12-18")
    assert out["available"] and len(out["items"]) == 1
    assert out["items"][0]["title"] == "当日新闻"


def test_news_failure_degrades_to_empty(monkeypatch):
    def boom(*a, **k):
        raise httpx.ConnectError("offline")
    monkeypatch.setattr(news_service, "_search", boom)
    news_service.stock_news.cache_clear()
    out = news_service.stock_news("000001", "2026-12-18")
    assert out["available"] is False and out["items"] == []
    assert "降级" in out["note"]


def test_macro_indices_and_degraded_funds(monkeypatch):
    def fake_get(url, params, **k):
        class R:
            def raise_for_status(self): pass
            def json(self):
                if "fflow" in url:
                    return {"data": {"klines": ["2026-12-18,-14600000000.0,1,2,3,4,-2.35"]}}
                return {"data": {"klines": [
                    "2026-12-17,3600,3610,3620,3590,400000000,600000000000",
                    "2026-12-18,3610,3619.74,3630,3605,420000000,620000000000"]}}
        return R()
    monkeypatch.setattr(market_macro.httpx, "get", fake_get)
    market_macro.macro_snapshot.cache_clear()
    out = market_macro.macro_snapshot("2026-12-18")
    assert out["indices"]["available"]
    assert out["indices"]["indices"][0]["涨跌幅%"] == round((3619.74 / 3610 - 1) * 100, 2)
    assert out["indices"]["volume"]["两市成交额亿元"] is not None
    assert out["funds"]["main_flow"]["主力净流入亿元"] == -146.0
    # 北向与融资明确降级，不编造
    assert out["funds"]["northbound"]["available"] is False
    assert out["funds"]["margin"]["available"] is False


def test_macro_api_assembles_four_dimensions(monkeypatch):
    snap = {
        "date": "2026-12-18",
        "indices": {"available": True, "indices": [], "volume": {}},
        "funds": {"available": False, "main_flow": None,
                  "northbound": {"available": False, "note": "x"},
                  "margin": {"available": False, "note": "y"}},
    }
    fake_news = {"available": True, "items": [{"time": "2026-12-18", "title": "t",
                                                "summary": "s", "source": "m"}], "note": "n"}
    monkeypatch.setattr(analysis_api.market_macro, "macro_snapshot", lambda d: snap)
    monkeypatch.setattr(analysis_api.news_service, "macro_news", lambda d: fake_news)
    monkeypatch.setattr(analysis_api, "_sentiment_cached",
                        lambda d, r, m: {"limit_up": 60, "regime": "on", "regime_note": "n"})
    r = client.get("/api/v1/analysis/market/macro", params={"day": "2026-12-18"})
    assert r.status_code == 200
    d = r.json()
    assert d["dimensions"]["指数与量能"] is True
    assert d["dimensions"]["资金流向"] is False
    assert d["dimensions"]["情绪结构"] is True
    assert d["dimensions"]["消息与政策"] is True
    assert d["emotion"]["涨停家数"] == 60
