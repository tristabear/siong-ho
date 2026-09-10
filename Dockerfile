# Dockerfile
FROM python:3.11-slim

RUN apt-get update && apt-get install -y --no-install-recommends ffmpeg \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app

COPY requirements.txt ./
RUN pip install --no-cache-dir -r requirements.txt

COPY transcribe.py chunker.py glossary.py ./
COPY service/ ./service/

# Bake the align/CKIP model weights into the image at build time, so the
# running container never downloads them on the critical path of a
# request. See "Docker image baked at build time" in the design spec.
RUN python -c "from transcribe import get_align_model; get_align_model(None)"
RUN python -c "from chunker import _get_ws_driver, _get_pos_driver; _get_ws_driver(); _get_pos_driver()"

EXPOSE 8080
CMD ["uvicorn", "service.main:app", "--host", "0.0.0.0", "--port", "8080"]
