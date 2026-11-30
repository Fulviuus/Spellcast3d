"""Apple Silicon uses Metal for image-to-mesh and Instant Meshes for retopology."""
import asyncio
from pathlib import Path

import httpx
import pytest

from spellcast import paths
from spellcast.adapters import build_adapters
from spellcast.adapters.base import StageContext, StageError
from spellcast.adapters.pixal3d_macos import MetalPixal3DAdapter
from spellcast.settings import SettingsStore


def test_metal_defaults(tmp_path, monkeypatch):
    monkeypatch.setattr(paths, "MACOS", True)
    adapter = build_adapters()[paths.PIXAL3D]
    assert isinstance(adapter, MetalPixal3DAdapter)
    assert SettingsStore(user_file=tmp_path / "settings.json").get()["retopo"]["default_method"] == paths.IMESH
    assert adapter.supported()[0]
    assert not adapter.batch_stages
    assert adapter.launch_spec(32123, {}).env["HF_HUB_OFFLINE"] == "1"
    with pytest.raises(StageError, match="Select Pixal3D"):
        adapter.check_settings("mesh", {"geometry": "hi3d"})


@pytest.mark.parametrize("success", [True, False])
def test_metal_mesh_output_is_atomic(tmp_path, success):
    from json import loads

    picture = tmp_path / "images" / "input.png"
    picture.parent.mkdir()
    picture.touch()
    output = tmp_path / "mesh" / "mesh.glb"
    output.parent.mkdir()
    output.write_bytes(b"previous")
    prop = {"images": {"chosen": "images/input.png"}}

    def worker(req):
        data = loads(req.content)
        Path(data["out_path"]).write_bytes(b"new")
        assert data["image_path"] == str(picture)
        return httpx.Response(200 if success else 500, json={"seconds": 2, "detail": "generation failed"})

    async def run():
        async with httpx.AsyncClient(transport=httpx.MockTransport(worker)) as client:
            ctx = StageContext("project", "prop", tmp_path, "http://127.0.0.1", client, {}, lambda *_: None,
                               lambda: False)
            if success:
                result = await MetalPixal3DAdapter().run_stage(ctx, prop, {})
                assert ctx.completed and result["glb"] == "mesh/mesh.glb"
            else:
                with pytest.raises(StageError, match="generation failed"):
                    await MetalPixal3DAdapter().run_stage(ctx, prop, {})
            assert output.read_bytes() == (b"new" if success else b"previous")
            assert not list(output.parent.glob("*.partial.glb"))

    asyncio.run(run())
