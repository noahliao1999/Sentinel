"""数据服务门面：后端/回测引擎通过本类请求数据，不直接读文件。

这是"数据服务化"的边界——换数据源或换存储方式，只改这里内部实现，
调用方（核心引擎）不用动。
"""

from datetime import date

import pandas as pd

from data.storage.parquet_store import DailyStore


class DataService:
    """只读数据服务。拉取由 pull 命令负责，本类只提供查询。"""

    def __init__(self, store: DailyStore | None = None):
        self._store = store or DailyStore()

    def daily(self, start: date, end: date, codes: list[str] | None = None) -> pd.DataFrame:
        """返回日线 DataFrame，列见 data.storage.parquet_store.COLUMNS。"""
        return self._store.read(start, end, codes)

    def available_years(self) -> list[int]:
        """返回已有数据年份（扫描分片文件）。"""
        from data.paths import data_dir
        years = []
        for path in data_dir().glob("daily_*.parquet"):
            try:
                years.append(int(path.stem.split("_")[1]))
            except (IndexError, ValueError):
                continue
        return sorted(years)

    def has_data(self, start: date, end: date) -> bool:
        """区间内是否已有数据（用于回测前校验）。"""
        return not self.daily(start, end).empty
