# Sentinel 桌面客户端（macOS）

基于 Flutter 的 macOS 桌面应用。与 H5（`../frontend/`）共用 `../backend/` 的同一套 API，不另起后端、不改 H5 流程。**没有注册登录**，所有个人数据只存本机。

当前阶段只针对 macOS；Android / iOS / Web 目录是 Flutter 模板自带，暂不适配。

## 四个模块

| 模块 | 数据来源 | 说明 |
|---|---|---|
| 量化回测 | 后端 `/api/v1/*` | 已有数据概况 + 数据管理弹窗（一次性拉取）、五阶段策略参数、异步回测、收益曲线与交易明细，完全复用 H5 接口 |
| 板块龙头 | 真实数据 + 本地记录 | 「真实数据」从后端 `analysis/market/leaders` 取本地日线衍生的行业龙头（非实时）；「我的记录」本地持久化、可增删改 |
| 打板 | 真实数据 + 本地记录 | 「真实数据」从后端 `analysis/market/limitup` 取涨停/连板榜（非实时）；「我的记录」本地观察池、人工确认状态 |
| 资金管理 | 本地持久化 | 本金、可用资金、持仓、交易流水与盈亏统计，买入/卖出自动调整资金与持仓 |

量化回测页另提供 **出手胜率**（二级页面）：复用 `POST /api/v1/analysis/signal-odds`，看目标日符合策略的票在历史上同类信号的胜率、盈亏比与样本数；信号级统计与账户级回测互补。

涨跌颜色遵循 A 股习惯：**涨红、跌绿**。

## 真实数据口径

- 后端 `/api/v1/analysis/market/*` 与 `/api/v1/analysis/signal-odds` 均基于**本地已拉取的真实日线**计算，**不是实时行情**。
- 涨停识别按板块阈值（主板 9.8% / 创业板科创板 19.8% / 北交所 29.8% / ST 4.8%），收盘=最高算封板；无逐笔数据，封单额以成交额代替（界面已标注）。
- 连板数往前追溯连续涨停交易日；板块龙头按 Tushare 行业分类聚合当日均涨幅取行业内领涨股（行业分类首次需刷新一次 `POST /api/v1/analysis/market/refresh-industry`，缓存到 `~/vigil-data/industry.csv`）。
- 出手胜率样本不足（< 5 次）标「样本太少，仅供参考」；目标日当天信号不计入历史样本。

## 本地运行

```bash
# 先在仓库根目录启动后端服务
cd .. && ./restart.sh

# 再启动桌面端（本机 Xcode 27 下请用 Flutter 3.50+）
cd app && fvm use 3.50.0 && fvm flutter run -d macos
# 或未装 fvm：
# /Users/dddd/fvm/versions/3.50.0/bin/flutter run -d macos
```

> 构建环境说明：默认 Flutter 3.27.4 的 macOS 打包脚本调用 `lipo -verify_arch` 的方式与 Xcode 27 不兼容，会在 `release_unpack_macos` 阶段失败；3.50.0 实测 `flutter build macos` 通过。静态分析与测试在 3.27 / 3.50 下均通过。同时把部署目标从模板的 10.14 抬到 12.0（Podfile 与 Xcode 工程均已设置）。

默认服务地址 `http://127.0.0.1:8002`，可在量化回测页的「连接设置」里修改并应用。macOS entitlements 已加入 `com.apple.security.network.client`，打包后也可访问本机服务。

## 本地数据与隐私

- 存储键：`app.leaders.v1`、`app.limitup.v1`、`app.funds.v1`、`server.baseUrl`（shared_preferences）
- Token 保存在运行后端服务的这台电脑（`~/vigil-data/token.txt`），App 本身不存 Token 明文之外的信息
- 板块龙头/打板的「真实数据」是本地历史日线衍生结果（非实时）；「我的记录」是纯本地人工录入

## 接口一览（App 使用）

```text
# 量化 / 回测（与 H5 共用）
GET/PUT/DELETE /api/v1/config/token
GET  /api/v1/data/status · POST /api/v1/data/pull · GET /api/v1/data/pull/{task_id}
GET  /api/v1/strategy/params
POST /api/v1/backtest/start · GET /api/v1/backtest/status/{task_id} · GET /api/v1/backtest/report/{task_id}

# 板块龙头 / 打板（本地日线衍生，非实时）
GET  /api/v1/analysis/market/leaders?day=YYYY-MM-DD&limit=40
GET  /api/v1/analysis/market/limitup?day=YYYY-MM-DD&limit=60
GET  /api/v1/analysis/market/days
GET  /api/v1/analysis/market/industry-status
POST /api/v1/analysis/market/refresh-industry

# 出手胜率
GET  /api/v1/analysis/signal-odds/days
POST /api/v1/analysis/signal-odds  {day?, params?, lookback_days}
```

## 校验

```bash
flutter analyze
flutter test
flutter build macos
```

## 约定

- 只改 `app/` 目录；后端与 H5 保持原样
- 迭代粒度：一个功能一次提交并推送
- 仅供研究，不构成投资建议
