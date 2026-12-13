# Cloud Photo Gallery: Multi-cloud Term Project (CSE 415)

A small photo gallery: users sign in with **Microsoft Entra ID**, upload photos, and see them in a personal gallery.
The app is intentionally small. The focus is the **multi-cloud architecture** on **Google Cloud + AWS**, built entirely with **Terraform** and deployed by **GitHub Actions** using **OIDC** (no stored cloud keys).

- **Live app:** https://cloud-photo-gallery-e97cb-gallery.web.app
<<<<<<< Updated upstream
- **Demo video:** `<YouTube unlisted / Google Drive link>` *(fill in)*
=======
- **Demo video (9 min):** [watch / download demo-video.mp4](https://github.com/emrehansaglam/cloud-photo-gallery/releases/download/v1.0/demo-video.mp4), attached to the [v1.0 release](https://github.com/emrehansaglam/cloud-photo-gallery/releases/tag/v1.0)
>>>>>>> Stashed changes
- **Author:** Emrehan Sağlam

---

## Architecture

```mermaid
flowchart LR
    U([User / Browser])

    subgraph GCP["Google Cloud"]
      FH[Firebase Hosting<br/>HTML/JS front end + GA4]
    end

    ENTRA[Microsoft Entra ID<br/>app registration]

    subgraph AWS["AWS (eu-north-1)"]
      APIGW[API Gateway HTTP API<br/>JWT authorizer validates Entra token]
      API[Lambda: API]
      DDB[(DynamoDB<br/>photos table)]
      S3[(S3 private bucket<br/>uploads/)]
      PROC[Lambda: processor<br/>S3 ObjectCreated trigger]
      SM[Secrets Manager<br/>GA4 API secret]
    end

    GA4[Google Analytics 4]
    GH[GitHub Actions<br/>OIDC]

    U -->|loads site| FH
    U -->|sign in| ENTRA
    U -->|REST + Bearer token| APIGW --> API
    API --> DDB
    API -->|presigned URLs| U
    U -->|PUT photo via presigned URL| S3
    S3 -->|event| PROC
    PROC --> DDB
    PROC -->|reads secret| SM
    PROC -->|Measurement Protocol: photo_processed| GA4
    U -->|gtag: login, upload_photo| GA4
    GH -->|terraform + firebase deploy| GCP
    GH -->|terraform| AWS
```

### Upload flow
1. The user signs in with Entra ID (MSAL.js); the front end gets an access token for `api://<client-id>/access_as_user`.
2. `POST /photos` → API Gateway **validates the JWT** (issuer = the Entra tenant, audience = the app's client ID, signature, expiry) → the Lambda saves a record in DynamoDB (`status = uploading`) and returns a **presigned S3 PUT URL** (valid 15 minutes).
3. The browser uploads the file straight to the **private** S3 bucket and sends the GA4 custom event `upload_photo`.
4. S3 fires `ObjectCreated` → the **processor Lambda** (event-triggered, not HTTP) reads the object's metadata, marks the record `processed`, and sends a server-side `photo_processed` event to GA4. The GA4 API secret is read from **AWS Secrets Manager**.
5. The gallery shows photos through short-lived presigned GET URLs (the bucket is never public).

## Which component runs where, and why

| Requirement | Service | Cloud | Why |
|---|---|---|---|
| Web interface | Firebase Hosting site (created by Terraform, Spark plan) | Google Cloud | Free, no billing account, HTTPS and a global CDN, a predictable URL (`<project>-gallery.web.app`), nothing always-on |
| Authentication | Microsoft Entra ID app registration (SPA + exposed API scope `access_as_user`, v2 tokens) | Microsoft Entra | Required by the assignment; tokens are validated on the AWS side |
| Backend API | API Gateway HTTP API + Lambda (Python 3.12) | AWS | Scales to zero; the built-in **JWT authorizer** validates Entra tokens without custom code |
| Database | DynamoDB (on-demand) | AWS | Serverless, no fixed cost, stays inside the free tier at this scale |
| Object storage | S3 (private, encrypted, public access blocked, 30-day expiry) | AWS | Presigned URLs let the browser upload directly without opening the bucket |
| Serverless function (event) | Lambda triggered by S3 `ObjectCreated` | AWS | A real event-driven function, not just HTTP |
| Secrets | AWS Secrets Manager | AWS | The GA4 Measurement Protocol API secret; the value is never in code, the repo, Terraform state or plain settings |
| Analytics | Google Analytics 4 (`login`, `upload_photo`, `delete_photo` + server-side `photo_processed`) | Google | Required by the assignment |
| IaC | Terraform, one stack per cloud, remote state in a private, versioned, encrypted S3 bucket with native lock file (separate state files for AWS and GCP) | both | Required by the assignment |
| CI/CD | GitHub Actions with OIDC to AWS (IAM role) and Google Cloud (Workload Identity Federation) | both | No long-lived credentials in GitHub |

**How the clouds talk to each other:** the front end served by Google Cloud calls the API on AWS (CORS allows only the Firebase origin). The AWS API Gateway trusts tokens issued by Microsoft Entra ID (it fetches Entra's OpenID configuration and signing keys). The AWS processor also sends events to Google Analytics.

**No secrets in the repository:** `frontend/config.js` (API URL, client ID, tenant ID, GA measurement ID) holds only public identifiers and is generated during deployment. GitHub stores only *variables* (IDs), not secrets.

## Repository layout

```
frontend/              HTML/JS/CSS front end (MSAL.js + gtag)
backend/api/           Lambda: REST API
backend/processor/     Lambda: S3-triggered processor
backend/tests/         unit tests (pytest)
infra/bootstrap/       one-time stack: state bucket, OIDC/WIF identities, AWS budget
infra/gcp/             Google Cloud stack: Firebase Hosting site
infra/aws/             AWS stack: API Gateway, Lambdas, DynamoDB, S3, Secrets Manager
scripts/tf.sh          runs plan/apply/destroy for both stacks in the right order
.github/workflows/     pr.yml (checks + plan), deploy.yml (apply + deploy), destroy.yml
```

## CI/CD

| Trigger | Workflow | What happens |
|---|---|---|
| Pull request to `main` | `pr.yml` | ruff + pytest, `terraform fmt -check`, `terraform validate` (all stacks), then `terraform plan` on Google Cloud and AWS (summary in the job summary) |
| Merge / push to `main` | `deploy.yml` | `terraform apply` Google Cloud → AWS, generates `config.js` + `firebase.json`, deploys the front end with `firebase deploy` |
| Manual | `destroy.yml` | `terraform destroy` AWS → Google Cloud (type `destroy` to confirm) |

Cloud access uses **OIDC only**. AWS: an IAM role trusted by `token.actions.githubusercontent.com` for `repo:<owner>/<repo>:ref:refs/heads/main` and `:pull_request`. Google Cloud: a Workload Identity pool/provider that only accepts tokens from this repository, impersonating a service account with Firebase Hosting rights. No JSON keys or access keys exist.

## How to deploy

Prerequisites: AWS account, Firebase project (Spark plan), Entra app registration, GitHub repo, Terraform ≥ 1.10, AWS CLI, Google Cloud CLI, GitHub CLI, a GA4 property (measurement ID + Measurement Protocol API secret).

```bash
# 0. log in
aws login                                  # or: aws configure
gcloud auth application-default login

# 1. bootstrap (once, local state)
cd infra/bootstrap
terraform init
terraform apply -var "github_repo=<owner>/<repo>" -var "budget_email=<you@example.com>" -var "gcp_project_id=<project-id>"
terraform output github_variables
```

2. Add each value of `github_variables` plus `GA_MEASUREMENT_ID`, `ENTRA_CLIENT_ID` and `ENTRA_TENANT_ID` as **GitHub Actions variables** (Settings → Secrets and variables → Actions → Variables).
3. Add `https://<project-id>-gallery.web.app/` as a **SPA redirect URI** of the Entra app registration.
4. Push to `main` (or run **Deploy** manually). The pipeline creates everything else.
5. Put the GA4 secret into the vault once (it never touches the repo):
   ```bash
   aws secretsmanager put-secret-value --secret-id photo-gallery/ga4-measurement-protocol-secret --secret-string '<GA4 API secret>'
   ```
6. After the demo, run the **Destroy** workflow, then `terraform destroy` in `infra/bootstrap`.

## Resources created by hand (and why)

| Resource | Why not Terraform |
|---|---|
| AWS account, Firebase project (= Google Cloud project), GitHub repo, GA4 property and data stream | Accounts/products must exist before any tool can authenticate; creating the Firebase project also needs a person to accept the Firebase terms |
| No Google Cloud budget alert | The Firebase project is on the free **Spark** plan with **no billing account attached**, so it cannot be charged at all (budgets need a billing account). Card verification for the Google Cloud free trial was rejected by my bank. The AWS budget alert (USD 5) **is** in Terraform (`infra/bootstrap`) |
| Microsoft Entra ID app registration (in my own personal directory) and its SPA redirect URIs | The university tenant does not let students register applications or create tenants, and its Azure for Students verification failed for my school e-mail. The app was registered by hand in my own directory (single tenant, exposed scope `access_as_user`, `requestedAccessTokenVersion = 2`). Its client ID and tenant ID are passed to Terraform as variables |
| GA4 secret **value** in Secrets Manager | Terraform creates the secret; the value is set with one CLI command so it never ends up in code or Terraform state |
| `infra/bootstrap` state is local | Chicken-and-egg: this stack creates the remote state storage and the OIDC identities that everything else uses |

**Why Google Cloud instead of Azure:** Azure for Students did not accept my school e-mail, and the Azure free and pay-as-you-go sign-ups were rejected for my account. The assignment allows any two of Azure, AWS and Google Cloud, so the front end runs on Google Cloud. Microsoft Entra ID is still used for sign-in.

## Cost

Everything uses free tiers or scale-to-zero pricing. AWS runs on the Free plan with a USD 5 budget alert (Terraform). Google Cloud runs on the Firebase Spark plan with no billing account, so its cost is always $0.

| Service | Pricing at demo scale | Estimated monthly cost |
|---|---|---|
| Firebase Hosting | 10 GB storage, 360 MB/day transfer free | $0.00 |
| Microsoft Entra ID | Free | $0.00 |
| AWS Lambda (2 functions) | 1M requests + 400k GB-s free per month | $0.00 |
| API Gateway HTTP API | $1.00 per million requests | ~$0.00 |
| DynamoDB on-demand | 25 GB storage free; pennies per million requests | ~$0.00 |
| S3 (photos + state) | < 100 MB, 30-day expiry | ~$0.01 |
| Secrets Manager | $0.40 per secret per month (30-day free trial) | $0.00–0.40 |
| CloudWatch Logs | 7-day retention, < 5 GB free | $0.00 |
| **Total** | | **< $1 / month** (project limit: $30) |

**Actual cost screenshot:**

![Actual cost: AWS budget of $5.00 with $0.00 used](docs/cost-screenshot.png)

AWS Budgets on 13 Dec 2026: $5.00 budget, $0.00 used. The Firebase project is on the Spark plan with no billing account, so its cost is $0.

## Security notes
- The bucket is private (public access blocked); all access goes through presigned URLs that expire after 15 minutes.
- Uploads are limited to images ≤ 10 MB; filenames are sanitized; each user only sees their own photos (DynamoDB partition key = Entra `oid` claim).
- The API is throttled (10 req/s, burst 20) to protect against cost spikes.
- Lambda IAM roles are least-privilege (only this table, this bucket prefix, this secret).

## What I would improve
- Tighter IAM for the AWS CI role (replace PowerUserAccess with a custom policy) and restrict the GCP WIF condition to `main` + pull requests.
- Separate `dev`/`prod` environments and a manual approval before `apply`.
- Thumbnail generation in the processor (Pillow layer) and CloudFront for faster image delivery.
- Entra External ID for public sign-up.

## Contributions

| Member | Contribution |
|---|---|
| Emrehan Sağlam | Everything: architecture, front end, API and processor Lambdas, Terraform (bootstrap/GCP/AWS), GitHub Actions, documentation, demo video |
