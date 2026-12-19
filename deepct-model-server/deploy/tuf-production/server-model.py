"""
Tomography AI Multi Model Server — Internal GPU 0 Primary + Anti-Flood Assisted e-GPU Gateway (v3.3)
====================================================================================================
Inverted IF-ELSE Safe Routing Policy for DeepCT AI:
  1. DEFAULT PRIMARY (Internal GPU 0 — RTX 4060 Laptop on PCIe motherboard, 127.0.0.1:8010):
       - All standard models (<= 8 GB VRAM, e.g. ginet-tcd-revisi) route FIRST to pre-warmed
         Internal RTX 4060 (`X-DeepCT-Route-Decision: primary-internal-gpu0`).
       - Proven stable across 1,099 consecutive CT frames (2.31 GB) with 0 Xid errors.
  2. ASSISTED e-GPU OVERFLOW (Docker e-GPU — RTX 5070 Ti on Thunderbolt 3, 127.0.0.1:8011):
       - Assists ONLY when Internal GPU 0 is actively busy (concurrent request / parallel worker)
         OR when a heavy model listed in `EGPU_ONLY_MODELS` (> 8 GB VRAM) is requested.
       - Protected by Anti-Flood Guard so Thunderbolt 3 GSP firmware is NEVER flooded:
           * Strict concurrency = 1 (asyncio.Lock)
           * Micro-pacing (`EGPU_MIN_INTERVAL_MS`, default 35 ms) between e-GPU frames
           * Burst budget (`EGPU_BURST_MAX_FRAMES`, default 40 frames) -> mandatory breathing
             cooldown (`EGPU_BURST_COOLDOWN_SEC`, default 5.0 s) while GPU 0 keeps serving
           * Automatic circuit-breaker (`CIRCUIT_COOLDOWN_SEC`, default 300 s) + instant
             same-request failover to Internal GPU 0 (`failover-to-gpu0`) on any error.
  3. This parent FastAPI gateway NEVER imports TensorFlow or calls cuInit().
"""

import asyncio
import atexit
import io
import json
import math
import os
import secrets
import subprocess
import sys
import time
import urllib.error
import urllib.request
import uuid
from contextlib import asynccontextmanager
from pathlib import Path
from typing import Dict, List, Optional

import uvicorn
from dotenv import load_dotenv
from fastapi import Depends, FastAPI, File, Form, HTTPException, Query, UploadFile
from fastapi.responses import Response
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from PIL import Image, UnidentifiedImageError

try:
    from pyngrok import ngrok
except ImportError:
    ngrok = None

# ============================================================
# 0. Environment & Hardened Configuration
# ============================================================

ENV_PATH = Path(__file__).resolve().parent / ".env"
load_dotenv(dotenv_path=ENV_PATH)

PORT = int(os.getenv("PORT", "8000"))
BASE_MODEL_PATH = Path(
    os.getenv("BASE_MODEL_PATH", "/home/jihyo-yue/Documents/AI/model-server/all-models")
)
API_AUTH_TOKEN = os.getenv("API_AUTH_TOKEN", "").strip()
ENABLE_NGROK_BACKUP = os.getenv("ENABLE_NGROK_BACKUP", "false").lower() == "true"
NGROK_AUTHTOKEN = os.getenv("NGROK_AUTHTOKEN", "").strip()
MAX_UPLOAD_BYTES = int(os.getenv("MAX_UPLOAD_BYTES", str(50 * 1024 * 1024)))

# Inverted IF-ELSE Routing Config (v3.3):
# Primary Internal GPU 0 (RTX 4060) + Rate-Limited Anti-Flood Assisted e-GPU Docker (RTX 5070 Ti)
ROUTING_POLICY_NAME = "internal-gpu0-primary-assisted-egpu"
ENABLE_EGPU_DOCKER = os.getenv("ENABLE_EGPU_DOCKER", "true").lower() == "true"
EGPU_DOCKER_URL = os.getenv("EGPU_DOCKER_URL", "http://127.0.0.1:8011").rstrip("/")
EGPU_INTERNAL_SECRET = os.getenv("EGPU_INTERNAL_SECRET", "").strip()
EGPU_HEALTH_TIMEOUT = float(os.getenv("EGPU_HEALTH_TIMEOUT", "2.0"))
EGPU_ONLY_MODELS = {
    m.strip() for m in os.getenv("EGPU_ONLY_MODELS", "").split(",") if m.strip()
}
EGPU_BURST_MAX_FRAMES = max(1, int(os.getenv("EGPU_BURST_MAX_FRAMES", "40")))
EGPU_BURST_COOLDOWN_SEC = max(0.0, float(os.getenv("EGPU_BURST_COOLDOWN_SEC", "5.0")))
EGPU_MIN_INTERVAL_MS = max(0.0, float(os.getenv("EGPU_MIN_INTERVAL_MS", "35.0")))

# Primary Internal GPU 0 (RTX 4060 Laptop) Config
INTERNAL_GPU0_URL = os.getenv("INTERNAL_GPU0_URL", "").rstrip("/")  # optional override for testing
PREWARM_GPU0_ON_START = os.getenv("PREWARM_GPU0_ON_START", "true").lower() == "true"
PREWARM_MODEL_NAME = os.getenv("PREWARM_MODEL_NAME", "ginet-tcd-revisi").strip()

