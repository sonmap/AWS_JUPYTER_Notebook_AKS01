# null = 만드는 시점의 EKS 기본 버전
kubernetes_version = null
node_instance_types = ["m6i.xlarge"]
node_min     = 1
node_desired = 2
node_max     = 6
# Jenkins 가 VPC 밖에 있으면 true 로 두고 Jenkins 주소만 허용
endpoint_public_access       = true
endpoint_public_access_cidrs = ["0.0.0.0/0"]
# 클러스터 관리자 권한을 더 줄 IAM 역할 · 사용자 ARN (클러스터를 만든 주체는 자동 포함)
admin_principal_arns = []
