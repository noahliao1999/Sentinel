"""pull 命令单元测试：注入假数据源验证断点续传，不打网络。"""

from datetime import date

import pytest

from data.pull import pull, resolve_range
from data.sources.base import DailyBar, DataSource
from data.storage.manifest import PullManifest


class FakeSource(DataSource):
    def __init__(self, days):
        self.days = days
        self.calls = []

    def trading_days(self, start, end):
        return [d for d in self.days if start <= d <= end]

    def daily_by_date(self, day):
        self.calls.append(day)
        return [DailyBar("000001.SZ", day, 10, 10.5, 9.5, 10, 10, 0, 0, 100, 1000)]

    def benchmark_daily(self, code, start, end):
        return []


@pytest.fixture
def tmp_data_dir(tmp_path, monkeypatch):
    monkeypatch.setenv("SENTINEL_DATA_DIR", str(tmp_path))
    return tmp_path


def test_resolve_range_years():
    start, end = resolve_range(1, None, None)
    assert (end - start).days >= 364


def test_resolve_range_explicit():
    start, end = resolve_range(None, "2015-01-01", "2015-12-31")
    assert start == date(2015, 1, 1)
    assert end == date(2015, 12, 31)


def test_pull_fetches_all_days_first_time(tmp_data_dir):
    days = [date(2025, 1, 2), date(2025, 1, 3)]
    src = FakeSource(days)
    fetched = pull(date(2025, 1, 1), date(2025, 1, 31), source=src, progress=False)
    assert fetched == 2
    assert src.calls == days
    assert len(PullManifest()) == 2


def test_pull_skips_completed_days(tmp_data_dir):
    days = [date(2025, 1, 2), date(2025, 1, 3)]
    manifest = PullManifest()
    manifest.mark(days[0])
    manifest.save()
    src = FakeSource(days)
    fetched = pull(date(2025, 1, 1), date(2025, 1, 31), source=src, progress=False)
    assert fetched == 1
    assert src.calls == [days[1]]
