#!/usr/bin/env python3
"""Explain and check where Butler's secrets come from in each environment. Never prints a secret.

    python3 shared/config/butler_env.py instructions --env development|staging|production
    python3 shared/config/butler_env.py check --env development|staging|production

development  Debug builds read .env / .env.development in-process (DotenvCredentialStore).
staging      Debug builds launched with BUTLER_ENV=staging read the non-synced Keychain.
production   Signed release builds read the non-synced Keychain under the shipped service.

Provider names, dotenv keys, Keychain services and accounts come from config/*.yaml through
shared/config/environments.generated.json (run build_config.py after editing config/).
`check` exits 1 when a provider marked `required` has no secret.
"""
from __future__ import annotations

import argparse
import json
import pathlib
import re
import subprocess
import sys
from collections.abc import Callable, Iterable

HERE = pathlib.Path(__file__).resolve().parent
REPO = HERE.parents[1]
GENERATED_CONFIG = HERE / "environments.generated.json"
ENVIRONMENTS = ("development", "staging", "production")
# Same files and order DotenvCredentialStore reads from the repository root (later files win).
DOTENV_FILES: tuple[pathlib.Path, ...] = (REPO / ".env", REPO / ".env.development")
# The standalone dev harness (`python -m butler_runtime.dev_call`) keeps its own Keychain service.
DEV_CALL_SERVICE = "com.metacogna.butler.dev"
_DOTENV_LINE = re.compile(r"^\s*(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*?)\s*$")

Config = dict
SecurityRunner = Callable[[list[str]], int]


class ConfigMissingError(RuntimeError):
    pass


