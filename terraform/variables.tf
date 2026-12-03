############################################
# Project & governance
############################################
variable "project_id" {
  description = "ID of the GCP project. Created by Terraform when create_project = true."
  type        = string
}

variable "create_project" {
  description = "Create the project (true) or use an existing one (false)."
  type        = bool
  default     = true
}

variable "billing_account" {
  description = "Billing account ID (XXXXXX-XXXXXX-XXXXXX). Required when create_project = true."
  type        = string
  default     = ""
}

variable "folder_id" {
  description = "Optional folder (folders/123) to place the project in. Personal/free-trial accounts have no organization, so leave empty."
  type        = string
  default     = ""
}

variable "org_id" {
  description = "Optional organization ID. Ignored when folder_id is set."
  type        = string
  default     = ""
}

variable "labels" {
  description = "Labels applied to the project and resources."
  type        = map(string)
  default = {
    environment = "assessment"
    owner       = "platform-team"
    managed-by  = "terraform"
  }
}

############################################
# IAM personas (Dev / Ops / SRE). Use "user:you@gmail.com" or "group:..."
############################################
variable "dev_members" {
  type    = list(string)
  default = []
}

variable "ops_members" {
  type    = list(string)
  default = []
}

variable "sre_members" {
  type    = list(string)
  default = []
}

############################################
# Regions & networking
############################################
variable "primary_region" {
  type    = string
  default = "us-central1"
}

variable "secondary_region" {
  type    = string
  default = "us-east1"
}

variable "zonal_clusters" {
  description = "true = zonal clusters (cheaper, fewer nodes). false = regional control plane and nodes in 3 zones."
  type        = bool
  default     = true
}

variable "master_authorized_cidr" {
  description = "CIDR allowed to reach the GKE control plane. Tighten to your IP/32 (or Cloud Shell) when you can."
  type        = string
  default     = "0.0.0.0/0"
}

############################################
# Node pools
############################################
variable "machine_type" {
  type    = string
  default = "e2-medium"
}

variable "node_min" {
  type    = number
  default = 1
}

variable "node_max" {
  type    = number
  default = 3
}

variable "node_initial" {
  type    = number
  default = 2
}

variable "create_system_pool" {
  description = "Separate node pool for system workloads (ingress, mesh). Off by default to save credits."
  type        = bool
  default     = false
}

############################################
# Edge / DNS
############################################
variable "domain_name" {
  description = "Optional domain you own (e.g. yourapp.com). When set, a Cloud DNS zone, A record and Google-managed certificate are created."
  type        = string
  default     = ""
}

variable "alert_email" {
  description = "Optional e-mail for uptime alerts."
  type        = string
  default     = ""
}

variable "log_retention_days" {
  description = "Partition expiration for log tables in BigQuery."
  type        = number
  default     = 30
}
