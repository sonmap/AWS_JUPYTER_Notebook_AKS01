#!/usr/bin/env bash
# One Terraform stage with the shared S3 backend.
# usage: ENV=dev scripts/tf.sh <stage dir> <state key> <plan|apply|destroy|output> [terraform args…]
#   scripts/tf.sh 01.infra/10-network infra/network.tfstate plan
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV="${ENV:-dev}"
source "${ROOT}/env/${ENV}/env.sh"
[ $# -ge 3 ] || { echo "usage: tf.sh <stage dir> <state key> <plan|apply|destroy|output> [args]" >&2; exit 2; }
DIR="${ROOT}/$1"; KEY="$2"; ACTION="$3"; shift 3
ACCOUNT_ID="$(aws sts get-caller-identity --query Account --output text)"
BUCKET="${STATE_BUCKET:-${PREFIX}-tfstate-${ACCOUNT_ID}}"

terraform -chdir="${DIR}" init -input=false -reconfigure \
  -backend-config="bucket=${BUCKET}" -backend-config="key=${KEY}" \
  -backend-config="region=${AWS_REGION}" -backend-config="use_lockfile=true" >/dev/null

VARS=(-var "prefix=${PREFIX}" -var "region=${AWS_REGION}" -var "state_bucket=${BUCKET}")
STAGE_VARS="${ROOT}/env/${ENV}/$(basename "${DIR}").tfvars"
if [[ "${KEY}" == infra/* && -f "${STAGE_VARS}" ]]; then VARS+=(-var-file "${STAGE_VARS}"); fi

case "${ACTION}" in
  plan)    terraform -chdir="${DIR}" plan -input=false "${VARS[@]}" "$@" ;;
  apply)   terraform -chdir="${DIR}" apply -input=false -auto-approve "${VARS[@]}" "$@" ;;
  destroy) terraform -chdir="${DIR}" destroy -input=false -auto-approve "${VARS[@]}" "$@" ;;
  output)  terraform -chdir="${DIR}" output "$@" ;;
  *) echo "unknown action: ${ACTION}" >&2; exit 2 ;;
esac
