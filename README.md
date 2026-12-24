# AWS 3-Tier Cloud Shop Infrastructure (Terraform)

[[https://github.com/Harunaill/aws-3tier-shop/actions/workflows/terraform-ci.yml/badge.svg]](https://github.com/Harunaill/aws-3tier-shop/actions/workflows/terraform-ci.yml)

클라우드 엔지니어 신입 이직 포트폴리오를 위해 **AWS 3-Tier 아키텍처를 Terraform 모듈로 코드화하고, 비용 절감(FinOps)과 보안 기본기를 직접 검증**한 프로젝트입니다.

## 1. 아키텍처 요약 (ap-northeast-2)

- **Presentation Tier:** Route 53 (harunaill.shop) + ACM 무료 HTTPS 인증서 + Public ALB (HTTP 80 → HTTPS 443 리다이렉트)
- **Application Tier:** Private App Subnet (10.0.11.0/24, 10.0.12.0/24)의 EC2 Auto Scaling Group (t3.micro, 2a/2c 분산), Amazon Linux 2023 내장 Python 앱(8080, /health), Bastion 없이 SSM IAM 역할 부여
- **Data Tier:** Isolated DB Subnet (10.0.21.0/24, 10.0.22.0/24)의 RDS MySQL 8.0 (db.t4g.micro), 퍼블릭 접근 차단, 저장소 암호화, Secrets Manager 자동 비밀번호 관리
- **보안·네트워크:** Security Group 체이닝(ALB → App:8080 → DB:3306, SSH 22 미개방), S3 무료 Gateway VPC Endpoint, .terraform.lock.hcl 버전 고정

## 2. 디렉토리 구조

    aws-3tier-shop/
    ├── .github/workflows/terraform-ci.yml  # fmt, validate, tfsec 자동 검증
    ├── env/dev/main.tf                     # 개발 환경 통합 구성
    └── modules/
        ├── vpc/       # VPC, Multi-AZ 서브넷, IGW, RT, S3 Gateway Endpoint
        ├── security/  # ALB / App / DB 보안 그룹 체이닝
        ├── dns/       # Route 53 Hosted Zone
        ├── acm/       # 와일드카드 무료 HTTPS 인증서 및 DNS 검증
        ├── alb/       # ALB, Target Group, HTTP/HTTPS 리스너 (enable_https 스위치)
        ├── compute/   # EC2 Launch Template, ASG, SSM IAM Role
        └── rds/       # RDS MySQL 8.0, DB Subnet Group, Secrets Manager 연동

## 3. 비용 최적화 (FinOps) 전략

- **NAT Gateway 미사용 (dev):** 실습 단계에서 월 고정 비용이 큰 NAT Gateway 대신 내장 런타임과 S3 Gateway Endpoint를 활용해 불필요한 고정 비용 제거
- **필요할 때만 실행·삭제:** 실습 종료 시 과금 리소스(rds, alb, compute)만 선택 삭제해 다음 실습 때 DNS 전파 대기 없이 즉시 재구성 가능

## 4. 직접 검증한 내용

- nslookup -type=NS harunaill.shop 8.8.8.8 로 가비아 → Route 53 네임서버 전파 및 ACM Amazon RSA 2048 M01 인증서 발급 확인
- curl 6회 호출로 ALB가 ap-northeast-2a(10.0.11.117)와 ap-northeast-2c(10.0.12.194) 인스턴스로 요청을 분산하는 것 확인
- GitHub Actions에서 terraform fmt -check, terraform validate, tfsec 자동 검증 통과

## 5. 트러블슈팅 기록

1. **Route 53 삭제 후 재생성 시 .shop DNS 전파 지연**
   - 원인: 이전 실습 종료 시 terraform destroy로 Hosted Zone까지 삭제하면서 새 네임서버가 할당됨
   - 대응: enable_https = false로 HTTP 먼저 검증 후 전파 완료 시 HTTPS로 전환
   - 개선 방향: dns·acm 모듈을 별도 state(env/shared)로 분리 예정
2. **HTTP 80 리스너 교체 시 DuplicateListener 충돌**
   - 원인: http_forward 삭제와 http_redirect 생성이 병렬 실행되어 동일 포트(80)에서 충돌
   - 해결: 재실행으로 정상 반영 완료 (추후 dynamic 블록으로 단일 리스너 관리 예정)
3. **브라우저 새로고침 시 동일 인스턴스만 응답하는 현상**
   - 원인: 브라우저의 HTTP Keep-Alive 단일 커넥션 재사용
   - 검증: 터미널에서 curl로 새 커넥션 6회 요청해 2a / 2c 두 대 분산 응답 확인

## 6. 추후 개선 예정

- [ ] dns·acm을 env/shared state로 분리
- [ ] GitHub Actions + AWS OIDC 연동 및 terraform plan 자동 코멘트
- [ ] CloudWatch 모니터링, k6 부하 테스트 및 Multi-AZ RDS Failover 실측 기록 추가

## 7. k6 부하 테스트 실측 결과 (2026-12-24)

- 대상: https://harunaill.shop/health (HTTPS, Route 53 + ACM + ALB + Private EC2 ASG 2a/2c)
- 조건: 30초, 최대 동시 접속 30명(VUs)
- 총 요청 / 처리량: 5,636건 (187.86 req/s)
- 성공률 / 실패율: 100.00% (5,636 / 5,636) / 0.00%
- 응답 시간: avg 19.63ms · med 7.89ms · p(90) 38.55ms · p(95) 51.68ms · max 1.12s
