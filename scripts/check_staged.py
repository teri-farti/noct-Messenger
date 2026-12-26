"""Inspect index blobs, including forced additions and renames."""
import os
import re
import subprocess
import sys
from pathlib import PurePosixPath


def git(*args):
    return subprocess.check_output(["git", *args])


sensitive = re.compile(
    rb"-----BEGIN (?:[A-Z0-9 ]+ )?PRIVATE KEY-----|"
    rb"(?:gh[pousr]_|github_pat_|sk-)[A-Za-z0-9_-]{20,}|AKIA[A-Z0-9]{16}|"
    rb"://[^/\s:]+:[^/\s@]+@|"
    rb"""(?im:^[ \t]*(?:export\s+)?["']?[\w.-]*(?:password|passwd|secret|token|api_key|private_key|pwd)["']?\s*[:=]+\s*["']?[^\s"'#$]+)"""
)
tools = {
    ".go": ["gofmt"],
    ".dart": ["dart", "format", "--output=show", "--language-version=3.13"],
    ".proto": ["clang-format", "--style=Google", "--assume-filename=file.proto"],
}
failed = False
for raw in git("diff", "--cached", "--no-renames", "--name-only",
               "--diff-filter=AMT", "-z").split(b"\0"):
    if not raw:
        continue
    path = os.fsdecode(raw)
    p = PurePosixPath(path.lower())
    data = git("show", ":" + path)
    blocked = (
        (p.name.startswith(".env") and path != ".env.example")
        or p.name.startswith(("vault.bin", "id_rsa", "id_ed25519"))
        or any(word in p.name for word in ("password", "credentials"))
        or "secrets" in p.parts
        or p.suffix in {".pem", ".key", ".pfx", ".p12", ".jks", ".db", ".sqlite", ".sqlite3"}
        or sensitive.search(data)
    )
    if blocked:
        print("Possible secret or private file:", path, file=sys.stderr)
        failed = True
        continue
    if p.suffix in tools:
        result = subprocess.run(tools[p.suffix], input=data, capture_output=True)
        if result.returncode or result.stdout.replace(b"\r\n", b"\n") != data:
            print("Check syntax and formatting:", path, file=sys.stderr)
            failed = True
sys.exit(int(failed or subprocess.call(["git", "diff", "--cached", "--check"])))
