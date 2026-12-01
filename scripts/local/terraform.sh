#!/bin/sh
# Usage: terraform.sh init|validate|plan|apply|destroy|output [extra args]
set -eu

ROOT=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)
# shellcheck disable=SC1091
. "$ROOT/scripts/local/assert-local-boundary.sh"

COMMAND=${1:-}
shift || true
DIR="$ROOT/terraform/environments/local"

case "$COMMAND" in
    init)
        terraform -chdir="$DIR" init -input=false -reconfigure "$@"
        ;;
    validate)
        terraform -chdir="$DIR" init -backend=false -input=false
        terraform -chdir="$DIR" validate
        ;;
    plan)
        terraform -chdir="$DIR" plan -input=false "$@"
        ;;
    apply)
        echo "Target: LocalStack at ${TF_VAR_localstack_endpoint}."
        sh "$ROOT/scripts/local/release-stale-addresses.sh"
        terraform -chdir="$DIR" apply -input=false -auto-approve "$@"
        ;;
    destroy)
        if [ "${CONFIRM:-}" != "local-destroy" ]; then
            echo "Refusing to destroy the local lab. Re-run with CONFIRM=local-destroy." >&2
            exit 1
        fi
        echo "Target: LocalStack at ${TF_VAR_localstack_endpoint}."
        # Instances terminate cleanly. Their primary interfaces then have to be
        # removed with DeleteNetworkInterface because LocalStack rejects detach.
        terraform -chdir="$DIR" destroy -input=false -auto-approve \
            -target='module.compute.aws_instance.this["dc01"]' \
            -target='module.compute.aws_instance.this["client01"]'
        sh "$ROOT/scripts/local/delete-primary-interfaces.sh"
        terraform -chdir="$DIR" destroy -input=false -auto-approve "$@"
        ;;
    output)
        terraform -chdir="$DIR" output "$@"
        ;;
    *)
        echo "Usage: terraform.sh init|validate|plan|apply|destroy|output" >&2
        exit 1
        ;;
esac
