# AWS 3-Tier Cloud Shop (`aws-3tier-shop`)

[Terraform CI](https://www.google.com/search?q=https%3A%2F%2Fgithub.com%2FHarunaill%2Faws-3tier-shop%2Factions%2Fworkflows%2Fterraform-ci.yml) [Terraform CD](https://www.google.com/search?q=https%3A%2F%2Fgithub.com%2FHarunaill%2Faws-3tier-shop%2Factions%2Fworkflows%2Fterraform-cd.yml)

**핵심 실측 요약:** k6 `187.86 req/s`, `p95 51.68ms`, **100% 성공** · ASG 자동 복구 **RTO 141초** · RDS Multi-AZ Failover **44.94초** (API 반영 278초) · OIDC Role `AdministratorAccess` 제거 및 `implicitDeny` 검증

> **운영 안내 (`harunaill.shop`):** 본 저장소의 데모 서비스는 상시 가동 환경이 아닌 **검증 시 배포 후 삭제하는 비상시 가동 구조**입니다. 실습 및 모든 검증 완료 후 `env/dev` 리소스 42개와 `env/shared` 리소스를 모두 `terraform destroy` 완료했으며, **현재 과금 리소스는 0개**입니다.

---

## 1. 핵심 목표 및 기술 스택

Terraform IaC로 최소 권한 네트워크 격리 기반의 AWS 3-Tier 웹 서비스를 설계하고, 원격 State 분리(`env/shared` / `env/dev`), GitHub Actions AWS OIDC CI/CD, 부하 테스트, 모니터링·자동 복구 RTO 실측, IAM 최소 권한 축소까지 전 과정을 재현 가능하도록 구축했습니다.

| 영역 | 기술 스택 | 주요 적용 내용 |
| --- | --- | --- |
| **IaC / State** | Terraform `1.17.3`, Amazon S3 | 7개 모듈 분리, `env/shared`·`env/dev` 원격 Backend, 네이티브 S3 잠금(`use_lockfile = true`, DynamoDB 비용 \$0) |
| **Network / Security** | VPC, ALB, SG Chaining, NAT Gateway, S3 Endpoint, SSM | Public/Private/Isolated 서브넷 분리, SSH 22 미개방, SSM Session Manager 접속, Secrets Manager 동적 자격 증명 |
| **Compute / DB** | EC2 (AL2023, ASG), RDS MySQL 8.0 (`db.t4g.micro`) | `boto3`/`pymysql` 연동 `orders` CRUD, Single-AZ → Multi-AZ Failover 실측 |
| **DNS / TLS** | Route 53, ACM | `env/shared` 분리 관리, `harunaill.shop` HTTPS(80→443 301) |
| **CI/CD / IAM** | GitHub Actions, AWS OIDC, `tfsec` | 장기 Access Key 제거, 커스텀 최소 권한 정책 단독 연결 및 `simulate-principal-policy` 검증 |
| **Observability / Load** | CloudWatch, SNS, `k6` | 알람 3종(`alb-5xx`, `asg-cpu-high`, `unhealthy-host`), 이메일 알림 연동, `k6` 30 VUs 부하 실측 |

---

## 2. 아키텍처

<img width="1344" height="756" alt="01_architecture" src="https://github.com/user-attachments/assets/4e6a3dc0-6548-42aa-a8c0-2df9e48772be" />

* **트래픽 흐름:** `Users` → `Route 53 (harunaill.shop)` / `ACM (HTTPS TLS)` → `ALB (alb-sg: 80 → 443)` → `Private App ASG (app-sg: 8080 from alb-sg)` → `Isolated RDS MySQL 8.0 (db-sg: 3306 from app-sg)`
* **운영/보안 설계:** SSH(22) 및 Bastion 없이 **SSM Session Manager**로 Private EC2에 접속하고, S3 통신은 **S3 Gateway Endpoint**로 내부 경로화했습니다. DB 자격 증명은 **Secrets Manager**(`GetSecretValue` 최소 권한)로 런타임 동적 조회합니다.

---

## 3. 프로젝트 구조

```text
aws-3tier-shop/
├── .github/
│   └── workflows/
│       ├── terraform-ci.yml      # PR/Push 정적 검증 (fmt, validate, tfsec)
│       └── terraform-cd.yml      # AWS OIDC 연동 (PR plan, 수동 plan/apply/destroy)
├── env/
│   ├── shared/
│   │   ├── backend.tf            # key = "env/shared/terraform.tfstate" (use_lockfile = true)
│   │   └── main.tf               # Route 53 Hosted Zone · ACM 인증서
│   └── dev/
│       ├── backend.tf            # S3 원격 Backend (AES256, 버전관리, 퍼블릭 차단)
│       ├── main.tf               # data.terraform_remote_state.shared 참조 및 3-Tier 배포
│       └── monitoring.tf         # CloudWatch 알람 3종 · SNS 토픽(TF_VAR_alert_email 주입)
└── modules/
    ├── vpc/                      # 10.0.0.0/16, 2a/2c 서브넷, S3 Endpoint, NAT GW 스위치
    ├── security/                 # 단방향 SG 체이닝 (alb-sg → app-sg → db-sg)
    ├── dns/                      # Route 53 Hosted Zone · Alias 레코드
    ├── acm/                      # Amazon RSA 2048 TLS 인증서
    ├── alb/                      # 80 → 443 리다이렉트, /health 체크
    ├── compute/                  # AL2023 ASG, SSM/Secrets IAM, Python 앱(boto3/pymysql)
    └── rds/                      # MySQL 8.0 db.t4g.micro, 암호화, orders CRUD
```

---

## 4. 검증 결과 (HTTPS · CI/CD · k6)

### 라이브 응답 및 2a/2c 분산 확인

`curl` 6회 새 커넥션 호출로 `ap-northeast-2a (10.0.11.117)` ↔ `ap-northeast-2c (10.0.12.194)` 교차 응답을 확인했습니다.

<img width="1490" height="874" alt="02_live_shop" src="https://github.com/user-attachments/assets/77a1a542-3fa9-424f-85bc-ff7cb8694093" />

### GitHub Actions AWS OIDC · Terraform CI/CD

* **CI (`terraform-ci.yml`):** `fmt` · `validate` · `tfsec` 정적 검증 (`#1` 33s · `#2` 43s 통과)
* **CD (`terraform-cd.yml`):** 장기 Access Key 없이 AWS OIDC 임시 자격 증명 발급, PR 시 `plan` 자동 실행 / `workflow_dispatch`로 `plan`·`apply`·`destroy` 수동 실행 (`#1 main` 49s 통과, 수동 `destroy` 1m 28s)

<img width="2174" height="464" alt="03_terraform_cd_49s" src="https://github.com/user-attachments/assets/818a16ac-8412-44cf-8dae-4bcf7c35f369" />

### `k6` 부하 테스트 (30 VUs · 30초)

| 지표 | 실측 결과 |
| --- | --- |
| 총 요청 / 처리량 | **5,636건** (`187.86 req/s`) |
| 성공률 / 실패 건수 | **100.00%** (`0 out of 5636`) |
| 응답 시간 (`avg` / `p90` / `p95`) | `19.63ms` / `38.55ms` / **`51.68ms`** |
| 전송 데이터 (수신 / 송신) | `1.3 MB` / `258 kB` |

<img width="1548" height="1088" alt="04_k6_loadtest" src="https://github.com/user-attachments/assets/bdae2222-2f96-4c3f-bbff-b8de77a3f655" />

---

## 5. FinOps 비용 관리 (예상치)

모든 비용 수치는 **환율 `1,334 KRW/USD` · 크레딧 `US$151.12` 기준 예상치**입니다.

| 시나리오 | 월 예상 비용 | 비고 |
| --- | --- | --- |
| 상시 `prod` 설계 (730h, Multi-AZ, NAT GW 2개) | `$181.01` 예상 | 비교 기준 |
| `dev` 50h + `prod` 6h + Route 53 (`$0.50`) | **`$6.53` 예상 (`8,705원`)** | 상시 `prod` 대비 **월 96.4% 절감 예상** |
| 4개월 누적 소진 / 잔여 / 사비 부담 | `$26.10` / `$125.02` / **`$0.00` 예상** | 미사용 시 수동 `terraform destroy` 적용 |

* **만료일 분리 관리:** AWS 크레딧 `2027-04-13` · 도메인 `harunaill.shop` `2027-04-17` · ACM 인증서 `2027-07-10`

---

## 6. 주요 트러블슈팅 (7건)

| \# | 주제 | 원인 및 진단 | 해결 조치 |
| --- | --- | --- | --- |
| 1 | Route 53 DNS 재생성 지연 | 전체 `destroy` 후 재배포 시 `.shop` 레지스트라의 기존 NS 캐시 잔존 | `enable_https = false` 스위치 및 `-target` 선택 삭제로 DNS 대역 유지 |
| 2 | ALB HTTP 80 리스너 중복 | `forward` → `redirect` 교체 시 80 포트 병합 에러 발생 | 리스너 생성·삭제 순서 간 충돌 해소 및 80 → 443 301 리다이렉트 확인 |
| 3 | 브라우저 새로고침 시 단일 인스턴스 고정 | HTTP/1.1 Keep-Alive로 기존 TCP 커넥션 지속 재사용 | `curl` 새 커넥션 6회 호출로 `2a`/`2c` 교차 응답 정상 확인 |
| 4 | `t3.nano` NAT Instance 포워딩 미동작 | `iptables` 포워딩·MASQUERADE 미작동으로 Private EC2 패키지 설치 실패 | 안정성 우선 판단으로 관리형 AWS NAT Gateway 1개 전환 (미사용 시 `destroy`) |
| 5 | GitHub OIDC `AccessDenied` | `ap-northeast-2` CloudTrail 조회 결과 최신 OIDC `sub` 클레임에 숫자 ID 포함 | IAM Role 신뢰 정책을 실제 `sub` 형식(`repo:OWNER@ID/REPO@ID:*`)에 맞게 수정 → CD `#1` 성공 |
| 6 | ACM DNS 검증 지연 · TG ARN 조회 | Hosted Zone 재생성 시 DNS 전파 대기 및 `output` 미등록 | HTTP 우선 배포(`enable_https = false`) 및 AWS CLI `describe-target-groups` 직접 조회 |
| 7 | `RouteAlreadyExists` 충돌 | `module "vpc"`의 `enable_nat_gateway = true`와 중복 선언된 `module "nat_instance"`가 동일 App 라우팅 테이블(`0.0.0.0/0`)에 경로 생성 충돌 | `env/dev/main.tf`에서 중복 `nat_instance` 블록 제거로 단일 NAT Gateway 경로 정리 |

---

## 7. P1 모니터링 · SNS 알림 · ASG 자동 복구 실측 (2026-12-30)

`env/dev/monitoring.tf`를 추가해 CloudWatch 알람 3종과 SNS 이메일 알림을 코드로 관리했습니다. 수신 이메일은 `TF_VAR_alert_email` 환경변수로 주입해 저장소에 커밋하지 않았습니다.

| 검증 항목 | 실측 결과 | 비고 |
| --- | --- | --- |
| CloudWatch 알람 3종 | 모두 `OK` 확인 | `shop-dev-alb-5xx`, `shop-dev-asg-cpu-high`, `shop-dev-unhealthy-host` (`UnHealthyHostCount >= 1.0`, 60s, Maximum, `notBreaching`) |
| SNS 이메일 연동 | `OK -> ALARM` 메일 실제 수신 | 토픽 `shop-dev-alerts` 구독 · `aws cloudwatch set-alarm-state` 테스트 (2026-12-30 20:14 KST / 11:14:17 UTC) |
| EC2 강제 종료 → ASG 자동 복구 | **RTO 141초 (약 2분 21초)** | `i-0a07c3a669f089371` 종료(20:04:43) → `+22s` Healthy 1대 → `+141s` Healthy 2대 복구 (`i-01706d0e19ef11acf` 신규 healthy) |

> **실무 포인트:** `terminate-instances`는 ALB 타깃 그룹 드레이닝/제거가 빨라 1분 평가 주기의 `UnHealthyHostCount` 알람이 자동 발화하지 않았습니다. 이에 `aws cloudwatch set-alarm-state`로 SNS 발송 경로를 별도 검증했습니다.

<img width="2342" height="2198" alt="05_asg_rto_141s" src="https://github.com/user-attachments/assets/a4bcf84e-e882-4707-ba24-e39d3fdd179c" />

<img width="2076" height="1248" alt="06_cloudwatch_sns_alarm" src="https://github.com/user-attachments/assets/9a30d286-8b61-4893-8c63-a9f5277f36cb" />

---

## 8. `env/shared` State 분리 & RDS Multi-AZ Failover RTO 실측 (2026-12-30)

### `env/shared` Remote State 분리 (Route 53 + ACM)

* `env/shared/backend.tf` (`key = "env/shared/terraform.tfstate"`, S3 native lock `use_lockfile = true`) 및 `env/shared/main.tf` 생성
* 가비아(`harunaill.shop`) 네임서버를 `env/shared` Route 53 Hosted Zone의 4개 NS로 1회 고정 등록 → `.shop` DNS 전파 후 `Apply complete! (4 added)` 및 ACM 인증서 정상 발급 완료
* `env/dev/main.tf`에서 `module "dns"`·`module "acm"`을 제거하고 `variable "tf_state_bucket"` + `data "terraform_remote_state" "shared"`로 `zone_id`·`certificate_arn` 참조 *(12자리 AWS 계정 ID 하드코딩 없음)*

### RDS Multi-AZ Failover RTO 실측 (`env/dev`, MySQL 8.0 `db.t4g.micro`, `multi_az = true`)

| 검증 항목 | 실측 결과 | 타임스탬프 / 비고 |
| --- | --- | --- |
| Single-AZ → Multi-AZ 전환 | **약 7분 3초** | `12:19:14.209` → `12:26:17.067 UTC` |
| 실제 DB Failover 완료 (`describe-events`) | **44.94초 (약 45초)** | 시작 `12:30:54.733` (`21:30:54 KST`) → 재시작 `12:31:11.080` → 완료 `12:31:39.677 UTC` (`21:31:39 KST`) |
| 컨트롤 플레인 API AZ 반영 (`describe-db-instances`) | **278초** | `ap-northeast-2c` → `ap-northeast-2a` 메타데이터 반영 기준 |

> **실무 포인트:** 단순 API 폴링(`278초`)만 믿지 않고 `aws rds describe-events` 타임스탬프로 실제 DB Failover 완료 시간(`44.94초`)을 교차 검증했습니다.

<img width="1446" height="1080" alt="07_rds_failover_api_278s" src="https://github.com/user-attachments/assets/76702f51-f622-47db-a8c7-43174dad35b9" />

<img width="2108" height="540" alt="08_rds_failover_events_45s" src="https://github.com/user-attachments/assets/376b402c-3f1f-45f9-b96b-57ff4143a17e" />

---

## 9. OIDC IAM 최소 권한(Least Privilege) 축소 및 검증 (2026-12-30)

`github-actions-terraform-cd` IAM Role에서 `AdministratorAccess`를 분리하고, 배포에 필요한 권한만 스코핑한 커스텀 정책(`github-actions-terraform-cd-least-priv`)을 단독 연결했습니다.

* **S3 Remote State:** `harunaill-shop-tfstate-<ACCOUNT_ID>` 버킷/객체로 한정
* **인프라 서비스:** `ec2`, `elasticloadbalancing`, `autoscaling`, `rds`, `secretsmanager`, `route53`, `acm`, `cloudwatch`, `sns`, `ssm:GetParameter`만 허용
* **IAM 권한:** `role/shop-*`, `instance-profile/shop-*`로 한정 + `CreateServiceLinkedRole`은 `autoscaling`·`elasticloadbalancing`·`rds` 조건 한정

### 보안 검증 (`aws iam simulate-principal-policy`, 비용 \$0)

| 액션 | 대상 리소스 / 시나리오 | 결과 |
| --- | --- | --- |
| `s3:GetObject` | tfstate 버킷 | `allowed` |
| `iam:CreateRole` | `role/shop-dev-test` | `allowed` |
| `iam:AttachRolePolicy` | 본인 `github-actions-terraform-cd` Role 수정 | `implicitDeny` |
| `iam:CreateRole` | `role/admin-escalation` (권한 상승 시도) | `implicitDeny` |
| `organizations:ListAccounts` | 계정 목록 조회 | `implicitDeny` |
| `s3:DeleteBucket` | S3 버킷 삭제 | `implicitDeny` |

<img width="1744" height="284" alt="09_iam_least_priv_attached" src="https://github.com/user-attachments/assets/7d27e2ad-cd67-443b-9df7-9899ddf96bb5" />

<img width="984" height="1040" alt="10_iam_simulate_policy" src="https://github.com/user-attachments/assets/b20396c4-16d5-4b3b-aff0-23fe8a1f76a0" />