#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)
fail=0

ok() {
    printf 'OK   %s\n' "$1"
}

bad() {
    printf 'FAIL %s\n' "$1" >&2
    fail=1
}

version_of() {
    if command -v "$1" >/dev/null 2>&1; then
        ok "$1: $2"
    else
        bad "$1 is not installed"
    fi
}

if command -v terraform >/dev/null 2>&1; then
    tf_version=$(terraform version -json | python3 -c 'import json,sys; print(json.load(sys.stdin)["terraform_version"])')
    if python3 - "$tf_version" <<'PY'
import sys
parts = [int(item) for item in sys.argv[1].split(".")[:2]]
sys.exit(0 if parts >= [1, 11] else 1)
PY
    then
        ok "terraform: $tf_version"
    else
        bad "terraform $tf_version is older than 1.11.0"
    fi
else
    bad "terraform is not installed"
fi

if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
    ok "docker: $(docker version --format '{{.Server.Version}} {{.Server.Arch}}')"
else
    bad "docker daemon is not available"
fi

if docker compose version >/dev/null 2>&1; then
    ok "docker compose: $(docker compose version --short)"
else
    bad "docker compose is not available"
fi

if command -v aws >/dev/null 2>&1; then
    ok "aws: $(aws --version 2>&1)"
else
    bad "aws is not installed"
fi

if command -v pwsh >/dev/null 2>&1; then
    pwsh_version=$(pwsh -NoProfile -Command '$PSVersionTable.PSVersion.ToString()')
    ok "pwsh: $pwsh_version"
    if pwsh -NoProfile -Command "if (-not (Get-Module -ListAvailable -Name Pester | Where-Object { \$_.Version -eq '5.7.1' })) { exit 1 }" >/dev/null 2>&1; then
        ok "pester: 5.7.1"
    else
        bad "Pester 5.7.1 is not installed for the current user. Run make setup."
    fi
else
    bad "pwsh is not installed"
fi

version_of python3 "$(python3 --version 2>&1)"
version_of jq "$(jq --version 2>&1)"
version_of git "$(git --version 2>&1)"
version_of curl "$(curl --version | head -n 1)"

printf 'INFO architecture: %s\n' "$(uname -m)"
if command -v sysctl >/dev/null 2>&1; then
    bytes=$(sysctl -n hw.memsize 2>/dev/null || true)
    if [ -n "${bytes:-}" ]; then
        printf 'INFO memory: %s bytes\n' "$bytes"
    fi
fi

if [ -n "${AWS_PROFILE:-}" ]; then
    printf 'INFO AWS_PROFILE is set in this shell. Local commands unset it before talking to LocalStack.\n'
fi

exit "$fail"
