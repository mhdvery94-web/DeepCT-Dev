"""
DeepCT Isolated Single-GPU Inference Worker (v3.2)
==================================================
Runs identically in TWO deployment modes:
  1. Primary e-GPU Worker inside Docker (`--gpus '"device=1"'`, port 8011):
     Only sees e-GPU RTX 5070 Ti (appears as /GPU:0 inside container).
  2. Hot-Standby Internal GPU Worker natively (`CUDA_VISIBLE_DEVICES=0`, port 8010):
     Only sees RTX 4060 Laptop (/GPU:0). Pre-warmed at startup (CUDA context +
     optional model weights loaded into VRAM) so it SURVIVES even if e-GPU
     later triggers kernel Xid 79 / Xid 154 locking new cuInit() calls.

Critical Blackwell sm_120 Stability Fix:
  - Keras .h5 deserialization executes inside `with tf.device("/CPU:0"):` so
    throwaway ConvLSTM2D orthogonal initializers (`tf.linalg.qr` / cuSOLVER)
    NEVER run on e-GPU (which caused CUDA_ERROR_LAUNCH_FAILED [Op:Qr] -> Xid 79).
  - Inference tensors still execute at full CUDA speed on `/GPU:0`.
"""

import asyncio
import io
import math
import os
import secrets
import time
from contextlib import asynccontextmanager
from pathlib import Path
from typing import Optional

import numpy as np
import tifffile
import uvicorn
from fastapi import Depends, FastAPI, File, Form, Header, HTTPException, UploadFile
from fastapi.responses import Response
from PIL import Image, UnidentifiedImageError

os.environ.setdefault("CUDA_DEVICE_ORDER", "PCI_BUS_ID")
os.environ.setdefault("TF_CPP_MIN_LOG_LEVEL", "2")

import tensorflow as tf  # noqa: E402
try:
    import keras  # noqa: E402  (Keras 3 native; works in NGC 25.02 even if TF_USE_LEGACY_KERAS=1)
except ImportError:
    keras = tf.keras  # type: ignore

_register_serializable = getattr(
    getattr(keras, "saving", None), "register_keras_serializable", None
) or keras.utils.register_keras_serializable

WORKER_GPU_INDEX = int(os.getenv("DEEPCT_WORKER_GPU_INDEX", "-1"))
WORKER_HOST = os.getenv("DEEPCT_WORKER_HOST", "127.0.0.1")
WORKER_PORT = int(os.getenv("DEEPCT_WORKER_PORT", "8010"))
WORKER_MODE_LABEL = os.getenv("DEEPCT_WORKER_MODE", "isolated-gpu")
INTERNAL_SECRET = os.getenv("DEEPCT_INTERNAL_SECRET", "").strip()
BASE_MODEL_PATH = Path(
    os.getenv("BASE_MODEL_PATH", "/home/jihyo-yue/Documents/AI/model-server/all-models")
)
PREWARM_MODEL_NAME = os.getenv("PREWARM_MODEL_NAME", "").strip()
MAX_UPLOAD_BYTES = int(os.getenv("MAX_UPLOAD_BYTES", str(50 * 1024 * 1024)))
GLOBAL_MIN = 0.0
GLOBAL_MAX = 65535.0

if not INTERNAL_SECRET:
    raise RuntimeError("DEEPCT_INTERNAL_SECRET wajib diisi.")

visible_gpus = tf.config.list_physical_devices("GPU")
WORKER_GPU_NAME = "CPU"
WORKER_CC = None
CUDA_READY = False

if visible_gpus:
    gpu0 = visible_gpus[0]
    try:
        tf.config.experimental.set_memory_growth(gpu0, True)
    except Exception as exc:
        print(f"[worker gpu={WORKER_GPU_INDEX}] memory_growth warning: {exc}", flush=True)
    try:
        det = tf.config.experimental.get_device_details(gpu0)
        WORKER_GPU_NAME = str(det.get("device_name", gpu0.name))
        cc = det.get("compute_capability")
        WORKER_CC = list(cc) if cc else None
    except Exception:
        WORKER_GPU_NAME = gpu0.name
    CUDA_READY = True
elif WORKER_GPU_INDEX >= 0:
    print(
        f"[worker gpu={WORKER_GPU_INDEX}] WARNING: CUDA_VISIBLE_DEVICES={os.getenv('CUDA_VISIBLE_DEVICES')} "
        f"namun TensorFlow melihat 0 GPU (CUDA tidak siap / memerlukan pemulihan driver).",
        flush=True,
    )

print(
    f"[worker mode={WORKER_MODE_LABEL} gpu={WORKER_GPU_INDEX} bind={WORKER_HOST}:{WORKER_PORT} pid={os.getpid()}] "
    f"cuda_ready={CUDA_READY} device={WORKER_GPU_NAME} cc={WORKER_CC}",
    flush=True,
)


@_register_serializable(package="Custom")
class TimeMean(keras.layers.Layer):
    def call(self, inputs):
        return tf.reduce_mean(inputs, axis=1)


