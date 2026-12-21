"""设置模块的后端能力：环境总览、配置自检、缓存维护。

只读/维护本机数据目录与进程内缓存，绝不触碰具体业务数据（日线 parquet、清单、行业分类）。
密钥类信息（Tushare Token、大模型 API Key）只返回是否已配置与脱敏预览，绝不回传明文。
"""

from __future__ import annotations

import platform
import time
from datetime import date, datetime, timedelta
from pathlib import Path

import httpx

from data.paths import data_dir
from data.service import DataService

from . import llm_store, token_store

APP_NAME = "哨兵 Sentinel"
APP_VERSION = "1.0.0"
_STARTED_AT = time.time()


def mask_secret(value: str) -> str:
    """密钥脱敏：只保留末 4 位，前缀用固定圆点替代。"""
    raw = (value or "").strip()
    if not raw:
        return ""
    if len(raw) <= 4:
        return "•" * len(raw)
    return "••••" + raw[-4:]


def _industry_status() -> dict:
    """行业分类缓存（industry.csv）状态：存在与否、更新时间。"""
    from ..core.analysis import market

    path = data_dir() / market.INDUSTRY_FILE
    if not path.exists():
        return {"ready": False, "file": str(path), "updated_at": None, "size_bytes": 0}
    try:
        stat = path.stat()
        updated = datetime.fromtimestamp(stat.st_mtime).astimezone().isoformat(timespec="seconds")
        size = stat.st_size
    except OSError:
        updated, size = None, 0
    return {"ready": True, "file": str(path), "updated_at": updated, "size_bytes": size}


def cache_stats() -> dict:
    """打板榜单缓存（limit_pools/*.json）概况。"""
    cache_dir = data_dir() / "limit_pools"
    files: list[Path] = []
    if cache_dir.exists():
        files = sorted(cache_dir.glob("*.json"))
    size = 0
    for f in files:
        try:
            size += f.stat().st_size
        except OSError:
            continue
    days = [f.stem for f in files]
    return {
        "dir": str(cache_dir),
        "files": len(files),
        "days": days[-10:],
        "latest": days[-1] if days else None,
        "size_bytes": size,
    }


def overview(server_url: str = "") -> dict:
    """设置页环境总览：服务、Tushare、大模型、本地数据、缓存、行业分类。"""
    root = data_dir()
    summary = DataService().summary()
    token = token_store.load_token()
    llm = llm_store.public_config()
    return {
        "service": {
            "name": APP_NAME,
            "version": APP_VERSION,
            "server_url": (server_url or "").rstrip("/"),
            "python": platform.python_version(),
            "platform": f"{platform.system()} {platform.release()}",
            "data_dir": str(root),
            "started_at": datetime.fromtimestamp(_STARTED_AT)
            .astimezone()
            .isoformat(timespec="seconds"),
            "uptime_sec": int(time.time() - _STARTED_AT),
        },
        "tushare": {
            "configured": bool(token),
            "preview": mask_secret(token),
            "token_file": str(token_store.token_path()),
            "industry": _industry_status(),
        },
        "llm": {
            **llm,
            "config_file": str(llm_store.config_path()),
        },
        "data": summary,
        "cache": cache_stats(),
        "note": "所有配置只保存在运行服务的这台电脑上，不进 git、不上传外部服务。",
    }


