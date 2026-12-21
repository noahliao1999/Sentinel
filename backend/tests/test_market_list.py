"""市场股票列表：实时拉取、行业筛选、代码/名称搜索、失败要报错。"""

import pandas as pd
import pytest
from fastapi.testclient import TestClient

from backend.app.main import app
from backend.app.services import market_list_service as svc

client = TestClient(app)


class _FakePro:
    def __init__(self, df):
        self._df = df
        self.calls = 0

    def stock_basic(self, **kwargs):
        self.calls += 1
        return self._df


def _df():
    return pd.DataFrame([
        {"ts_code": "000001.SZ", "name": "平安银行", "industry": "银行",
         "area": "深圳", "list_date": "19910403", "list_status": "L"},
        {"ts_code": "600519.SH", "name": "贵州茅台", "industry": "酿酒行业",
         "area": "贵州", "list_date": "20010827", "list_status": "L"},
        {"ts_code": "000002.SZ", "name": "万科A", "industry": "房地产",
         "area": "深圳", "list_date": "19910129", "list_status": "L"},
    ])


@pytest.fixture
def fake_source(monkeypatch):
    """注入假 token 与假 pro，记录调用次数。"""
    pro = _FakePro(_df())
    monkeypatch.setattr(svc.token_store, "load_token", lambda: "tok")
    # 服务直接 import tushare 并调 pro_api；这里 patch ts.pro_api 与 set_token
    import tushare as ts
    monkeypatch.setattr(ts, "set_token", lambda token: None)
    monkeypatch.setattr(ts, "pro_api", lambda: pro)
    return pro


def test_fetch_all_and_industries(fake_source):
    data = svc.fetch_stocks()
    assert data["total"] == 3 and data["count"] == 3
    assert "银行" in data["industries"] and "酿酒行业" in data["industries"]
    assert data["stocks"][0]["ts_code"] == "000001.SZ"
    assert "实时拉取" in data["source"]
    assert fake_source.calls == 1


def test_filter_by_industry(fake_source):
    data = svc.fetch_stocks(industry="银行")
    assert data["total"] == 3  # 总数始终是拉到的全量
    assert data["count"] == 1
    assert data["stocks"][0]["name"] == "平安银行"


def test_search_by_code_and_name(fake_source):
    by_code = svc.fetch_stocks(keyword="600519")
    assert by_code["count"] == 1 and by_code["stocks"][0]["name"] == "贵州茅台"
    by_name = svc.fetch_stocks(keyword="万科")
    assert by_name["count"] == 1 and by_name["stocks"][0]["ts_code"] == "000002.SZ"
    # 代码带后缀也能搜
    by_full = svc.fetch_stocks(keyword="000001.SZ")
    assert by_full["count"] == 1
    # 行业与搜索叠加
    both = svc.fetch_stocks(industry="银行", keyword="平安")
    assert both["count"] == 1
    neither = svc.fetch_stocks(industry="银行", keyword="茅台")
    assert neither["count"] == 0


def test_each_call_refetches(fake_source):
    svc.fetch_stocks()
    svc.fetch_stocks()
    assert fake_source.calls == 2  # 每次访问都重新拉，不缓存


def test_no_token_raises(monkeypatch):
    monkeypatch.setattr(svc.token_store, "load_token", lambda: "")
    with pytest.raises(ValueError, match="Token"):
        svc.fetch_stocks()


def test_empty_data_raises(monkeypatch):
    monkeypatch.setattr(svc.token_store, "load_token", lambda: "tok")
    import tushare as ts
    monkeypatch.setattr(ts, "set_token", lambda token: None)
    monkeypatch.setattr(ts, "pro_api", lambda: _FakePro(pd.DataFrame()))
    with pytest.raises(RuntimeError, match="为空"):
        svc.fetch_stocks()


def test_api_route(monkeypatch):
    monkeypatch.setattr(svc, "fetch_stocks",
                        lambda industry, keyword: {
                            "total": 1, "industries": ["银行"], "count": 1,
                            "stocks": [{"ts_code": "000001.SZ", "name": "平安银行",
                                        "industry": "银行", "area": "深圳",
                                        "list_date": "19910403"}],
                            "source": "test"})
    resp = client.get("/api/v1/market/stocks?industry=%E9%93%B6%E8%A1%8C&keyword=000001")
    assert resp.status_code == 200
    body = resp.json()
    assert body["count"] == 1 and body["stocks"][0]["name"] == "平安银行"
