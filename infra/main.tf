terraform {
  required_version = ">= 1.10"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "8.12.0"
    }
  }
}

provider "google" {
  project = var.project_id
  region  = var.region
}

# The budget API only accepts your own login with these two extra settings
provider "google" {
  alias                 = "billing"
  project               = var.project_id
  billing_project       = var.project_id
  user_project_override = true
}

# --- Google APIs ---
resource "google_project_service" "apis" {
  for_each = toset([
    "artifactregistry.googleapis.com",
    "billingbudgets.googleapis.com",
    "binaryauthorization.googleapis.com",
    "cloudbuild.googleapis.com",
    "cloudkms.googleapis.com",
    "cloudresourcemanager.googleapis.com",
    "containeranalysis.googleapis.com", # Stores the image signatures
    "iam.googleapis.com",
    "pubsub.googleapis.com",
    "run.googleapis.com",
    "secretmanager.googleapis.com", # Holds the GitHub connection token
    "storage.googleapis.com",
  ])

  service            = each.value
  disable_on_destroy = false
}

# --- Image registry ---
resource "google_artifact_registry_repository" "images" {
  # checkov:skip=CKV_GCP_84: Google-managed encryption is enough for demo images
  repository_id = "commit2contain"
  description   = "Images built by the commit2contain pipeline"
  location      = var.region
  format        = "DOCKER"

  # Inmutable tags
  docker_config {
    immutable_tags = true
  }
  # we use an external one 
  vulnerability_scanning_config {
    enablement_config = "DISABLED"
  }

  # Keep storage small, delete images after 7 days, except the last 5.
  cleanup_policies {
    id     = "delete-old"
    action = "DELETE"
    condition {
      older_than = "7d"
    }
  }
  cleanup_policies {
    id     = "keep-recent"
    action = "KEEP"
    most_recent_versions {
      keep_count = 5
    }
  }

  depends_on = [google_project_service.apis]
}

# --- Cloud Run ---
locals {
  # Google's hello page. Runs until the pipeline deploys the real app
  placeholder_image = "us-docker.pkg.dev/cloudrun/container/hello@sha256:45f624e3d74a837045cf4494e261de2ba0e0f82049144a77852eaaeda9fce323"
}

# Identity of the running app. It has no roles because the app calls no APIs.
resource "google_service_account" "app" {
  account_id   = "demo-api-runtime"
  display_name = "Demo API runtime"

  depends_on = [google_project_service.apis]
}

resource "google_cloud_run_v2_service" "app" {
  name                = "demo-api"
  location            = var.region
  ingress             = "INGRESS_TRAFFIC_ALL"
  deletion_protection = false # we want to allow to destroy with TR

  # Check every deploy against the policy in the image signing section
  binary_authorization {
    use_default = true
  }

  template {
    service_account = google_service_account.app.email
    timeout         = "30s"

    # Scale to 0 and have max 1 instance 
    scaling {
      min_instance_count = 0
      max_instance_count = 1
    }

    containers {
      image = local.placeholder_image

      ports {
        container_port = 8080
      }

      resources {
        limits = {
          cpu    = "1"
          memory = "256Mi"
        }
        cpu_idle = true
      }
    }
  }

  # Cloud Build owns the image. Terraform owns everything else
  lifecycle {
    ignore_changes = [
      client,
      client_version,
      template[0].containers[0].image,
    ]
  }

  depends_on = [google_project_service.apis]
}

resource "google_cloud_run_v2_service_iam_member" "public" {
  count = var.allow_public_access ? 1 : 0

  name     = google_cloud_run_v2_service.app.name
  location = google_cloud_run_v2_service.app.location
  role     = "roles/run.invoker"
  member   = "allUsers"
}

# --- Cloud Build ---
resource "google_service_account" "build" {
  account_id   = "cicd-pipeline"
  display_name = "CI/CD pipeline"

  depends_on = [google_project_service.apis]
}

# Push images, to this repository only
resource "google_artifact_registry_repository_iam_member" "build_push" {
  repository = google_artifact_registry_repository.images.name
  location   = google_artifact_registry_repository.images.location
  role       = "roles/artifactregistry.writer"
  member     = google_service_account.build.member
}

# Deploy new versions, of this service only
resource "google_cloud_run_v2_service_iam_member" "build_deploy" {
  name     = google_cloud_run_v2_service.app.name
  location = google_cloud_run_v2_service.app.location
  role     = "roles/run.developer"
  member   = google_service_account.build.member
}

# act as 
resource "google_service_account_iam_member" "build_act_as_app" {
  service_account_id = google_service_account.app.name
  role               = "roles/iam.serviceAccountUser"
  member             = google_service_account.build.member
}

# Write build logs. This role can only be granted on the whole project
resource "google_project_iam_member" "build_logs" {
  project = var.project_id
  role    = "roles/logging.logWriter"
  member  = google_service_account.build.member
}

# --- Image signing ---
# The private key never leaves KMS. The pipeline can only ask KMS to sign.
resource "google_kms_key_ring" "signing" {
  name     = "commit2contain"
  location = var.region

  depends_on = [google_project_service.apis]
}

