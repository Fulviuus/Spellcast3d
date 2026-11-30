"""Apple Silicon's single-image Pixal3D backend."""

from __future__ import annotations

import shutil

from .. import paths
from .base import LaunchSpec, StageContext, StageError
from .pixal3d import NO_GLB, Pixal3DAdapter, _tidy_deleted


class MetalPixal3DAdapter(Pixal3DAdapter):
    front_only_warning = "Used the front view to generate this mesh on Apple Silicon."
    batch_stages = ()
    ui_path = ""

    def supported(self) -> tuple[bool, str]:
        return True, ""

    def check_settings(self, stage: str, settings: dict) -> None:
        if settings.get("geometry", "pixal3d") != "pixal3d":
            raise StageError("Select Pixal3D under Shape to generate a mesh on Apple Silicon.")

    def launch_spec(self, port: int, settings: dict) -> LaunchSpec:
        repo = paths.venv_dir(self.tool_id) / "engine"
        models = paths.ROOT / "models" / "pixal3d"
        return LaunchSpec(
            argv=[str(paths.venv_python(self.tool_id)), str(paths.LAUNCHERS / "pixal3d_macos.py"),
                  "--repo", str(repo), "--models", str(models), "--projects-root", str(paths.PROJECTS), "--port", str(port)],
            cwd=repo, env=paths.clean_env(self.tool_id, extra={
                "HF_HOME": str(models), "TORCH_HOME": str(models / "torch"),
                "PYTORCH_ENABLE_MPS_FALLBACK": "1", "HF_HUB_OFFLINE": "1",
            }))

    async def run_stage(self, ctx: StageContext, prop: dict, params: dict) -> dict:
        request = self._request(prop, params, ctx.prop_dir, several_ok=False)
        try:
            ctx.report(0.0, "Generating the mesh on Apple Silicon")
            response = await ctx.client.post(f"{ctx.base_url}/spellcast/generate", json=request.body, timeout=None)
            if response.is_error:
                raise StageError(response.json().get("detail") or "Pixal3D could not make this mesh.")
            if not request.partial.is_file():
                raise StageError(NO_GLB)
            request.partial.replace(request.out)
            shutil.rmtree(request.out.parent / "views", ignore_errors=True)
            ctx.completed = True
            return self._result(prop, request, response.json())
        finally:
            request.partial.unlink(missing_ok=True)
            _tidy_deleted(ctx, request)