# 权限探测：用少量代表性接口实测当前 Token 能访问哪些数据。
# Tushare 官方不提供「查询当前积分」的 API（user 接口不存在），
# 因此只能按接口权限推断档位，结果须标注为「实测推断」，不冒充官方积分数字。
# 权限探测分两类，对应官方《积分与频次权限对应表》(doc_id=290) 的两张表：
#   表一「积分接口」：达到积分门槛即可调，门槛见各接口文档 (doc_id=108)；
#   表二「独立权限」：与积分无关，需单独开通（分钟 / 新闻 / 集合竞价等）。
# Tushare 官方没有查询当前积分的 API，所以这里只报告"接口实测结果 + 官方门槛"，
# 不冒充官方积分数字。
_PERMISSION_PROBES = [
    # —— 表一：积分接口（min_points 为官方 doc_id=108 标注的最低分值）——
    ("daily", "日线行情", "120 起", "points", {"trade_date": ""}, "ts_code,trade_date,close"),
    ("daily_basic", "每日指标（量比 / 换手）", "2000 起", "points",
     {"trade_date": ""}, "ts_code,trade_date,turnover_rate,volume_ratio"),
    ("moneyflow", "个股资金流向", "2000", "points",
     {"trade_date": ""}, "ts_code,trade_date,net_mf_amount"),
    ("top_list", "龙虎榜每日明细", "2000", "points", {"trade_date": ""}, ""),
    ("share_float", "限售股解禁", "3000", "points", {}, ""),
    ("index_dailybasic", "指数每日指标", "4000 起", "points",
     {"trade_date": ""}, "ts_code,trade_date,pe"),
    ("opt_daily", "期权日线行情", "5000 起", "points", {"trade_date": ""}, ""),
    ("fund_portfolio", "公募基金持仓", "5000 起", "points", {}, ""),
    ("adj_factor", "复权因子", "文档未单列", "points",
     {"trade_date": ""}, "ts_code,trade_date,adj_factor"),
    # —— 表二：独立权限（min_points 写开通方式，不是积分）——
    ("limit_list_d", "涨跌停明细", "单独开通", "standalone", {"trade_date": ""}, ""),
    ("news", "新闻资讯", "单独开通", "standalone", {}, ""),
    ("stk_mins", "历史分时（stk_mins）", "单独开通", "standalone", {}, ""),
    ("rt_min", "实时分时（rt_min）", "单独开通", "standalone", {}, ""),
    ("rt_k", "实时分钟（rt_k）", "单独开通", "standalone", {}, ""),
]

# 官方表一的档位：120 / 2000以上 / 5000以上 / 10000以上 / 15000以上。
# 接口文档里的 3000 / 4000 起属于「2000以上」这一档，不是独立档位。
_TIER_RULES = [
    (10000, "tier_10000", "10000 积分及以上（特色数据权限）"),
    (5000, "tier_5000", "5000 积分及以上"),
    (2000, "tier_2000", "2000 积分及以上"),
    (120, "tier_120", "120 积分区间（仅非复权日线）"),
]

# 用于反推档位的接口 → 其官方最低分值；只取文档明确标注的接口。
_INFER_THRESHOLD = {
    "daily": 120, "daily_basic": 2000, "moneyflow": 2000, "top_list": 2000,
    "share_float": 3000, "index_dailybasic": 4000,
    "opt_daily": 5000, "fund_portfolio": 5000,
}

_permission_cache: dict[str, tuple[float, dict]] = {}
_PERMISSION_TTL = 900  # 15 分钟内不重复探测（探测会消耗接口调用次数）


def _probe_params(name: str, params: dict, day8: str) -> dict:
    if name == "news":
        return {
            "start_date": f"{day8[:4]}-{day8[4:6]}-{day8[6:]} 00:00:00",
            "end_date": f"{day8[:4]}-{day8[4:6]}-{day8[6:]} 23:59:59",
        }
    if name == "stk_mins":
        # 历史分钟接口限频 1 次/分钟；只需确认权限，取一个短区间即可
        day = f"{day8[:4]}-{day8[4:6]}-{day8[6:]}"
        return {"ts_code": "000001.SZ", "freq": "5min",
                "start_date": f"{day} 09:30:00", "end_date": f"{day} 09:35:00"}
    if name == "rt_min":
        # rt_min 的频率参数必须大写（1MIN / 5MIN …）
        return {"ts_code": "000001.SZ", "freq": "1MIN"}
    if name == "rt_k":
        return {"ts_code": "000001.SZ", "freq": "1min"}
    return {k: (day8 if k == "trade_date" else v) for k, v in params.items()}


def _probe_allowed(code, msg: str) -> tuple[bool, str]:
    """区分「有权限但限频」与「没有权限」——限频本身证明接口已开通。"""
    if code == 0:
        return True, ""
    if "频率超限" in msg or "频次超限" in msg:
        return True, "接口有权限（本次探测触发频次限制，未按参数校验）"
    return False, (msg or f"接口返回码 {code}")[:160]


