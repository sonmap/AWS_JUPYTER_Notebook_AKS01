# AWS Jupyter Notebook Sandbox (EKS)

`GCP_SBX_Test04` (GCP · GKE) 의 과제형 Jupyter Sandbox 를 AWS 로 옮긴 저장소입니다. 여러 그룹이 **과제명**으로 신청하면 과제마다 분리된 JupyterHub 가 생기고, 과제원은 그 안에서 Python 개발과 데이터 처리를 합니다. 인프라와 과제 모두 **Terraform** 이고, 실행은 **Jenkins** 가 합니다.

> 상태 (2026-12-30): 코드 작성 완료 · **AWS 에서 아직 실행하지 않음**. `terraform validate` · `plan` 은 Jenkins 첫 실행 때 처음 돕니다. 확인된 것은 `tests/` 의 시험(요청 검증 · 단계 간 변수/출력 연결 · Hub 설정 문법)뿐입니다.

## 구성

```
Jenkins ── scripts/tf.sh · scripts/task.sh ── Terraform (State: S3)
                                                  │
 01.infra (한 번)                                  ▼
 ┌ 10-network ─ VPC 10.60.0.0/16 · 사설/공용 서브넷 2개 존 · NAT 1개 · S3 엔드포인트
 ├ 20-eks ───── EKS eks-<PREFIX> · 관리형 노드 그룹 · VPC CNI(NetworkPolicy) · Pod Identity · EBS CSI
 └ 30-platform ─ ECR <PREFIX>/jupyter · 공용 데이터 버킷 · LB Controller · 공유 ALB · StorageClass sbx-gp3

 02.deploy (과제마다 · 요청 JSON 1개)
 ┌ 10-base ──── 과제 버킷 <PREFIX>-<과제>-<계정> · 과제 IAM 역할 role-<PREFIX>-<과제>-jupyter
 └ 20-workload ─ Namespace sbx-<과제> · 쿼터 · NetworkPolicy · ServiceAccount ↔ 역할(Pod Identity)
                 · 디스크(EBS) · JupyterHub Pod · Service · Ingress (공유 ALB 의 /<과제>/ 경로)
```

| 폴더 | 내용 |
|---|---|
| `01.infra/` | 인프라 Terraform 3단계 (GCP 판에서는 gcloud 로 직접 하던 부분) |
| `02.deploy/` | 과제 Terraform 2단계 · 요청 변환기 `request_to_tfvars.py` · 요청 예시 `requests/` |
| `03.image/` | Jupyter 이미지 (JupyterHub 5.3.0 · JupyterLab 4.4.4 · boto3 · pandas · pyarrow · s3fs) |
| `jenkins/` | 파이프라인 3개: `Jenkinsfile.infra` · `Jenkinsfile.image` · `Jenkinsfile.task` |
| `scripts/` | `bootstrap-state.sh` (State 버킷) · `tf.sh` (단계 1개 실행) · `task.sh` (과제 1개 실행) |
| `env/<환경>/` | 환경 값: `env.sh` (접두사 · 리전) · 단계별 `*.tfvars` |
| `tests/` | AWS · Terraform 없이 도는 시험 |

## GCP 판과의 대응

| GCP (`GCP_SBX_Test04`) | AWS (이 저장소) |
|---|---|
| 과제 프로젝트 · 과제 서비스 계정 | 계정 1개 안의 과제 IAM 역할 + 과제 버킷 (프로젝트 · 결제 연결 · 위임 단계 없음) |
| Workload Identity (KSA → GSA) | EKS Pod Identity (ServiceAccount → IAM 역할) |
| GKE · Persistent Disk | EKS · EBS gp3 (StorageClass `sbx-gp3` · Retain) |
| 내부 ALB · NEG · URL map 경로 | ALB 1개 (Ingress 묶음 `<PREFIX>-shared`) · 과제마다 Ingress 1개 = 경로 1개 |
| Artifact Registry · GCS | ECR · S3 |
| Infrastructure Manager 배포 2개 (`base` · `workload`) | S3 State 2개 `tasks/<과제>/base.tfstate` · `workload.tfstate` |
| Cloud Build · Provisioner · 포탈 | Jenkins (포탈 · 요청 자동 접수는 2차) |
| IAP · 포탈 티켓 로그인 | 1차: 과제별 임시 비밀번호 + 구성원 이름 제한 · 2차: ALB OIDC |

