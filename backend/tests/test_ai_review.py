"""大模型配置与个股 AI 研判接口测试（不实际联网、不写入真实配置）。"""
from datetime import date
from unittest.mock import patch

from fastapi.testclient import TestClient

from backend.app.api.v1 import ai_review as review_api
from backend.app.main import app
from backend.app.services import llm_store

client = TestClient(app)


def test_llm_config_roundtrip_and_key_not_leaked(monkeypatch, tmp_path):
    monkeypatch.setattr(llm_store, "data_dir", lambda: tmp_path)
    r = client.get("/api/v1/config/llm")
    assert r.status_code == 200 and r.json()["configured"] is False

    r = client.put("/api/v1/config/llm", json={
        "base_url": "https://api.example.com/v1/",
        "model": "gpt-4o-mini", "api_key": "sk-secret",
    })
    assert r.status_code == 200
    assert r.json() == {"base_url": "https://api.example.com/v1",
                        "model": "gpt-4o-mini",
                        "api_key_set": True, "configured": True}
    assert "sk-secret" not in r.text
    assert "sk-secret" not in client.get("/api/v1/config/llm").text

    # 前端不回传密钥时保留原值；非法地址被拒绝
    client.put("/api/v1/config/llm", json={
        "base_url": "https://api.example.com/v1", "model": "new-model", "api_key": "",
    })
    assert llm_store.load_config()["api_key"] == "sk-secret"
    bad = client.put("/api/v1/config/llm", json={
        "base_url": "ftp://x", "model": "m", "api_key": "",
    })
    assert bad.status_code == 400

    client.delete("/api/v1/config/llm")
    assert client.get("/api/v1/config/llm").json()["configured"] is False


def test_ai_review_packages_data_and_returns_model_text():
    detail = {
        "available": True, "code": "002119.SZ", "name": "康强电子",
        "industry": "电子元件", "date": "2026-12-18",
        "quote": {"close": 21.92, "pct_chg": 9.98, "amount_wan": 91656.0,
                  "vol_ratio": 1.67, "boards": 1, "one_word": False,
                  "t_word": False, "sealed_up": True},
        "stats": {"pct_5d": 20.1, "vs_ma20_pct": 18.0},
        "odds": {"prob_pct": 16.0, "sample_count": 12933, "level": "连板高度×封板形态×量能"},
        "factors": {"overall": 66.1, "dimensions": [
            {"name": "资金面", "score": 57.0, "level": "中性偏强", "items": []}]},
        "pool_detail": {"available": True, "pool": "涨停板", "fund_wan": 3499.3},
        "bars": [{"day": "2026-12-18", "pct_chg": 9.98, "close": 21.92,
                  "vol_ratio": 1.67, "boards": 1, "state": "涨停封板"}],
    }
    dist = {"available": True, "dimension_label": "涨停封板基准", "samples": 34675,
            "up": {"prob_pct": 58.5}, "down": {"prob_pct": 41.4},
            "buckets": [{"label": "封板", "prob_pct": 21.9, "base_pct": 21.9}]}

    def fake_dist(code, target, dims, lookback_days=420):
        names = {"fund": "资金面", "tech": "技术面", "emotion": "情绪面"}
        label = " + ".join(names[d] for d in dims) if dims else "涨停封板基准"
        return {**dist, "dimension_label": label}

    class FakeResponse:
        status_code = 200

        def json(self):
            return {"choices": [{"message": {"content": "次日偏强，注意炸板风险。"}}]}

        text = ""

    context = {
        "大盘宏观": {"指数与量能": {"量能": {"两市成交额亿元": 13466.4}}},
        "个股消息面": {"可用": True, "新闻": [
            {"时间": "2026-12-18 22:08:00", "标题": "康强电子获北向资金净买入", "摘要": "x", "来源": "证券时报"}]},
        "大盘消息面": {"可用": True, "新闻": []},
        "说明": "测试",
    }
    with patch.object(review_api.llm_store, "load_config", return_value={
        "base_url": "https://api.example.com/v1", "api_key": "sk-secret",
        "model": "gpt-4o-mini",
    }), patch.object(review_api.next_limit, "detail", return_value=detail), \
         patch.object(review_api.dist_module, "distribution", side_effect=fake_dist), \
         patch.object(review_api, "_context_payload", return_value=context), \
         patch.object(review_api.httpx, "post", return_value=FakeResponse()) as post:
        r = client.post("/api/v1/analysis/stock/ai-review", json={
            "code": "002119", "day": "2026-12-18", "dimensions": ["fund", "tech"],
        })

    assert r.status_code == 200
    body = r.json()
    assert body["content"] == "次日偏强，注意炸板风险。"
    assert body["model"] == "gpt-4o-mini" and body["date"] == "2026-12-18"
    kwargs = post.call_args.kwargs
    assert kwargs["headers"]["Authorization"] == "Bearer sk-secret"
    prompt = kwargs["json"]["messages"][1]["content"]
    assert "康强电子" in prompt and "58.5" in prompt and "16.0" in prompt
    assert "资金面 + 技术面" in prompt
    # 消息面与大盘宏观确实打包进 prompt
    assert "大盘宏观" in prompt and "康强电子获北向资金净买入" in prompt
    assert "13466.4" in prompt
    assert post.call_args.args[0] == "https://api.example.com/v1/chat/completions"


def test_ai_review_requires_config():
    with patch.object(review_api.llm_store, "load_config", return_value={
        "base_url": "", "api_key": "", "model": "",
    }):
        r = client.post("/api/v1/analysis/stock/ai-review", json={"code": "002119"})
    assert r.status_code == 400
    assert "配置大模型" in r.json()["detail"]


def test_endpoint_normalization():
    assert review_api._endpoint("https://x/v1/") == "https://x/v1/chat/completions"
    assert review_api._endpoint("https://x") == "https://x/v1/chat/completions"
    assert review_api._endpoint("https://x/v1/chat/completions") == \
        "https://x/v1/chat/completions"
    assert review_api._endpoint("https://open.bigmodel.cn/api/paas/v4/") == \
        "https://open.bigmodel.cn/api/paas/v4/chat/completions"
    assert review_api._endpoint("https://dashscope.aliyuncs.com/compatible-mode/v1") == \
        "https://dashscope.aliyuncs.com/compatible-mode/v1/chat/completions"
