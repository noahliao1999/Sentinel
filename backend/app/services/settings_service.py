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

    return {
        "ok": True,
        "removed_files": removed,
        "freed_bytes": freed,
        "cleared_memory": cleared,
        "message": f"已清理 {removed} 个缓存文件（释放 {freed} 字节）并重置内存缓存；日线数据未受影响",
    }
