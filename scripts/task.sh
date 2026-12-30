#!/usr/bin/env bash
# One task from its request file.
# usage: ENV=dev scripts/task.sh <request.json> <plan|apply|destroy|output>
#   apply   : 10-base, then 20-workload (new task, changed members / image / size, start / stop)
#   destroy : 20-workload, then 10-base (the data disk is kept: storage class "Retain";
#             a bucket with objects stops the destroy unless bucket_force_destroy is set)
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
[ $# -eq 2 ] || { echo "usage: task.sh <request.json> <plan|apply|destroy|output>" >&2; exit 2; }
REQUEST="$1"; ACTION="$2"
WORK="${ROOT}/.work/$(basename "${REQUEST}" .json)"
TASK="$(python3 "${ROOT}/02.deploy/request_to_tfvars.py" "${REQUEST}" "${WORK}")"
BASE=(02.deploy/10-base "tasks/${TASK}/base.tfstate")
WORKLOAD=(02.deploy/20-workload "tasks/${TASK}/workload.tfstate")
echo "== task ${TASK}: ${ACTION}"

case "${ACTION}" in
  plan)
    "${ROOT}/scripts/tf.sh" "${BASE[@]}" plan -var-file "${WORK}/base.tfvars.json"
    # The workload plan reads the base state: it exists only after the first apply.
    "${ROOT}/scripts/tf.sh" "${WORKLOAD[@]}" plan -var-file "${WORK}/workload.tfvars.json" \
      || echo "(20-workload plan needs 10-base applied first)"
    ;;
  apply)
    "${ROOT}/scripts/tf.sh" "${BASE[@]}" apply -var-file "${WORK}/base.tfvars.json"
    "${ROOT}/scripts/tf.sh" "${WORKLOAD[@]}" apply -var-file "${WORK}/workload.tfvars.json"
    "${ROOT}/scripts/tf.sh" "${WORKLOAD[@]}" output
    ;;
  destroy)
    "${ROOT}/scripts/tf.sh" "${WORKLOAD[@]}" destroy -var-file "${WORK}/workload.tfvars.json"
    "${ROOT}/scripts/tf.sh" "${BASE[@]}" destroy -var-file "${WORK}/base.tfvars.json"
    ;;
  output)
    "${ROOT}/scripts/tf.sh" "${WORKLOAD[@]}" output
    ;;
  *) echo "unknown action: ${ACTION}" >&2; exit 2 ;;
esac