def tushare_permission(token: str = "", refresh: bool = False) -> dict:
    """实测当前 Token 的接口权限。

    积分档位只能按「能调通的、文档标注了门槛的接口」反推一个下限，
    绝不冒充官方积分数字；独立权限逐个实测，与积分无关。
    只返回接口是否可用与脱敏后的错误信息，绝不回传 Token。
    """
    value = (token or "").strip() or token_store.load_token()
    if not value:
        return {"ok": False, "message": "尚未填写或保存 Tushare Token",
                "checks": [], "tier": "", "tier_label": "",
                "points": [], "standalone": []}

    cache_key = mask_secret(value)
    cached = _permission_cache.get(cache_key)
    if (not refresh and cached is not None
            and time.time() - cached[0] < _PERMISSION_TTL):
        return cached[1]

    day8 = (date.today() - timedelta(days=7)).strftime("%Y%m%d")
    checks: list[dict] = []
    for name, label, minimum, category, params, fields in _PERMISSION_PROBES:
        item = {"api": name, "name": label, "min_points": minimum,
                "category": category, "allowed": False, "reason": ""}
        try:
            resp = httpx.post(
                "https://api.tushare.pro",
                json={"api_name": name, "token": value,
                      "params": _probe_params(name, params, day8),
                      "fields": fields},
                timeout=12.0,
            )
            payload = resp.json()
            code = payload.get("code")
            msg = str(payload.get("msg") or "")
            allowed, reason = _probe_allowed(code, msg)
            item["allowed"] = allowed
            if reason:
                item["reason"] = reason.replace(value, "***")[:160]
        except Exception as exc:  # 网络故障记为不可用，不伪装成功
            item["reason"] = str(exc).replace(value, "***")[:160]
        checks.append(item)

    points = [c for c in checks if c["category"] == "points"]
    standalone = [c for c in checks if c["category"] == "standalone"]

    # 按可用接口里的最高官方门槛，给出档位「下限」。
    # 例：opt_daily（5000 起）可用 → 至少 5000 积分档。
    # 注意同一门槛的接口可能因权限调整而表现不一致（如 fund_portfolio），
    # 所以只说"至少达到"，不说"你的积分是 X"。
    reachable = [threshold for c in points if c["allowed"]
                 for api, threshold in _INFER_THRESHOLD.items()
                 if c["api"] == api]
    top = max(reachable, default=0)
    tier, tier_label = "unknown", "无法确认（日线接口不可用）"
    if "daily" in {c["api"] for c in points if c["allowed"]}:
        for threshold, code_name, label in _TIER_RULES:
            if top >= threshold:
                tier, tier_label = code_name, label
                break

    allowed_standalone = [c["name"] for c in standalone if c["allowed"]]
    denied_standalone = [c["name"] for c in standalone if not c["allowed"]]
    message = (
        f"积分接口：实测最高可访问 {tier_label}（按文档门槛推断的下限，非官方积分数字）。"
        f"独立权限：已开通 {len(allowed_standalone)} 项"
        f"（{'、'.join(allowed_standalone) if allowed_standalone else '无'}）；"
        f"未开通 {len(denied_standalone)} 项"
        f"（{'、'.join(denied_standalone) if denied_standalone else '无'}）。"
    )
    if tier == "tier_5000" and not any(
            c["api"] == "fund_portfolio" and c["allowed"] for c in points):
        message += " 注意：同为 5000 起的 fund_portfolio 实测无权限，个别接口权限可能与文档有出入。"

    result = {
        "ok": True,
        "tier": tier,
        "tier_label": tier_label,
        "message": message,
        "note": "Tushare 没有查询当前积分的接口；积分档位按可用接口的官方门槛推断下限，"
                "不是官方积分数字，精确积分请到官网「权限中心」查看。"
                "独立权限（历史/实时分钟、新闻、集合竞价等）与积分无关，需分别开通。",
        "checked_at": datetime.now().astimezone().isoformat(timespec="seconds"),
        "checks": checks,
        "points": points,
        "standalone": standalone,
    }
    _permission_cache[cache_key] = (time.time(), result)
    return result


def check_tushare(token: str = "") -> dict:
    """验证 Tushare Token 是否可用（传空串时验证已保存的 Token）。"""
    value = (token or "").strip() or token_store.load_token()
    if not value:
        return {"ok": False, "message": "尚未填写或保存 Tushare Token"}
    try:
        from data.sources.tushare import TushareSource

        source = TushareSource(value)
        end = date.today()
        days = source.trading_days(end - timedelta(days=14), end)
    except Exception as exc:  # 网络/权限/限频都明确返回，不伪装成功
        return {"ok": False, "message": f"验证失败：{exc}"}
    if not days:
        return {"ok": False, "message": "Tushare 未返回交易日，可能是 Token 无权限或接口限频"}
    return {
        "ok": True,
        "message": f"Token 可用：近 14 天返回 {len(days)} 个交易日（最近 {days[-1].isoformat()}）",
        "last_day": days[-1].isoformat(),
    }