## 과제 격리 (계정 1개)

| 경계 | 장치 |
|---|---|
| 데이터 | 과제 IAM 역할은 **자기 버킷(읽기 · 쓰기)** 과 요청에 적은 **공용 버킷(읽기)** 만 허용. Pod 는 Pod Identity 로 그 역할의 임시 자격 증명만 받음 (키 파일 없음) |
| Pod · 네트워크 | 과제마다 Namespace · NetworkPolicy (Hub 포트 8000 만 열림) · ResourceQuota |
| 노드 | 노드 역할에 데이터 권한 없음 · IMDSv2 hop 1 (Pod 가 노드 자격 증명을 쓰지 못함) |
| 디스크 | 과제마다 EBS 볼륨 1개 (`/home/jupyter/<로그인 이름>`) |
| 비용 | 모든 과제 자원에 태그 `task=<과제>` (비용 할당 태그로 등록해 과제별 집계) |

## 준비물 (Jenkins)

| 항목 | 내용 |
|---|---|
| 에이전트 도구 | `terraform` 1.10 이상 · `aws` CLI v2 · `python3` · `bash` · (이미지 파이프라인만) `docker` |
| AWS 권한 | 에이전트의 IAM 역할(인스턴스 프로필 등)로 VPC · EKS · IAM · S3 · ECR · ELB 관리. 클러스터를 만든 이 역할이 클러스터 관리자가 됨 |
| 네트워크 | 에이전트 → EKS API. VPC 밖이면 `env/dev/20-eks.tfvars` 의 `endpoint_public_access_cidrs` 를 Jenkins 주소로 좁힘 |
| Jenkins 작업 | Pipeline 작업 3개. "Pipeline script from SCM" 으로 이 저장소의 `jenkins/Jenkinsfile.*` 지정. 첫 실행은 매개변수 등록용이라 한 번 더 실행 |

## 실행 순서

### 0. 값 확인 (저장소)

`env/dev/env.sh` 의 `PREFIX` (기본 `sbxaws01`) · `AWS_REGION` (기본 `ap-northeast-2`), `env/dev/*.tfvars` 의 VPC 대역 · 노드 사양 · ALB 내부/외부 · 인증서.

### 1. 인프라 — Jenkins 작업 `Jenkinsfile.infra`

| 순서 | 매개변수 | 결과 |
|---|---|---|
| 1-1 | `BOOTSTRAP_STATE=true` · `STAGE=10-network` · `ACTION=plan` | State 버킷 `<PREFIX>-tfstate-<계정>` 생성 + 10-network 계획 (조회만). 20-eks · 30-platform 의 plan 은 앞 단계가 적용된 뒤에야 됨 (앞 단계 State 를 읽음) |
| 1-2 | `STAGE=10-network` · `ACTION=apply` | VPC · 서브넷 · NAT (약 3분) |
| 1-3 | `STAGE=20-eks` · `ACTION=apply` | EKS · 노드 · 애드온 (약 15 ~ 20분) |
| 1-4 | `STAGE=30-platform` · `ACTION=apply` | ECR · 공용 버킷 · LB Controller · 공유 ALB (약 5분). 끝에 출력 `alb_dns_name` · `ecr_repository_url` · `shared_data_bucket` |

두 번째부터는 `STAGE=all` · `ACTION=apply` 한 번으로 됩니다. `apply` · `destroy` 는 실행 전 확인 창이 뜹니다.

### 2. 이미지 — Jenkins 작업 `Jenkinsfile.image`

`IMAGE_TAG=2027.01-1` 로 실행 → `03.image` 를 빌드해 ECR 에 올림. 태그는 다시 쓸 수 없으므로 내용을 고치면 태그를 올립니다.

### 3. 과제 — Jenkins 작업 `Jenkinsfile.task`

요청 파일 (`02.deploy/requests/task01.json`):

```json
{
  "task": {"name": "task01", "display_name": "수요 예측 분석"},
  "members": ["user01@example.com", "user02@example.com"],
  "image": "2027.01-1",
  "resources": {"cpu": 2, "memory_gib": 8, "disk_gib": 50},
  "running": true,
  "data": {"shared_read_buckets": []}
}
```

