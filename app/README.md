# Sentinel 桌面客户端（macOS）

基于 Flutter 的 macOS 桌面应用。与 H5（`../frontend/`）共用 `../backend/` 的同一套 API，不另起后端、不改 H5 流程。**没有注册登录**，所有个人数据只存本机。

当前阶段只针对 macOS；Android / iOS / Web 目录是 Flutter 模板自带，暂不适配。

## 四个模块

| 模块 | 数据来源 | 说明 |
|---|---|---|
| 量化回测 | 后端 `/api/v1/*` | 已有数据概况 + 数据管理弹窗（一次性拉取）、五阶段策略参数、异步回测、收益曲线与交易明细，完全复用 H5 接口 |
| 板块龙头 | 真实数据 + 本地记录 | 「真实数据」从后端 `analysis/market/leaders` 取本地日线衍生的行业龙头（非实时）；「我的记录」本地持久化、可增删改 |
| 打板 | 东财榜单 + 本地日线 + 本地记录 | 「真实数据」展示 **涨停板 / 涨停炸板 / 跌停板 / 跌停炸板** 四池：近期交易日取东方财富盘后榜单（含连板数、开板/回封次数、首次/最后封板时间、封单额、涨停统计），历史日期退回本地日线近似；支持按 一字板 / 回封 / 首板 / 2板 / 3板+ / 连板≥2天 等筛选并显示命中数与占比，附封板率、一字板占比、回封占比、连板占比；市场情绪周期降为底部折叠参考。「我的记录」本地观察池、人工确认状态 |
| 资金管理 | 本地持久化 + 本地收盘价 | 本金、可用资金、持仓、交易流水与盈亏统计，买入/卖出自动调整资金与持仓；支持「按收盘价估值」（本地日线，非实时）、持仓止损/止盈价与**盘后提醒**（汇总持仓 + 打板池 + 龙头池记录做本地日线体检）、仓位/风险计算器、交易复盘（平仓胜率/已实现盈亏/月度已实现）、JSON 导出/导入 |

量化回测页另提供 **出手胜率**（二级页面）：复用 `POST /api/v1/analysis/signal-odds`，看目标日符合策略的票在历史上同类信号的胜率、盈亏比与样本数；信号级统计与账户级回测互补。

涨跌颜色遵循 A 股习惯：**涨红、跌绿**。

## 真实数据口径

- 后端 `/api/v1/analysis/market/*` 与 `/api/v1/analysis/signal-odds` 均基于**本地已拉取的真实日线**计算，**不是实时行情**。
- 涨停识别统一走价格口径（`market_rules.limit_status`）：由昨收按板块规则算出涨停价，最高价触及涨停价才算涨停、收盘封在涨停价才算封板；主板 ST 若价格越过 5% 区间自动按 10% 档位（创业板/科创板 ST 仍 20%）。不再用「涨幅≥4.8% 就算 ST 涨停」的旧阈值口径（会把只涨 5%~7%、并未触及涨停价的 ST 股误判为涨停，导致涨停家数虚高）。东财榜单不可回溯的历史日期无逐笔数据，封单额/开板次数/封板时间无法得到（界面已标注）。
- **打板四池口径**：涨停板=收盘封在涨停价；涨停炸板=最高价触及涨停价但收盘未封死；跌停板=收盘封在跌停价；跌停炸板=最低价触及跌停价但收盘未封死（本地日线近似，不含地天板）。连板=连续收盘封板天数（东财 `lbc` 同口径，炸板打断连板）；回封次数=开板后重新封板次数（东财 `zbc/oc`，历史日期只能识别 T 字板近似记 1 次）；一字板=开/高/低/收均为涨停价；主板 ST 若当日价格越过 5% 区间按 10% 档位自适应（部分 ST 实际 10%），新股无涨跌幅限制不计入任何池。
- 连板数往前追溯连续涨停交易日；板块龙头按 Tushare 行业分类聚合当日均涨幅取行业内领涨股（行业分类首次需刷新一次 `POST /api/v1/analysis/market/refresh-industry`，缓存到 `~/vigil-data/industry.csv`）。
- 打板四池接口 `GET /api/v1/analysis/market/limitpools?day=&refresh=` 返回四池明细 + 汇总（封板率/一字板/回封/连板占比、连板梯队），`refresh=true` 强制重新抓取东财榜单并写入 `~/vigil-data/limit_pools/` 缓存。
- 市场情绪接口 `GET /api/v1/analysis/market/sentiment` 给出涨停/封板/跌停/封死家数、炸板率、昨涨停溢价、涨跌宽度、最高连板与连板梯队、等权指数相对 MA20 的择时状态；在打板页底部折叠展示（辅助参考）。**涨停/跌停/炸板/连板家数与打板四池同源**（东财榜单优先），避免同页出现两套互相矛盾的数字；宽度/昨涨停溢价/等权指数/择时仍由本地全市场日线计算。注意：打板四池按东财榜单口径通常不含 ST，情绪面板的涨跌家数/宽度则是全市场口径，两者统计范围不同属正常。
- 出手胜率样本不足（< 5 次）标「样本太少，仅供参考」；目标日当天信号不计入历史样本；另给 Wilson 95% 胜率区间、单笔期望、平均持有与「全市场同类信号」基准对照。
- 行情估值接口 `GET /api/v1/analysis/market/quotes?codes=000001,600000.SH` 返回本地最近交易日收盘价（裸代码/带后缀均可，≤200 只），只用于资金页估值，非实时。
- 盘后体检接口 `GET /api/v1/analysis/market/watch?codes=...` 返回收盘、涨跌幅、MA20 偏离、20 日回撤、5 日涨幅与涨跌停状态（复权价算指标），供资金页「盘后提醒」汇总持仓与打板池/龙头池记录；仅陈述事实，不构成买卖建议。

