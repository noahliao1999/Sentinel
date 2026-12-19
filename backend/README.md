# backend — API 服务与核心引擎

FastAPI 后端 + 纯 Python 核心引擎。第一版只打通「定策略 → 回测 → 看结果」这条链路。

## 目录职责

- `app/api/v1/`：HTTP 接口，按版本分组。第一版放 `backtest.py`、`strategy.py`、`data.py`。以后加「每日行业龙头」「涨停连板概率」接口也放这里，版本化便于演进。
- `app/core/`：与框架无关的纯逻辑，可被 API、定时任务、命令行复用。
  - `backtest/`：逐日回测、条件单触发（最高/最低价）、交易成本、资金账户。
  - `strategy/`：五阶段参数定义与选股筛选。
  - `diagnostics/`：**预留** — 每日行业龙头、每日诊断、买入建议分（阶段三）。
  - `analysis/`：**预留** — 涨停票连板概率分析（扩展）。
- `app/services/`：编排层，把 core 逻辑和数据服务客户端拼起来。
- `app/schemas/`：请求/响应模型（Pydantic），参数大白话说明也在这里维护。
- `tests/`：单元测试与策略回归测试。

## 约定

- core 层不直接读数据文件，一律通过数据服务接口取数（见 `../data/service.py`），以便换数据源时不动核心逻辑。
- 接口只返回纯数据，不返回页面相关内容，H5 与未来 Flutter 共用同一套 API。

## 已实现模块

- `app/core/strategy/`：`params.py`（五阶段参数 + 大白话）、`indicators.py`（纯 Python 指标）、`filters.py`（选股筛选）
- `app/core/backtest/`：`engine.py`（逐日撮合）、`costs.py`（交易成本）、`models.py`（账户/持仓）、`metrics.py`（指标）、`benchmark.py`（沪深300对比）
- `app/services/backtest_service.py`：编排层，数据 → 引擎 → 指标 → 基准 → 报告
- `app/schemas/backtest.py`：回测报告数据契约
- `tests/`：32 个测试（单元 + API 集成）

## 启动

```bash
# 项目根安装依赖
pip install -r requirements.txt

# 启动 API（项目根目录执行）
uvicorn backend.app.main:app --reload --port 8000
# 接口文档 http://localhost:8000/docs
```

## 接口

- `GET /health` — 健康检查
- `GET /api/v1/strategy/params` — 五阶段参数表（默认值 + 大白话说明）
- `GET /api/v1/data/status` — 已有数据年份 + 概况（逐年明细、覆盖区间、交易日数、股票数、大小）
- `GET /api/v1/data/check?start=&end=` — 区间数据校验
- `POST /api/v1/backtest/run` — 运行回测，body 可含 `start`/`end`/`params`

## 回测口径

- 最高价判断止盈、最低价判断止损；同日双触发保守按止损先。
- 触发价成交并扣滑点，买入按收盘价加滑点；佣金（万三，最低5元）+ 印花税（千一，仅卖出）计入。
- 最多持有 N 日到期按收盘价卖出；防未来函数（只用截至当日数据）。
- 量比/换手需 `daily_basic`（高积分），拿不到时标注"未验证"、不静默否决。
