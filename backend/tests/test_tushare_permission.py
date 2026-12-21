"""Tushare 权限自检：只报告接口客观实测结果，不推断积分、不回显 Token。"""

from fastapi.testclient import TestClient

from backend.app.main import app
from backend.app.services import settings_service as ss

client = TestClient(app)


class _Resp:
    def __init__(self, code: int, msg: str = "", rows: int = 1):
        self._body = {"code": code, "msg": msg,
                      "data": {"items": [[1]] * rows, "fields": ["ts_code"]}}

    def json(self):
        return self._body


def test_permission_probe_masks_token_and_categorizes(monkeypatch):
    seen = []

    def fake_post(url, json=None, timeout=None):
        seen.append(json["api_name"])
        name = json["api_name"]
        code = 40203 if name in ("limit_list_d", "news", "rt_k", "fund_portfolio") else 0
        msg = "抱歉，您没有接口访问权限 secret-token-abc" if code else ""
        return _Resp(code, msg, rows=0 if code else 1)

    monkeypatch.setattr(ss.httpx, "post", fake_post)
    monkeypatch.setattr(ss.token_store, "load_token", lambda: "secret-token-abc")
    ss._permission_cache.clear()

    body = ss.tushare_permission(refresh=True)
    assert body["ok"] is True and body["tier"] == "unverifiable"
    assert "不能反推" in body["message"]
    assert "官网" in body["tier_label"]
    assert len(body["checks"]) == 14
    assert len(body["points"]) == 9 and len(body["standalone"]) == 5
    by_api = {c["api"]: c for c in body["checks"]}
    assert by_api["daily"]["allowed"] is True
    assert by_api["index_dailybasic"]["allowed"] is True
    assert by_api["fund_portfolio"]["allowed"] is False
    assert "secret-token-abc" not in str(body)
    assert "***" in by_api["news"]["reason"]

    # 15 分钟内命中缓存，不重复请求接口
    again = ss.tushare_permission()
    assert again["tier"] == "unverifiable" and len(seen) == 14
    ss.tushare_permission(refresh=True)
    assert len(seen) == 28


def test_missing_token(monkeypatch):
    monkeypatch.setattr(ss.token_store, "load_token", lambda: "")
    body = ss.tushare_permission(refresh=True)
    assert body["ok"] is False and body["checks"] == []


def test_api_permission_route(monkeypatch):
    monkeypatch.setattr(ss, "tushare_permission",
                        lambda refresh=False: {"ok": True, "tier": "unverifiable"})
    resp = client.get("/api/v1/config/tushare/permission?refresh=true")
    assert resp.status_code == 200
    assert resp.json()["tier"] == "unverifiable"


def test_rate_limit_not_counted_as_available():
    """限频一行数据都没拉到，和没权限一样不算可用；只在文案里区分。"""
    ok, reason = ss._probe_allowed(
        40203, "抱歉，您访问接口(stk_mins)频率超限(1次/小时)", 0)
    assert ok is False and "限" in reason and "没拉到" in reason
    ok, reason = ss._probe_allowed(40203, "抱歉，您没有接口(rt_k)访问权限", 0)
    assert ok is False and "没有接口" in reason
    ok, _ = ss._probe_allowed(0, "", 1)
    assert ok is True
    # rt_min 的频率参数必须大写
    assert ss._probe_params("rt_min", {}, "20261214")["freq"] == "1MIN"
    assert ss._probe_params("stk_mins", {}, "20261214")["freq"] == "5min"


def test_never_infers_tier_from_access(monkeypatch):
    """任何接口组合都不推断积分档位，只报告客观实测结果。"""
    def fake_post(url, json=None, timeout=None):
        code = 0 if json["api_name"] in ("daily", "stk_mins") else 40203
        return _Resp(code, "抱歉，您没有接口访问权限" if code else "",
                     rows=1 if code == 0 else 0)

    monkeypatch.setattr(ss.httpx, "post", fake_post)
    monkeypatch.setattr(ss.token_store, "load_token", lambda: "tok")
    ss._permission_cache.clear()
    body = ss.tushare_permission(refresh=True)
    assert body["tier"] == "unverifiable"
    assert "不能反推" in body["message"]
    assert len(body["points"]) == 9 and len(body["standalone"]) == 5
    assert all(c["category"] == "points" for c in body["points"])
    assert all(c["category"] == "standalone" for c in body["standalone"])
    # 所有接口都可用时依然不推断档位
    monkeypatch.setattr(ss.httpx, "post", lambda *a, **k: _Resp(0, rows=1))
    assert ss.tushare_permission(refresh=True)["tier"] == "unverifiable"

def test_zero_rows_not_counted_as_available():
    """非交易日 code=0 但 0 行数据，不能算可用（这是之前的 bug）。"""
    ok, reason = ss._probe_allowed(0, "", 0)
    assert ok is False and "0 行" in reason
    ok, _ = ss._probe_allowed(0, "", 5575)
    assert ok is True


def test_thresholds_use_current_api_doc_not_stale_summary():
    """门槛标注用接口文档页现行值，不用过时汇总表数字。

    官方汇总表(doc_id=290/108)写 share_float/index_dailybasic/opt_daily
    为 3000/4000/5000，但接口页(doc_id=160/128/159)现行是 120/2000/2000。
    用旧数字会让 2000 积分用户误以为「越权」（实为假矛盾）。
    """
    thresholds = {name: minimum for name, _, minimum, _, _, _ in ss._PERMISSION_PROBES}
    assert thresholds["share_float"] == "120"
    assert thresholds["index_dailybasic"] == "2000 起"
    assert thresholds["opt_daily"] == "2000 起"
    assert thresholds["fund_portfolio"] == "5000 起"  # 这个两处一致，确实无权限