def test_llm() -> dict:
    """用已保存的大模型配置发一条最小请求，验证地址、模型名与密钥。"""
    cfg = llm_store.load_config()
    if not cfg["base_url"] or not cfg["model"]:
        raise ValueError("尚未配置大模型，请先保存 API 地址与模型名")
    headers = {"Content-Type": "application/json"}
    if cfg["api_key"]:
        headers["Authorization"] = f"Bearer {cfg['api_key']}"
    body = {
        "model": cfg["model"],
        "messages": [{"role": "user", "content": "ping，请只回复 ok"}],
        "temperature": 0,
    }
    started = time.time()
    try:
        resp = httpx.post(
            llm_store.chat_endpoint(cfg["base_url"]), json=body,
            headers=headers, timeout=20.0,
        )
    except httpx.HTTPError as exc:
        return {"ok": False, "message": f"连接大模型失败：{exc}",
                "model": cfg["model"], "latency_ms": None}
    latency = int((time.time() - started) * 1000)
    if resp.status_code >= 400:
        return {"ok": False,
                "message": f"大模型返回错误（HTTP {resp.status_code}）：{resp.text[:200]}",
                "model": cfg["model"], "latency_ms": latency}
    try:
        choices = resp.json().get("choices") or []
        content = ((choices[0].get("message") or {}).get("content") or "") if choices else ""
    except (ValueError, AttributeError, TypeError):
        return {"ok": False, "message": "大模型返回的不是有效 JSON",
                "model": cfg["model"], "latency_ms": latency}
    reply = content.strip().replace("\n", " ")[:40]
    message = "连接成功" + (f"，模型回复：{reply}" if reply else "（模型返回空内容）")
    return {"ok": True, "message": message, "model": cfg["model"], "latency_ms": latency}


def clear_caches() -> dict:
    """清理可再生的缓存：打板榜单 json 缓存 + 进程内 lru 缓存。

    不触碰日线 parquet、拉取清单、行业分类与任何配置/持仓数据。
    """
    cache_dir = data_dir() / "limit_pools"
    removed = 0
    freed = 0
    if cache_dir.exists():
        for f in cache_dir.glob("*.json"):
            try:
                size = f.stat().st_size
                f.unlink()
                removed += 1
                freed += size
            except OSError:
                continue

    cleared: list[str] = []
    from ..core.analysis import limit_pools, market, market_macro, market_temperature
    from . import news_service

    limit_pools._MEM_CACHE.clear()
    cleared.append("limit_pools.mem")
    market.clear_cache()
    cleared.append("market")
    for fn in (
        news_service.stock_news,
        news_service.macro_news,
        news_service.fed_news,
        market_macro.macro_snapshot,
        market_temperature._market_series,
        market_temperature._local_daily,
        getattr(limit_pools, "_sealed_codes_cached", None),
    ):
        cache_clear = getattr(fn, "cache_clear", None)
        if callable(cache_clear):
            cache_clear()
            cleared.append(getattr(fn, "__name__", "cache"))

    try:
        from ..api.v1 import analysis as analysis_api

        for name in ("_sentiment_cached", "_limitup_track_cached",
                     "_limitup_playbook_cached", "_limitup_review_cached"):
            fn = getattr(analysis_api, name, None)
            cache_clear = getattr(fn, "cache_clear", None)
            if callable(cache_clear):
                cache_clear()
                cleared.append(name.lstrip("_"))
    except Exception:  # pragma: no cover - 路由模块初始化异常不影响清理
        pass

    try:
        from ..api.v1 import watchlist as watchlist_api

        watchlist_api._CACHE.clear()
        cleared.append("watchlist")
    except Exception:  # pragma: no cover
        pass

    _permission_cache.clear()
    cleared.append("tushare.permission")

    return {
        "ok": True,
        "removed_files": removed,
        "freed_bytes": freed,
        "cleared_memory": cleared,
        "message": f"已清理 {removed} 个缓存文件（释放 {freed} 字节）并重置内存缓存；日线数据未受影响",
    }