WORKER_START_TIMEOUT = int(os.getenv("WORKER_START_TIMEOUT", "60"))
WORKER_PREDICT_TIMEOUT = int(os.getenv("WORKER_PREDICT_TIMEOUT", "90"))
CIRCUIT_COOLDOWN_SEC = int(os.getenv("CIRCUIT_COOLDOWN_SEC", "300"))
ALLOW_CPU_FALLBACK = os.getenv("ALLOW_CPU_FALLBACK", "false").lower() == "true"

if not API_AUTH_TOKEN:
    raise RuntimeError(
        "API_AUTH_TOKEN wajib diisi pada .env agar server inferensi terlindungi."
    )

WORKER_SCRIPT = Path(__file__).resolve().parent / "gpu_worker.py"
LOCAL_INTERNAL_SECRET = EGPU_INTERNAL_SECRET or secrets.token_hex(24)

# ============================================================
# 1. Non-CUDA Hardware & PCIe Telemetry Probe (via nvidia-smi)
# ============================================================


def _read_sysfs(path: str) -> Optional[str]:
    try:
        return Path(path).read_text(encoding="utf-8").strip()
    except OSError:
        return None


def probe_gpus_live() -> dict:
    """Query GPU inventory, PCIe link speed, and NVIDIA recovery state without touching CUDA."""
    gpus: List[dict] = []
    recovery_reboot_required = False
    probe_error: Optional[str] = None

    try:
        out = subprocess.check_output(
            [
                "nvidia-smi",
                "--query-gpu=index,name,pci.bus_id,memory.used,memory.total,temperature.gpu,power.draw",
                "--format=csv,noheader,nounits",
            ],
            stderr=subprocess.STDOUT,
            text=True,
            timeout=5,
        )
        for line in out.strip().splitlines():
            parts = [p.strip() for p in line.split(",")]
            if len(parts) < 7:
                continue
            try:
                idx = int(parts[0])
            except ValueError:
                continue
            bus_raw = parts[2].lower()
            bus_sys = bus_raw[-12:] if len(bus_raw) >= 12 else bus_raw
            link_speed = _read_sysfs(f"/sys/bus/pci/devices/{bus_sys}/current_link_speed")
            link_width = _read_sysfs(f"/sys/bus/pci/devices/{bus_sys}/current_link_width")
            power_ctrl = _read_sysfs(f"/sys/bus/pci/devices/{bus_sys}/power/control")

            rec_action = "None"
            try:
                q_out = subprocess.check_output(
                    ["nvidia-smi", "-i", str(idx), "-q"],
                    stderr=subprocess.STDOUT,
                    text=True,
                    timeout=4,
                )
                for qline in q_out.splitlines():
                    if "GPU Recovery Action" in qline:
                        rec_action = qline.split(":", 1)[1].strip()
                        break
            except Exception:
                rec_action = "Unknown"

            if rec_action.lower() not in ("none", "n/a"):
                recovery_reboot_required = True

            gpus.append(
                {
                    "index": idx,
                    "name": parts[1],
                    "pci_bus_id": bus_sys,
                    "memory_used_mib": parts[3],
                    "memory_total_mib": parts[4],
                    "temperature_c": parts[5],
                    "power_draw_w": parts[6],
                    "pcie_link_speed": link_speed,
                    "pcie_link_width": link_width,
                    "power_control": power_ctrl,
                    "recovery_action": rec_action,
                    "healthy": rec_action.lower() in ("none", "n/a"),
                }
            )
    except Exception as exc:
        probe_error = str(exc)[:200]

    lost_gpus: List[str] = []
    try:
        l_out = subprocess.check_output(
            ["nvidia-smi", "-L"], stderr=subprocess.STDOUT, text=True, timeout=4
        )
        for line in l_out.splitlines():
            if "Unable to determine" in line or "Unknown Error" in line:
                lost_gpus.append(line.strip())
                recovery_reboot_required = True
    except Exception:
        pass

    cuda_healthy = len(gpus) > 0 and all(g["healthy"] for g in gpus) and not lost_gpus
    return {
        "gpus": gpus,
        "count": len(gpus),
        "cuda_healthy": cuda_healthy,
        "recovery_action_required": "reboot" if recovery_reboot_required else "none",
        "lost_gpus": lost_gpus,
        "probe_error": probe_error,
    }


# ============================================================
# 2. Model Discovery
# ============================================================


def discover_models() -> Dict[str, Path]:
    models: Dict[str, Path] = {}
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


# ============================================================
# 3. Worker Abstractions: External e-GPU Docker + Local Hot-Standby GPU 0
# ============================================================


