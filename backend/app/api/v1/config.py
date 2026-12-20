"""本机配置接口：Token 的读取与保存。

Token 只保存在运行服务的这台电脑上，不进 git、不上传外部服务。
前端从接口读取，避免 localStorage 按浏览器/端口隔离导致"换了地址就没了"。
"""

from fastapi import APIRouter, HTTPException
from pydantic import BaseModel

from ...services import llm_store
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
