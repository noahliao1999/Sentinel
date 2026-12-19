# data — 数据层（独立服务）

命令触发才拉取数据；数据存在项目外的 `~/vigil-data/`，不进 git 仓库。后端通过服务请求数据，不直接读文件——以后换数据源只改这里。

## 目录职责

- `sources/`：数据源适配器。当前接入 Tushare（200 积分档日线）。以后换/加数据源，新增一个适配器即可。
  - 预留：`limit_up.py`（涨停连板分析所需涨停/连板数据）、`sector.py`（行业龙头所需行业分类与行情）。
- `storage/`：Parquet 读写、断点续传、数据清单（哪些年份已拉全）。
- `tests/`：数据层测试。

## 已实现模块

- `sources/base.py`：`DataSource` 抽象 + `DailyBar` 数据类（换数据源只实现这个接口）
- `sources/tushare.py`：Tushare 实现（日线、交易日历、基准指数）；拉不到明确抛错，不静默返回空
- `paths.py`：数据目录 `~/vigil-data/`，可用 `SENTINEL_DATA_DIR` 环境变量覆盖
- `storage/parquet_store.py`：按年分片 Parquet，追加按 (代码,日期) 去重
- `storage/manifest.py`：断点续传清单（记录已拉取交易日）
- `pull.py`：`pull` 命令，支持 1/3/5/10 年、进度、断点续传
- `service.py`：`DataService` 只读门面，后端/回测经它取数

## 拉取数据

```bash
# token 走环境变量，避免进命令行历史
export SENTINEL_TUSHARE_TOKEN=<你的token>
python -m data.pull --years 1
# 或指定区间
python -m data.pull --start 2015-01-01 --end 2026-12-31
```

数据落在 `~/vigil-data/daily_YYYY.parquet`，不进 git。中断后再跑同一命令会自动跳过已完成交易日。

## 扩展预留

「每日行业龙头」「涨停票连板概率分析」需要的数据也由本层统一拉取与存储（`sources/` 下预留 `limit_up.py`、`sector.py`），分析逻辑放在 `backend/app/core/`，本层只负责取数和存数。