@_register_serializable(package="Custom")
class TimeLast(keras.layers.Layer):
    def call(self, inputs):
        return inputs[:, -1, :, :, :]


@_register_serializable(package="Custom")
class SkipFusion(keras.layers.Layer):
    def __init__(self, filters=64, **kwargs):
        super().__init__(**kwargs)
        self.filters = filters
        self.conv = keras.layers.Conv2D(
            filters, (1, 1), padding="same", activation="relu"
        )

    def call(self, inputs):
        mean = tf.reduce_mean(inputs, axis=1)
        last = inputs[:, -1, :, :, :]
        fused = tf.concat([mean, last], axis=-1)
        return self.conv(fused)

    def get_config(self):
        cfg = super().get_config()
        cfg.update({"filters": self.filters})
        return cfg


CUSTOM_OBJECTS = {
    "SkipFusion": SkipFusion,
    "TimeMean": TimeMean,
    "TimeLast": TimeLast,
}
_orth_init = getattr(keras.initializers, "OrthogonalInitializer", None) or getattr(
    keras.initializers, "Orthogonal", None
)
if _orth_init is not None:
    CUSTOM_OBJECTS["Orthogonal"] = _orth_init


def discover_models():
    models = {}
    if not BASE_MODEL_PATH.exists():
        return models
    for folder in sorted(BASE_MODEL_PATH.iterdir()):
        if not folder.is_dir():
            continue
        candidates = sorted(list(folder.glob("*.h5")) + list(folder.glob("*.keras")))
        if not candidates:
            continue
        preferred = [p for p in candidates if "generator" in p.name.lower()]
        models[folder.name] = (preferred or candidates)[0]
    return models


loaded_models = {}
compiled_runners = {}
infer_lock = asyncio.Lock()


def _make_compiled_runner(model, device_str: str):
    """Wrap model call in @tf.function so eager calls do not emit thousands of NVRM FREE GSP RPCs over Thunderbolt."""
    @tf.function(reduce_retracing=True)
    def _step(pair_tensor, ts_tensor):
        with tf.device(device_str):
            return model([pair_tensor, ts_tensor], training=False)

    return _step


def load_model_sync(model_name: str):
    if model_name in loaded_models:
        return loaded_models[model_name], compiled_runners[model_name]
    catalog = discover_models()
    if model_name not in catalog:
        raise HTTPException(status_code=404, detail=f"Model '{model_name}' tidak ditemukan.")
    model_path = catalog[model_name]
    device_str = "/GPU:0" if CUDA_READY else "/CPU:0"
    print(
        f"[worker gpu={WORKER_GPU_INDEX}] Memuat '{model_name}' (deserialize CPU -> infer {device_str}, file={model_path.name})",
        flush=True,
    )
    # Deserialize on /CPU:0 so throwaway ConvLSTM2D orthogonal initializers
    # (tf.linalg.qr / cuSOLVER) never touch e-GPU Blackwell sm_120.
    with tf.device("/CPU:0"):
        model = keras.models.load_model(
            str(model_path), custom_objects=CUSTOM_OBJECTS, compile=False
        )
    loaded_models[model_name] = model
    compiled_runners[model_name] = _make_compiled_runner(model, device_str)
    print(f"[worker gpu={WORKER_GPU_INDEX}] Model '{model_name}' siap di {device_str}", flush=True)
    return model, compiled_runners[model_name]


def prewarm_gpu_context_sync():
    """Lock in live CUDA context + warm up default model in VRAM so Hot-Standby survives sibling Xid 154."""
    if not CUDA_READY or not PREWARM_MODEL_NAME:
        return
    try:
        _model, runner = load_model_sync(PREWARM_MODEL_NAME)
        dummy_pair = tf.zeros((1, 2, 1024, 1024, 1), dtype=tf.float32)
        dummy_ts = tf.constant([[0.5]], dtype=tf.float32)
        t0 = time.perf_counter()
        _ = runner(dummy_pair, dummy_ts).numpy()
        print(
            f"[worker gpu={WORKER_GPU_INDEX}] Pre-warm '{PREWARM_MODEL_NAME}' selesai "
            f"({(time.perf_counter() - t0):.2f}s) — konteks CUDA + @tf.function aktif di VRAM.",
            flush=True,
        )
    except Exception as exc:
        print(f"[worker gpu={WORKER_GPU_INDEX}] Peringatan pre-warm gagal: {exc}", flush=True)


def decode_tiff_1024(image_bytes: bytes, field_name: str) -> np.ndarray:
    if not image_bytes:
        raise HTTPException(status_code=422, detail=f"{field_name} kosong.")
    if len(image_bytes) > MAX_UPLOAD_BYTES:
        raise HTTPException(status_code=413, detail=f"{field_name} melebihi batas ukuran.")
    try:
        with Image.open(io.BytesIO(image_bytes)) as img:
            img_conv = img.convert("I")
            if img_conv.size != (1024, 1024):
                img_conv = img_conv.resize((1024, 1024))
            return np.array(img_conv, dtype=np.float32)
    except (UnidentifiedImageError, OSError, ValueError):
        raise HTTPException(
            status_code=422, detail=f"{field_name} bukan berkas citra TIFF yang valid."
        )


