from pathlib import Path

import pytest

from butler_intelligence.ingestion.redaction import REDACTED, contains_secret, redact, relativize

# Fixtures are assembled from fragments so no secret-shaped literal ever lands in the repo
# (CI's hygiene audit and the pre_tool_guard hook both scan source text).
PEM_HEAD, PEM_TAIL = "-----BEGIN RSA " + "PRIVATE KEY-----", "-----END RSA " + "PRIVATE KEY-----"


@pytest.mark.parametrize(
    "secret",
    [
        "sk-" + "ant-api03-" + "x" * 26,
        "ghp_" + "a" * 36,
        "AIza" + "b" * 35,
        "AKIA" + "C" * 16,
        "xoxb" + "-1234567890-abcdef",
        "eyJ" + "hbGciOiJIUzI1." + "eyJ" + "zdWIiOiIxMjM0." + "SflKxwRJSMeKKF2QT4",
        f"{PEM_HEAD}\nabc\n{PEM_TAIL}",
    ],
)
def test_detects_and_redacts_known_secret_shapes(secret: str) -> None:
    assert contains_secret(f"value {secret} end")
    assert secret not in redact(f"value {secret} end")


def test_redacts_assignments_but_keeps_the_name() -> None:
    out = redact("export API_KEY=" + "'supersecretvalue'")
    assert "supersecretvalue" not in out
    assert f"API_KEY={REDACTED}" in out


def test_redacts_email_home_and_query_strings() -> None:
    out = redact("mail a@b.io at /Users/alice/x see https://x.dev/p?token=1#f")
    assert "a@b.io" not in out and "[EMAIL]" in out
    assert "/Users/alice" not in out and "~/x" in out
    assert "token=1" not in out and "https://x.dev/p?[QUERY]" in out


def test_truncates_and_normalizes_whitespace() -> None:
    assert redact("a   b\n c") == "a b c"
    assert redact("x" * 50, max_chars=10).endswith("…")
    assert len(redact("x" * 50, max_chars=10)) == 10
    assert redact("") == ""


def test_relativize(tmp_path: Path) -> None:
    inside = tmp_path / "core" / "a.ts"
    assert relativize(str(inside), tmp_path) == "core/a.ts"
    assert relativize("core/b.ts", tmp_path) == "core/b.ts"
    assert relativize("/etc/passwd", tmp_path) == "<outside-repo>/passwd"
    assert relativize("", tmp_path) == ""
