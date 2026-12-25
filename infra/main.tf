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

# --- Google APIs ---
resource "google_project_service" "apis" {
  for_each = toset([
    "artifactregistry.googleapis.com",
    "cloudbuild.googleapis.com",
    "cloudresourcemanager.googleapis.com",
    "iam.googleapis.com",
    "run.googleapis.com",
    "secretmanager.googleapis.com", # Holds the GitHub connection token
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

  template {
    service_account = google_service_account.app.email
    timeout         = "30s"

    # Scale to 0 and have max 1 instance 
    scaling {
      min_instance_count = 0
      max_instance_count = 1
    }

    containers {
      # Placeholder image
      image = "us-docker.pkg.dev/cloudrun/container/hello@sha256:45f624e3d74a837045cf4494e261de2ba0e0f82049144a77852eaaeda9fce323"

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
    _REGION     = var.region
    _REPOSITORY = google_artifact_registry_repository.images.repository_id
    _SERVICE    = google_cloud_run_v2_service.app.name
  }

  depends_on = [
    google_artifact_registry_repository_iam_member.build_push,
    google_cloud_run_v2_service_iam_member.build_deploy,
    google_project_iam_member.build_logs,
    google_service_account_iam_member.build_act_as_app,
  ]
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
