terraform {
  required_version = ">= 1.5.0"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = ">= 6.0, < 8.0"
    }
    google-beta = {
      source  = "hashicorp/google-beta"
      version = ">= 6.0, < 8.0"
    }
    random = {
      source  = "hashicorp/random"
      version = ">= 3.5"
    }
  }

  # Optional: keep state in GCS once the project exists.
  # 1) gsutil mb -l US gs://<project-id>-tfstate
  # 2) uncomment and run `terraform init -migrate-state`
  # backend "gcs" {
  #   bucket = "<project-id>-tfstate"
  #   prefix = "gke-multicluster"
  # }
}

provider "google" {
  region = var.primary_region
}

provider "google-beta" {
  region = var.primary_region
}
