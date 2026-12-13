# One-time bootstrap stack, run locally by a human (see README "Deploy").
# It creates what the CI pipeline needs before it can run:
#   - remote state storage (S3 bucket, used by both the AWS and the GCP stack)
#   - GitHub OIDC trust on both clouds (no long-lived keys anywhere)
#   - the AWS budget alert
# This stack's own state is local (chicken-and-egg: the state bucket does not
# exist yet). This is listed and justified in the README.

terraform {
  required_version = ">= 1.10"
  required_providers {
    aws    = { source = "hashicorp/aws", version = "~> 5.0" }
    google = { source = "hashicorp/google", version = "~> 6.0" }
  }
}

variable "github_repo" {
  description = "GitHub repository in owner/name form, e.g. emrehansaglam/cloud-photo-gallery"
  type        = string
}

variable "budget_email" {
  description = "E-mail address that receives budget alerts"
  type        = string
}

variable "aws_region" {
  type    = string
  default = "eu-north-1"
}

variable "gcp_project_id" {
  description = "Firebase / Google Cloud project ID (Spark plan, no billing account)"
  type        = string
}

variable "gcp_region" {
  type    = string
  default = "europe-west3"
}

provider "aws" {
  region = var.aws_region
  default_tags { tags = { project = "cloud-photo-gallery", managed_by = "terraform" } }
}

provider "google" {
  project               = var.gcp_project_id
  region                = var.gcp_region
  billing_project       = var.gcp_project_id
  user_project_override = true
}

data "aws_caller_identity" "current" {}

locals {
  # Only this repository may assume the CI role (any branch, pull requests, manual runs).
  # GitHub now puts immutable IDs into the subject (repo:owner@123/name@456:...), so both formats are accepted.
  repo_owner = split("/", var.github_repo)[0]
  repo_name  = split("/", var.github_repo)[1]
  oidc_subjects = [
    "repo:${var.github_repo}:*",
    "repo:${local.repo_owner}@*/${local.repo_name}@*:*",
  ]
}

# =========================== AWS ===========================

resource "aws_budgets_budget" "monthly" {
  name         = "photo-gallery-monthly-5usd"
  budget_type  = "COST"
  limit_amount = "5"
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 80
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = [var.budget_email]
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "FORECASTED"
    subscriber_email_addresses = [var.budget_email]
  }
}

resource "aws_s3_bucket" "tfstate" {
  bucket = "photo-gallery-tfstate-${data.aws_caller_identity.current.account_id}"
}

resource "aws_s3_bucket_versioning" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id
  versioning_configuration { status = "Enabled" }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id
  rule {
    apply_server_side_encryption_by_default { sse_algorithm = "AES256" }
  }
}

resource "aws_s3_bucket_public_access_block" "tfstate" {
  bucket                  = aws_s3_bucket.tfstate.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_iam_openid_connect_provider" "github" {
  url             = "https://token.actions.githubusercontent.com"
  client_id_list  = ["sts.amazonaws.com"]
  thumbprint_list = ["6938fd4d98bab03faadb97b34396831e3780aea1", "1c58a3a8518e8759bf075b76b750d4f2df264fcd"]
}

data "aws_iam_policy_document" "github_trust" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringLike"
      variable = "token.actions.githubusercontent.com:sub"
      values   = local.oidc_subjects
    }
  }
}

resource "aws_iam_role" "github_actions" {
  name               = "github-actions-photo-gallery"
  assume_role_policy = data.aws_iam_policy_document.github_trust.json
}

# PowerUserAccess = everything except IAM/Organizations administration.
resource "aws_iam_role_policy_attachment" "power_user" {
  role       = aws_iam_role.github_actions.name
  policy_arn = "arn:aws:iam::aws:policy/PowerUserAccess"
}

# IAM rights only for the app's own roles (prefix photo-gallery-).
data "aws_iam_policy_document" "github_iam" {
  statement {
    actions = [
      "iam:CreateRole", "iam:DeleteRole", "iam:GetRole", "iam:PassRole", "iam:TagRole", "iam:UntagRole",
      "iam:UpdateAssumeRolePolicy", "iam:PutRolePolicy", "iam:GetRolePolicy", "iam:DeleteRolePolicy",
      "iam:ListRolePolicies", "iam:ListAttachedRolePolicies", "iam:AttachRolePolicy", "iam:DetachRolePolicy",
      "iam:ListInstanceProfilesForRole",
    ]
    resources = ["arn:aws:iam::${data.aws_caller_identity.current.account_id}:role/photo-gallery-*"]
  }
}

resource "aws_iam_role_policy" "github_iam" {
  name   = "manage-photo-gallery-roles"
  role   = aws_iam_role.github_actions.id
  policy = data.aws_iam_policy_document.github_iam.json
}

# =========================== GOOGLE CLOUD ===========================

resource "google_project_service" "apis" {
  for_each = toset([
    "iam.googleapis.com",
    "iamcredentials.googleapis.com",
    "sts.googleapis.com",
    "cloudresourcemanager.googleapis.com",
    "serviceusage.googleapis.com",
    "firebase.googleapis.com",
    "firebasehosting.googleapis.com",
  ])
  service            = each.value
  disable_on_destroy = false
}

# Service account used by GitHub Actions through Workload Identity Federation (no JSON key).
resource "google_service_account" "github" {
  account_id   = "github-actions"
  display_name = "GitHub Actions (cloud-photo-gallery)"
  depends_on   = [google_project_service.apis]
}

resource "google_project_iam_member" "github" {
  for_each = toset([
    "roles/firebasehosting.admin",
    "roles/firebase.viewer",
    "roles/serviceusage.serviceUsageConsumer",
    "roles/serviceusage.serviceUsageViewer",
  ])
  project = var.gcp_project_id
  role    = each.value
  member  = "serviceAccount:${google_service_account.github.email}"
}

resource "google_iam_workload_identity_pool" "github" {
  workload_identity_pool_id = "github-pool"
  display_name              = "GitHub Actions"
  depends_on                = [google_project_service.apis]
}

resource "google_iam_workload_identity_pool_provider" "github" {
  workload_identity_pool_id          = google_iam_workload_identity_pool.github.workload_identity_pool_id
  workload_identity_pool_provider_id = "github-provider"
  display_name                       = "GitHub OIDC"
  attribute_mapping = {
    "google.subject"       = "assertion.sub"
    "attribute.repository" = "assertion.repository"
    "attribute.ref"        = "assertion.ref"
  }
  attribute_condition = "assertion.repository == '${var.github_repo}'"
  oidc {
    issuer_uri = "https://token.actions.githubusercontent.com"
  }
}

resource "google_service_account_iam_member" "github_wif" {
  service_account_id = google_service_account.github.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "principalSet://iam.googleapis.com/${google_iam_workload_identity_pool.github.name}/attribute.repository/${var.github_repo}"
}

# =========================== OUTPUTS ===========================
# Copy these into GitHub: Settings > Secrets and variables > Actions > Variables.
# They are identifiers, not secrets.

output "github_variables" {
  value = {
    AWS_REGION          = var.aws_region
    AWS_ROLE_ARN        = aws_iam_role.github_actions.arn
    TF_STATE_BUCKET     = aws_s3_bucket.tfstate.bucket
    GCP_PROJECT_ID      = var.gcp_project_id
    GCP_SERVICE_ACCOUNT = google_service_account.github.email
    GCP_WIF_PROVIDER    = google_iam_workload_identity_pool_provider.github.name
  }
}
