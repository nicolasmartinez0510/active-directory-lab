#!/bin/sh
# Copy local examples. This script does not start Docker or contact AWS.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)

if [ ! -f "$ROOT/.env" ]; then
    cp "$ROOT/.env.example" "$ROOT/.env"
    echo "Created .env from .env.example."
else
    echo ".env already exists."
fi

LOCAL_VARS="$ROOT/terraform/environments/local/terraform.tfvars"
if [ ! -f "$LOCAL_VARS" ]; then
    cp "$ROOT/terraform/environments/local/terraform.tfvars.example" "$LOCAL_VARS"
    echo "Created local terraform.tfvars from the example."
else
    echo "Local terraform.tfvars already exists."
fi

if command -v pwsh >/dev/null 2>&1; then
    pwsh -NoProfile -Command "\$ProgressPreference='SilentlyContinue'; if (-not (Get-Module -ListAvailable -Name Pester | Where-Object { \$_.Version -eq '5.7.1' })) { Install-Module -Name Pester -RequiredVersion 5.7.1 -Scope CurrentUser -Force -AllowClobber -Confirm:\$false }"
    echo "Pester 5.7.1 is available."
else
    echo "PowerShell is not installed, so Pester was not checked." >&2
    exit 1
fi

echo "Setup did not deploy infrastructure."
