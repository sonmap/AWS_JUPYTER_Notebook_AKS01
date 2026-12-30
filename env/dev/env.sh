# Environment "dev". Read by scripts/tf.sh and scripts/task.sh (ENV=dev).
# PREFIX goes into every resource name; keep it short (lower case, digits).
export PREFIX="sbxaws01"
export AWS_REGION="ap-northeast-2"
# Terraform state bucket. Empty = <PREFIX>-tfstate-<account id> (scripts/bootstrap-state.sh makes it).
export STATE_BUCKET=""
