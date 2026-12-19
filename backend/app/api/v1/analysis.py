"""分析接口：从本地日线衍生涨停/连板与板块龙头数据。

所有数据来自本地已拉取的真实日线，不是实时行情，也不是模拟数据。
行业分类缓存需用已保存的 Token 刷新一次（stock_basic 普通积分可用）。
"""

from datetime import date

from fastapi import APIRouter, HTTPException

from ...core.analysis import market
from ...services.token_store import load_token

router = APIRouter(prefix="/analysis", tags=["分析"])


def _latest_data_day() -> date | None:
    """本地最近一个有数据的交易日；无数据返回 None。"""
    days = market.available_trading_days()
    return date.fromisoformat(days[-1]) if days else None


@router.get("/market/leaders")
def market_leaders(day: date | None = None, limit: int = 40):
    """某日板块龙头（按行业聚合，取行业内涨幅居前个股）。默认最近数据日。"""
    target = day or _latest_data_day()
    if target is None:
        raise HTTPException(status_code=404, detail="本地暂无日线数据，请先拉取")
    try:
        return market.leaders_list(target, limit=limit)
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"计算板块龙头失败：{e}")


@router.get("/market/limitup")
def market_limitup(day: date | None = None, limit: int = 60):
    """某日涨停/连板列表。默认最近数据日。"""
    target = day or _latest_data_day()
    if target is None:
        raise HTTPException(status_code=404, detail="本地暂无日线数据，请先拉取")
    try:
        return market.limitup_list(target, limit=limit)
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"计算涨停列表失败：{e}")


@router.get("/market/days")
def market_days():
    """返回本地已有的交易日列表（供前端选择日期）。"""
    days = market.available_trading_days()
    return {"days": days, "latest": days[-1] if days else None}


@router.post("/market/refresh-industry")
def refresh_industry():
    """用已保存的 Token 刷新行业分类缓存。"""
    try:
        count = market.refresh_industry(load_token())
    except (ValueError, RuntimeError) as e:
        raise HTTPException(status_code=400, detail=str(e))
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"刷新行业分类失败：{e}")
    return {"ok": True, "count": count}


@router.get("/market/industry-status")
def industry_status():
    """查询行业分类缓存状态。"""
    from data.paths import data_dir
    path = data_dir() / market.INDUSTRY_FILE
    return {"ready": path.exists(), "file": str(path)}
