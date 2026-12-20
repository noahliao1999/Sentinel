"""API 集成测试：用 FastAPI TestClient，注入假数据，不读真实文件。"""

from datetime import date
from unittest.mock import MagicMock

import pandas as pd
from fastapi.testclient import TestClient

from backend.app.main import app
from backend.app.services import backtest_service as bs_module

client = TestClient(app)


def make_frame():
    rows = []
    start = date(2025, 1, 1)
    for i in range(20):
        d = date.fromordinal(start.toordinal() + i)
        base = 8.0 + i * 0.05
        rows.append({
            "ts_code": "000001.SZ", "trade_date": d,
            "open": base, "high": base + 0.3, "low": base - 0.3, "close": base,
        })
    return pd.DataFrame(rows)


def test_health():
    r = client.get("/health")
    assert r.status_code == 200
    assert r.json() == {"status": "ok"}


def test_strategy_params_endpoint():
    r = client.get("/api/v1/strategy/params")
    assert r.status_code == 200
    groups = r.json()["groups"]
    assert len(groups) == 6
    assert all(g["fields"] for g in groups)
    # 每项都带大白话标签
    assert all(f["label"] for g in groups for f in g["fields"])


def test_backtest_run_endpoint(monkeypatch):
    fake = MagicMock()
    fake.daily.return_value = make_frame()
    monkeypatch.setattr(bs_module, "DataService", lambda: fake)
    r = client.post("/api/v1/backtest/run", json={
        "start": "2025-01-01", "end": "2025-01-20",
    })
    assert r.status_code == 200
    body = r.json()
    assert "metrics" in body and "equity_curve" in body and "trades" in body
    assert body["metrics"]["initial_cash"] == 1_000_000.0


def test_backtest_run_no_data_returns_400(monkeypatch):
    fake = MagicMock()
    fake.daily.return_value = pd.DataFrame()
    monkeypatch.setattr(bs_module, "DataService", lambda: fake)
    r = client.post("/api/v1/backtest/run", json={
        "start": "2025-01-01", "end": "2025-01-20",
    })
    assert r.status_code == 400


def test_pull_requires_token(tmp_path, monkeypatch):
    """既没传 token、本机也没保存 Token 时拒绝拉取。"""
    monkeypatch.setenv("SENTINEL_DATA_DIR", str(tmp_path))
    r = client.post("/api/v1/data/pull", json={"years": 1})
    assert r.status_code in (400, 422)
    assert "Token" in r.json()["detail"]


def test_pull_requires_years_or_range():
    r = client.post("/api/v1/data/pull", json={"token": "fake"})
    assert r.status_code in (400, 422)


def test_pull_status_unknown_task():
    r = client.get("/api/v1/data/pull/nonexistent")
    assert r.status_code == 404


def test_pull_start_returns_task_id(monkeypatch):
    from backend.app.api.v1 import data as data_module

    fake_task = data_module.PullTask = None  # 占位，下面直接替换 service
    class FakeService:
        def start(self, token, years, start, end):
            from backend.app.services.pull_service import PullTask
            return PullTask(id="t123", status="pending")
    monkeypatch.setattr(data_module, "_pull_service", FakeService())
    r = client.post("/api/v1/data/pull", json={"token": "fake", "years": 1})
    assert r.status_code == 200
    assert r.json()["task_id"] == "t123"



def test_backtest_async_start_and_status(monkeypatch):
    """异步回测：提交返回 task_id，轮询能看到进度与日志，完成后能取报告。"""
    import time as _t
    from backend.app.api.v1 import backtest as bt_module
    from backend.app.services.backtest_service import BacktestService

    fake_data = MagicMock()
    fake_data.daily.return_value = make_frame()
    svc = BacktestService(fake_data)
    task_svc = bt_module.BacktestTaskService(svc)
    monkeypatch.setattr(bt_module, "_task_service", task_svc)

    r = client.post("/api/v1/backtest/start", json={
        "start": "2025-01-01", "end": "2025-01-20",
    })
    assert r.status_code == 200
    tid = r.json()["task_id"]

    for _ in range(50):
        s = client.get(f"/api/v1/backtest/status/{tid}").json()
        if s["status"] in ("done", "error"):
            break
        _t.sleep(0.05)
    assert s["status"] == "done", s
    assert s["logs"] and "完成" in s["logs"][-1]
    assert s["logs"][0].startswith("[")  # 每条日志带 HH:MM:SS 时间戳
    assert any("策略参数" in x for x in s["logs"])
    assert any("开始逐日模拟" in x for x in s["logs"])

    rep = client.get(f"/api/v1/backtest/report/{tid}")
    assert rep.status_code == 200
    assert "metrics" in rep.json()


