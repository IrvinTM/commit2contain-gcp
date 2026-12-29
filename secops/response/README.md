# Detections and SOAR

Two rules watch Cloud Run, and one playbook contains the problem.

## Detections

| Rule | What it catches | Severity |
|---|---|---|
| [Service modified](../rules/cloud_run_service_modified.yaral) | Someone other than the pipeline changed `demo-api` | Medium |
| [Pipeline used outside Google](../rules/pipeline_identity_used_outside_google.yaral) | The pipeline's account may be stolen | High |

The second rule is inspired by the
[Trivy supply chain attack](https://www.microsoft.com/en-us/security/blog/2026/03/24/detecting-investigating-defending-against-trivy-supply-chain-compromise/)
of March 2026,
where an infected scanner stole cloud credentials from CI pipelines.

## Playbook

```mermaid
flowchart TD
  A[Alert] --> B{Which rule?}
  B -->|Pipeline used outside Google| C[Disable the pipeline account]
  B -->|Service modified| D{Analyst: isolate the service?}
  C --> D
  D -->|Yes| E[Block internet access to demo-api]
  D -->|No| F[Investigate and close]
  E --> F
```

- **Disabling the pipeline is automatic.** A false alarm only pauses deploys.
- **Isolating the service needs approval.** A false alarm would be an outage.

Both steps use built-in SecOps actions, with no custom code or service account
keys:

| Step | Integration | Action |
|---|---|---|
| Disable the pipeline | Google Cloud IAM | Disable Service Account |
| Isolate the service | Google Cloud API | Execute HTTP Request (sets ingress to internal) |
