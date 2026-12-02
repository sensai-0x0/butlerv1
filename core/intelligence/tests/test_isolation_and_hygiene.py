"""Package isolation (ADR-0003) and stdout hygiene (stdout carries frames only)."""

from __future__ import annotations

import ast
from pathlib import Path

from conftest import REPO_ROOT

RUNTIME_SRC = REPO_ROOT / "core" / "intelligence" / "src" / "butler_runtime"
ENGINEERING_SRC = REPO_ROOT / "engineering-intelligence" / "src"


def imported_roots(root: Path) -> dict[Path, set[str]]:
    found: dict[Path, set[str]] = {}
    for path in root.rglob("*.py"):
        names: set[str] = set()
        for node in ast.walk(ast.parse(path.read_text(encoding="utf-8"))):
            if isinstance(node, ast.Import):
                names.update(alias.name.split(".")[0] for alias in node.names)
            elif isinstance(node, ast.ImportFrom) and node.module and node.level == 0:
                names.add(node.module.split(".")[0])
        found[path] = names
    return found


def test_runtime_never_imports_engineering_intelligence() -> None:
    offenders = [p for p, names in imported_roots(RUNTIME_SRC).items() if "butler_intelligence" in names]
    assert offenders == []


def test_engineering_intelligence_never_imports_runtime() -> None:
    assert ENGINEERING_SRC.exists()
    offenders = [p for p, names in imported_roots(ENGINEERING_SRC).items() if "butler_runtime" in names]
    assert offenders == []


def test_no_print_or_raw_stdout_writes_in_runtime() -> None:
    # developer CLI and its Keychain helper (subprocess result.stdout), never spawned by Butler for Mac
    allowed = {RUNTIME_SRC / "dev_call.py", RUNTIME_SRC / "dev_keychain.py"}
    offenders: list[str] = []
    for path in RUNTIME_SRC.rglob("*.py"):
        if path in allowed:
            continue
        for node in ast.walk(ast.parse(path.read_text(encoding="utf-8"))):
            if isinstance(node, ast.Call) and isinstance(node.func, ast.Name) and node.func.id == "print":
                offenders.append(f"{path.name}:{node.lineno} print")
            if isinstance(node, ast.Attribute) and node.attr == "stdout" and path.name != "__main__.py":
                offenders.append(f"{path.name}:{node.lineno} sys.stdout")
    assert offenders == []


def test_runtime_never_reads_provider_keys_from_environment() -> None:
    env_users = {"dev_call.py", "langsmith_sink.py"}
    for path in RUNTIME_SRC.rglob("*.py"):
        text = path.read_text(encoding="utf-8")
        assert "ANTHROPIC_API_KEY" not in text, path
        assert "LANGSMITH_API_KEY" not in text, path
        assert "os.environ" not in text or path.name in env_users, path


def test_langsmith_sink_only_pins_the_revision_id() -> None:
    """The one environment write in the runtime stops the SDK shelling out to `git describe`."""
    text = (RUNTIME_SRC / "observability" / "langsmith_sink.py").read_text(encoding="utf-8")
    uses = [line.strip() for line in text.splitlines() if "os.environ" in line]
    assert uses == ['os.environ.setdefault("LANGSMITH_REVISION_ID", f"butler-runtime-{__version__}")']


def test_only_the_dev_keychain_helper_may_spawn_processes() -> None:
    """The supervised runtime never spawns processes; the developer CLI may call /usr/bin/security."""
    offenders = [p.name for p, names in imported_roots(RUNTIME_SRC).items()
                 if "subprocess" in names and p.name != "dev_keychain.py"]
    assert offenders == []
