# AWS setup log

A record of everything set up on AWS for the migration, in the order it was done,
so it can be repeated in Mumbai (ap-south-1) before go-live.

**No secrets here.** Passwords, key files, account IDs, IP addresses and endpoints
are kept out of this file on purpose. Look them up in the AWS console.

---

## Current build region

- **Sydney, ap-southeast-2.** The Free plan account is locked to this region.
- Go-live will be in **Mumbai, ap-south-1**. That needs a **paid plan** first,
  because Mumbai is blocked on the Free plan.

---

## Step 1: Account security (done 22 Dec 2026)

| Item | Setting |
|---|---|
| Sign-in | AWS Builder ID (the root user is managed centrally, so there is no root login to protect) |
| MFA | 2 devices: authenticator app (phone) + passkey (laptop, Windows Hello) |
| Recovery email | Set, and different from the sign-in email |
| Budget 1 | `My Zero-Spend Budget`: $1, alert when actual cost > $0.01 (created by AWS) |
| Budget 2 | `monthly-credit-watch`: $20/month, monthly cost template (85% actual, 100% actual, 100% forecast) |
| Budget emails | Recipient must click the AWS verification email before alerts are sent |

**Still open:** customer verification failed on the **address**. The address must match
the address printed on the Aadhaar used for verification.

---

## Step 3: Network and security groups (done 30 Dec 2026)

| Item | Setting |
|---|---|
| VPC | Default VPC (3 subnets, one per availability zone). Nothing created. |
| NAT gateway | **Never create one** (about $35/month even when idle) |

### Security group `api-server-sg` (for the API server)

| Type | Port | Source |
|---|---|---|
| HTTP | 80 | Anywhere-IPv4 (0.0.0.0/0) |
| HTTPS | 443 | Anywhere-IPv4 (0.0.0.0/0) |
| SSH | 22 | My IP only |

Outbound: default (all traffic).

### Security group `database-sg` (for the database)

| Type | Port | Source |
|---|---|---|
| PostgreSQL | 5432 | Security group `api-server-sg` |

Outbound: default.

---

## Step 4: Database, RDS PostgreSQL (done 30 Dec 2026)

Created with **Full configuration** (not Easy create / Express).

| Setting | Value |
|---|---|
| Engine | PostgreSQL 18.3 |
| Extended Support | Off |
| Template | Free tier |
| Availability | Single-AZ |
| DB instance identifier | `wizardry-db` |
| Master username | `postgres` |
| Credentials | Self managed, own password (not auto-generated) |
| Instance class | db.t4g.micro (burstable) |
| Storage | 20 GiB, autoscaling up to 50 GiB |
| Compute resource | Don't connect to an EC2 compute resource |
| VPC / subnet group | Default VPC / default |
| Public access | **No** |
| Security group | `database-sg` only (remove `default`) |
| RDS Proxy | Off |
| Certificate authority | rds-ca-rsa2048-g1 (default) |
| Database Insights | Standard, 7 days (free) |
| Enhanced monitoring / log exports | Off |
| Initial database name | `wizardry` |
| Encryption | On, default key (aws/rds) |
| Backup retention | **1 day** (the Free plan maximum; use **7 days** on the paid plan) |
| Auto minor version upgrade | On |
| Deletion protection | On |

Price seen in Sydney: about $0.029/hour (about $21/month) plus storage.

---

## Step 5: API server, EC2 (done 31 Dec 2026)

| Setting | Value |
|---|---|
| Name | `wizardry-api` |
| OS image | Ubuntu Server 26.04 LTS, 64-bit (x86) |
| Instance type | t3.micro (2 vCPU, 1 GiB RAM) |
| Key pair | New, `wizardry-api-key`, ED25519, .pem. Stored in `%USERPROFILE%\.ssh\` on the laptop, never in the project. |
| Default AWS service access | Off |
| Network | Default VPC, subnet no preference, auto-assign public IP **Enable** |
| Firewall | Select existing security group: `api-server-sg` only |
| Storage | 20 GiB gp3 |
| File systems | None |
| IAM instance profile | None yet (will be added for S3 / Parameter Store) |
| Termination protection | Enable |
| Credit specification | **Standard** (not Unlimited) |
| Metadata | Enabled, V2 only (token required), hop limit 2 |
| User data | Empty |

### Connecting from the laptop (Windows PowerShell)

One-time key file setup:

```powershell
New-Item -ItemType Directory -Force "$env:USERPROFILE\.ssh"
Move-Item "$env:USERPROFILE\Downloads\wizardry-api-key.pem" "$env:USERPROFILE\.ssh\wizardry-api-key.pem"
icacls "$env:USERPROFILE\.ssh\wizardry-api-key.pem" /inheritance:r
icacls "$env:USERPROFILE\.ssh\wizardry-api-key.pem" /grant:r "$($env:USERNAME):(R)"
```

Connect (the public IP is in EC2 > Instances, and changes when the server is stopped and started):

```powershell
ssh -i "$env:USERPROFILE\.ssh\wizardry-api-key.pem" ubuntu@PUBLIC_IP
```

If SSH times out, the laptop's IP has changed: `api-server-sg` > Edit inbound rules >
SSH row > Source **My IP** > Save rules.

### Server preparation (run on the server)

```bash
# 1. Updates
sudo apt update && sudo apt upgrade -y

