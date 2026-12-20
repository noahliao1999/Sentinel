"""设置模块接口测试：环境总览、Tushare/大模型自检、缓存清理、Token 兜底拉取。"""

from datetime import date

from fastapi.testclient import TestClient

from backend.app.main import app
from backend.app.services import settings_service, token_store

client = TestClient(app)


def test_overview_reports_environment(tmp_path, monkeypatch):
    monkeypatch.setenv("SENTINEL_DATA_DIR", str(tmp_path))
    token_store.save_token("secret-token-abcd1234")
    cache = tmp_path / "limit_pools"
    cache.mkdir()
    (cache / "2026-01-05.json").write_text("{}", encoding="utf-8")

    r = client.get("/api/v1/config/overview")
    assert r.status_code == 200
    body = r.json()
    svc = body["service"]
    assert svc["name"] == "哨兵 Sentinel"
    assert svc["data_dir"] == str(tmp_path)
    assert svc["server_url"].startswith("http")
    assert svc["python"] and svc["platform"]
    # Token 只给脱敏预览，不出现明文
    assert body["tushare"]["configured"] is True
    assert body["tushare"]["preview"].endswith("1234")
    assert "secret-token" not in r.text
    assert body["tushare"]["industry"]["ready"] is False
    assert body["llm"]["configured"] is False
    assert body["cache"]["files"] == 1
    assert body["cache"]["latest"] == "2026-01-05"
    assert body["data"]["has_data"] is False


def test_tushare_check_without_token(tmp_path, monkeypatch):
    monkeypatch.setenv("SENTINEL_DATA_DIR", str(tmp_path))
    r = client.post("/api/v1/config/tushare/check", json={})
    assert r.status_code == 200
    assert r.json()["ok"] is False
    assert "Token" in r.json()["message"]


def test_tushare_check_uses_saved_token(tmp_path, monkeypatch):
    monkeypatch.setenv("SENTINEL_DATA_DIR", str(tmp_path))
    token_store.save_token("tok-ok")

    calls = {}

    class FakeSource:
        def __init__(self, token):
            calls["token"] = token

        def trading_days(self, start, end):
            return [date(2026, 12, 17), date(2026, 12, 18)]

    import data.sources.tushare as ts_module
    monkeypatch.setattr(ts_module, "TushareSource", FakeSource)
    r = client.post("/api/v1/config/tushare/check", json={})
    body = r.json()
    assert body["ok"] is True
    assert calls["token"] == "tok-ok"
    assert body["last_day"] == "2026-12-18"


def test_tushare_check_reports_failure(tmp_path, monkeypatch):
    monkeypatch.setenv("SENTINEL_DATA_DIR", str(tmp_path))

    class BrokenSource:
        def __init__(self, token):
            pass

        def trading_days(self, start, end):
            raise RuntimeError("接口限频")

    import data.sources.tushare as ts_module
    monkeypatch.setattr(ts_module, "TushareSource", BrokenSource)
    r = client.post("/api/v1/config/tushare/check", json={"token": "bad"})
    assert r.json()["ok"] is False
    assert "限频" in r.json()["message"]


class _FakeResp:
    def __init__(self, status_code=200, payload=None, text=""):
        self.status_code = status_code
        self._payload = payload or {}
        self.text = text or str(payload)

    def json(self):
        return self._payload


def test_llm_test_requires_config(tmp_path, monkeypatch):
    monkeypatch.setenv("SENTINEL_DATA_DIR", str(tmp_path))
    r = client.post("/api/v1/config/llm/test")
    assert r.status_code == 400
    assert "配置大模型" in r.json()["detail"]


def test_llm_test_success_and_error(tmp_path, monkeypatch):
    monkeypatch.setenv("SENTINEL_DATA_DIR", str(tmp_path))
    client.put("/api/v1/config/llm", json={
        "base_url": "https://open.bigmodel.cn/api/paas/v4/",
        "model": "glm-5.4",
        "api_key": "sk-test",
    })
    seen = {}

    def fake_post(url, json=None, headers=None, timeout=None):
        seen["url"] = url
        seen["auth"] = headers.get("Authorization")
        return _FakeResp(200, {"choices": [{"message": {"content": "ok"}}]})

    monkeypatch.setattr(settings_service.httpx, "post", fake_post)
    r = client.post("/api/v1/config/llm/test")
    body = r.json()
    assert body["ok"] is True and "连接成功" in body["message"]
    assert body["latency_ms"] is not None
    assert seen["url"] == "https://open.bigmodel.cn/api/paas/v4/chat/completions"
    assert seen["auth"] == "Bearer sk-test"

    monkeypatch.setattr(settings_service.httpx, "post",
                        lambda *a, **k: _FakeResp(401, {"error": "bad key"}))
    r = client.post("/api/v1/config/llm/test")
    body = r.json()
    assert body["ok"] is False
    assert "401" in body["message"]


def test_cache_clear_keeps_daily_data(tmp_path, monkeypatch):
    monkeypatch.setenv("SENTINEL_DATA_DIR", str(tmp_path))
    cache = tmp_path / "limit_pools"
    cache.mkdir()
    (cache / "2026-01-05.json").write_text('{"a": 1}', encoding="utf-8")
    daily = tmp_path / "daily_2026.parquet"
    daily.write_bytes(b"parquet")

    r = client.post("/api/v1/data/cache/clear")
    body = r.json()
    assert r.status_code == 200 and body["ok"] is True
    assert body["removed_files"] == 1
    assert body["freed_bytes"] > 0
    assert list(cache.glob("*.json")) == []
    assert daily.exists()


def test_pull_falls_back_to_saved_token(tmp_path, monkeypatch):
    monkeypatch.setenv("SENTINEL_DATA_DIR", str(tmp_path))
    token_store.save_token("saved-token")
    from backend.app.api.v1 import data as data_module
    from backend.app.services.pull_service import PullTask

    captured = {}

    class FakeService:
        def start(self, token, years, start, end):
            captured["token"] = token
            captured["years"] = years
            return PullTask(id="t-1", status="pending")

    monkeypatch.setattr(data_module, "_pull_service", FakeService())
    r = client.post("/api/v1/data/pull", json={"years": 3})
    assert r.status_code == 200
    assert captured == {"token": "saved-token", "years": 3}
