"""市场模块接口：全量股票列表（实时拉取 + 行业筛选 + 代码/名称搜索）。"""

from fastapi import APIRouter, HTTPException

from ...services import market_list_service

router = APIRouter(prefix="/market", tags=["市场"])


@router.get("/stocks")
def list_stocks(industry: str = "", keyword: str = ""):
    """每次访问都实时从 Tushare 拉全量股票，不缓存。

    industry: 行业名（"全部"或空=不筛选）；keyword: 代码/名称包含匹配。
    """
    try:
        return market_list_service.fetch_stocks(industry=industry, keyword=keyword)
    except ValueError as e:
        raise HTTPException(status_code=400, detail=str(e))
    except RuntimeError as e:
        raise HTTPException(status_code=400, detail=str(e))
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"拉取股票列表失败：{e}")
