import os
from dataclasses import dataclass
from pathlib import Path


@dataclass(frozen=True)
class Settings:
    api_auth_token: str
    models_dir: Path = Path(__file__).resolve().parents[1] / "models"
    # auto = kartu yang namanya memuat gpu_name, kalau tidak ada pakai CPU
    device: str = "auto"
    gpu_name: str = "4060"
    # GPU dipakai bersama layanan produksi lain
    gpu_mem_mib: int = 3000
    max_upload_bytes: int = 20 * 1024 * 1024

    @classmethod
    def from_env(cls) -> "Settings":
        e = os.environ
        return cls(
            api_auth_token=e.get("API_AUTH_TOKEN", "").strip(),
            models_dir=Path(e.get("MODELS_DIR") or cls.models_dir),
            device=e.get("DEVICE") or cls.device,
            gpu_name=e.get("GPU_NAME") or cls.gpu_name,
            gpu_mem_mib=int(e.get("GPU_MEM_MIB") or cls.gpu_mem_mib),
            max_upload_bytes=int(e.get("MAX_UPLOAD_BYTES") or cls.max_upload_bytes),
        )
