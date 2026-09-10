import asyncio
from contextlib import asynccontextmanager

from fastapi import FastAPI

from chunker import _get_pos_driver, _get_ws_driver
from transcribe import get_align_model


@asynccontextmanager
async def lifespan(app: FastAPI):
    # Load both heavy models once before accepting traffic, rather than
    # making whichever request happens to arrive first pay for it.
    await asyncio.to_thread(get_align_model, None)
    await asyncio.to_thread(_get_ws_driver)
    await asyncio.to_thread(_get_pos_driver)
    yield


app = FastAPI(lifespan=lifespan)


@app.get("/health")
async def health() -> dict:
    return {"ok": True}
