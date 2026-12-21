"""Tushare 权限自检：按代表接口实测推断档位，不回显 Token。"""

from fastapi.testclient import TestClient

from backend.app.main import app
from backend.app.services import settings_service as ss

client = TestClient(app)


class _Resp:
    def __init__(self, code: int, msg: str = ""):
        self._body = {"code": code, "msg": msg}

    def json(self):
        return self._body


def test_permission_probe_infers_tier_and_masks_token(monkeypatch):
    seen = []

    def fake_post(url, json=None, timeout=None):
        seen.append(json["api_name"])
        name = json["api_name"]
        code = 40203 if name in ("limit_list_d", "news", "index_dailybasic", "rt_k") else 0
        msg = "抱歉，您没有接口访问权限 secret-token-abc" if code else ""
        return _Resp(code, msg)

    monkeypatch.setattr(ss.httpx, "post", fake_post)
    monkeypatch.setattr(ss.token_store, "load_token", lambda: "secret-token-abc")
    ss._permission_cache.clear()

    body = ss.tushare_permission(refresh=True)
    assert body["ok"] is True and body["tier"] == "standard"
    assert "2000" in body["tier_label"]
    assert len(body["checks"]) == 10
    by_api = {c["api"]: c for c in body["checks"]}
    assert by_api["daily"]["allowed"] is True
    assert by_api["index_dailybasic"]["allowed"] is False
    assert "secret-token-abc" not in str(body)
    assert "***" in by_api["news"]["reason"]

    # 15 分钟内命中缓存，不重复请求接口
    again = ss.tushare_permission()
    assert again["tier"] == "standard" and len(seen) == 10
    ss.tushare_permission(refresh=True)
    assert len(seen) == 20


def test_feature_tier_and_missing_token(monkeypatch):
    monkeypatch.setattr(ss.httpx, "post", lambda *a, **k: _Resp(0))
    monkeypatch.setattr(ss.token_store, "load_token", lambda: "t")
    ss._permission_cache.clear()
    assert ss.tushare_permission(refresh=True)["tier"] == "feature"

    monkeypatch.setattr(ss.token_store, "load_token", lambda: "")
    body = ss.tushare_permission(refresh=True)
    assert body["ok"] is False and body["checks"] == []


def test_api_permission_route(monkeypatch):
    monkeypatch.setattr(ss, "tushare_permission",
                        lambda refresh=False: {"ok": True, "tier": "standard"})
    resp = client.get("/api/v1/config/tushare/permission?refresh=true")
    assert resp.status_code == 200
    assert resp.json()["tier"] == "standard"

def test_rate_limit_counts_as_permission(monkeypatch):
    """限频说明接口已开通，不能误判为未开通。"""
    ok, reason = ss._probe_allowed(40203,
        "抱歉，您访问接口(stk_mins)频率超限(1次/分钟)")
    assert ok is True and "限" in reason
    ok, reason = ss._probe_allowed(40203, "抱歉，您没有接口(rt_k)访问权限")
    assert ok is False and "没有接口" in reason
    ok, _ = ss._probe_allowed(0, "")
    assert ok is True
    # rt_min 的频率参数必须大写
    assert ss._probe_params("rt_min", {}, "20261214")["freq"] == "1MIN"
    assert ss._probe_params("stk_mins", {}, "20261214")["freq"] == "5min"
