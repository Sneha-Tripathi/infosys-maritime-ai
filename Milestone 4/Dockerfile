# syntax=docker/dockerfile:1.6
# FreightQuote AI - one image for every machine. The AI mode (FULL / LITE / OFF) is chosen at start-up by entrypoint.sh.
FROM python:3.11-slim

# CUDA 12.1 wheels by default (works on GPU and CPU machines). CPU-only machines can build a much smaller image:
#   TORCH_INDEX_URL=https://download.pytorch.org/whl/cpu   (set it in .env)
ARG TORCH_INDEX_URL=https://download.pytorch.org/whl/cu121

ENV PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1 \
    TZ=Asia/Kolkata \
    APP_KIND=Freight \
    APP_DATA_DIR=/data \
    KB_DRIVE_DIR=/kb \
    HF_HOME=/hf-cache

# libgomp1: OpenMP for torch + llama.cpp.  build-essential/cmake: only used if no prebuilt llama-cpp-python wheel exists for your CPU.
RUN apt-get update && apt-get install -y --no-install-recommends \
        libgomp1 tzdata fonts-dejavu-core ca-certificates build-essential cmake \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app
COPY requirements.txt /tmp/requirements.txt

RUN pip install torch --index-url ${TORCH_INDEX_URL} \
 && pip install -r /tmp/requirements.txt \
 && (pip install --only-binary=:all: llama-cpp-python --extra-index-url https://abetlen.github.io/llama-cpp-python/whl/cpu \
     || pip install llama-cpp-python \
     || echo "WARNING: llama-cpp-python not installed - LITE on CPU will not be able to load a model") \
 && (pip install prophet || echo "prophet not installed (trend forecast will use the fallback)")

COPY app/ /app/
COPY entrypoint.sh /usr/local/bin/entrypoint.sh
# strip Windows line endings so the script runs even if the repo was checked out on Windows
RUN sed -i 's/\r$//' /usr/local/bin/entrypoint.sh && chmod +x /usr/local/bin/entrypoint.sh \
 && useradd -m -u 1000 app \
 && mkdir -p /data /hf-cache /kb \
 && chown -R app:app /app /data /hf-cache /kb

USER app
EXPOSE 8000

# the server answers /api/health immediately; models keep loading in the background
HEALTHCHECK --interval=30s --timeout=10s --start-period=90s --retries=5 \
  CMD python -c "import urllib.request,sys; sys.exit(0 if urllib.request.urlopen('http://127.0.0.1:8000/api/health', timeout=8).status==200 else 1)"

ENTRYPOINT ["entrypoint.sh"]
CMD ["uvicorn", "server:app", "--host", "0.0.0.0", "--port", "8000", "--log-level", "warning"]
