# commit2contain-gcp

I built this project to follow a change on Google Cloud from commit to incident
response. Only images that were scanned and signed can run, and changes that
bypass the pipeline are detected in Google SecOps.

```mermaid
flowchart TD
  subgraph Build["Build: Cloud Build"]
    A[Push to main] --> B[Scan code and config]
    B --> C[Test and build]
    C --> D[Scan image]
    D --> E[Sign with Cloud KMS]
  end
  E --> F{Binary Authorization: signed?}
  F -->|Yes| G[Cloud Run]
  F -->|No| H[Refused]
  subgraph Respond["Detect: Google SecOps"]
    J[Two detection rules] --> K[Playbook design]
  end
  G --> I[Audit logs]
  H --> I
  I --> J
```

## How I built it

**1. The app.** A small Node.js API with no npm dependencies, in a distroless
image that has no shell and runs as a non-root user. The app is simple on
purpose, because the security around it is the point.

**2. The infrastructure.** Terraform creates the resources in this project: Cloud
Run, the image registry, the signing key, the deploy policy, the log export, the
build trigger and a budget alert. Each service account only gets the access it
needs, and none of them has a key.

**3. The pipeline.** Every push to `main` runs these steps, and any failure stops
the build:

| Step | What it checks or does | Tool |
|---|---|---|
| Secrets | Passwords or tokens in the files | Gitleaks |
| Code | Insecure code | Semgrep |
| Config | Insecure Terraform or Dockerfile settings | Checkov |
| Test and build | Runs the tests, then builds the image | Node.js, Docker |
| Image | Serious vulnerabilities that already have a fix | Trivy |
| Sign | Signs the exact image that passed | Cloud KMS |
| Deploy | Updates Cloud Run with that image | gcloud |

The tools are pinned by digest, so a moved tag cannot change what runs. Gitleaks
also runs before each commit on my machine.

**4. The deploy gate.** Binary Authorization makes Cloud Run refuse any image
without the pipeline's signature. I tested it by deploying a public `nginx`
image, and it was refused.

**5. The logs.** Changes to Cloud Run, permissions and the deploy policy go from
Cloud Logging to Pub/Sub, then to a bucket that SecOps reads through a
[feed](secops/feed/README.md), with no API keys.

**6. The detections.** Two YARA-L rules cover different attacks:

- [Service modified](secops/rules/cloud_run_service_modified.yaral): someone
  changed the service without using the pipeline.
- [Pipeline used outside Google](secops/rules/pipeline_identity_used_outside_google.yaral):
  the pipeline's account appeared on another network, so its token may be stolen.
  Inspired by the [Trivy supply chain attack](https://www.microsoft.com/en-us/security/blog/2026/03/24/detecting-investigating-defending-against-trivy-supply-chain-compromise/)
  of March 2026.

I also designed a [response playbook](secops/response/README.md) that disables
the pipeline account or isolates the service.

## Problems I ran into

- **A scanner that missed real bugs.** I planted insecure code to test the gates,
  and my first Semgrep rules did not find it. I changed the rules and tested
  again. 
- **The first deploy needs an image that does not exist yet.** Terraform creates
  Cloud Run before the pipeline has built anything. I start with a placeholder
  image, and its exact digest is the only exception in the signing policy.
- **Terraform and the pipeline both wanted to control the image.** Terraform now
  ignores the image and manages everything else.
- **Terraform lost track of a resource.** The first run failed while the Google
  APIs were still being enabled, and the next one said the key ring already
  existed. I fixed it with `terraform import`. 

## What could be improved

- **Match deploys to builds.** Alert when the pipeline account deploys and no
  build was running. This would catch a stolen token used from inside Google's
  network, which the current rule misses.
- **Separate build and signing.** One account scans, builds, signs and deploys.
  Splitting it would limit what a malicious build tool could do.
- **Use a data table for approved accounts.** The rules name them directly, which
  works for one pipeline but not for many.
- **Cover more changes.** The first rule only watches updates to one service, not
  new services, deletions or permission changes.
  
## Where things are

| Folder | Contents |
|---|---|
| [`app/`](app) | Node.js API with no npm dependencies |
| [`ci/`](ci/cloudbuild.yaml) | Cloud Build pipeline |
| [`infra/`](infra) | Terraform for all the Google Cloud resources |
| [`secops/`](secops) | Log filter, detection rules and feed configuration |
| [`secops/feed/`](secops/feed/README.md) | SecOps feed configuration |
| [`secops/response/`](secops/response/README.md) | Detections and playbook design |
