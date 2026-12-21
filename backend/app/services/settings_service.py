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
    # 门槛采用各「接口文档页」现行值，不用过时的汇总表数字：
    # 汇总表 doc_id=290/108 把 share_float/index_dailybasic/opt_daily 写成
    # 3000/4000/5000，但接口页(doc_id=160/128/159)现行是 120/2000/2000。
    # 用旧数字会造成「2000 积分却能用 5000 门槛接口」的假矛盾。
    ("share_float", "限售股解禁", "120", "points", {}, ""),
    ("index_dailybasic", "指数每日指标", "2000 起", "points",
     {"trade_date": ""}, "ts_code,trade_date,pe"),
    ("opt_daily", "期权日线行情", "2000 起", "points", {"trade_date": ""}, ""),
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

# 重要：Tushare 官方「没有」查询当前积分的 API；而且文档标注的 3000/4000/5000
# 门槛实际执行宽松（例如 2000 积分的账号也能调通部分 5000 起接口），
# 因此「接口能否调通」不能反推积分。这里只报告客观的接口实测结果，
# 积分数字一律以官网「权限中心」为准，不做任何推断。

_permission_cache: dict[str, tuple[float, dict]] = {}
_PERMISSION_TTL = 900  # 15 分钟内不重复探测（探测会消耗接口调用次数）


def _probe_trade_day() -> str:
    """取本地最近一个真实交易日（YYYYMMDD）；取不到时回退到今天。"""
    try:
        from ..core.analysis import market

        days = market.available_trading_days()
        if days:
            return str(days[-1]).replace("-", "")[:8]
    except Exception:  # pragma: no cover - 数据不可用时回退
        pass
    return date.today().strftime("%Y%m%d")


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


def _probe_allowed(code, msg: str, rows: int = -1) -> tuple[bool, str]:
    """判定接口是否真的可用——唯一判据：本次是否真的拉到数据行。

    对用户来说，限频和没权限的结果一样：一行数据都拿不到。所以限频绝不
    算"可用"；只能在 reason 里如实区分，方便用户错开频次窗口后再测。

    - code=0 且 rows>0 → 真的拉到数据，可用；
    - 频率超限 → 本次未拉到数据，不能算可用（错开频次窗口后可重测）；
    - code=0 但 0 行 → 本次未拉到数据，不能算可用；
    - 其他错误码 → 没权限或参数错误。
    """
    if code == 0 and rows > 0:
        return True, ""
    if "频率超限" in msg or "频次超限" in msg:
        return False, "被限频，本次一行数据都没拉到，不算可用（错开频次窗口后重测）"
    if code == 0:
        return False, "接口未报错但返回 0 行数据（可能非交易日或暂无论据），未拉到数据"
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

    # 关键：必须用真实交易日探测。非交易日接口会返回 code=0 但 0 行数据，
    # 只看返回码会把"没报错"误判成"有权限"。
    day8 = _probe_trade_day()
    checks: list[dict] = []
    for name, label, minimum, category, params, fields in _PERMISSION_PROBES:
        item = {"api": name, "name": label, "min_points": minimum,
                "category": category, "allowed": False, "reason": "",
                "rows": 0, "status": "denied"}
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
            data = payload.get("data") or {}
            rows = len(data.get("items") or []) if isinstance(data, dict) else 0
            item["rows"] = rows
            allowed, reason = _probe_allowed(code, msg, rows)
            item["allowed"] = allowed
            item["status"] = (
                "ok" if allowed else ("limited" if "限频" in reason else "denied")
            )
            if reason:
                item["reason"] = reason.replace(value, "***")[:160]
        except Exception as exc:  # 网络故障记为不可用，不伪装成功
            item["status"] = "denied"
            item["reason"] = str(exc).replace(value, "***")[:160]
        checks.append(item)

    points = [c for c in checks if c["category"] == "points"]
    standalone = [c for c in checks if c["category"] == "standalone"]

    points = [c for c in checks if c["category"] == "points"]
    standalone = [c for c in checks if c["category"] == "standalone"]

    allowed_n = sum(1 for c in checks if c["allowed"])
    denied_n = len(checks) - allowed_n
    message = (
        f"用真实交易日 {day8} 实测 {len(checks)} 个接口：拉到数据 {allowed_n} 个，"
        f"未拉到数据 {denied_n} 个。判据只有一条——本次是否真的拉到数据行；"
        "返回 0 行或被限频都一样算「未拉到数据」，不算可用。"
        "这只是接口当前能否拉到数据的客观结果，不能反推你的积分数——"
        "Tushare 官方没有查询积分的 API，接口权限与积分并非一一对应，"
        "积分请以官网「权限中心」为准。"
    )
    tier, tier_label = "unverifiable", "无法由接口推断，请到官网权限中心查看"

    result = {
        "ok": True,
        "tier": tier,
        "tier_label": tier_label,
        "message": message,
        "note": "Tushare 的 HTTP 数据接口没有查积分的 api_name（user 接口返回 40101），"
                "接口能否拉到数据也不能反推积分，所以这里不给出任何积分数字；"
                "积分请到官网「权限中心」查看。门槛标注采用各接口文档页的现行值："
                "官方汇总表(doc_id=290/108)把 share_float/index_dailybasic/opt_daily "
                "写成 3000/4000/5000，但接口页(doc_id=160/128/159)现行是 120/2000/2000，"
                "两处冲突，本页以接口页为准。独立权限（分钟 / 新闻 / 集合竞价等）"
                "与积分无关，需分别开通。",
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
