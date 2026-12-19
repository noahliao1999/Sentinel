"""日线 Parquet 存储：按年分片，追加时按 (ts_code, trade_date) 去重。"""

from datetime import date

import pandas as pd

from data.paths import daily_path
from data.sources.base import DailyBar

# Parquet 列顺序（固定，保证分片结构一致）
COLUMNS = [
    "ts_code", "trade_date", "open", "high", "low", "close",
    "pre_close", "change", "pct_chg", "vol", "amount",
]


class DailyStore:
    """全市场日线的读写门面。数据以 Parquet 按年存放。"""

    def append(self, bars: list[DailyBar]) -> None:
        """把一批日线追加进对应年份的分片，重复记录按最新覆盖。"""
        if not bars:
            return
        frame = self._to_frame(bars)
        for year, group in frame.groupby("year"):
            path = daily_path(int(year))
            if path.exists():
                old = pd.read_parquet(path)
                group = pd.concat([old, group], ignore_index=True)
            group = group.drop_duplicates(subset=["ts_code", "trade_date"], keep="last")
            group = group.sort_values(["trade_date", "ts_code"])
            group = group[COLUMNS]
            group.to_parquet(path, index=False)

    def read(self, start: date, end: date, codes: list[str] | None = None) -> pd.DataFrame:
        """读取 [start, end] 区间的日线，可选按股票代码过滤。返回按日期、代码排序的 DataFrame。"""
        frames = []
        for year in range(start.year, end.year + 1):
            path = daily_path(year)
            if not path.exists():
                continue
            frames.append(pd.read_parquet(path))
        if not frames:
            return pd.DataFrame(columns=COLUMNS)
        result = pd.concat(frames, ignore_index=True)
        result["trade_date"] = pd.to_datetime(result["trade_date"]).dt.date
        mask = (result["trade_date"] >= start) & (result["trade_date"] <= end)
        result = result[mask]
        if codes:
            result = result[result["ts_code"].isin(codes)]
        return result.sort_values(["trade_date", "ts_code"]).reset_index(drop=True)

    @staticmethod
    def _to_frame(bars: list[DailyBar]) -> pd.DataFrame:
        rows = []
        for bar in bars:
            row = {
                "ts_code": bar.ts_code,
                "trade_date": bar.trade_date,
                "open": bar.open,
                "high": bar.high,
                "low": bar.low,
                "close": bar.close,
                "pre_close": bar.pre_close,
                "change": bar.change,
                "pct_chg": bar.pct_chg,
                "vol": bar.vol,
                "amount": bar.amount,
                "year": bar.trade_date.year,
            }
            rows.append(row)
        return pd.DataFrame(rows)
