# Sentinel 桌面客户端（macOS）

基于 Flutter 的 macOS 桌面应用。与 H5（`../frontend/`）共用 `../backend/` 的同一套 API，不另起后端、不改 H5 流程。**没有注册登录**，所有个人数据只存本机。

当前阶段只针对 macOS；Android / iOS / Web 目录是 Flutter 模板自带，暂不适配。

## 四个模块

| 模块 | 数据来源 | 说明 |
|---|---|---|
| 量化回测 | 后端 `/api/v1/*` | Token、拉取日线、五阶段策略参数、异步回测、收益曲线与交易明细，完全复用 H5 接口 |
| 板块龙头 | 本地持久化 | 板块/龙头/入选理由/关注，内置示例数据明确标注，可清空 |
| 打板 | 本地持久化 | 连板数、封单额、计划价与仓位，状态由人工确认 |
| 资金管理 | 本地持久化 | 本金、可用资金、持仓、交易流水与盈亏统计，买入/卖出自动调整资金与持仓 |

涨跌颜色遵循 A 股习惯：**涨红、跌绿**。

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

默认服务地址 `http://127.0.0.1:8002`，可在「量化回测 → 服务与 Token」里修改并应用。macOS entitlements 已加入 `com.apple.security.network.client`，打包后也可访问本机服务。

## 本地数据与隐私

- 存储键：`app.leaders.v1`、`app.limitup.v1`、`app.funds.v1`、`server.baseUrl`（shared_preferences）
- Token 保存在运行后端服务的这台电脑（`~/vigil-data/token.txt`），App 本身不存 Token 明文之外的信息
- 板块龙头/打板当前是**示例数据与人工录入**，不是实时行情；后端接口就绪后再替换

## 待接入的后端数据契约（尚未实现，不影响 H5）

后端若以后提供以下只读接口，App 可替换为实时数据：

```text
GET /api/v1/market/leaders
{
  "updatedAt": "2026-12-19T15:00:00",
  "sectors": [{
    "name": "半导体", "changePct": 2.31,
    "leaders": [{
      "code": "600000", "name": "示例", "changePct": 9.98,
      "reason": "入选理由", "updatedAt": "2026-12-19T15:00:00"
    }]
  }]
}

GET /api/v1/market/limitup
{
  "updatedAt": "2026-12-19T15:00:00",
  "items": [{
    "code": "600000", "name": "示例", "boards": 3,
    "sealAmount": 8600, "status": "已封板"
  }]
}
```

## 校验

```bash
flutter analyze
flutter test
flutter build macos
```

## 约定

- 只改 `app/` 目录；后端与 H5 保持原样
- 迭代粒度：一个模块一次提交并推送
- 仅供研究，不构成投资建议