resource "google_kms_crypto_key" "signing" {
  # checkov:skip=CKV_GCP_82: The demo must be removable with terraform destroy
  name     = "image-signing"
  key_ring = google_kms_key_ring.signing.id
  purpose  = "ASYMMETRIC_SIGN"

  version_template {
    algorithm        = "EC_SIGN_P256_SHA256"
    protection_level = "SOFTWARE"
  }
}

data "google_kms_crypto_key_version" "signing" {
  crypto_key = google_kms_crypto_key.signing.id
}

# Signatures (attestations) are stored under this note
resource "google_container_analysis_note" "signing" {
  name = "pipeline-gates"

  attestation_authority {
    hint {
      human_readable_name = "Passed all commit2contain pipeline gates"
    }
  }

  depends_on = [google_project_service.apis]
}

# Holds the public key, which is used to verify the signatures
resource "google_binary_authorization_attestor" "pipeline" {
  name = "pipeline-gates"

  attestation_authority_note {
    note_reference = google_container_analysis_note.signing.name

    public_keys {
      id = data.google_kms_crypto_key_version.signing.id
      pkix_public_key {
        public_key_pem      = data.google_kms_crypto_key_version.signing.public_key[0].pem
        signature_algorithm = data.google_kms_crypto_key_version.signing.public_key[0].algorithm
      }
    }
  }

  depends_on = [google_project_service.apis]
}

# The rule: only images signed by our pipeline can be deployed
resource "google_binary_authorization_policy" "signed_only" {
  description = "Only allow images signed by the commit2contain pipeline"

  default_admission_rule {
    evaluation_mode         = "REQUIRE_ATTESTATION"
    enforcement_mode        = "ENFORCED_BLOCK_AND_AUDIT_LOG"
    require_attestations_by = [google_binary_authorization_attestor.pipeline.name]
  }

  # Only exception: this exact image, so a new project can start
  admission_whitelist_patterns {
    name_pattern = local.placeholder_image
  }
}

# Sign, with this key only
resource "google_kms_crypto_key_iam_member" "build_sign" {
  crypto_key_id = google_kms_crypto_key.signing.id
  role          = "roles/cloudkms.signerVerifier"
  member        = google_service_account.build.member
}

# Read this attestor
resource "google_binary_authorization_attestor_iam_member" "build_view" {
  attestor = google_binary_authorization_attestor.pipeline.name
  role     = "roles/binaryauthorization.attestorsViewer"
  member   = google_service_account.build.member
}

# Attach signatures to this note
resource "google_container_analysis_note_iam_member" "build_attach" {
  note   = google_container_analysis_note.signing.name
  role   = "roles/containeranalysis.notes.attacher"
  member = google_service_account.build.member
}

# Save signatures. Google requires this role on the whole project
resource "google_project_iam_member" "build_attestations" {
  project = var.project_id
  role    = "roles/containeranalysis.occurrences.editor"
  member  = google_service_account.build.member
}

# --- Pipeline trigger ---
# Runs the pipeline on every push to main. Pull requests don't trigger it,
# because this identity can deploy.
resource "google_cloudbuild_trigger" "main" {
  count = var.github_repository == null ? 0 : 1

  name            = "deploy-main"
  description     = "Scan, build and deploy on push to main"
  location        = var.region
  filename        = "ci/cloudbuild.yaml"
  service_account = google_service_account.build.id

  repository_event_config {
    repository = var.github_repository
    push {
      branch = "^main$"
    }
  }

  substitutions = {
    _REGION      = var.region
    _REPOSITORY  = google_artifact_registry_repository.images.repository_id
    _SERVICE     = google_cloud_run_v2_service.app.name
    _ATTESTOR    = "projects/${var.project_id}/attestors/${google_binary_authorization_attestor.pipeline.name}"
    _SIGNING_KEY = data.google_kms_crypto_key_version.signing.name
  }

  depends_on = [
    google_artifact_registry_repository_iam_member.build_push,
    google_binary_authorization_attestor_iam_member.build_view,
    google_cloud_run_v2_service_iam_member.build_deploy,
    google_container_analysis_note_iam_member.build_attach,
    google_kms_crypto_key_iam_member.build_sign,
    google_project_iam_member.build_attestations,
    google_project_iam_member.build_logs,
    google_service_account_iam_member.build_act_as_app,
  ]
}

# --- Budget alert ---
data "google_project" "current" {
  depends_on = [google_project_service.apis]
}

# Sends emails only. It does not stop spending
resource "google_billing_budget" "monthly" {
  count    = var.billing_account_id == null ? 0 : 1
  provider = google.billing

  billing_account = var.billing_account_id
  display_name    = "commit2contain monthly budget"

  # Only count this project, not the whole billing account
  budget_filter {
    projects = ["projects/${data.google_project.current.number}"]
  }

  # Uses the billing account's currency
  amount {
    specified_amount {
      units = tostring(var.monthly_budget)
    }
  }

  # Email at 50%, 90% and 100% of the budget
  threshold_rules {
    threshold_percent = 0.5
  }
  threshold_rules {
    threshold_percent = 0.9
  }
  threshold_rules {
    threshold_percent = 1.0
  }
}

# --- Outputs ---
output "service_url" {
  description = "URL of the demo API"
  value       = google_cloud_run_v2_service.app.uri
}

output "image_repository" {
  description = "Where the pipeline pushes images"
  value       = "${var.region}-docker.pkg.dev/${var.project_id}/${google_artifact_registry_repository.images.repository_id}"
}
