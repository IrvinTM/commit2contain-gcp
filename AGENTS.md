# Agent rules

DevSecOps demo on GCP: commit → scan → sign → deploy → detect → contain.

## Stack
- App: Node.js 26, no npm dependencies. Responder: Python 3.13.
  Both use distroless non-root images.
- Infra: Terraform, Google provider
- CI: Cloud Build. Runtime: Cloud Run. Region: us-central1
- Detection: Google SecOps (YARA-L 2.0) and SOAR
- Do not add new services, languages or frameworks without asking.

## Zero secrets
- Never create service account keys. Use attached service accounts,
  impersonation or Workload Identity Federation.
- Never commit real project IDs, billing IDs, emails, tenant IDs or tokens.
  Use placeholders such as `your-project-id`.
- Never read or print `.env`, `*.tfvars` or `*.tfstate`.
- If a secret is committed, stop and say so. It must be revoked,
  not just deleted.

## Security
- Least privilege: no Owner, Editor or project-wide roles if a
  resource-level role works.
- Pin container images by digest and dependencies by exact version.
- Never weaken or skip a gate to make a build pass. Any exception needs
  a written reason next to it.

## Ask first
- `terraform apply` or `destroy`, any deploy, any IAM change
- Running `scripts/attack-sim.sh`
- Anything that touches the SecOps tenant
