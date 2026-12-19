# Sentinel（哨兵）

面向中长期趋势股的研究与回测系统。填一次 Tushare Token、选年限拉数据、按五阶段大白话参数定策略、跑回测、看历史表现。半量化工具：系统做筛选与验证，买卖由人决定。仅供研究，不构成投资建议。

## 第一版能做什么

- 从 Tushare 拉取全市场日线，存在你自己的电脑（`~/vigil-data/`），不进 git
- 五阶段策略参数表，每项配大白话说明，新手只改数字
- 用历史数据逐日模拟买卖，收益已扣佣金/印花税/滑点
- 输出总收益率、胜率、最大回撤、收益曲线、交易明细、沪深300对比

第一版只验证策略能不能赚钱。关注池、每日诊断、Flutter App、自动交易、需高积分的数据维度都留给后续阶段。

## 快速开始

```bash
# 1. 安装依赖
python -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt

# 2. 启动后台服务（固定端口 8002）
./restart.sh

# 3. 浏览器打开
# http://localhost:8002
```

`restart.sh` 会把服务作为**独立后台进程**启动（新建会话、脱离终端），关闭终端后服务继续运行。每次执行都会先停掉上次的残留进程、确认端口释放，再启动新服务并做健康检查。日志写在项目根目录的 `server.log`（已被 gitignore）。

> 想临时前台调试（改代码即时生效），才用 `.venv/bin/uvicorn backend.app.main:app --reload --port 8002`；后台服务模式不带 `--reload`，改代码后重新执行 `./restart.sh` 即可。

在网页里：填 Token → 选年限拉数据 → 定策略 → 跑回测 → 看结果。跑回测时会显示实时进度和日志（加载数据 → 批量选股 → 逐日撮合到第几天），一年全市场数据约 10 秒完成。接口文档在 `http://localhost:8002/docs`。

**持久化说明**（都在这台电脑上，不进 git）：

- Token 存在 `~/vigil-data/token.txt`（权限 600），通过 `GET/PUT /api/v1/config/token` 读写。换浏览器、换端口都还能读回；之前只存在浏览器 localStorage 的版本会在页面加载时自动迁移到服务端。
- 拉取的日线存在 `~/vigil-data/daily_YYYY.parquet`，`manifest.json` 记录断点续传进度。端口、终端开关都不影响这些数据。

回测用异步接口：`POST /api/v1/backtest/start` 提交任务，`GET /api/v1/backtest/status/{id}` 看进度/日志，`GET /api/v1/backtest/report/{id}` 取报告；`POST /api/v1/backtest/run` 保留为同步调用。

**当前默认策略（少出手 + 双止损）**：距高点回撤至少 35% 才考虑、同时最多持 1 只、两次买入至少隔 10 天、亏一笔后冷静 20 天；单笔止损 5%，且账户总资金从最高点回撤 10% 就全部平仓、停止开新仓。这组参数在 2023–2024 / 2025 / 2026 三段都为正，但每段只有 3~6 笔交易，样本少、置信度低，不能视为未来收益保证。旧口径（不限出手、无账户止损）可用 `backend/tools/tune_params.py` 对照复现。

也可以只用命令行拉数据：

```bash
export SENTINEL_TUSHARE_TOKEN=<你的token>
python -m data.pull --years 5
```

## 目录

- `backend/`：FastAPI 接口 + 纯 Python 核心引擎（策略、回测、指标）+ 编排服务
- `frontend/`：H5 六步流程（纯静态，零构建）
- `data/`：独立数据服务（Tushare 拉取、Parquet 存储、断点续传）
- `mobile/`：Flutter 端预留（第三版）

后端与数据层不绑定前端载体，H5 与以后的 Flutter 共用同一套只返回纯数据的 API。

## 测试

```bash
pytest backend/tests/ data/tests/
```

## 许可证

MIT © noahliao1999
