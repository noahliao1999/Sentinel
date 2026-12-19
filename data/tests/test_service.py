"""DataService 数据概况测试：只读临时目录，不碰真实数据。"""

from datetime import date

from data.service import DataService
from data.sources.base import DailyBar
from data.storage.parquet_store import DailyStore


def make_bar(code, day, close=10.0):
    return DailyBar(code, day, close, close + 0.5, close - 0.5, close,
                    close, 0.0, 0.0, 1000.0, 10000.0)


def test_summary_empty(tmp_path, monkeypatch):
    monkeypatch.setenv("SENTINEL_DATA_DIR", str(tmp_path))
    s = DataService().summary()
    assert s["has_data"] is False
    assert s["years"] == []
    assert s["files"] == []
    assert s["rows"] == 0 and s["stocks"] == 0 and s["size_bytes"] == 0
    assert s["start"] is None and s["end"] is None


def test_summary_counts_years_and_totals(tmp_path, monkeypatch):
    monkeypatch.setenv("SENTINEL_DATA_DIR", str(tmp_path))
    store = DailyStore()
    store.append([
        make_bar("000001.SZ", date(2024, 12, 31)),
        make_bar("000002.SZ", date(2024, 12, 31)),
        make_bar("000001.SZ", date(2025, 1, 2)),
        make_bar("000002.SZ", date(2025, 1, 2)),
        make_bar("000003.SZ", date(2025, 1, 3)),
    ])
    s = DataService().summary()
    assert s["has_data"] is True
    assert s["years"] == [2024, 2025]
    assert s["rows"] == 5
    assert s["stocks"] == 3           # 跨年去重
    assert s["trading_days"] == 3
    assert s["start"] == "2024-12-31"
    assert s["end"] == "2025-01-03"
    assert s["size_bytes"] > 0
    files = {f["year"]: f for f in s["files"]}
    assert files[2024]["stocks"] == 2
    assert files[2024]["trading_days"] == 1
    assert files[2024]["start"] == "2024-12-31"
    assert files[2025]["stocks"] == 3
    assert files[2025]["trading_days"] == 2
    assert files[2025]["end"] == "2025-01-03"


def test_summary_cache_refreshes_after_append(tmp_path, monkeypatch):
    """追加数据后文件变了，缓存应自动失效、概况随之更新。"""
    monkeypatch.setenv("SENTINEL_DATA_DIR", str(tmp_path))
    store = DailyStore()
    store.append([make_bar("000001.SZ", date(2025, 1, 2))])
    assert DataService().summary()["rows"] == 1

    store.append([make_bar("000002.SZ", date(2025, 1, 6))])
    s = DataService().summary()
    assert s["rows"] == 2
    assert s["stocks"] == 2
    assert s["end"] == "2025-01-06"
