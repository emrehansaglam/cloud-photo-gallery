# Google Cloud stack: web front end on Firebase Hosting (HTTPS, global CDN, Spark free plan).

terraform {
  required_version = ">= 1.10"
  required_providers {
    google-beta = { source = "hashicorp/google-beta", version = "~> 6.0" }
  }
  # State is kept in the same private, versioned S3 bucket as the AWS stack
  # (the Firebase Spark plan has no billing account, so no Cloud Storage bucket).
  # bucket and region are passed with -backend-config
  backend "s3" {
    key          = "photo-gallery/gcp.tfstate"
    encrypt      = true
    use_lockfile = true
  }
}

variable "project_id" {
  description = "Google Cloud project ID (Firebase is enabled on it)"
  type        = string
}

provider "google-beta" {
  project = var.project_id
}

# ---------- Web interface ----------
resource "google_firebase_hosting_site" "web" {
  provider = google-beta
  project  = var.project_id
  site_id  = "${var.project_id}-gallery"
}

output "site_id" {
  value = google_firebase_hosting_site.web.site_id
}

output "web_url" {
  value = google_firebase_hosting_site.web.default_url
}
