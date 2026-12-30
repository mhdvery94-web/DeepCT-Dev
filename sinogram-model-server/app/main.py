"""Layanan pemulihan sinogram. Bentuk API-nya mengikuti `deepct-model-server`."""
import json
import os
import secrets
from typing import Literal

from fastapi import Depends, FastAPI, File, HTTPException, UploadFile
from fastapi.concurrency import run_in_threadpool
from fastapi.responses import Response
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer

from .restorer import Restorer, SinogramRejected
from .settings import Settings

TASK = "sinogram_restoration"


def create_app(settings: Settings) -> FastAPI:
    if not settings.api_auth_token:
        raise RuntimeError("API_AUTH_TOKEN wajib diisi agar layanan terlindungi.")

    app = FastAPI(title="Sinogram Model Server", docs_url=None, redoc_url=None, openapi_url=None)
    pemulih = Restorer(settings.models_dir, settings.device, settings.gpu_name, settings.gpu_mem_mib)
    bearer = HTTPBearer(auto_error=False)

    def wajib_token(kred: HTTPAuthorizationCredentials | None = Depends(bearer)) -> None:
        token = kred.credentials if kred else ""
        if not secrets.compare_digest(token.encode(), settings.api_auth_token.encode()):
            raise HTTPException(401, "Token tidak sah.", headers={"WWW-Authenticate": "Bearer"})

    @app.get("/")
    def root():
        return {
            "service": "sinogram-model-server",
            "status": "running",
            "device": str(pemulih.device),
            "models_count": len(pemulih.available()),
            "auth_required": True,
        }

    @app.get("/models", dependencies=[Depends(wajib_token)])
    def models():
        daftar = [
            {"name": nama, "file": path.name, "endpoint": f"/predict/{nama}", "active": True, "task": TASK}
            for nama, path in pemulih.available().items()
        ]
        return {"count": len(daftar), "models": daftar}

    @app.post("/predict/{nama}", dependencies=[Depends(wajib_token)])
    async def predict(nama: str, file: UploadFile = File(...), scan: Literal["auto", "180", "360"] = "auto"):
        if nama not in pemulih.available():
            raise HTTPException(404, f"Model '{nama}' tidak ditemukan.")
        isi = await file.read(settings.max_upload_bytes + 1)
        if len(isi) > settings.max_upload_bytes:
            raise HTTPException(413, f"Ukuran file melebihi {settings.max_upload_bytes} byte.")
        try:
            hasil, info = await run_in_threadpool(pemulih.restore, nama, isi, scan)
        except SinogramRejected as e:
            raise HTTPException(422, {"code": e.code, "message": e.message}) from e
        return Response(hasil, media_type="image/tiff", headers={"X-Sinogram-Info": json.dumps(info)})

    return app


def main() -> None:
    import uvicorn

    uvicorn.run(
        create_app(Settings.from_env()),
        host=os.getenv("HOST", "127.0.0.1"),
        port=int(os.getenv("PORT", "8020")),
    )


if __name__ == "__main__":
    main()