def test_backtest_status_unknown():
    assert client.get("/api/v1/backtest/status/nope").status_code == 404


def test_token_config_roundtrip(tmp_path, monkeypatch):
    """Token 配置接口：保存后可读回，空 Token 拒绝，删除后为空。"""
    monkeypatch.setenv("SENTINEL_DATA_DIR", str(tmp_path))
    assert client.get("/api/v1/config/token").json()["token"] == ""

    r = client.put("/api/v1/config/token", json={"token": "  my_api_token  "})
    assert r.status_code == 200
    assert client.get("/api/v1/config/token").json()["token"] == "my_api_token"
    assert (tmp_path / "token.txt").exists()

    assert client.put("/api/v1/config/token", json={"token": "   "}).status_code == 400
    assert client.delete("/api/v1/config/token").status_code == 200
    assert client.get("/api/v1/config/token").json()["token"] == ""


def test_signal_odds_endpoint(monkeypatch):
    """出手胜率接口：注入一段先跌后涨的日线，返回含胜率字段的报告。"""
    from datetime import date as D, timedelta
    from backend.app.api.v1 import signal_odds as so_module
    from backend.app.services.signal_odds_service import SignalOddsService

    rows = []
    start = D(2025, 1, 1)
    for i in range(90):
        d = start + timedelta(days=i)
        p = 20.0 - i * 0.25 if i < 40 else 10.0 + (i - 40) * 0.5
        rows.append({"ts_code": "000001.SZ", "trade_date": d,
                     "open": p, "high": p + 0.1, "low": p - 0.1, "close": p})
    fake = MagicMock()
    fake.daily.return_value = pd.DataFrame(rows)
    monkeypatch.setattr(so_module, "_service", SignalOddsService(fake))

    r = client.post("/api/v1/analysis/signal-odds", json={"lookback_days": 365})
    assert r.status_code == 200
    body = r.json()
    assert "as_of" in body and "candidates" in body
    assert body["candidate_count"] == len(body["candidates"])
    for c in body["candidates"]:
        assert "win_rate_pct" in c and "profit_factor" in c and "sample_warning" in c


def test_signal_odds_no_data_returns_400(monkeypatch):
    from backend.app.api.v1 import signal_odds as so_module
    from backend.app.services.signal_odds_service import SignalOddsService
    fake = MagicMock()
    fake.daily.return_value = pd.DataFrame()
    monkeypatch.setattr(so_module, "_service", SignalOddsService(fake))
    r = client.post("/api/v1/analysis/signal-odds", json={})
    assert r.status_code == 400


def test_signal_odds_rejects_short_lookback():
    r = client.post("/api/v1/analysis/signal-odds", json={"lookback_days": 10})
    assert r.status_code == 400


def test_data_status_reports_summary(tmp_path, monkeypatch):
    """数据状态接口：除年份外返回逐年明细与总体概况。"""
    from data.sources.base import DailyBar
    from data.storage.parquet_store import DailyStore

    monkeypatch.setenv("SENTINEL_DATA_DIR", str(tmp_path))
    bar = DailyBar("000001.SZ", date(2025, 1, 2), 10.0, 10.5, 9.5, 10.0,
                   10.0, 0.0, 0.0, 1000.0, 10000.0)
    DailyStore().append([bar])

    r = client.get("/api/v1/data/status")
    assert r.status_code == 200
    body = r.json()
    assert body["available_years"] == [2025]
    summary = body["summary"]
    assert summary["has_data"] is True
    assert summary["rows"] == 1 and summary["stocks"] == 1
    assert summary["trading_days"] == 1
    assert summary["start"] == "2025-01-02" and summary["end"] == "2025-01-02"
    assert summary["size_bytes"] > 0
    assert summary["files"][0]["year"] == 2025