| 하려는 일 | 방법 |
|---|---|
| 과제 생성 | 요청 파일을 저장소에 넣고 `REQUEST_FILE=<경로>` · `ACTION=apply` (또는 `REQUEST_JSON` 칸에 붙여 넣기) |
| 구성원 · 이미지 · 사양 변경 | 요청 파일을 고쳐 `ACTION=apply` (Pod 가 다시 뜸) |
| 중지 · 시작 | `"running": false` / `true` 로 고쳐 `ACTION=apply` (디스크 · 버킷 · 주소는 그대로) |
| 주소 · 상태 조회 | `ACTION=output` |
| 삭제 | `ACTION=destroy` (확인 창). **데이터 디스크(EBS)는 남음** · 버킷에 객체가 있으면 삭제가 멈춤 |

- 로그인 이름은 구성원 이메일의 `@` 앞부분입니다 (`user01@example.com` → `user01`).
- 접속 주소: `http(s)://<alb_dns_name>/<과제>/` (내부 ALB 는 VPC · VPN 안에서만 열림).
- 1차 로그인 비밀번호(과제마다 1개)는 과제 State 의 출력입니다:

```bash
# 실행 위치: Jenkins 에이전트 또는 같은 AWS 권한의 셸 · 저장소 루트 | 대상: 과제 task01 의 State (조회만) | 실행 계정: Jenkins 역할
ENV=dev scripts/tf.sh 02.deploy/20-workload tasks/task01/workload.tfstate output -raw login_password
```

### 4. 과제 안에서 (JupyterLab)

```python
import os, boto3, pandas as pd
bucket = os.environ["TASK_BUCKET"]            # 이 과제의 버킷 (읽기 · 쓰기)
pd.DataFrame({"a": [1, 2]}).to_parquet(f"s3://{bucket}/demo/a.parquet")   # s3fs
print(boto3.client("sts").get_caller_identity()["Arn"])                    # role-<PREFIX>-<과제>-jupyter
```

다른 과제의 버킷은 `AccessDenied` 가 나와야 정상입니다.

## 명령으로 직접 실행 (Jenkins 없이)

```bash
# 실행 위치: terraform · aws CLI 가 있는 셸 · 저장소 루트 | 대상: AWS 계정 (인프라 · 과제 생성) | 실행 계정: 관리 권한이 있는 IAM 역할
export ENV=dev
scripts/bootstrap-state.sh
scripts/tf.sh 01.infra/10-network  infra/network.tfstate  apply
scripts/tf.sh 01.infra/20-eks      infra/eks.tfstate      apply
scripts/tf.sh 01.infra/30-platform infra/platform.tfstate apply
scripts/task.sh 02.deploy/requests/task01.json apply
```

## 시험

```bash
# 실행 위치: 저장소 루트 (AWS · Terraform 불필요) | 대상: 없음 | 실행 계정: 아무나
python3 -m unittest discover -s tests
```

## 첫 실행에서 확인할 것 (미검증 항목)

| # | 항목 | 확인 방법 · 대응 |
|---|---|---|
| 1 | Terraform 문법 · 프로바이더 인자 | 1-1 의 `plan`. 오류 줄을 보고 수정 |
| 2 | LB Controller 권한 | 정책을 직접 줄여 썼음 (WAF · Shield 제외). Ingress 가 주소를 못 받으면 `kubectl -n kube-system logs deploy/aws-load-balancer-controller` 의 `AccessDenied` 동작을 정책에 추가 |
| 3 | 과제원 프로세스의 AWS 자격 증명 | Hub 가 과제원 Linux 사용자로 노트북을 띄움. Pod Identity 토큰 파일을 그 사용자가 읽지 못하면 `boto3` 가 실패 → 4번 코드로 확인 |
| 4 | NetworkPolicy 와 ALB 상태 확인 | 대상 그룹이 unhealthy 면 과제 NetworkPolicy 의 허용 대역(VPC CIDR) 확인 |
| 5 | EKS 버전 | `kubernetes_version = null` 이면 생성 시점 기본 버전. 고정하려면 값 지정 |

## 2차 (이 저장소에 아직 없는 것)

- ALB OIDC 로그인 (Cognito / Okta) — 임시 비밀번호 대체
- 포탈 · 요청 자동 접수 (GCP 판의 Provisioner · 포탈)
- GPU 노드 그룹 · 예약 시작/종료 (EventBridge Scheduler) · 과제 종료/복구
- HTTPS: `env/dev/30-platform.tfvars` 의 `certificate_arn` 에 ACM 인증서를 넣으면 443 으로 바뀜 (도메인 · DNS 는 별도)
