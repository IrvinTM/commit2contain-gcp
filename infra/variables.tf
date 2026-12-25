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

variable "billing_account_id" {
  description = "Billing account for the budget alert. Leave null to skip the budget."
  type        = string
  default     = null

  validation {
    condition     = var.billing_account_id == null || can(regex("^[0-9A-F]{6}-[0-9A-F]{6}-[0-9A-F]{6}$", var.billing_account_id))
    error_message = "Use the format XXXXXX-XXXXXX-XXXXXX."
  }
}

variable "monthly_budget" {
  description = "Monthly budget for this project, in whole units of the billing account's currency"
  type        = number
  default     = 50

  validation {
    condition     = var.monthly_budget >= 1 && floor(var.monthly_budget) == var.monthly_budget
    error_message = "Use a whole number of 1 or more."
  }
}

variable "secops_service_account" {
  description = "Email of the service account shown by the SecOps feed. Leave null until you create the feed."
  type        = string
  default     = null

  validation {
    condition     = var.secops_service_account == null || can(regex("^[^@: ]+@[^@: ]+\\.gserviceaccount\\.com$", var.secops_service_account))
    error_message = "Use only the email, ending in .gserviceaccount.com."
  }
}
