variable "project_id" {
  description = "Google Cloud project to deploy into"
  type        = string
}

variable "region" {
  description = "Region for all resources"
  type        = string
  default     = "us-central1"
}

variable "allow_public_access" {
  description = "Let anyone on the internet call the demo API"
  type        = bool
  default     = false
}

variable "github_repository" {
  description = "Cloud Build 2nd gen repository that triggers the pipeline. Leave null until GitHub is connected; no trigger is created."
  type        = string
  default     = null

  validation {
    condition     = var.github_repository == null || can(regex("^projects/[^/]+/locations/[^/]+/connections/[^/]+/repositories/[^/]+$", var.github_repository))
    error_message = "Use projects/PROJECT/locations/REGION/connections/CONNECTION/repositories/REPOSITORY."
  }
}
