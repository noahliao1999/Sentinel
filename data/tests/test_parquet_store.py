"""Parquet 存储单元测试：用临时目录，不碰真实数据。"""

from datetime import date

import pytest

from data.sources.base import DailyBar
from data.storage.parquet_store import DailyStore


@pytest.fixture
def tmp_data_dir(tmp_path, monkeypatch):
    monkeypatch.setenv("SENTINEL_DATA_DIR", str(tmp_path))
    return tmp_path


def make_bar(code, day, close=10.0):
    return DailyBar(code, day, close, close + 0.5, close - 0.5, close,
                    close, 0.0, 0.0, 1000.0, 10000.0)


def test_append_and_read(tmp_data_dir):
    store = DailyStore()
    store.append([
        make_bar("000001.SZ", date(2025, 1, 2), 10.0),
        make_bar("000002.SZ", date(2025, 1, 2), 20.0),
    ])
    df = store.read(date(2025, 1, 1), date(2025, 1, 31))
    assert len(df) == 2
    assert df["ts_code"].tolist() == ["000001.SZ", "000002.SZ"]


def test_append_deduplicates(tmp_data_dir):
    store = DailyStore()
    store.append([make_bar("000001.SZ", date(2025, 1, 2), 10.0)])
    store.append([make_bar("000001.SZ", date(2025, 1, 2), 11.0)])  # 同日覆盖
    df = store.read(date(2025, 1, 1), date(2025, 1, 31))
    assert len(df) == 1
    assert df.iloc[0]["close"] == 11.0


def test_read_filters_by_code(tmp_data_dir):
    store = DailyStore()
    store.append([
        make_bar("000001.SZ", date(2025, 1, 2)),
        make_bar("000002.SZ", date(2025, 1, 2)),
    ])
    df = store.read(date(2025, 1, 1), date(2025, 1, 31), codes=["000001.SZ"])
    assert len(df) == 1
    assert df.iloc[0]["ts_code"] == "000001.SZ"


def test_read_empty_when_no_files(tmp_data_dir):
    df = DailyStore().read(date(2015, 1, 1), date(2015, 12, 31))
    assert df.empty
