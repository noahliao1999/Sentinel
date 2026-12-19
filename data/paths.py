"""数据目录约定：数据存项目外的 ~/vigil-data/，不进 git 仓库。"""

import os
from pathlib import Path

# 可用环境变量 SENTINEL_DATA_DIR 覆盖（部署/多环境时有用）
DEFAULT_DATA_DIR = Path.home() / "vigil-data"


def data_dir() -> Path:
    """返回数据根目录，必要时创建。"""
    custom = os.getenv("SENTINEL_DATA_DIR")
    root = Path(custom).expanduser() if custom else DEFAULT_DATA_DIR
    root.mkdir(parents=True, exist_ok=True)
    return root


def daily_path(year: int) -> Path:
    """某一年日线 Parquet 文件路径。"""
    return data_dir() / f"daily_{year}.parquet"


def manifest_path() -> Path:
    """断点续传清单路径：记录哪些交易日已拉取完成。"""
    return data_dir() / "manifest.json"
