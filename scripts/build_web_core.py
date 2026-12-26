"""Build the isolated, ephemeral Web runtime after generating the bindings."""
import base64
import hashlib
import io
import os
from pathlib import Path
import shutil
import subprocess
import tarfile
import urllib.request

client = Path(__file__).resolve().parents[1] / 'client'
target = client / "web/runtime"
target.mkdir(parents=True, exist_ok=True)
go = Path(subprocess.check_output(["go", "env", "GOROOT"], text=True).strip())
shutil.copy(go / "lib/wasm/wasm_exec.js", target)
shutil.copy(go / "LICENSE", target / "GO-LICENSE")
with urllib.request.urlopen("https://registry.npmjs.org/sql.js/-/sql.js-1.13.0.tgz", timeout=60) as response:
    archive = response.read()
digest = "RJbVP1HRDlUUXahJ7VMTcu9Rm1Nzw+EBpoPr94vnbD4LwR715F3CcxE2G2k45PewcaZ57pjetYa+LoSJLAASgA=="
if hashlib.sha512(archive).digest() != base64.b64decode(digest):
    raise ValueError("Invalid SQL.js package")
with tarfile.open(fileobj=io.BytesIO(archive)) as files:
    for name in ("dist/sql-wasm.js", "dist/sql-wasm.wasm", "LICENSE"):
        (target / Path(name).name).write_bytes(files.extractfile(f"package/{name}").read())
subprocess.run(["go", "build", "-trimpath", "-o", target / "core.wasm", "."],
               cwd=client / "native/utls_bridge", check=True,
               env=dict(os.environ, GOOS="js", GOARCH="wasm", CGO_ENABLED="0"))
