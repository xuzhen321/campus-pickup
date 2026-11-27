from contextlib import asynccontextmanager
from datetime import date, datetime, time, timedelta

from fastapi import Depends, FastAPI, HTTPException, Request, Response
from fastapi.concurrency import run_in_threadpool
from fastapi.staticfiles import StaticFiles
from pydantic import BaseModel, Field

from .accounts import current_user, database, initialize_accounts, router as accounts_router
from .data import PROJECT, load_station_data
from .forecast import SHANGHAI, StationForecast
from .gate import initialize_visits, router as gate_router, visit_rows
from .inventory import initialize_inventory, router as inventory_router, shelf_ids
from .people import router as people_router
from .ocr import MAX_IMAGE_BYTES, ScreenshotReader, candidates_from_text


class ForecastRequest(BaseModel):
    day: date
    earliest: time
    latest: time
    excluded_ids: set[int] = Field(default_factory=set)


@asynccontextmanager
async def lifespan(application):
    data = load_station_data()
    initialize_accounts()
    initialize_inventory()
    initialize_visits()
    application.state.data = data
    application.state.reader = ScreenshotReader()
    yield


app = FastAPI(title="校园驿站取件助手", lifespan=lifespan)
app.include_router(accounts_router)
app.include_router(inventory_router)
app.include_router(people_router)
app.include_router(gate_router)


def current_forecast(request):
    """每次请求都用最新的刷卡记录重建模型，所以取件/进出站立刻影响估算。

    几百条记录建桶只要几毫秒，比缓存更简单，也不会出现「模型还停在昨天」的问题。
    """
    with database() as db:
        rows = visit_rows(db)
    return StationForecast(request.app.state.data["station"], rows)


@app.middleware("http")
async def api_headers(request: Request, call_next):
    if request.url.path.startswith("/api/"):
        if request.method != "GET" and request.headers.get("sec-fetch-site") == "cross-site":
            return Response(status_code=403)
        response = await call_next(request)
        response.headers["Cache-Control"] = "no-store"
        return response
    return await call_next(request)


@app.get("/api/station")
def station_details(request: Request, user=Depends(current_user)):
    """站点营业时间等基础信息（地图与取件路线已经取消）。"""
    station = request.app.state.data["station"]
    now = datetime.now(SHANGHAI)
    return {
        "station": station,
        "data_type": request.app.state.data["meta"]["data_type"],
        "today": now.date().isoformat(),
        "tomorrow": (now.date() + timedelta(days=1)).isoformat(),
        "current_time": now.strftime("%H:%M"),
    }


@app.post("/api/forecasts")
def forecast_times(payload: ForecastRequest, request: Request, user=Depends(current_user)):
    try:
        return current_forecast(request).recommendations(
            payload.day, payload.earliest.replace(tzinfo=None), payload.latest.replace(tzinfo=None),
        )
    except ValueError as error:
        raise HTTPException(status_code=422, detail=str(error)) from error


@app.get("/api/forecasts/evaluation")
def evaluate_forecast(request: Request, user=Depends(current_user)):
    split = date.fromisoformat(request.app.state.data["meta"]["suggested_holdout_start"])
    return {"holdout_start": split.isoformat(), **current_forecast(request).backtest(split)}


@app.post("/api/ocr")
async def recognize_screenshot(request: Request, user=Depends(current_user)):
    raw = bytearray()
    async for chunk in request.stream():
        if len(raw) + len(chunk) > MAX_IMAGE_BYTES:
            raise HTTPException(status_code=413, detail="图片超过 24 MB，请裁剪后重试。")
        raw.extend(chunk)
    try:
        lines = await run_in_threadpool(request.app.state.reader.read, raw)
    except ValueError as error:
        raise HTTPException(status_code=422, detail=str(error)) from error
    except RuntimeError as error:
        raise HTTPException(status_code=503, detail=str(error)) from error
    with database() as db:
        shelves = set(shelf_ids(db))
    return {"candidates": candidates_from_text(lines, shelves)}


if (PROJECT / "dist").is_dir():
    app.mount("/", StaticFiles(directory=PROJECT / "dist", html=True), name="frontend")
