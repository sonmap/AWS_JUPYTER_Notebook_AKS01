#!/usr/bin/env bash
# Terraform state bucket, once per account/environment. Safe to run again.
# usage: ENV=dev scripts/bootstrap-state.sh
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "${ROOT}/env/${ENV:-dev}/env.sh"
ACCOUNT_ID="$(aws sts get-caller-identity --query Account --output text)"
BUCKET="${STATE_BUCKET:-${PREFIX}-tfstate-${ACCOUNT_ID}}"
if aws s3api head-bucket --bucket "${BUCKET}" 2>/dev/null; then
  echo "state bucket exists: ${BUCKET}"
else
  aws s3api create-bucket --bucket "${BUCKET}" --region "${AWS_REGION}" \
    --create-bucket-configuration "LocationConstraint=${AWS_REGION}"
  echo "state bucket created: ${BUCKET}"
fi
aws s3api put-bucket-versioning --bucket "${BUCKET}" --versioning-configuration Status=Enabled
aws s3api put-public-access-block --bucket "${BUCKET}" --public-access-block-configuration \
  BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
aws s3api put-bucket-encryption --bucket "${BUCKET}" --server-side-encryption-configuration \
  '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"}}]}'
echo "STATE_BUCKET=${BUCKET}"
