"""数据拉取命令：按交易日拉取全市场日线，支持断点续传。

用法（命令行）：
    python -m data.pull --token <TOKEN> --years 1
    python -m data.pull --token <TOKEN> --start 2015-01-01 --end 2026-12-31

token 也可通过环境变量 SENTINEL_TUSHARE_TOKEN 提供，避免出现在命令行历史里。
"""

import argparse
import os
from datetime import date, datetime, timedelta
from typing import Callable

from data.sources.base import DataSource
from data.sources.tushare import TushareSource
from data.storage.manifest import PullManifest
from data.storage.parquet_store import DailyStore

YEAR_CHOICES = (1, 3, 5, 10)


def resolve_range(years: int | None, start: str | None, end: str | None) -> tuple[date, date]:
    """把 --years 或 --start/--end 解析成起止日期。

    --years N 表示从今天往回推 N 年。
    """
    today = date.today()
    if start and end:
        return datetime.strptime(start, "%Y-%m-%d").date(), datetime.strptime(end, "%Y-%m-%d").date()
    if years is None:
        raise ValueError("请指定 --years 或 --start 与 --end")
    if years not in YEAR_CHOICES:
        raise ValueError(f"--years 只能是 {YEAR_CHOICES} 之一")
    # 用 timedelta 近似（365 天/年），足够覆盖需求里的 1/3/5/10 年档位
    return today - timedelta(days=365 * years), today


def pull(start: date, end: date, token: str | None = None, *,
         source: DataSource | None = None, progress: bool = True,
         on_progress: Callable[[int, int, int], None] | None = None) -> int:
    """执行拉取，返回本次新拉取的交易日数量。已完成的交易日自动跳过。

    source 可注入（测试或换数据源用），不传则用 TushareSource + token。
    on_progress(done, total, count) 在每个交易日后回调，供 API 报进度。
    """
    if source is None:
        if not token:
            raise ValueError("未提供 token 且未注入数据源")
        source = TushareSource(token)
    manifest = PullManifest()
    store = DailyStore()

    days = source.trading_days(start, end)
    total = len(days)
    pending = [d for d in days if not manifest.contains(d)]
    if progress:
        print(f"区间 {start} ~ {end}：共 {total} 个交易日，已完成 {total - len(pending)}，待拉取 {len(pending)}")

    fetched = 0
    for idx, day in enumerate(pending, start=1):
        bars = source.daily_by_date(day)
        store.append(bars)
        manifest.mark(day)
        manifest.save()
        fetched += 1
        if progress:
            print(f"[{idx}/{len(pending)}] {day} 拉取 {len(bars)} 条")
        if on_progress:
            on_progress(idx, len(pending), len(bars))

    if progress:
        print(f"完成：本次新增 {fetched} 个交易日，累计 {len(manifest)} 个")
    return fetched


def main() -> None:
    parser = argparse.ArgumentParser(description="拉取全市场日线到 ~/vigil-data/")
    parser.add_argument("--token", default=os.getenv("SENTINEL_TUSHARE_TOKEN"), help="Tushare token")
    parser.add_argument("--years", type=int, choices=YEAR_CHOICES, help="拉取最近 N 年")
    parser.add_argument("--start", help="起始日期 YYYY-MM-DD（需与 --end 一起用）")
    parser.add_argument("--end", help="结束日期 YYYY-MM-DD（需与 --start 一起用）")
    args = parser.parse_args()

    if not args.token:
        parser.error("请提供 --token 或设置环境变量 SENTINEL_TUSHARE_TOKEN")

    try:
        start, end = resolve_range(args.years, args.start, args.end)
    except ValueError as exc:
        parser.error(str(exc))

    pull(start, end, args.token)


if __name__ == "__main__":
    main()
