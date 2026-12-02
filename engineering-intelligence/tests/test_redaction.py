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


# --- blocking is high-precision: ordinary code passes, literal credentials do not -------
# contains_secret() decides whether pre_tool_guard *denies* a write, so a false positive
# blocks real work. Redaction stays broad (lossy by design); blocking needs a literal value.
# Each case is (name, rest) and joined at runtime, so this file's text never looks like a
# credential to the guard that scans it.

ORDINARY_CODE = [
    ("token", " = getToken()"),
    ("const token", " = await fetchToken(user)"),
    ("password", ": string;"),
    ("apiKey", " = process.env.API_KEY"),
    ("let secret", " = try keychain.read(account)"),
    ("token", ": z.string().min(1),"),
    ("access_key", " = os.environ['AWS_ACCESS_KEY_ID']"),
    ("password", " = None"),
    ("token", " = self._token"),
    ("client_secret", ": Optional[str] = None"),
    ("secret", ' = KeychainSecret(service: "butler")'),
    ("token", "=${TOKEN}"),
    ("api_key", " = settings.api_key"),
    ("const token", " = 'PLACEHOLDER'"),
    ("api_key", ' = "your-api-key-here"'),
    ("token", ': "GITHUB_TOKEN"'),
    ("secret", ' = "butler.consent.marker"'),
    ("token", " = AuthenticationTokenProvider"),
    ("url", " = 'postgres://localhost:5432/db'"),
    ("remote", " = 'https://user:${PASSWORD}@host/x'"),
    # loopback-only throwaway logins (CI service containers, local test clusters)
    ("ci", ": postgresql://postgres:" + "postgres@localhost:5432/postgres"),
    ("test", " = 'postgresql://bob:" + "hunter2@127.0.0.1:1/nope'"),
    ("v6", " = 'postgresql://bob:" + "hunter2@[::1]:5432/db'"),
]


@pytest.mark.parametrize(("name", "rest"), ORDINARY_CODE)
def test_ordinary_code_is_not_treated_as_a_secret(name: str, rest: str) -> None:
    assert not contains_secret(name + rest)


@pytest.mark.parametrize(
    "line",
    [
        'password = "' + "hunter2" * 2 + '"',
        "API_KEY=" + "9f8e7d6c5b4a" + "3f2e1d0c",
        "token: '" + "a8F3kQ9z" + "Lm2Xv7Rt'",
        'client_secret = "' + "Zx81Kq0pLm" + '"',
        "export DB_PASSWORD=" + "Qw3rTy9uIo" + "Pa5sDf7g",
        "url = 'postgres://" + "butler:" + "s3cretpw" + "@db.local/x'",
        "url = 'postgresql://" + "agent:" + "s3cretpw" + "@db.example.supabase.co:5432/postgres'",
        "url = 'postgres://" + "butler:" + "s3cretpw" + "@localhost.evil.io/x'",
    ],
)
def test_literal_credentials_are_still_secrets(line: str) -> None:
    assert contains_secret(line)


def test_redaction_stays_broad_for_captured_text() -> None:
    assert "getToken" not in redact("token" + " = getToken()")
    out = redact("dsn postgres://" + "butler:" + "s3cretpw" + "@db.local/x")
    assert "s3cretpw" not in out