# 2. 2 GB swap (the server has only about 1 GB of memory)
sudo fallocate -l 2G /swapfile
sudo chmod 600 /swapfile
sudo mkswap /swapfile
sudo swapon /swapfile
echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab

# 3. Node.js LTS (installed: v26.15.1, npm 11.21.3)
curl -fsSL https://deb.nodesource.com/setup_lts.x | sudo -E bash -
sudo apt install -y nodejs

# 4. Postgres client, and a test connection to RDS
sudo apt install -y postgresql-client
psql "host=RDS_ENDPOINT port=5432 dbname=wizardry user=postgres sslmode=require"
```

The test connection worked over TLS 1.3, server PostgreSQL 18.3.

### Step 5.6: Database structure loaded into RDS (done 31 Dec 2026)

Files (in `aws/db/`):

| File | What it does |
|---|---|
| `00_supabase_compat.sql` | Stand-ins for the Supabase-only pieces: roles (anon, authenticated, service_role, authenticator), Supabase default permissions, `auth.uid()` + `auth.users` (with `cognito_sub`), file rules (`storage`), pgcrypto, and record-only `cron` / `net` / `vault` |
| `apply-migrations.sh` | Runs the stand-ins, then all `supabase/migrations` in order. Turns Windows line endings into Linux ones, skips only the 11 `create extension pg_cron / pg_net / supabase_vault` lines, remembers what has been applied, stops at the first error |
| `smoke-test.sql` | 20 behaviour checks (own data only, logged-out sees nothing, file rules, sign-up and email triggers, jobs). Runs in one transaction and undoes everything |

1. Tested first on the laptop in Docker (`postgres:18`, container `wizardry-test-db`, non-superuser owner): 97/97 applied, 20/20 checks passed.
2. Copied to the server (from Git Bash on the laptop):
   ```bash
   ssh -i ~/.ssh/wizardry-api-key.pem ubuntu@PUBLIC_IP "mkdir -p ~/wizardry/supabase"
   scp -i ~/.ssh/wizardry-api-key.pem -r aws ubuntu@PUBLIC_IP:~/wizardry/
   scp -i ~/.ssh/wizardry-api-key.pem -r supabase/migrations ubuntu@PUBLIC_IP:~/wizardry/supabase/
   ```
3. On the server:
   ```bash
   bash ~/wizardry/aws/db/apply-migrations.sh --dry-run
   bash ~/wizardry/aws/db/apply-migrations.sh "host=RDS_ENDPOINT port=5432 dbname=wizardry user=postgres sslmode=require"
   psql "host=RDS_ENDPOINT port=5432 dbname=wizardry user=postgres sslmode=require" -X -v ON_ERROR_STOP=1 -f ~/wizardry/aws/db/smoke-test.sql
   ```

Result on RDS: 97/97 migrations, 30 RLS policies, 4 triggers on `auth.users`, 4 storage buckets,
4 recorded jobs, 20/20 checks passed. On RDS `service_role` **does** get BYPASSRLS (same as Supabase).
The `authenticator` login has no password yet; it gets one when the API server is set up.

---

## Free plan limits hit so far

| Limit | What happened | Workaround |
|---|---|---|
| One region only | Mumbai blocked, "upgrade your plan" | Build in Sydney, move to Mumbai after upgrading |
| RDS backup retention | "exceeds the maximum available to free tier customers" | Set to 1 day |
| Account closes | When the $120 credits or 155 days run out | Must upgrade to a paid plan before go-live |

---

## Running cost estimate (Sydney)

| Item | Approx. per month |
|---|---|
| RDS db.t4g.micro + 20 GiB | $24 |
| EC2 t3.micro | $10 |
| EC2 public IPv4 | $4 |
| **Total** | **about $38** (paid from credits) |

To save credits when not working for a few days: stop the RDS instance (it restarts
by itself after 7 days) and stop the EC2 instance.
