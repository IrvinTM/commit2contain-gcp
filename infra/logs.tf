# Sends security logs to Google SecOps without any keys:
# Cloud Logging -> Pub/Sub -> bucket -> SecOps reads each new file

# --- 1. Cloud Logging -> Pub/Sub ---
resource "google_pubsub_topic" "logs" {
  # checkov:skip=CKV_GCP_83: Google-managed encryption is enough for demo logs
  name = "secops-logs"

  depends_on = [google_project_service.apis]
}

resource "google_logging_project_sink" "secops" {
  name                   = "secops-logs"
  destination            = "pubsub.googleapis.com/${google_pubsub_topic.logs.id}"
  filter                 = file("${path.module}/../secops/log-export-filter.txt")
  unique_writer_identity = true
}

resource "google_pubsub_topic_iam_member" "sink_publish" {
  topic  = google_pubsub_topic.logs.id
  role   = "roles/pubsub.publisher"
  member = google_logging_project_sink.secops.writer_identity
}

# --- 2. Pub/Sub -> bucket ---
resource "google_storage_bucket" "logs" {
  # checkov:skip=CKV_GCP_62: Access logs are not needed for short-lived demo logs
  # checkov:skip=CKV_GCP_78: Files are copies that expire, so old versions are not needed
  name                        = "${var.project_id}-secops-logs"
  location                    = var.region
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  force_destroy               = true

  # SecOps keeps its own copy. Delete ours after 7 days
  lifecycle_rule {
    action {
      type = "Delete"
    }
    condition {
      age = 7
    }
  }

  depends_on = [google_project_service.apis]
}

# Pub/Sub needs both roles to write files to a bucket
resource "google_storage_bucket_iam_member" "pubsub_write" {
  for_each = toset(["roles/storage.objectCreator", "roles/storage.legacyBucketReader"])

  bucket = google_storage_bucket.logs.name
  role   = each.value
  member = "serviceAccount:service-${data.google_project.current.number}@gcp-sa-pubsub.iam.gserviceaccount.com"
}

resource "google_pubsub_subscription" "logs_to_bucket" {
  name                 = "secops-logs-to-bucket"
  topic                = google_pubsub_topic.logs.id
  ack_deadline_seconds = 120 # must be longer than max_duration

  cloud_storage_config {
    bucket          = google_storage_bucket.logs.name
    filename_prefix = "audit/"
    filename_suffix = ".json"
    max_duration    = "60s" # write a file every minute, if there are logs
  }

  # Never delete this subscription for being idle
  expiration_policy {
    ttl = ""
  }

  depends_on = [google_storage_bucket_iam_member.pubsub_write]
}

# --- 3. Bucket -> "new file" messages for SecOps ---
resource "google_pubsub_topic" "new_files" {
  # checkov:skip=CKV_GCP_83: Google-managed encryption is enough for file names
  name = "secops-new-files"

  depends_on = [google_project_service.apis]
}

data "google_storage_project_service_account" "current" {
  depends_on = [google_project_service.apis]
}

resource "google_pubsub_topic_iam_member" "bucket_publish" {
  topic  = google_pubsub_topic.new_files.id
  role   = "roles/pubsub.publisher"
  member = data.google_storage_project_service_account.current.member
}

resource "google_storage_notification" "new_files" {
  bucket         = google_storage_bucket.logs.name
  topic          = google_pubsub_topic.new_files.id
  payload_format = "JSON_API_V1"
  event_types    = ["OBJECT_FINALIZE"] # a new file was written

  depends_on = [google_pubsub_topic_iam_member.bucket_publish]
}

resource "google_pubsub_subscription" "new_files" {
  name                 = "secops-new-files"
  topic                = google_pubsub_topic.new_files.id
  ack_deadline_seconds = 300

  expiration_policy {
    ttl = ""
  }
}

# --- 4. Access for SecOps ---
# Read-only, and only created once you set secops_service_account
resource "google_storage_bucket_iam_member" "secops_read" {
  for_each = var.secops_service_account == null ? toset([]) : toset(["roles/storage.objectViewer", "roles/storage.legacyBucketReader"])

  bucket = google_storage_bucket.logs.name
  role   = each.value
  member = "serviceAccount:${var.secops_service_account}"
}

resource "google_pubsub_subscription_iam_member" "secops_subscribe" {
  count = var.secops_service_account == null ? 0 : 1

  subscription = google_pubsub_subscription.new_files.name
  role         = "roles/pubsub.subscriber"
  member       = "serviceAccount:${var.secops_service_account}"
}

# --- Outputs: the two values the SecOps feed asks for ---
output "secops_bucket" {
  description = "Bucket for the SecOps feed"
  value       = "gs://${google_storage_bucket.logs.name}/audit/"
}

output "secops_subscription" {
  description = "Pub/Sub subscription for the SecOps feed"
  value       = google_pubsub_subscription.new_files.id
}
