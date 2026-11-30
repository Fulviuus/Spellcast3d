"""Single-image Pixal3D worker for Apple Silicon, using the port's inference API."""

from __future__ import annotations

import argparse
import json
import logging
import sys
import tempfile
import threading
import time
from pathlib import Path

import uvicorn
from fastapi import FastAPI, HTTPException

from _loopback_guard import LoopbackGuard
from pixal3d_mv import open_crop
from pixal3d_server import GenerateRequest, validate


def load_pipeline(engine, args, device, models: Path):
    from huggingface_hub import snapshot_download

    snapshot = Path(snapshot_download(engine.MODEL_PATH, local_files_only=True))
    for config in engine.IMAGE_COND_CONFIGS.values():
        config["model_name"] = str(models / "dinov3")
    # Resolve the bundled background remover without changing the shared HF snapshot.
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        config = json.loads((snapshot / "pipeline.json").read_text())
        config["args"]["image_cond_model"]["args"]["model_name"] = str(models / "dinov3")
        config["args"]["rembg_model"]["args"]["model_name"] = str(models / "RMBG-2.0")
        (root / "pipeline.json").write_text(json.dumps(config))
        (root / "ckpts").symlink_to(snapshot / "ckpts", target_is_directory=True)
        args.model_path = str(root)
        return engine.load_pipeline(args, device)


def create_app(repo: Path, projects: Path, models: Path) -> FastAPI:
    sys.path.insert(0, str(repo))
    import generate_mps as engine

    engine.load_runtime_deps()
    device = engine.resolve_device("mps")
    pipeline = None
    busy = threading.Lock()
    app = FastAPI(docs_url=None, redoc_url=None)
    app.add_middleware(LoopbackGuard)

    @app.get("/spellcast/health")
    def health() -> dict:
        return {"ready": True, "multiview": False}

    @app.post("/spellcast/generate")
    def generate(req: GenerateRequest) -> dict:
        nonlocal pipeline
        problem = validate(req, projects)
        if problem:
            raise HTTPException(400, problem)
        if req.geometry != "pixal3d" or len(req.views or []) > 1:
            raise HTTPException(400, "On Apple Silicon, choose Pixal3D and a single input view.")
        if req.texture_size not in (512, 1024, 2048, 4096):
            raise HTTPException(400, "Choose a texture size of 512, 1024, 2048 or 4096 pixels.")
        if not busy.acquire(blocking=False):
            raise HTTPException(409, "Pixal3D is working on another image.")
        try:
            started = time.monotonic()
            args = engine.parse_args([])
            args.o_voxel_python = sys.executable
            args.seed = req.seed
            args.pipeline_type = f"{req.resolution}_cascade"
            args.native_decimation_target = args.bake_face_target = req.decimation_target
            args.texture_size = req.texture_size
            args.no_texture = not req.textured
            engine._configure_fdg_environment(args)
            if pipeline is None:
                pipeline = load_pipeline(engine, args, device, models)
            view = req.views[0] if req.views else None
            picture = open_crop(view.image_path if view else req.image_path, view.rect if view else None)
            out = Path(req.out_path)
            asset = engine.image_to_asset(pipeline, picture, args, device, tmp_dir=out.parent)
            engine.asset_to_glb(asset, out, args)
            return {"seconds": time.monotonic() - started, "seed": req.seed, "textured": req.textured}
        except (Exception, SystemExit) as exc:
            logging.exception("Pixal3D generation failed")
            raise HTTPException(500, f"Pixal3D could not make this mesh: {exc}") from exc
        finally:
            busy.release()

    return app


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo", type=Path, required=True)
    parser.add_argument("--projects-root", type=Path, required=True)
    parser.add_argument("--models", type=Path, required=True)
    parser.add_argument("--port", type=int, required=True)
    args = parser.parse_args()
    uvicorn.run(create_app(args.repo, args.projects_root.resolve(), args.models.resolve()), host="127.0.0.1", port=args.port)
