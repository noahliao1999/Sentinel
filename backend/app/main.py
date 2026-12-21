"""Sentinel FastAPI 应用入口。

只提供纯数据接口，H5 与未来的 Flutter 共用同一套 API。
"""

from pathlib import Path

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware
from fastapi.staticfiles import StaticFiles

from .api.v1 import (ai_review, analysis, backtest, config, data, market,
                     signal_odds, stock_detail, strategy, watchlist)

app = FastAPI(title="Sentinel API", description="中长期趋势股研究与回测系统", version="0.1.0")

# H5 本地开发跨域；生产同源部署时不影响
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_methods=["*"],
    allow_headers=["*"],
)

app.include_router(strategy.router, prefix="/api/v1")
app.include_router(config.router, prefix="/api/v1")
app.include_router(data.router, prefix="/api/v1")
app.include_router(backtest.router, prefix="/api/v1")
app.include_router(analysis.router, prefix="/api/v1")
app.include_router(signal_odds.router, prefix="/api/v1")
app.include_router(stock_detail.router, prefix="/api/v1")
app.include_router(ai_review.router, prefix="/api/v1")
app.include_router(watchlist.router, prefix="/api/v1")
app.include_router(market.router, prefix="/api/v1")


@app.get("/health")
def health():
    return {"status": "ok"}


# 静态 H5 挂到根路径：放在 API 路由之后注册，避免吞掉 /api/... 请求。
# 前端目录相对仓库根：backend/app/main.py -> ../../../frontend
_FRONTEND = Path(__file__).resolve().parents[2] / "frontend"
if (_FRONTEND / "index.html").exists():
    app.mount("/", StaticFiles(directory=str(_FRONTEND), html=True), name="frontend")
