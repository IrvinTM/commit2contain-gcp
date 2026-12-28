# Detections and SOAR

Two rules watch Cloud Run, and one playbook contains the problem.

> Status: this is the playbook design. It has not been tested end to end yet.

## Detections

| Rule | What it catches | Severity | MITRE ATT&CK |
|---|---|---|---|
| [`cloud_run_service_modified`](../secops/rules/cloud_run_service_modified.yaral) | Someone other than the pipeline changed `demo-api` | Medium | T1578 |
| [`pipeline_identity_used_outside_google`](../secops/rules/pipeline_identity_used_outside_google.yaral) | The pipeline's account was used from outside Google's network | High | T1078.004 |

The second rule is inspired by the Trivy supply chain attack of March 2026,
where an infected scanner stole cloud credentials from CI pipelines. Here, a
stolen pipeline token could sign and deploy an image, and the first rule would
trust it.

**Known gap:** an attacker working from a Google Cloud VM would not trigger the
second rule.

## Playbook

```mermaid
flowchart TD
  A[Alert from either rule] --> B[Collect who, IP, network and method]
  B --> C{Which rule fired?}
  C -->|Pipeline used outside Google| D[Disable cicd-pipeline automatically]
  C -->|Service changed by a person| F{Analyst: isolate demo-api?}
  D --> E{Did it work?}
  E -->|Yes| F
  E -->|No| X[Disable it by hand] --> F
  F -->|Yes| G[Set ingress to internal]
  F -->|No| H[Write down why]
  G --> I[Check the new ingress value]
  I --> J[Investigate, restore and close]
  H --> J
```

- **Disabling the pipeline is automatic.** A false alarm only blocks deploys for
  a while. The live service keeps running.
- **Isolating the service needs approval.** A false alarm would be an outage.
- **The pipeline is disabled first.** Otherwise a stolen token could undo the
  isolation.

## Actions

The playbook uses two built-in SecOps integrations, so there is no custom code
to host or protect.

### Disable the pipeline

Integration: [Google Cloud IAM](https://docs.cloud.google.com/chronicle/docs/soar/marketplace-integrations/google-cloud-iam),
action **Disable Service Account**.

It runs on the alert's User entity, which must be the `cicd-pipeline` email. The
action can fail without stopping the playbook, so check that `is_success` is
true.

### Isolate the service

Integration: [Google Cloud API](https://docs.cloud.google.com/chronicle/docs/soar/marketplace-integrations/google-cloud-api),
action **Execute HTTP Request**. Set the integration's OAuth scope to
`https://www.googleapis.com/auth/cloud-platform`.

| Field | Value |
|---|---|
| Method | `PATCH` |
| URL Path | `https://run.googleapis.com/v2/projects/your-project-id/locations/us-central1/services/demo-api?updateMask=ingress` |
| Body Payload | `{"ingress": "INGRESS_TRAFFIC_INTERNAL_ONLY"}` |

To check it, send a `GET` to the same URL without `?updateMask=ingress` and look
for the new `ingress` value.

## Setup

SecOps impersonates a service account called `soar-responder`. No key is
created.

**1. Find your SecOps identity.** In each integration, put the `soar-responder`
email in **Workload Identity Email**, save, and click **Test**. The test fails,
and the error shows an address starting with `soar-python@` or
`gke-init-python@`. Do not commit it.

**2. Create the account and its permissions:**

```bash
PROJECT_ID=your-project-id
SECOPS_IDENTITY=address-from-step-1
SOAR=soar-responder@$PROJECT_ID.iam.gserviceaccount.com
PIPELINE=cicd-pipeline@$PROJECT_ID.iam.gserviceaccount.com
APP=demo-api-runtime@$PROJECT_ID.iam.gserviceaccount.com

gcloud services enable iamcredentials.googleapis.com --project $PROJECT_ID
gcloud iam service-accounts create soar-responder --project $PROJECT_ID

# Let SecOps act as soar-responder
gcloud iam service-accounts add-iam-policy-binding $SOAR --project $PROJECT_ID \
  --member "serviceAccount:$SECOPS_IDENTITY" \
  --role roles/iam.serviceAccountTokenCreator

# Disable the pipeline account, and only that one
gcloud iam roles create soarDisablePipeline --project $PROJECT_ID \
  --permissions iam.serviceAccounts.get,iam.serviceAccounts.disable
gcloud iam service-accounts add-iam-policy-binding $PIPELINE --project $PROJECT_ID \
  --member "serviceAccount:$SOAR" \
  --role projects/$PROJECT_ID/roles/soarDisablePipeline

# Change demo-api, and only that service
gcloud iam roles create soarIsolateService --project $PROJECT_ID \
  --permissions run.services.get,run.services.update
gcloud run services add-iam-policy-binding demo-api --project $PROJECT_ID \
  --region us-central1 --member "serviceAccount:$SOAR" \
  --role projects/$PROJECT_ID/roles/soarIsolateService

# Updating a service can also require acting as the account it runs as
gcloud iam service-accounts add-iam-policy-binding $APP --project $PROJECT_ID \
  --member "serviceAccount:$SOAR" --role roles/iam.serviceAccountUser
```

If the IAM integration reports a missing `iam.serviceAccounts.list` permission,
add only that one, at project level.

## Restore

Restoring is manual, and only after the cause is fixed. Until then, do not run
`terraform apply`: it sets the ingress back to public.

```bash
# Allow deploys again
gcloud iam service-accounts enable $PIPELINE --project $PROJECT_ID

# Open the service again
gcloud run services update demo-api --project $PROJECT_ID \
  --region us-central1 --ingress all
```