def require_internal(x_deepct_internal_secret: Optional[str] = Header(default=None)):
    if not x_deepct_internal_secret or not secrets.compare_digest(
        x_deepct_internal_secret.encode("utf-8"), INTERNAL_SECRET.encode("utf-8")
    ):
        raise HTTPException(status_code=401, detail="Unauthorized internal call")


@asynccontextmanager
async def lifespan(_app: FastAPI):
    if PREWARM_MODEL_NAME and CUDA_READY:
        await asyncio.to_thread(prewarm_gpu_context_sync)
    yield


app = FastAPI(docs_url=None, redoc_url=None, openapi_url=None, lifespan=lifespan)


@app.get("/health", dependencies=[Depends(require_internal)])
def health():
    return {
        "pid": os.getpid(),
        "mode": WORKER_MODE_LABEL,
        "gpu_index": WORKER_GPU_INDEX,
        "cuda_ready": CUDA_READY,
        "gpu_name": WORKER_GPU_NAME,
        "compute_capability": WORKER_CC,
        "loaded_models": sorted(loaded_models.keys()),
    }


@app.post("/infer/{model_name}", dependencies=[Depends(require_internal)])
async def infer(
    model_name: str,
    file_t0: UploadFile = File(...),
    file_t2: UploadFile = File(...),
    time_scalar: float = Form(...),
):
    global CUDA_READY
    if WORKER_GPU_INDEX >= 0 and not CUDA_READY:
        raise HTTPException(
            status_code=503,
            detail=f"CUDA tidak siap di worker GPU:{WORKER_GPU_INDEX}.",
        )
    if not math.isfinite(time_scalar) or time_scalar < 0.0 or time_scalar > 1.0:
        raise HTTPException(status_code=422, detail="time_scalar harus dalam [0.0, 1.0].")

    bytes_t0 = await file_t0.read(MAX_UPLOAD_BYTES + 1)
    bytes_t2 = await file_t2.read(MAX_UPLOAD_BYTES + 1)
    arr_t0 = decode_tiff_1024(bytes_t0, "file_t0")
    arr_t2 = decode_tiff_1024(bytes_t2, "file_t2")

    device_str = "/GPU:0" if CUDA_READY else "/CPU:0"
    async with infer_lock:
        _generator, runner = await asyncio.to_thread(load_model_sync, model_name)

        def _run():
            t0 = time.perf_counter()
            input_seq = np.stack([arr_t0, arr_t2], axis=0)
            input_seq = np.expand_dims(input_seq, axis=-1)
            input_seq = 2.0 * (input_seq - GLOBAL_MIN) / (GLOBAL_MAX - GLOBAL_MIN) - 1.0
            input_pair = tf.convert_to_tensor(input_seq[np.newaxis, ...], dtype=tf.float32)
            ts = tf.constant([[time_scalar]], dtype=tf.float32)
            out = runner(input_pair, ts)
            arr = out.numpy()
            ms = (time.perf_counter() - t0) * 1000.0
            pred = arr[0, :, :, 0]
            pred_denorm = (pred + 1.0) / 2.0 * (GLOBAL_MAX - GLOBAL_MIN) + GLOBAL_MIN
            pred_16 = np.clip(pred_denorm, 0, 65535).astype(np.uint16)
            buf = io.BytesIO()
            tifffile.imwrite(buf, pred_16)
            return buf.getvalue(), ms

        try:
            tiff_bytes, infer_ms = await asyncio.to_thread(_run)
        except Exception as exc:
            err_msg = str(exc)
            if any(
                marker in err_msg.lower()
                for marker in ("failed to memcpy", "cuda_error", "device", "xid", "internalerror", "unknownerror")
            ):
                CUDA_READY = False
                print(
                    f"[worker gpu={WORKER_GPU_INDEX}] CUDA FAULT TERDETEKSI -> tandai cuda_ready=False agar gateway langsung alihkan ke Hot-Standby: {err_msg[:220]}",
                    flush=True,
                )
            raise HTTPException(
                status_code=503,
                detail=f"Inferensi gagal pada worker GPU:{WORKER_GPU_INDEX} ({type(exc).__name__}).",
            )
        return Response(
            content=tiff_bytes,
            media_type="image/tiff",
            headers={
                "X-DeepCT-GPU-Index": str(WORKER_GPU_INDEX),
                "X-DeepCT-GPU-Name": WORKER_GPU_NAME,
                "X-DeepCT-Inference-Ms": f"{infer_ms:.2f}",
                "X-DeepCT-Worker-Mode": WORKER_MODE_LABEL if CUDA_READY else "cpu-fallback",
            },
        )


if __name__ == "__main__":
    uvicorn.run(app, host=WORKER_HOST, port=WORKER_PORT, log_level="warning")
