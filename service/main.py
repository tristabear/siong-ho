import asyncio
import shutil
import tempfile
from contextlib import asynccontextmanager
from pathlib import Path

from fastapi import Depends, FastAPI, HTTPException, Request
from fastapi.responses import JSONResponse

from chunker import _get_pos_driver, _get_ws_driver
from service.auth import require_shared_secret
from service.jobs import CapacityError, job_store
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


ALLOWED_EXTENSIONS = {
    ".mov", ".mp4", ".m4v", ".avi", ".mkv", ".webm", ".mpg", ".mpeg",
    ".mp3", ".m4a", ".wav", ".aac", ".flac", ".ogg",
}
MAX_UPLOAD_BYTES = 500 * 1024 * 1024


def _safe_extension(name: str) -> str:
    ext = Path(name).suffix.lower()
    return ext if ext in ALLOWED_EXTENSIONS else ".mp4"


@app.post("/jobs", dependencies=[Depends(require_shared_secret)])
async def start_job(
    request: Request,
    filename: str = "video",
    maxCharsPerLine: int = 6,
    linesPerElement: int = 2,
):
    openai_key = request.headers.get("x-openai-key", "")
    if not openai_key:
        raise HTTPException(status_code=400, detail="Missing x-openai-key header.")

    content_length = request.headers.get("content-length")
    if content_length and int(content_length) > MAX_UPLOAD_BYTES:
        raise HTTPException(status_code=413, detail="File too large.")

    work_dir = Path(tempfile.mkdtemp(prefix="caption-tool-"))
    video_path = work_dir / f"input{_safe_extension(filename)}"

    size = 0
    with open(video_path, "wb") as f:
        async for chunk in request.stream():
            size += len(chunk)
            if size > MAX_UPLOAD_BYTES:
                shutil.rmtree(work_dir, ignore_errors=True)
                raise HTTPException(status_code=413, detail="File too large.")
            f.write(chunk)

    try:
        job = job_store.start(
            video_path=video_path,
            work_dir=work_dir,
            file_name=Path(filename).stem or "captions",
            openai_api_key=openai_key,
            max_chars_per_line=max(1, min(40, maxCharsPerLine)),
            lines_per_element=max(1, min(6, linesPerElement)),
        )
    except CapacityError:
        shutil.rmtree(work_dir, ignore_errors=True)
        raise HTTPException(status_code=429, detail="Busy processing other videos — try again shortly.")

    return JSONResponse({"jobId": job.id, "stage": job.stage}, status_code=202)


@app.get("/jobs/{job_id}", dependencies=[Depends(require_shared_secret)])
async def get_job(job_id: str):
    job = job_store.get(job_id)
    if not job:
        raise HTTPException(status_code=404, detail="That job is no longer available.")
    return job.to_dict()
