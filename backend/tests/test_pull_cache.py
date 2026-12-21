"""数据拉取后的缓存失效：新增交易日后页面不能还停在旧日期或旧结果。"""

from datetime import date

from backend.app.api.v1 import watchlist as watchlist_api
from backend.app.core.analysis import market
from backend.app.services import pull_service as ps


def test_invalidate_after_pull_clears_memory_and_day_cache(tmp_path, monkeypatch):
    cache_dir = tmp_path / "limit_pools"
    cache_dir.mkdir()
    hit = cache_dir / "2026-12-21.json"
    other = cache_dir / "2026-12-18.json"
    hit.write_text("{}")
    other.write_text("{}")

    cleared = []
    monkeypatch.setattr(ps, "data_dir", lambda: tmp_path)
    monkeypatch.setattr(market, "clear_cache", lambda: cleared.append("market"))
    watchlist_api._CACHE[("k",)] = object()

    ps.invalidate_after_pull(["2026-12-21"])

    assert cleared == ["market"]
    assert not hit.exists()          # 本次新增日期的打板缓存被删
    assert other.exists()            # 其他日期的缓存保留
    assert watchlist_api._CACHE == {}


def test_pull_task_invalidates_cache_after_success(monkeypatch):
    calls = []

    class FakeSource:
        def __init__(self, token):
            self.token = token

        def trading_days(self, begin, finish):
            return [date(2026, 12, 21)]

        def daily_by_date(self, day):
            return [{"ts_code": "000001.SZ", "trade_date": str(day)}]

    class FakeManifest:
        def contains(self, day):
            return False

        def mark(self, day):
            pass

        def save(self):
            pass

    class FakeStore:
        def append(self, bars):
            pass

    monkeypatch.setattr(ps, "TushareSource", FakeSource)
    monkeypatch.setattr(ps, "PullManifest", FakeManifest)
    monkeypatch.setattr(ps, "DailyStore", FakeStore)
    monkeypatch.setattr(ps, "invalidate_after_pull",
                        lambda days: calls.append(list(days)))

    task = ps.PullService().start("fake", start="2026-12-21", end="2026-12-21")
    for _ in range(200):
        if task.status in ("done", "error"):
            break
        import time
        time.sleep(0.01)

    assert task.status == "done"
    assert task.done == 1 and task.count == 1
    assert calls == [["2026-12-21"]]
