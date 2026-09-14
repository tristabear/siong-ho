import re
import shutil
import tempfile
from contextlib import asynccontextmanager
from pathlib import Path

from fastapi import Depends, FastAPI, HTTPException, Request, Response
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse

from service.auth import require_shared_secret, verify_upload_token
from service.jobs import CapacityError, job_store


@asynccontextmanager
async def lifespan(app: FastAPI):
    # Used to eagerly load the align + CKIP models here before accepting
    # traffic, so whichever request arrived first wouldn't pay for it. But
    # service/jobs.py now frees each model right after its stage runs
    # (see release_align_model()'s docstring) specifically so the align
    # model and the CKIP models are never resident together - loading all
    # three together here, on every restart, undid that and left a freshly
    # restarted machine (i.e. right after a previous OOM) still starting
    # from the same over-budget baseline. Lazy loading costs the first
    # request after a cold boot some extra latency instead.
    yield


app = FastAPI(lifespan=lifespan)

# The browser uploads video directly here now (see UploadPanel.tsx) instead
# of through the Next.js editor, so this is a genuine cross-origin request.
# Every route still requires its own token/secret regardless of origin, so
# allowing the origin broadly costs nothing extra.
app.add_middleware(
    CORSMiddleware,
    allow_origins=["https://siong-ho.fly.dev", "http://localhost:3000"],
    allow_methods=["POST"],
    allow_headers=["x-upload-token", "x-openai-key", "content-type"],
)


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


@app.post("/jobs")
async def start_job(
    request: Request,
    filename: str = "video",
    maxCharsPerLine: int = 6,
    linesPerElement: int = 2,
    token_payload: dict = Depends(verify_upload_token),
):
    openai_key = request.headers.get("x-openai-key", "")
    if not openai_key:
        raise HTTPException(status_code=400, detail="缺少 OpenAI API 金鑰。")

    # The glossary travels inside the signed token now (minted server-side
    # by Next.js after its own Supabase lookup), not a client-set header —
    # a browser talking to this service directly has no other way to prove
    # a glossary is genuinely that user's own. Still validated defensively:
    # apply_glossary() does string work on every key and value, so a
    # malformed payload must be rejected here, synchronously, rather than
    # blow up inside the background task where the client can't see it.
    user_glossary = token_payload.get("glossary")
    if user_glossary is not None and not isinstance(user_glossary, dict):
        raise HTTPException(status_code=400, detail="詞彙格式錯誤。")
    if user_glossary and not all(
        isinstance(k, str) and isinstance(v, str) for k, v in user_glossary.items()
    ):
        raise HTTPException(status_code=400, detail="詞彙格式錯誤。")

    content_length = request.headers.get("content-length")
    if content_length and int(content_length) > MAX_UPLOAD_BYTES:
        raise HTTPException(status_code=413, detail="檔案過大。")

    work_dir = Path(tempfile.mkdtemp(prefix="caption-tool-"))
    video_path = work_dir / f"input{_safe_extension(filename)}"

    # Nothing owns work_dir until job_store.start() returns a Job (which
    # takes over its lifecycle in jobs.py). Until then EVERY failure path
    # has to remove it here, or the directory leaks for the life of the
    # machine: the oversize/capacity rejections below, a disk error, and
    # above all a client disconnecting mid-upload — Starlette's
    # Request.stream() raises starlette.requests.ClientDisconnect when the
    # ASGI server reports an "http.disconnect", and a phone losing signal
    # part-way through a 500MB upload is an entirely routine event.
    # BaseException (not Exception) so a cancelled request cleans up too.
    try:
        size = 0
        with open(video_path, "wb") as f:
            async for chunk in request.stream():
                size += len(chunk)
                if size > MAX_UPLOAD_BYTES:
                    raise HTTPException(status_code=413, detail="檔案過大。")
                f.write(chunk)

        try:
            job = job_store.start(
                video_path=video_path,
                work_dir=work_dir,
                file_name=Path(filename).stem or "captions",
                openai_api_key=openai_key,
                max_chars_per_line=max(1, min(40, maxCharsPerLine)),
                lines_per_element=max(1, min(6, linesPerElement)),
                user_glossary=user_glossary,
            )
        except CapacityError as exc:
            raise HTTPException(
                status_code=429, detail="系統目前處理中的影片較多，請稍後再試。"
            ) from exc
    except BaseException:
        shutil.rmtree(work_dir, ignore_errors=True)
        raise

    return JSONResponse({"jobId": job.id, "stage": job.stage}, status_code=202)


@app.get("/jobs/{job_id}", dependencies=[Depends(require_shared_secret)])
async def get_job(job_id: str):
    job = job_store.get(job_id)
    if not job:
        raise HTTPException(status_code=404, detail="這個工作已經不存在了。")
    return job.to_dict()


@app.get("/jobs/{job_id}/audio", dependencies=[Depends(require_shared_secret)])
async def job_audio(job_id: str, request: Request):
    job = job_store.get(job_id)
    if not job or not job.audio_path or not job.audio_path.exists():
        raise HTTPException(status_code=404, detail="沒有可播放的音訊。")

    size = job.audio_path.stat().st_size
    range_header = request.headers.get("range")
    if not range_header:
        return Response(
            content=job.audio_path.read_bytes(),
            media_type="audio/mpeg",
            headers={"Accept-Ranges": "bytes", "Cache-Control": "no-store"},
        )

    # fullmatch + a required start offset: anything this does NOT support —
    # a suffix range ("bytes=-500", the last 500 bytes), multiple ranges, a
    # non-byte unit — must fall through to 416 rather than be silently
    # misread. An unanchored `(\d*)-` matched "bytes=-500" with an empty
    # start group and served the WHOLE file under a 206 claiming a range,
    # which the client has no way to detect.
    unsatisfiable = {"Content-Range": f"bytes */{size}"}
    match = re.fullmatch(r"bytes=(\d+)-(\d*)", range_header.strip())
    if not match:
        raise HTTPException(status_code=416, detail="範圍無效。", headers=unsatisfiable)
    start = int(match.group(1))
    end = min(int(match.group(2)), size - 1) if match.group(2) else size - 1
    if start >= size or end < start:
        raise HTTPException(status_code=416, detail="範圍無效。", headers=unsatisfiable)

    with open(job.audio_path, "rb") as f:
        f.seek(start)
        data = f.read(end - start + 1)

    return Response(
        content=data,
        status_code=206,
        media_type="audio/mpeg",
        headers={
            "Accept-Ranges": "bytes",
            "Cache-Control": "no-store",
            "Content-Range": f"bytes {start}-{end}/{size}",
        },
    )


@app.delete("/jobs/{job_id}", dependencies=[Depends(require_shared_secret)])
async def cancel_job(job_id: str):
    return {"cancelled": job_store.cancel(job_id)}