def load_configs(path: pathlib.Path | None = None) -> dict[str, Config]:
    source = path or GENERATED_CONFIG
    try:
        return json.loads(source.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        raise ConfigMissingError(
            f"{source.name} is missing or unreadable; run "
            "`uv run --with pyyaml --with jsonschema python3 shared/config/build_config.py`"
        ) from exc


def with_required(config: Config, provider: str) -> Config:
    """A copy of `config` with one provider marked required (used by tests and ad hoc checks)."""
    providers = {
        name: {**spec, "required": spec["required"] or name == provider}
        for name, spec in config["credentials"]["providers"].items()
    }
    return {**config, "credentials": {**config["credentials"], "providers": providers}}


# --- instructions -------------------------------------------------------------------------------


def _providers(config: Config) -> list[tuple[str, dict]]:
    return sorted(config["credentials"]["providers"].items())


def _tracing_note(config: Config) -> str:
    langsmith = config["tracing"]["langsmith"]
    if not langsmith["enabled"]:
        return "LangSmith tracing is disabled in this environment; a langsmith key is not used."
    return (f"LangSmith tracing is on when a langsmith key is present (project "
            f"'{langsmith['project']}', content {'included' if langsmith['includeContent'] else 'excluded'}).")


def _development_instructions(config: Config) -> list[str]:
    lines = [
        "Secrets are read in-process by debug builds of Butler.app from .env, then .env.development",
        "(repository root or working directory; BUTLER_DOTENV_FILE=<path> reads only that file).",
        "They never enter the Keychain, the runtime's environment, argv, or logs.",
        "",
        "1. Create your local file (gitignored):",
        "     cp .env.development.example .env.development",
        "2. Fill in only the providers you use:",
    ]
    for name, spec in _providers(config):
        primary, *aliases = spec["envKeys"]
        also = f" (or {', '.join(aliases)})" if aliases else ""
        need = "required" if spec["required"] else "optional"
        lines.append(f"     {primary}{also}  — {name}, {need}; get one at {spec['setupUrl']}")
    lines += [
        "3. Keep secrets out of your shell: never export them or add `dotenv` to .envrc.",
        "4. Verify without printing values:",
        "     python3 shared/config/butler_env.py check --env development",
        "",
        "Standalone runtime harness (python -m butler_runtime.dev_call) reads its own Keychain service:",
        f"     security add-generic-password -U -s {DEV_CALL_SERVICE} -a butler.provider.anthropic.key -w",
    ]
    return lines


def _keychain_instructions(env: str, config: Config) -> list[str]:
    service = config["keychain"]["service"]
    launch = ("a signed release build" if env == "production"
              else f"a debug build launched with BUTLER_ENV={env}")
    lines = [
        f"Secrets are read from the non-synced macOS Keychain, service '{service}', by {launch}.",
        "",
        "Recommended: open Butler → Settings → Cloud models and paste each key there. Butler stores it",
        "with the right access control and never shows it again.",
        "",
        "Terminal alternative (prompts for the value, so it never lands in argv or shell history):",
    ]
    for name, spec in _providers(config):
        need = "required" if spec["required"] else "optional"
        lines += [
            f"  # {name} ({need}) — get one at {spec['setupUrl']}",
            f"  security add-generic-password -U -s {service} -a {spec['keychainAccount']} -w",
        ]
    lines += [
        "",
        "Items created by `security` are owned by that tool: macOS asks once when Butler first reads",
        "them; choose Always Allow. Remove one with:",
        f"  security delete-generic-password -s {service} -a <account>",
        "Verify without printing values:",
        f"  python3 shared/config/butler_env.py check --env {env}",
    ]
    return lines


def instructions(env: str, config: Config) -> str:
    body = (_development_instructions(config) if config["credentials"]["source"] == "dotenv"
            else _keychain_instructions(env, config))
    header = [f"Butler secrets — {env}", "=" * (17 + len(env)), ""]
    return "\n".join([*header, *body, "", _tracing_note(config)]) + "\n"


# --- check --------------------------------------------------------------------------------------


def present_dotenv_keys(files: Iterable[pathlib.Path]) -> set[str]:
    """Names with a non-empty value across `files` (later files win). Values are discarded."""
    values: dict[str, bool] = {}
    for path in files:
        if not path.is_file():
            continue
        for line in path.read_text(encoding="utf-8").splitlines():
            if line.lstrip().startswith("#"):
                continue
            match = _DOTENV_LINE.match(line)
            if match:
                raw = match.group(2)
                values[match.group(1)] = raw not in ("", '""', "''")
    return {key for key, has_value in values.items() if has_value}


def _security(args: list[str]) -> int:
    # Without -w/-g, find-generic-password never returns the secret; output is discarded anyway.
    return subprocess.run(["security", *args], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                          check=False).returncode


def _status_line(name: str, spec: dict, found: str | None) -> tuple[str, bool]:
    if found:
        return f"  {name}: set ({found})", True
    if spec["required"]:
        return f"  {name}: MISSING (required)", False
    return f"  {name}: not set (optional)", True


def check(env: str, config: Config, *, dotenv_files: Iterable[pathlib.Path] | None = None,
          security: SecurityRunner = _security) -> tuple[list[str], bool]:
    lines = [f"Butler secrets — {env} ({config['credentials']['source']})"]
    ok = True
    if config["credentials"]["source"] == "dotenv":
        present = present_dotenv_keys(DOTENV_FILES if dotenv_files is None else dotenv_files)
        for name, spec in _providers(config):
            found = next((key for key in spec["envKeys"] if key in present), None)
            line, good = _status_line(name, spec, found)
            lines.append(line)
            ok = ok and good
    else:
        service = config["keychain"]["service"]
        for name, spec in _providers(config):
            exists = security(["find-generic-password", "-s", service, "-a", spec["keychainAccount"]]) == 0
            line, good = _status_line(name, spec, "Keychain" if exists else None)
            lines.append(line)
            ok = ok and good
    return lines, ok


# --- CLI ----------------------------------------------------------------------------------------


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("command", choices=("instructions", "check"))
    parser.add_argument("--env", choices=ENVIRONMENTS, default="development")
    args = parser.parse_args(argv)
    try:
        configs = load_configs()
    except ConfigMissingError as exc:
        print(f"butler-env: {exc}", file=sys.stderr)
        return 2
    config = configs[args.env]
    if args.command == "instructions":
        print(instructions(args.env, config), end="")
        return 0
    lines, ok = check(args.env, config)
    print("\n".join(lines))
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