## 回测口径（真实性与风控）

- **复权**：用日线 `pct_chg` 累乘重建后复权收盘价，OHLC 同步换算，撮合、止损、支撑压力全部在复权空间计算，避免除权跳空造成假信号/假止损（收益口径=分红再投资）。
- **涨跌停/停牌**：涨停封板（收盘=最高）不可买入；跌停封死（收盘=最低）不可卖出并顺延，熔断后继续每日尝试清仓；普通止损若跳空低开按 `min(止损价, 开盘价)` 成交。
- **股票池过滤**：默认剔除 ST、上市不足 60 个交易日、当日成交额低于 3000 万的股票；可开启「大盘择时过滤」（等权指数在 MA20 下方不开新仓）。ST 按**当前名称快照**识别（本地无历史名称变更数据），历史 ST 可能漏判。
- **成本**：印花税 0.05%（卖出，2023-08-28 起）、过户费 0.001%（双向）、佣金万三最低 5 元、滑点 0.05%。
- **指标**：年化收益（242 交易日）、年化波动、夏普、卡玛、最大回撤及持续天数、利润因子、盈亏比、均赚/均亏、单笔期望、平均持有、最长连亏，并附全市场等权基准对比与**月度收益**（首月基准为初始资金）。
- **选票排序**：同一天多只股票通过筛选而只能开一仓时，按「距高点回撤越深越优先 → 近 N 日涨幅越小 → 代码升序」取第一只，不依赖数据行顺序。
- **滑点敏感性**：报告页可按需运行（`POST /api/v1/backtest/sensitivity`），同一份数据与筛选结果下按多档滑点重跑撮合，显示收益随滑点衰减；5 年区间约 1–2 分钟。
- **账户风控**：账户从峰值回撤达到阈值全部平仓并停手；可设冷却交易日数，冷却结束后恢复。
- 真实数据回测仍受限于日线粒度、样本量与历史规律失效风险，结果不代表未来收益。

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
- 板块龙头/打板的「真实数据」是盘后数据（非实时）：打板四池近期取东方财富公开榜单、历史日期与龙头榜/情绪由本地历史日线衍生；「我的记录」是纯本地人工录入

## 接口一览（App 使用）

```text
# 量化 / 回测（与 H5 共用）
GET/PUT/DELETE /api/v1/config/token
GET  /api/v1/data/status · POST /api/v1/data/pull · GET /api/v1/data/pull/{task_id}
GET  /api/v1/strategy/params
POST /api/v1/backtest/start · GET /api/v1/backtest/status/{task_id} · GET /api/v1/backtest/report/{task_id}
POST /api/v1/backtest/sensitivity  {start, end, params?, slippages?}

# 板块龙头 / 打板（本地日线衍生，非实时）
GET  /api/v1/analysis/market/leaders?day=YYYY-MM-DD&limit=40
GET  /api/v1/analysis/market/limitpools?day=YYYY-MM-DD&refresh=false
GET  /api/v1/analysis/market/limitup?day=YYYY-MM-DD&limit=60
GET  /api/v1/analysis/market/days
GET  /api/v1/analysis/market/industry-status
POST /api/v1/analysis/market/refresh-industry
GET  /api/v1/analysis/market/sentiment?day=YYYY-MM-DD&recent=10&ma_window=20
GET  /api/v1/analysis/market/quotes?codes=000001,600000.SH
GET  /api/v1/analysis/market/watch?codes=000001,600000.SH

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
