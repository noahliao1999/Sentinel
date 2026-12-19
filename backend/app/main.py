"""Sentinel FastAPI 应用入口。

只提供纯数据接口，H5 与未来的 Flutter 共用同一套 API。
"""

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware

from .api.v1 import backtest, data, strategy

app = FastAPI(title="Sentinel API", description="中长期趋势股研究与回测系统", version="0.1.0")

# H5 本地开发跨域；生产同源部署时不影响
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_methods=["*"],
    allow_headers=["*"],
)

app.include_router(strategy.router, prefix="/api/v1")
app.include_router(data.router, prefix="/api/v1")
app.include_router(backtest.router, prefix="/api/v1")


@app.get("/health")
def health():
    return {"status": "ok"}
