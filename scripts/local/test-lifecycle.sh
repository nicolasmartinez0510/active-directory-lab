#!/bin/sh
# Stop, start, reboot, and replace the simulated instances, then destroy and rebuild.
# Each step records its result. The lab is applied again at the end.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)

if [ "${CONFIRM:-}" != "local-lifecycle" ]; then
    echo "Refusing to run the lifecycle test. Re-run with CONFIRM=local-lifecycle." >&2
    exit 1
fi

# shellcheck disable=SC1091
. "$ROOT/scripts/local/assert-local-boundary.sh"

export AWS_ENDPOINT_URL="${TF_VAR_localstack_endpoint}"
AWS="aws --endpoint-url ${TF_VAR_localstack_endpoint} --region ${AWS_DEFAULT_REGION}"
LOG="${TMPDIR:-/tmp}/adlab-lifecycle-results.txt"
failed=0

record() {
    printf '%s\n' "$1" | tee -a "$LOG"
}

pass() {
    record "PASS $1"
}

fail() {
    record "FAIL $1"
    failed=1
}

run_step() {
    name=$1
    shift
    if "$@"; then
        pass "$name"
    else
        fail "$name"
    fi
}

instance_id() {
    computer=$1
    found=$($AWS ec2 describe-instances \
        --filters Name=tag:ComputerName,Values="$computer" Name=instance-state-name,Values=pending,running,stopped,stopping,starting \
        --query 'Reservations[].Instances[].InstanceId' --output text)
    if [ -z "$found" ] || [ "$found" = "None" ]; then
        echo "No $computer instance is present." >&2
        return 1
    fi
    printf '%s\n' "$found"
}

wait_for_state() {
    computer=$1
    wanted=$2
    attempts=0
    while [ "$attempts" -lt 30 ]; do
        state=$($AWS ec2 describe-instances \
            --filters Name=tag:ComputerName,Values="$computer" Name=instance-state-name,Values=pending,running,stopped,stopping,starting,rebooting \
            --query 'Reservations[].Instances[].State.Name' --output text)
        if [ "$state" = "$wanted" ]; then
            return 0
        fi
        attempts=$((attempts + 1))
        sleep 2
    done
    echo "$computer stayed in '$state'; expected '$wanted'." >&2
    return 1
}

: >"$LOG"
docker compose -f "$ROOT/docker-compose.yml" up -d --wait --wait-timeout 180
run_step "initial apply" sh "$ROOT/scripts/local/terraform.sh" apply
run_step "initial plan" sh "$ROOT/scripts/local/plan-clean.sh"
run_step "initial inventory" sh "$ROOT/scripts/local/assert-deployed-lab.sh"

exercise_power() {
    computer=$1
    id=$(instance_id "$computer") || return 1
    $AWS ec2 stop-instances --instance-ids "$id" >/dev/null || return 1
    wait_for_state "$computer" stopped || return 1
    sh "$ROOT/scripts/local/assert-deployed-lab.sh" --allow-stopped || return 1
    sh "$ROOT/scripts/local/plan-clean.sh" || return 1
    $AWS ec2 start-instances --instance-ids "$id" >/dev/null || return 1
    wait_for_state "$computer" running || return 1
    sh "$ROOT/scripts/local/assert-deployed-lab.sh" || return 1
    sh "$ROOT/scripts/local/plan-clean.sh" || return 1
    $AWS ec2 reboot-instances --instance-ids "$id" >/dev/null || return 1
    wait_for_state "$computer" running || return 1
    sh "$ROOT/scripts/local/assert-deployed-lab.sh" || return 1
    sh "$ROOT/scripts/local/plan-clean.sh" || return 1
}

replace_instance() {
    key=$1
    sh "$ROOT/scripts/local/terraform.sh" apply -replace="module.compute.aws_instance.this[\"${key}\"]"
    sh "$ROOT/scripts/local/assert-deployed-lab.sh"
    sh "$ROOT/scripts/local/plan-clean.sh"
}

run_step "DC01 stop start reboot" exercise_power DC01
run_step "CLIENT01 stop start reboot" exercise_power CLIENT01
run_step "replace DC01" replace_instance dc01
run_step "replace CLIENT01" replace_instance client01

foreign_before=$($AWS ec2 describe-vpcs --query 'Vpcs[?CidrBlock!=`10.100.0.0/16`].VpcId' --output text)
if CONFIRM=local-destroy sh "$ROOT/scripts/local/terraform.sh" destroy; then
    pass "destroy"
else
    fail "destroy"
fi

left=$($AWS ec2 describe-vpcs \
    --filters Name=tag:Project,Values=active-directory-lab \
    --query 'length(Vpcs)' --output text)
if [ "$left" = "0" ]; then
    pass "lab VPC removed"
else
    fail "lab VPC removed (remaining=$left)"
fi
foreign_after=$($AWS ec2 describe-vpcs --query 'Vpcs[?CidrBlock!=`10.100.0.0/16`].VpcId' --output text)
if [ "$foreign_before" = "$foreign_after" ]; then
    pass "unrelated VPCs preserved"
else
    fail "unrelated VPCs preserved (before='$foreign_before' after='$foreign_after')"
fi

run_step "rebuild apply" sh "$ROOT/scripts/local/terraform.sh" apply
run_step "rebuild inventory" sh "$ROOT/scripts/local/assert-deployed-lab.sh"
run_step "rebuild plan" sh "$ROOT/scripts/local/plan-clean.sh"

if [ "$failed" -ne 0 ]; then
    echo "Lifecycle test recorded failures in $LOG." >&2
    exit 1
fi
echo "Lifecycle test passed. Results: $LOG"