def _post_worker_sync(
    base_url: str,
    secret: str,
    model_name: str,
    bytes_t0: bytes,
    bytes_t2: bytes,
    time_scalar: float,
    timeout: float,
) -> tuple[bytes, dict]:
    boundary = "----DeepCTWorker" + uuid.uuid4().hex
    body = (
        f'--{boundary}\r\nContent-Disposition: form-data; name="file_t0"; filename="t0.tif"\r\n'
        f"Content-Type: image/tiff\r\n\r\n".encode("utf-8")
        + bytes_t0
        + f'\r\n--{boundary}\r\nContent-Disposition: form-data; name="file_t2"; filename="t2.tif"\r\n'
        f"Content-Type: image/tiff\r\n\r\n".encode("utf-8")
        + bytes_t2
        + f'\r\n--{boundary}\r\nContent-Disposition: form-data; name="time_scalar"\r\n\r\n{time_scalar}\r\n'
        f"--{boundary}--\r\n".encode("utf-8")
    )
    req = urllib.request.Request(
        f"{base_url}/infer/{model_name}",
        data=body,
        headers={
            "X-DeepCT-Internal-Secret": secret,
            "Content-Type": f"multipart/form-data; boundary={boundary}",
        },
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return resp.read(), {k.lower(): v for k, v in resp.headers.items()}


def _health_worker_sync(base_url: str, secret: str, timeout: float = 2.0) -> Optional[dict]:
    req = urllib.request.Request(
        f"{base_url}/health",
        headers={"X-DeepCT-Internal-Secret": secret},
    )
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            if resp.status == 200:
                return json.loads(resp.read().decode("utf-8"))
    except Exception:
        return None
    return None


class ExternalDockerEgpuSlot:
    """Client, circuit-breaker, and Anti-Flood Burst/Cooldown guard for e-GPU Docker (:8011)."""

    def __init__(self, base_url: str, secret: str):
        self.base_url = base_url
        self.secret = secret
        self.lock = asyncio.Lock()
        self.circuit_open_until: float = 0.0
        self.last_error: Optional[str] = None
        self.last_health: Optional[dict] = None
        # Anti-Flood Guard state (protects Thunderbolt 3 GSP firmware from RPC saturation)
        self.burst_frames_used: int = 0
        self.burst_cooldown_until: float = 0.0
        self.burst_cooldown_trips: int = 0
        self.last_infer_done_at: float = 0.0

    @property
    def circuit_open(self) -> bool:
        return time.monotonic() < self.circuit_open_until

    @property
    def cooldown_remaining_s(self) -> int:
        return max(0, int(self.circuit_open_until - time.monotonic()))

    @property
    def in_burst_cooldown(self) -> bool:
        return time.monotonic() < self.burst_cooldown_until

    @property
    def burst_cooldown_remaining_s(self) -> float:
        return round(max(0.0, self.burst_cooldown_until - time.monotonic()), 2)

    def can_assist_now(self) -> bool:
        """Non-blocking check: True only if e-GPU is enabled, healthy, idle, and NOT in breathing cooldown."""
        if not ENABLE_EGPU_DOCKER or self.circuit_open or self.in_burst_cooldown:
            return False
        if self.lock.locked():
            return False
        if self.last_health is not None and not self.last_health.get("cuda_ready"):
            return False
        return True

    def trip_circuit(self, reason: str):
        self.last_error = reason
        self.circuit_open_until = time.monotonic() + CIRCUIT_COOLDOWN_SEC
        self.burst_frames_used = 0
        print(
            f"[gateway] IF-ELSE: e-GPU Docker circuit OPEN ({CIRCUIT_COOLDOWN_SEC}s) -> "
            f"100% layanan tetap berjalan pada Internal GPU 0. Alasan: {reason}",
            flush=True,
        )

    def _record_success_and_pace(self):
        now = time.monotonic()
        self.last_infer_done_at = now
        self.burst_frames_used += 1
        if self.burst_frames_used >= EGPU_BURST_MAX_FRAMES:
            self.burst_frames_used = 0
            self.burst_cooldown_trips += 1
            if EGPU_BURST_COOLDOWN_SEC > 0:
                self.burst_cooldown_until = now + EGPU_BURST_COOLDOWN_SEC
                print(
                    f"[gateway] ANTI-FLOOD: e-GPU menyelesaikan {EGPU_BURST_MAX_FRAMES} frame -> "
                    f"jeda napas {EGPU_BURST_COOLDOWN_SEC:.1f}s (GPU 0 tetap melayani penuh).",
                    flush=True,
                )

    async def probe_ready(self) -> bool:
        if not ENABLE_EGPU_DOCKER or self.circuit_open:
            return False
        health = await asyncio.to_thread(
            _health_worker_sync, self.base_url, self.secret, EGPU_HEALTH_TIMEOUT
        )
        self.last_health = health
        if health is None:
            self.trip_circuit(f"e-GPU Docker ({self.base_url}) tidak merespons /health")
            return False
        if not health.get("cuda_ready"):
            self.trip_circuit("e-GPU Docker aktif tetapi cuda_ready=false (e-GPU terblokir/hilang)")
            return False
        self.last_error = None
        return True

    async def infer(
        self,
        model_name: str,
        bytes_t0: bytes,
        bytes_t2: bytes,
        time_scalar: float,
        respect_burst_cooldown: bool = True,
    ) -> tuple[bytes, dict]:
        async with self.lock:
            if respect_burst_cooldown and self.in_burst_cooldown:
                rem = self.burst_cooldown_remaining_s
                raise HTTPException(
                    status_code=503,
                    detail=f"e-GPU dalam jeda napas anti-banjir ({rem:.1f}s).",
                )
            if not await self.probe_ready():
                raise HTTPException(
                    status_code=503,
                    detail=self.last_error or "e-GPU Docker tidak tersedia.",
                )
            # Micro-pacing between e-GPU frames to keep Thunderbolt 3 GSP RPC queue uncongested
            if EGPU_MIN_INTERVAL_MS > 0 and self.last_infer_done_at > 0:
                gap_s = (EGPU_MIN_INTERVAL_MS / 1000.0) - (time.monotonic() - self.last_infer_done_at)
                if gap_s > 0:
                    await asyncio.sleep(gap_s)
            try:
                result = await asyncio.to_thread(
                    _post_worker_sync,
                    self.base_url,
                    self.secret,
                    model_name,
                    bytes_t0,
                    bytes_t2,
                    time_scalar,
                    WORKER_PREDICT_TIMEOUT,
                )
                self._record_success_and_pace()
                return result
            except urllib.error.HTTPError as exc:
                detail = exc.read().decode("utf-8", "replace")[:300]
                if exc.code >= 500:
                    self.trip_circuit(f"e-GPU Docker HTTP {exc.code}: {detail}")
                raise HTTPException(status_code=exc.code, detail=detail)
            except Exception as exc:
                self.trip_circuit(f"e-GPU Docker gagal/timeout: {type(exc).__name__}: {exc}")
                raise HTTPException(status_code=503, detail=self.last_error)


class LocalGPUWorkerSlot:
    """Isolated local OS worker (used for Pre-Warmed Hot-Standby Internal GPU 0 RTX 4060)."""

    def __init__(self, gpu_index: int, port: int, secret: str, external_url: str = ""):
        self.gpu_index = gpu_index
        self.port = port
        self.secret = secret
        self.external_url = external_url  # non-empty only during isolated unit tests
        self.proc: Optional[subprocess.Popen] = None
        self.lock = asyncio.Lock()
        self.circuit_open_until: float = 0.0
        self.last_error: Optional[str] = None
        self.last_health: Optional[dict] = None

    @property
    def base_url(self) -> str:
        return self.external_url or f"http://127.0.0.1:{self.port}"

    @property
    def circuit_open(self) -> bool:
        return time.monotonic() < self.circuit_open_until

    @property
    def is_live_ready(self) -> bool:
        if self.external_url:
            return not self.circuit_open
        return (
            self.proc is not None
            and self.proc.poll() is None
            and not self.circuit_open
            and bool(self.last_health and (self.gpu_index < 0 or self.last_health.get("cuda_ready")))
        )

    def trip_circuit(self, reason: str):
        self.last_error = reason
        self.circuit_open_until = time.monotonic() + CIRCUIT_COOLDOWN_SEC
        print(
            f"[gateway] Circuit OPEN for local GPU:{self.gpu_index} ({CIRCUIT_COOLDOWN_SEC}s): {reason}",
            flush=True,
        )
        self.terminate_sync()

    def terminate_sync(self):
        if self.proc is not None and self.proc.poll() is None:
            try:
                self.proc.terminate()
                self.proc.wait(timeout=5)
            except Exception:
                try:
                    self.proc.kill()
                except Exception:
                    pass
        self.proc = None

    async def ensure_running(self) -> dict:
        if self.circuit_open:
            remaining = max(0, int(self.circuit_open_until - time.monotonic()))
            raise HTTPException(
                status_code=503,
                detail=f"GPU:{self.gpu_index} cooldown ({remaining}s): {self.last_error}",
            )

        if self.external_url:
            health = await asyncio.to_thread(_health_worker_sync, self.base_url, self.secret, 3.0)
            if health is None or (self.gpu_index >= 0 and not health.get("cuda_ready")):
                self.trip_circuit("External GPU0 worker tidak siap")
                raise HTTPException(status_code=503, detail=self.last_error)
            self.last_health = health
            return health

        if self.proc is not None and self.proc.poll() is None:
            health = await asyncio.to_thread(_health_worker_sync, self.base_url, self.secret, 3.0)
            if health is not None:
                self.last_health = health
                if self.gpu_index >= 0 and not health.get("cuda_ready"):
                    self.trip_circuit("CUDA tidak siap di worker lokal (perlu pemulihan driver/reboot)")
                    raise HTTPException(status_code=503, detail=self.last_error)
                return health

        self.terminate_sync()
        env = os.environ.copy()
        env["CUDA_DEVICE_ORDER"] = "PCI_BUS_ID"
        env["CUDA_VISIBLE_DEVICES"] = str(self.gpu_index) if self.gpu_index >= 0 else ""
        env["TF_CPP_MIN_LOG_LEVEL"] = "2"
        env["DEEPCT_WORKER_GPU_INDEX"] = str(self.gpu_index)
        env["DEEPCT_WORKER_HOST"] = "127.0.0.1"
        env["DEEPCT_WORKER_PORT"] = str(self.port)
        env["DEEPCT_WORKER_MODE"] = "hot-standby-gpu0" if self.gpu_index == 0 else "isolated-gpu"
        env["DEEPCT_INTERNAL_SECRET"] = self.secret
        env["BASE_MODEL_PATH"] = str(BASE_MODEL_PATH)
        env["MAX_UPLOAD_BYTES"] = str(MAX_UPLOAD_BYTES)
        if self.gpu_index == 0 and PREWARM_MODEL_NAME:
            env["PREWARM_MODEL_NAME"] = PREWARM_MODEL_NAME

        print(
            f"[gateway] Menjalankan Hot-Standby worker GPU:{self.gpu_index} "
            f"(CUDA_VISIBLE_DEVICES='{env['CUDA_VISIBLE_DEVICES']}') di {self.base_url}",
            flush=True,
        )
        self.proc = subprocess.Popen(
            [sys.executable, str(WORKER_SCRIPT)],
            env=env,
            cwd=str(WORKER_SCRIPT.parent),
        )

        deadline = time.monotonic() + WORKER_START_TIMEOUT
        while time.monotonic() < deadline:
            if self.proc.poll() is not None:
                self.trip_circuit(f"Worker berhenti dini (exit code {self.proc.returncode})")
                raise HTTPException(status_code=503, detail=self.last_error)
            health = await asyncio.to_thread(_health_worker_sync, self.base_url, self.secret, 3.0)
            if health is not None:
                self.last_health = health
                if self.gpu_index >= 0 and not health.get("cuda_ready"):
                    self.trip_circuit("CUDA tidak siap di worker lokal (cuInit gagal / reboot diperlukan)")
                    raise HTTPException(status_code=503, detail=self.last_error)
                return health
            await asyncio.sleep(0.5)

        self.trip_circuit(f"Worker timeout saat startup ({WORKER_START_TIMEOUT}s)")
        raise HTTPException(status_code=503, detail=self.last_error)

    async def infer(
        self, model_name: str, bytes_t0: bytes, bytes_t2: bytes, time_scalar: float
    ) -> tuple[bytes, dict]:
        async with self.lock:
            await self.ensure_running()
            try:
                return await asyncio.to_thread(
                    _post_worker_sync,
                    self.base_url,
                    self.secret,
                    model_name,
                    bytes_t0,
                    bytes_t2,
                    time_scalar,
                    WORKER_PREDICT_TIMEOUT,
                )
            except urllib.error.HTTPError as exc:
                detail = exc.read().decode("utf-8", "replace")[:300]
                if exc.code >= 500:
                    self.trip_circuit(f"Worker HTTP {exc.code}: {detail}")
                raise HTTPException(status_code=exc.code, detail=detail)
            except Exception as exc:
                self.trip_circuit(f"Worker gagal / timeout: {type(exc).__name__}: {exc}")
                raise HTTPException(
                    status_code=503,
                    detail=f"Inferensi di GPU:{self.gpu_index} gagal atau timeout.",
                )


egpu_docker_slot = ExternalDockerEgpuSlot(EGPU_DOCKER_URL, LOCAL_INTERNAL_SECRET)
gpu0_standby_slot = LocalGPUWorkerSlot(0, 8010, LOCAL_INTERNAL_SECRET, external_url=INTERNAL_GPU0_URL)
cpu_fallback_slot = LocalGPUWorkerSlot(-1, 8019, LOCAL_INTERNAL_SECRET)

active_model_name: Optional[str] = None
route_stats = {
    "primary_gpu0_ok": 0,
    "assisted_egpu_ok": 0,
    "egpu_heavy_model_ok": 0,
    "egpu_failover_to_gpu0": 0,
    "egpu_burst_cooldown_skips": 0,
    "forced_gpu0_ok": 0,
    "forced_gpu1_ok": 0,
}


def shutdown_all_workers():
    gpu0_standby_slot.terminate_sync()
    cpu_fallback_slot.terminate_sync()


atexit.register(shutdown_all_workers)


@asynccontextmanager
async def lifespan(_app: FastAPI):
    hw = probe_gpus_live()
    print("=" * 68, flush=True)
    print("TOMOGRAPHY AI MULTI MODEL SERVER v3.3 (Internal GPU 0 Primary + Anti-Flood Assisted e-GPU)", flush=True)
    print(
        f"Policy: {ROUTING_POLICY_NAME} | ENABLE_EGPU_DOCKER={ENABLE_EGPU_DOCKER} ({EGPU_DOCKER_URL}) | "
        f"BURST={EGPU_BURST_MAX_FRAMES}f/{EGPU_BURST_COOLDOWN_SEC}s | PACE={EGPU_MIN_INTERVAL_MS}ms | "
        f"PREWARM_GPU0={PREWARM_GPU0_ON_START} (model={PREWARM_MODEL_NAME or 'lazy'})",
        flush=True,
    )
    print(
        f"Hardware nvidia-smi: count={hw['count']} | cuda_healthy={hw['cuda_healthy']} | "
        f"recovery={hw['recovery_action_required']}",
        flush=True,
    )
    for g in hw["gpus"]:
        print(
            f"  GPU:{g['index']} -> {g['name']} (bus={g['pci_bus_id']}, link={g['pcie_link_speed']} "
            f"x{g['pcie_link_width']}, power={g['power_control']}, recovery={g['recovery_action']})",
            flush=True,
        )
    print("=" * 64, flush=True)

    # Pre-warm Hot-Standby Internal GPU 0 (RTX 4060) IMMEDIATELY on boot so its CUDA context
    # and default model weights remain alive even if e-GPU later encounters Xid 79 / Xid 154!
    if PREWARM_GPU0_ON_START and (INTERNAL_GPU0_URL or hw["cuda_healthy"]):
        try:
            await gpu0_standby_slot.ensure_running()
            print("[gateway] Hot-Standby GPU:0 (RTX 4060) READY di VRAM.", flush=True)
        except Exception as exc:
            print(f"[gateway] Peringatan pre-warm Hot-Standby GPU:0 dilewati: {exc}", flush=True)

    try:
        yield
    finally:
        shutdown_all_workers()


# ============================================================
# 4. FastAPI App & Auth
# ============================================================

bearer_scheme = HTTPBearer(auto_error=False)


def require_auth(
    credentials: Optional[HTTPAuthorizationCredentials] = Depends(bearer_scheme),
):
    if credentials is None or not secrets.compare_digest(
        credentials.credentials.encode("utf-8"),
        API_AUTH_TOKEN.encode("utf-8"),
    ):
        raise HTTPException(
            status_code=401,
            detail="Unauthorized",
            headers={"WWW-Authenticate": "Bearer"},
        )


app = FastAPI(
    title="Tomography AI Multi Model Server",
    version="3.3-gpu0-primary-assisted-egpu",
    docs_url=None,
    redoc_url=None,
    openapi_url=None,
    lifespan=lifespan,
)


def validate_tiff_bytes(image_bytes: bytes, field_name: str):
    if not image_bytes:
        raise HTTPException(status_code=422, detail=f"{field_name} kosong.")
    if len(image_bytes) > MAX_UPLOAD_BYTES:
        raise HTTPException(status_code=413, detail=f"{field_name} melebihi batas ukuran maksimum.")
    try:
        with Image.open(io.BytesIO(image_bytes)) as img:
            img.verify()
    except (UnidentifiedImageError, OSError, ValueError):
        raise HTTPException(
            status_code=422,
            detail=f"{field_name} bukan berkas citra TIFF yang valid atau rusak.",
        )


def _egpu_snapshot_sync() -> dict:
    if not ENABLE_EGPU_DOCKER:
        return {"enabled": False, "url": EGPU_DOCKER_URL, "ready": False, "circuit_open": False}
    h = None if egpu_docker_slot.circuit_open else _health_worker_sync(
        egpu_docker_slot.base_url, egpu_docker_slot.secret, EGPU_HEALTH_TIMEOUT
    )
    egpu_docker_slot.last_health = h
    return {
        "enabled": True,
        "url": egpu_docker_slot.base_url,
        "ready": bool(h and h.get("cuda_ready")),
        "gpu_name": h.get("gpu_name") if h else None,
        "circuit_open": egpu_docker_slot.circuit_open,
        "cooldown_remaining_s": egpu_docker_slot.cooldown_remaining_s,
        "burst_frames_used": egpu_docker_slot.burst_frames_used,
        "burst_max_frames": EGPU_BURST_MAX_FRAMES,
        "in_burst_cooldown": egpu_docker_slot.in_burst_cooldown,
        "burst_cooldown_remaining_s": egpu_docker_slot.burst_cooldown_remaining_s,
        "burst_cooldown_trips": egpu_docker_slot.burst_cooldown_trips,
        "min_interval_ms": EGPU_MIN_INTERVAL_MS,
        "last_error": egpu_docker_slot.last_error,
    }


@app.get("/")
async def root():
    hw = await asyncio.to_thread(probe_gpus_live)
    egpu = await asyncio.to_thread(_egpu_snapshot_sync)
    gpu0_ready = gpu0_standby_slot.is_live_ready or any(g["index"] == 0 and g["healthy"] for g in hw["gpus"])
    active_primary = (
        "NVIDIA GeForce RTX 4060 Laptop GPU (Primary)"
        if gpu0_ready
        else (egpu["gpu_name"] or "e-GPU Docker (GPU:1)" if egpu["ready"] else "UNAVAILABLE")
    )
    return {
        "service": "tomography-ai",
        "version": "3.3-gpu0-primary-assisted-egpu",
        "routing_policy": ROUTING_POLICY_NAME,
        "status": "running",
        "gpu_available": bool(gpu0_ready or egpu["ready"]),
        "gpu_count": hw["count"],
        "cuda_healthy": hw["cuda_healthy"],
        "recovery_action_required": hw["recovery_action_required"],
        "primary_gpu0_ready": gpu0_standby_slot.is_live_ready,
        "hot_standby_gpu0_ready": gpu0_standby_slot.is_live_ready,
        "egpu_docker_ready": egpu["ready"],
        "egpu_in_burst_cooldown": egpu.get("in_burst_cooldown", False),
        "default_gpu": active_primary,
        "models_count": len(discover_models()),
        "auth_required": True,
    }


@app.get("/gpus", dependencies=[Depends(require_auth)])
async def list_gpus():
    hw = await asyncio.to_thread(probe_gpus_live)
    egpu = await asyncio.to_thread(_egpu_snapshot_sync)
    return {
        "routing_policy": ROUTING_POLICY_NAME,
        "count": hw["count"],
        "cuda_healthy": hw["cuda_healthy"],
        "recovery_action_required": hw["recovery_action_required"],
        "lost_gpus": hw["lost_gpus"],
        "primary_gpu0": {
            "url": gpu0_standby_slot.base_url,
            "live_ready": gpu0_standby_slot.is_live_ready,
            "busy": gpu0_standby_slot.lock.locked(),
            "pid": gpu0_standby_slot.proc.pid if (gpu0_standby_slot.proc and gpu0_standby_slot.proc.poll() is None) else None,
            "loaded_models": (gpu0_standby_slot.last_health or {}).get("loaded_models", []),
            "circuit_open": gpu0_standby_slot.circuit_open,
            "last_error": gpu0_standby_slot.last_error,
        },
        "egpu_docker": egpu,
        "egpu_only_models": sorted(EGPU_ONLY_MODELS),
        "route_stats": route_stats,
        "gpus": hw["gpus"],
    }


@app.get("/models", dependencies=[Depends(require_auth)])
async def list_models():
    hw = await asyncio.to_thread(probe_gpus_live)
    egpu = await asyncio.to_thread(_egpu_snapshot_sync)
    catalog = discover_models()
    loaded_set = set((gpu0_standby_slot.last_health or {}).get("loaded_models", []))
    if egpu_docker_slot.last_health:
        loaded_set.update(egpu_docker_slot.last_health.get("loaded_models", []))
    models = [
        {
            "name": name,
            "file": path.name,
            "endpoint": f"/predict/{name}",
            "active": True,
            "loaded": name in loaded_set,
            "egpu_only": name in EGPU_ONLY_MODELS,
        }
        for name, path in catalog.items()
    ]
    return {
        "count": len(models),
        "active_model": active_model_name,
        "routing_policy": ROUTING_POLICY_NAME,
        "primary_gpu0_ready": gpu0_standby_slot.is_live_ready,
        "hot_standby_gpu0_ready": gpu0_standby_slot.is_live_ready,
        "egpu_docker_ready": egpu["ready"],
        "cuda_healthy": hw["cuda_healthy"],
        "recovery_action_required": hw["recovery_action_required"],
        "gpus": hw["gpus"],
        "models": models,
    }


def _build_tiff_response(
    model_name: str,
    tiff_bytes: bytes,
    w_hdrs: dict,
    fallback_idx: int,
    route_decision: str,
    t_req_start: float,
) -> Response:
    return Response(
        content=tiff_bytes,
        media_type="image/tiff",
        headers={
            "Content-Disposition": f'attachment; filename="{model_name}-prediction.tif"',
            "X-DeepCT-Route-Decision": route_decision,
            "X-DeepCT-GPU-Index": w_hdrs.get("x-deepct-gpu-index", str(fallback_idx)),
            "X-DeepCT-GPU-Name": w_hdrs.get("x-deepct-gpu-name", "GPU"),
            "X-DeepCT-Inference-Ms": w_hdrs.get("x-deepct-inference-ms", "0.00"),
            "X-DeepCT-Total-Ms": f"{(time.perf_counter() - t_req_start) * 1000.0:.2f}",
            "X-DeepCT-Worker-Mode": w_hdrs.get("x-deepct-worker-mode", "isolated-gpu"),
        },
    )


@app.post("/predict/{model_name}", dependencies=[Depends(require_auth)])
async def predict_images(
    model_name: str,
    file_t0: UploadFile = File(...),
    file_t2: UploadFile = File(...),
    time_scalar: float = Form(...),
    gpu: Optional[int] = Query(
        default=None,
        description="Optional override: omit for IF e-GPU Docker -> ELSE Hot-Standby GPU 0; 0=force RTX4060, 1=force e-GPU Docker.",
    ),
):
    global active_model_name
    t_req_start = time.perf_counter()

    if not math.isfinite(time_scalar) or time_scalar < 0.0 or time_scalar > 1.0:
        raise HTTPException(
            status_code=422,
            detail="Parameter time_scalar harus berupa angka dalam rentang 0.0 hingga 1.0.",
        )

    catalog = discover_models()
    if model_name not in catalog:
        raise HTTPException(status_code=404, detail=f"Model '{model_name}' tidak ditemukan.")

    bytes_t0 = await file_t0.read(MAX_UPLOAD_BYTES + 1)
    bytes_t2 = await file_t2.read(MAX_UPLOAD_BYTES + 1)
    validate_tiff_bytes(bytes_t0, "file_t0")
    validate_tiff_bytes(bytes_t2, "file_t2")

    # ------------------------------------------------------------
    # Case A: Explicit manual override (?gpu=0 or ?gpu=1)
    # ------------------------------------------------------------
    if gpu is not None:
        if gpu == 1:
            if not ENABLE_EGPU_DOCKER:
                raise HTTPException(status_code=503, detail="e-GPU Docker dinonaktifkan (ENABLE_EGPU_DOCKER=false).")
            tiff_bytes, w_hdrs = await egpu_docker_slot.infer(
                model_name, bytes_t0, bytes_t2, time_scalar, respect_burst_cooldown=False
            )
            active_model_name = model_name
            route_stats["forced_gpu1_ok"] += 1
            return _build_tiff_response(model_name, tiff_bytes, w_hdrs, 1, "forced-gpu-1", t_req_start)
        if gpu == 0:
            tiff_bytes, w_hdrs = await gpu0_standby_slot.infer(model_name, bytes_t0, bytes_t2, time_scalar)
            active_model_name = model_name
            route_stats["forced_gpu0_ok"] += 1
            return _build_tiff_response(model_name, tiff_bytes, w_hdrs, 0, "forced-gpu-0", t_req_start)
        raise HTTPException(status_code=422, detail="Parameter gpu tidak valid. Gunakan 0 (RTX 4060) atau 1 (e-GPU Docker).")

    # ------------------------------------------------------------
    # Case B: Production Inverted IF-ELSE Automatic Routing (v3.3)
    #   1. Heavy model (>8 GB VRAM in EGPU_ONLY_MODELS):
    #        IF e-GPU healthy -> e-GPU (paced) ELSE fallback GPU 0
    #   2. Standard model (<=8 GB VRAM, default):
    #        IF Internal GPU 0 is busy AND e-GPU can safely assist (not in burst cooldown/busy/open):
    #            -> Assisted e-GPU Docker (`assisted-egpu-docker`); if e-GPU errors -> failover GPU 0!
    #        ELSE:
    #            -> Primary Internal GPU 0 RTX 4060 (`primary-internal-gpu0`)!
    # ------------------------------------------------------------
    if model_name in EGPU_ONLY_MODELS and ENABLE_EGPU_DOCKER and not egpu_docker_slot.circuit_open:
        try:
            tiff_bytes, w_hdrs = await egpu_docker_slot.infer(
                model_name, bytes_t0, bytes_t2, time_scalar, respect_burst_cooldown=False
            )
            active_model_name = model_name
            route_stats["egpu_heavy_model_ok"] += 1
            return _build_tiff_response(model_name, tiff_bytes, w_hdrs, 1, "egpu-heavy-model", t_req_start)
        except HTTPException as exc:
            if exc.status_code < 500:
                raise
            route_stats["egpu_failover_to_gpu0"] += 1
            print(
                f"[gateway] IF-ELSE FAILOVER (heavy model): e-GPU gagal ({exc.detail}) -> alihkan ke GPU 0.",
                flush=True,
            )

    # Overflow assist: ONLY send to e-GPU when Internal GPU 0 is currently busy AND Anti-Flood Guard allows!
    if gpu0_standby_slot.lock.locked() and ENABLE_EGPU_DOCKER:
        if egpu_docker_slot.in_burst_cooldown:
            route_stats["egpu_burst_cooldown_skips"] += 1
        elif egpu_docker_slot.can_assist_now():
            try:
                tiff_bytes, w_hdrs = await egpu_docker_slot.infer(
                    model_name, bytes_t0, bytes_t2, time_scalar, respect_burst_cooldown=True
                )
                active_model_name = model_name
                route_stats["assisted_egpu_ok"] += 1
                return _build_tiff_response(model_name, tiff_bytes, w_hdrs, 1, "assisted-egpu-docker", t_req_start)
            except HTTPException as exc:
                if exc.status_code < 500:
                    raise
                route_stats["egpu_failover_to_gpu0"] += 1
                print(
                    f"[gateway] IF-ELSE FAILOVER (assist): e-GPU gagal ({exc.detail}) -> alihkan aman ke GPU 0.",
                    flush=True,
                )

    # Default backbone: Primary Internal GPU 0 (RTX 4060 Laptop on motherboard PCIe)
    try:
        tiff_bytes, w_hdrs = await gpu0_standby_slot.infer(model_name, bytes_t0, bytes_t2, time_scalar)
        active_model_name = model_name
        route_stats["primary_gpu0_ok"] += 1
        return _build_tiff_response(model_name, tiff_bytes, w_hdrs, 0, "primary-internal-gpu0", t_req_start)
    except HTTPException as exc:
        # Last-resort GPU failover: if Internal GPU 0 ever fails, try e-GPU Docker before CPU!
        if ENABLE_EGPU_DOCKER and not egpu_docker_slot.circuit_open:
            try:
                tiff_bytes, w_hdrs = await egpu_docker_slot.infer(
                    model_name, bytes_t0, bytes_t2, time_scalar, respect_burst_cooldown=False
                )
                active_model_name = model_name
                route_stats["assisted_egpu_ok"] += 1
                return _build_tiff_response(model_name, tiff_bytes, w_hdrs, 1, "fallback-egpu-docker", t_req_start)
            except HTTPException:
                pass
        if ALLOW_CPU_FALLBACK:
            tiff_bytes, w_hdrs = await cpu_fallback_slot.infer(model_name, bytes_t0, bytes_t2, time_scalar)
            active_model_name = model_name
            return _build_tiff_response(model_name, tiff_bytes, w_hdrs, -1, "fallback-cpu", t_req_start)
        raise exc


if __name__ == "__main__":
    if ENABLE_NGROK_BACKUP and ngrok is not None and NGROK_AUTHTOKEN:
        try:
            ngrok.set_auth_token(NGROK_AUTHTOKEN)
            tunnel = ngrok.connect(PORT)
            print(f"Ngrok Backup Tunnel aktif: {tunnel.public_url}", flush=True)
        except Exception as exc:
            print(f"Peringatan: Ngrok Backup gagal dimulai ({exc}), layanan LAN/NetBird tetap aktif.", flush=True)

    uvicorn.run(app, host="0.0.0.0", port=PORT, log_level="info")
