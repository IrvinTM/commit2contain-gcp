# SecOps feed

This feed brings the Google Cloud audit logs into Google SecOps. It reads them
from a bucket, so there are no API keys to store.

> **Note:** If your Google Cloud organization can be connected to SecOps, direct
> ingestion may be the best option, because it needs no bucket or Pub/Sub. This
> demo project has no organization, so it uses a feed.

```mermaid
flowchart LR
  A[Cloud Logging] --> B[Pub/Sub]
  B --> C[Bucket]
  C -->|New file message| D[SecOps feed]
```

## Feed settings

| Setting | Value |
|---|---|
| Source type | Google Cloud Storage, event driven |
| Log type | GCP Cloud Audit (`GCP_CLOUDAUDIT`) |
| Storage bucket URI | `gs://your-project-id-secops-logs/audit/` |
| Pub/Sub subscription | `projects/your-project-id/subscriptions/secops-new-files` |
| Source deletion option | Never delete files |

SecOps reads the bucket and the subscription with its own service account, which
only has read access. The bucket deletes its files after 7 days.

## What gets exported

The [log filter](../log-export-filter.txt) only sends security-related changes:

- Changes to Cloud Run, Binary Authorization, service accounts and permissions
- Cloud Run's own events, such as refused images

The rules only use the Cloud Run changes today. The rest is there for
investigations and future rules.

Terraform creates everything outside SecOps in [`logs.tf`](../../infra/logs.tf).
