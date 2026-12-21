"""本机配置接口：Token、服务概览、Tushare 与大模型连接自检。

Token/密钥只保存在运行服务的这台电脑上，不进 git、不上传外部服务。
前端从接口读取，避免 localStorage 按浏览器/端口隔离导致"换了地址就没了"。
密钥类字段只返回是否已配置与脱敏预览，不回传明文（Tushare Token 编辑框除外）。
"""

from fastapi import APIRouter, HTTPException, Request
from pydantic import BaseModel

from ...services import llm_store, settings_service
from ...services.token_store import clear_token, load_token, save_token

router = APIRouter(tags=["config"])


class TokenPayload(BaseModel):
    token: str


@router.get("/config/token")
def get_token():
    return {"token": load_token()}


@router.put("/config/token")
def put_token(payload: TokenPayload):
    try:
        save_token(payload.token)
    except ValueError as e:
        raise HTTPException(status_code=400, detail=str(e))
    return {"ok": True}


@router.delete("/config/token")
def delete_token():
    clear_token()
    return {"ok": True}


class LlmPayload(BaseModel):
    base_url: str
    model: str
    api_key: str = ""


@router.get("/config/llm")
def get_llm():
    """大模型连接配置（密钥只返回是否已设置，不回传明文）。"""
    return llm_store.public_config()


@router.put("/config/llm")
def put_llm(payload: LlmPayload):
    try:
        llm_store.save_config(payload.base_url, payload.model, payload.api_key)
    except ValueError as e:
        raise HTTPException(status_code=400, detail=str(e))
    return llm_store.public_config()


@router.delete("/config/llm")
def delete_llm():
    llm_store.clear_config()
    return {"ok": True}


class TushareCheckPayload(BaseModel):
    token: str = ""


@router.get("/config/overview")
def get_overview(request: Request):
    """设置模块环境总览：服务运行信息、Tushare / 大模型配置状态、本地数据与缓存。"""
    base = str(request.base_url).rstrip("/")
    return settings_service.overview(base)


@router.post("/config/tushare/check")
def check_tushare(payload: TushareCheckPayload):
    """验证 Tushare Token：token 为空时验证已保存的 Token。"""
    return settings_service.check_tushare(payload.token)


@router.get("/config/tushare/permission")
def tushare_permission(refresh: bool = False):
    """实测当前 Token 能访问哪些 Tushare 数据接口，推断权限档位。"""
    return settings_service.tushare_permission(refresh=refresh)


@router.post("/config/llm/test")
def test_llm():
    """用已保存的大模型配置发一条最小请求，验证地址、模型名与密钥。"""
    try:
        return settings_service.test_llm()
    except ValueError as e:
        raise HTTPException(status_code=400, detail=str(e))
