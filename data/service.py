"""数据服务门面：后端/回测引擎通过本类请求数据，不直接读文件。

这是"数据服务化"的边界——换数据源或换存储方式，只改这里内部实现，
调用方（核心引擎）不用动。
"""

from datetime import date
from pathlib import Path

import pandas as pd

from data.paths import data_dir
from data.storage.parquet_store import DailyStore

# 单年概况缓存：键含 (路径, 修改时间, 大小)，文件没变就不重复读
_YEAR_CACHE: dict[tuple[str, int, int], dict] = {}
# 股票名称缓存（来自 industry.csv，识别 ST 涨跌停阈值用）
_NAMES_CACHE: tuple[str, int, int, dict[str, str]] | None = None


def _names_from_industry() -> dict[str, str]:
    """读取本地行业缓存里的 ts_code -> name 映射（文件未变则命中缓存）。"""
    global _NAMES_CACHE
    path = data_dir() / "industry.csv"
    if not path.exists():
        return {}
    try:
        st = path.stat()
    except OSError:
        return {}
    if (_NAMES_CACHE is not None and _NAMES_CACHE[0] == str(path)
            and _NAMES_CACHE[1] == st.st_mtime_ns and _NAMES_CACHE[2] == st.st_size):
        return _NAMES_CACHE[3]
    try:
        frame = pd.read_csv(path, dtype=str)
    except Exception:
        return {}
    if "ts_code" not in frame.columns or "name" not in frame.columns:
        return {}
    mapping = dict(zip(frame["ts_code"], frame["name"].fillna("")))
    _NAMES_CACHE = (str(path), st.st_mtime_ns, st.st_size, mapping)
    return mapping


def _inspect_year_file(path: Path) -> dict:
    """只读 ts_code / trade_date 两列，统计当年概况（损坏文件按空处理）。"""
    empty = {"rows": 0, "stocks": 0, "trading_days": 0, "start": None, "end": None,
             "_codes": set()}
    try:
        frame = pd.read_parquet(path, columns=["ts_code", "trade_date"])
    except Exception:
        return empty
    if frame.empty:
        return empty
    dates = pd.to_datetime(frame["trade_date"])
    codes = frame["ts_code"].astype(str)
    return {
        "rows": int(len(frame)),
        "stocks": int(codes.nunique()),
        "trading_days": int(dates.nunique()),
        "start": dates.min().date().isoformat(),
        "end": dates.max().date().isoformat(),
        "_codes": set(codes.unique()),
    }


_MIN_STOCKS_PER_DAY = 100


def _drop_dirty_days(frame: pd.DataFrame) -> pd.DataFrame:
    """剔除当日股票数不足 100 只的脏日期（周末单条/拉数异常残留）。"""
    if frame.empty or "trade_date" not in frame.columns or "ts_code" not in frame.columns:
        return frame
    counts = frame.groupby("trade_date")["ts_code"].nunique()
    bad = counts[counts < _MIN_STOCKS_PER_DAY].index
    if len(bad) == 0:
        return frame
    return frame[~frame["trade_date"].isin(bad)]


class DataService:
    """只读数据服务。拉取由 pull 命令负责，本类只提供查询。"""

    def __init__(self, store: DailyStore | None = None):
        self._store = store or DailyStore()

    def daily(self, start: date, end: date, codes: list[str] | None = None) -> pd.DataFrame:
        """返回日线 DataFrame，列见 data.storage.parquet_store.COLUMNS。

        自动剔除脏日期（当日股票数 < 100 的日期，多为拉数异常产生的周末单条记录），
        避免假交易日进入回测与信号分析。
        """
        frame = self._store.read(start, end, codes)
        return _drop_dirty_days(frame)

    def names(self) -> dict[str, str]:
        """股票代码 -> 名称（本地缓存，无缓存返回空字典）。"""
        return _names_from_industry()

    def available_years(self) -> list[int]:
        """返回已有数据年份（扫描分片文件）。"""
        years = []
        for path in data_dir().glob("daily_*.parquet"):
            try:
                years.append(int(path.stem.split("_")[1]))
            except (IndexError, ValueError):
                continue
        return sorted(years)

    def summary(self) -> dict:
        """已有数据的概况：逐年明细 + 总体汇总（区间、交易日数、股票数、大小）。

        供界面回答"现在本地有哪些数据"，按文件修改时间缓存，不重复扫 parquet。
        """
        files: list[dict] = []
        codes: set[str] = set()
        for path in sorted(data_dir().glob("daily_*.parquet")):
            try:
                year = int(path.stem.split("_")[1])
                stat = path.stat()
            except (IndexError, ValueError, OSError):
                continue
            key = (str(path), stat.st_mtime_ns, stat.st_size)
            info = _YEAR_CACHE.get(key)
            if info is None:
                info = _inspect_year_file(path)
                _YEAR_CACHE[key] = info
            codes |= info["_codes"]
            files.append({
                "year": year,
                "rows": info["rows"],
                "stocks": info["stocks"],
                "trading_days": info["trading_days"],
                "start": info["start"],
                "end": info["end"],
                "size_bytes": stat.st_size,
            })

        if not files:
            return {
                "has_data": False, "years": [], "files": [],
                "start": None, "end": None,
                "trading_days": 0, "rows": 0, "stocks": 0, "size_bytes": 0,
            }

        starts = [f["start"] for f in files if f["start"]]
        ends = [f["end"] for f in files if f["end"]]
        return {
            "has_data": True,
            "years": [f["year"] for f in files],
            "start": min(starts) if starts else None,
            "end": max(ends) if ends else None,
            "trading_days": sum(f["trading_days"] for f in files),
            "rows": sum(f["rows"] for f in files),
            "stocks": len(codes),
            "size_bytes": sum(f["size_bytes"] for f in files),
            "files": files,
        }

    def has_data(self, start: date, end: date) -> bool:
        """区间内是否已有数据（用于回测前校验）。"""
        return not self.daily(start, end).empty
