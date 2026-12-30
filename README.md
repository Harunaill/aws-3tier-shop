# AWS 3-Tier 클라우드 쇼핑몰 인프라 (Terraform · OIDC CI/CD)

[[https://github.com/Harunaill/aws-3tier-shop/actions/workflows/terraform-ci.yml/badge.svg]](https://github.com/Harunaill/aws-3tier-shop/actions/workflows/terraform-ci.yml)
[[https://github.com/Harunaill/aws-3tier-shop/actions/workflows/terraform-cd.yml/badge.svg]](https://github.com/Harunaill/aws-3tier-shop/actions/workflows/terraform-cd.yml)

Terraform IaC로 서울 리전(`ap-northeast-2`)에 **최소 권한 네트워크 격리 기반 3-Tier 인프라**를 구축하고, **S3 원격 Backend · GitHub Actions AWS OIDC CI/CD · SSM/RDS 실연동 · k6 부하 테스트 · FinOps 비용 절감**까지 검증한 개인 포트폴리오 저장소입니다.

> 라이브 도메인 `https://harunaill.shop`은 **상시 가동이 아니며**, 실습·검증 시에만 배포 후 `destroy`로 정리합니다.

---

## 1. 핵심 목표 및 기술 스택

- **고가용성 & 네트워크 격리:** Public(ALB) / Private App(EC2 ASG, 2a·2c) / Isolated DB(RDS) 3계층 분리, `alb-sg → app-sg:8080 → db-sg:3306` 단방향 SG 체이닝
- **보안(무SSH · 무장기키):** SSH 22 차단 + SSM Session Manager 접속, Secrets Manager 최소 권한 IAM(`GetSecretValue`), GitHub Actions AWS OIDC 임시 자격증명
- **IaC & 자동화:** Terraform 1.17 모듈화, S3 네이티브 상태 잠금(`use_lockfile = true`, DynamoDB 비용 0원), CI(`fmt`·`validate`·`tfsec`) 및 수동 승인형 CD(`plan`·`apply`·`destroy`)
- **비용 최적화(FinOps):** `dev`/`prod` 설계 분리 및 미사용 시 `destroy` 운영

| 영역 | 사용 기술 |
| :--- | :--- |
| Cloud / Network | AWS VPC, Subnet(2a/2c), IGW, NAT Gateway, S3 Gateway Endpoint, Route 53, ACM |
| Compute / DB | EC2 (AL2023, ASG), ALB, RDS MySQL 8.0 (`db.t4g.micro`), Secrets Manager, SSM |
| IaC / CI/CD | Terraform 1.17.3, S3 Backend (`use_lockfile`), GitHub Actions, AWS OIDC, tfsec |
| Verification | Python (`boto3`, `pymysql`), curl, k6, CloudTrail |

---

## 2. 아키텍처

<img width="1344" height="756" alt="01_architecture" src="https://github.com/user-attachments/assets/4e6a3dc0-6548-42aa-a8c0-2df9e48772be" />

- `Route 53 + ACM(HTTPS)` → `Public ALB (80→443 301)` → `Private App ASG (2a/2c, :8080)` → `Isolated RDS MySQL 8.0 (:3306)`
- 외부 통신·패키지 설치·SSM 접속: 검증 시 정식 AWS NAT Gateway 1개(`enable_nat_gateway = true`) 전환, S3는 무료 Gateway VPC Endpoint 직통
- `prod` 기준(Multi-AZ, NAT GW 2개)은 설계 및 비용 산정 기준(실제 배포 검증 예정)

---

## 3. 프로젝트 구조

```text
aws-3tier-shop/
├── .github/workflows/
│   ├── terraform-ci.yml      # fmt / validate / tfsec 정적 검증
│   └── terraform-cd.yml      # OIDC 기반 PR plan & 수동 plan/apply/destroy
├── env/
│   └── dev/
│       └── backend.tf        # S3 원격 Backend (use_lockfile = true, AES256)
└── modules/
    ├── vpc/                  # VPC 10.0.0.0/16, Public/Private/Isolated, S3 Endpoint
    ├── security/             # alb-sg → app-sg → db-sg (SSH 22 미개방)
    ├── dns/                  # Route 53 Hosted Zone
    ├── acm/                  # 와일드카드 ACM 인증서 + DNS 검증
    ├── alb/                  # ALB, Target Group(/health), enable_https 스위치
    ├── nat_instance/         # t3.nano NAT Instance 실험 모듈 (미사용/보관)
    ├── compute/              # ASG, SSM/Secrets IAM, user_data(pymysql/boto3)
    └── rds/                  # MySQL 8.0, gp3 암호화, Secrets Manager 연동
```

---

## 4. 검증 결과

### 1) 라이브 HTTPS 응답 & Multi-AZ 분산
- `curl` 새 커넥션 6회 호출로 `ap-northeast-2a` ↔ `2c` 교차 응답 확인
- SSM Session Manager로 Private EC2 2대 `Online` 및 `start-session` 셸 접속, `POST/GET /orders` RDS MySQL CRUD 성공

<img width="1490" height="874" alt="02_live_shop" src="https://github.com/user-attachments/assets/77a1a542-3fa9-424f-85bc-ff7cb8694093" />

### 2) GitHub Actions CI & OIDC CD
- **CI (`terraform-ci.yml`):** `fmt`, `validate`, `tfsec` 정적 검증 (`#1 33s`, `#2 43s` 통과)
- **CD (`terraform-cd.yml`):** PR 시 `plan` 자동 실행, 과금 사고 방지를 위해 `apply`·`destroy`는 `workflow_dispatch` 수동 실행으로 분리 (`plan 49s`, `destroy 1m 28s` 성공)

<img width="2174" height="464" alt="03_terraform_cd_49s" src="https://github.com/user-attachments/assets/818a16ac-8412-44cf-8dae-4bcf7c35f369" />

### 3) k6 부하 테스트 (`https://harunaill.shop/health`, 30 VUs · 30초)

| 항목 | 실측 결과 |
| :--- | :--- |
| 총 요청 / 처리량 | 5,636건 (187.86 req/s) |
| 성공률 / 실패율 | 100.00% (실패 0건) |
| 응답 지연 (`avg` / `med` / `p95`) | 19.63ms / 7.89ms / **51.68ms** |
| 최소 / 최대 | 3.91ms / 1.12s |

<img width="1548" height="1088" alt="04_k6_loadtest" src="https://github.com/user-attachments/assets/bdae2222-2f96-4c3f-bbff-b8de77a3f655" />

---

## 5. FinOps 비용 관리 (예상치)

| 구분 | 월 예상 비용 | 비고 |
| :--- | ---: | :--- |
| `dev` 상시(730h) | $62.54 예상 | Single-AZ, NAT GW 1개 기준 |
| `prod` 상시(730h) | $181.01 예상 | Multi-AZ, NAT GW 2개 설계 기준 |
| **실습 운영(dev 50h + prod 6h)** | **$6.53 예상** | Route 53 $0.50 1회 + NAT GW 데이터 처리비 포함 (`prod` 대비 **96.4% 절감 예상**) |

- 만료일 분리: AWS 크레딧 `2027-04-13` · 도메인 `2027-04-17` · ACM 인증서 `2027-07-10`
- 보안: 민감 정보(계정 ID·Access Key·PAT 토큰) 커밋 0건, 노후 IAM 키 로테이션 완료

---

## 6. 주요 트러블슈팅 (5건)

1. **`.shop` DNS 캐시 지연:** 재배포 시 ACM 검증 지연 → `enable_https=false` 스위치·`-target` 선택 삭제로 대기 0초 유지
2. **ALB 80 리스너 충돌:** `forward → redirect` 전환 중 `DuplicateListener` → 재실행 해소, 추후 `dynamic` 블록 단일 선언 검토
3. **브라우저 새로고침 단일 IP 고정:** HTTP/1.1 Keep-Alive 영향 → `curl` 새 커넥션 6회로 2a/2c 분산 검증
4. **`t3.nano` NAT Instance 포워딩 미작동:** `iptables` 이슈 → 정식 NAT Gateway 1개 전환으로 즉시 해결
5. **GitHub OIDC `AssumeRoleWithWebIdentity` 거부:** CloudTrail(`ap-northeast-2`) 조회로 숫자 ID가 포함된 최신 `sub` 클레임 확인 → Trust Policy를 ID 포함 형식으로 수정 후 `49s` 성공

---

## P1 모니터링 · SNS 알림 · ASG 자동 복구 실측 (2026-12-30)

`env/dev/monitoring.tf`를 추가해 CloudWatch 알람 3종과 SNS 이메일 알림을 코드로 관리합니다. 수신 이메일은 `TF_VAR_alert_email` 환경변수로 주입해 저장소에 커밋하지 않았습니다.

| 검증 항목 | 실측 결과 | 비고 |
| --- | --- | --- |
| CloudWatch 알람 3종 | 모두 `OK` 확인 | `shop-dev-alb-5xx`, `shop-dev-asg-cpu-high`, `shop-dev-unhealthy-host` (`UnHealthyHostCount >= 1.0`, 60s, Maximum, `notBreaching`) |
| SNS 이메일 연동 | `OK -> ALARM` 메일 실제 수신 | 토픽 `shop-dev-alerts` 구독 · `aws cloudwatch set-alarm-state` 테스트 (2026-12-30 20:14 KST / 11:14:17 UTC) |
| EC2 강제 종료 → ASG 자동 복구 | **RTO 141초 (약 2분 21초)** | `i-0a07c3a669f089371` 종료(20:04:43) → `+22s` Healthy 1대 → `+141s` Healthy 2대 복구 (`i-01706d0e19ef11acf` 신규 healthy) |

> **실무 포인트:** `terminate-instances`는 ALB 타깃 그룹 드레이닝/제거가 빨라 1분 평가 주기의 `UnHealthyHostCount` 알람이 자동 발화하지 않았습니다. 이에 `aws cloudwatch set-alarm-state`로 SNS 발송 경로를 별도 검증했습니다.

### 증빙 캡처
- ASG 자동 복구 RTO 141초 및 CloudWatch 알람 상태 (`OK`)
  <img width="2342" height="2198" alt="05_asg_rto_141s" src="https://github.com/user-attachments/assets/a4bcf84e-e882-4707-ba24-e39d3fdd179c" />

- SNS 이메일 알림 실제 수신 (`OK -> ALARM`)
  <img width="2076" height="1248" alt="06_cloudwatch_sns_alarm" src="https://github.com/user-attachments/assets/9a30d286-8b61-4893-8c63-a9f5277f36cb" />


### 트러블슈팅 #6: 재배포 시 ACM DNS 검증 지연 및 Target Group ARN 조회
- **상황 1:** 환경 재배포 과정에서 Route 53 Hosted Zone이 재생성되면 가비아 네임서버 전파 전까지 ACM DNS 검증이 지연됨.
- **조치 1:** 검증 단계에서는 `enable_https=false`로 HTTP 기반 리소스를 먼저 안정적으로 배포한 뒤 DNS 전파 확인 후 HTTPS를 활성화.
- **상황 2:** `terraform output`에 `target_group_arn`이 미등록되어 자동 복구 스크립트에서 타깃 헬스 조회가 즉시 불가.
- **조치 2:** AWS CLI(`aws elbv2 describe-target-groups`)로 타깃 그룹 ARN을 직접 조회해 `TG_ARN` 변수에 바인딩하고 `describe-target-health` 폴링으로 RTO 141초를 실측.

---

---

## env/shared State 분리 & RDS Multi-AZ Failover RTO 실측 (2026-12-30)

### 1. `env/shared` Remote State 분리 (Route 53 + ACM)
- `env/shared/backend.tf` (`key = "env/shared/terraform.tfstate"`, S3 native lock `use_lockfile = true`) 및 `env/shared/main.tf` 생성
- 가비아(`harunaill.shop`) 네임서버를 `env/shared` Route 53 Hosted Zone의 4개 NS로 1회 고정 등록 → `.shop` DNS 전파 후 `Apply complete! (4 added)` 및 ACM 인증서 정상 발급 완료
- `env/dev/main.tf`에서 `module "dns"`·`module "acm"`을 제거하고 `variable "tf_state_bucket"` + `data "terraform_remote_state" "shared"`로 `zone_id`·`certificate_arn` 참조 *(12자리 AWS 계정 ID 하드코딩 없음)*

### 2. RDS Multi-AZ Failover RTO 실측 (`env/dev`, MySQL 8.0 `db.t4g.micro`, `multi_az = true`)
| 검증 항목 | 실측 결과 | 타임스탬프 / 비고 |
| --- | --- | --- |
| Single-AZ → Multi-AZ 전환 | **약 7분 3초** | `12:19:14.209` → `12:26:17.067 UTC` |
| 실제 DB Failover 완료 (`describe-events`) | **44.94초 (약 45초)** | 시작 `12:30:54.733` (`21:30:54 KST`) → 재시작 `12:31:11.080` → 완료 `12:31:39.677 UTC` (`21:31:39 KST`) |
| 컨트롤 플레인 API AZ 반영 (`describe-db-instances`) | **278초** | `ap-northeast-2c` → `ap-northeast-2a` 메타데이터 반영 기준 |

> **실무 포인트:** 단순 API 폴링(`278초`)만 믿지 않고 `aws rds describe-events` 타임스탬프로 실제 DB Failover 완료 시간(`44.94초`)을 교차 검증했습니다.

### 증빙 캡처
- 컨트롤 플레인 API 폴링 (`describe-db-instances`, AZ 반영 278초)
  <img width="1446" height="1080" alt="07_rds_failover_api_278s" src="https://github.com/user-attachments/assets/76702f51-f622-47db-a8c7-43174dad35b9" />

- RDS Events 타임스탬프 (`aws rds describe-events`, 실제 Failover 44.94초)
  <img width="2108" height="540" alt="08_rds_failover_events_45s" src="https://github.com/user-attachments/assets/376b402c-3f1f-45f9-b96b-57ff4143a17e" />


### 트러블슈팅 #7: `RouteAlreadyExists` (NAT Gateway vs NAT Instance 중복)
- **상황:** `module "vpc"`의 `enable_nat_gateway = true`와 중복 선언된 `module "nat_instance"`가 동일 App 라우팅 테이블(`0.0.0.0/0`)에 경로를 생성하며 `RouteAlreadyExists` 충돌 발생.
- **조치:** `env/dev/main.tf`에서 중복 `nat_instance` 블록을 제거해 단일 NAT Gateway 경로로 정리하고 충돌 해소.

---

---

## OIDC IAM 최소 권한(Least Privilege) 축소 및 검증 (2026-12-30)

`github-actions-terraform-cd` IAM Role에서 `AdministratorAccess`를 분리하고, 배포에 필요한 권한만 스코핑한 커스텀 정책(`github-actions-terraform-cd-least-priv`)을 단독 연결했습니다.

- **S3 Remote State:** `harunaill-shop-tfstate-<ACCOUNT_ID>` 버킷/객체로 한정
- **인프라 서비스:** `ec2`, `elasticloadbalancing`, `autoscaling`, `rds`, `secretsmanager`, `route53`, `acm`, `cloudwatch`, `sns`, `ssm:GetParameter`만 허용
- **IAM 권한:** `role/shop-*`, `instance-profile/shop-*`로 한정 + `CreateServiceLinkedRole`은 `autoscaling`·`elasticloadbalancing`·`rds` 조건 한정
- **실습 후 정리:** `env/dev` 리소스 42개 `terraform destroy` 완료 (`Destroy complete! Resources: 42 destroyed.`, `env/shared` 유지)

### 보안 검증 (`aws iam simulate-principal-policy`, 비용 $0)
| 액션 | 대상 리소스 / 시나리오 | 결과 |
| --- | --- | --- |
| `s3:GetObject` | tfstate 버킷 | `allowed` |
| `iam:CreateRole` | `role/shop-dev-test` | `allowed` |
| `iam:AttachRolePolicy` | 본인 `github-actions-terraform-cd` Role 수정 | `implicitDeny` |
| `iam:CreateRole` | `role/admin-escalation` (권한 상승 시도) | `implicitDeny` |
| `organizations:ListAccounts` | 계정 목록 조회 | `implicitDeny` |
| `s3:DeleteBucket` | S3 버킷 삭제 | `implicitDeny` |

### 증빙 캡처
- 커스텀 최소 권한 정책 단독 연결 확인 (`AdministratorAccess` 분리)
  <img width="1744" height="284" alt="09_iam_least_priv_attached" src="https://github.com/user-attachments/assets/7d27e2ad-cd67-443b-9df7-9899ddf96bb5" />

- `aws iam simulate-principal-policy` 허용(2건) / 차단(4건) 결과
  <img width="984" height="1040" alt="10_iam_simulate_policy" src="https://github.com/user-attachments/assets/b20396c4-16d5-4b3b-aff0-23fe8a1f76a0" />


---

