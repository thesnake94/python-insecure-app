# TP statique uniquement : aucun terraform apply n'est execute.
terraform {
  required_version = ">= 1.5.0"
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 5.0"
    }
  }
}

provider "google" {
  project = "esiea-python-insecure-app"
  region  = "europe-west1"
}

resource "google_storage_bucket" "app_uploads" {
  name     = "esiea-python-insecure-app-uploads"
  location = "EU"
  # checkov:skip=CKV_GCP_62:Exception TP uniquement - aucun bucket deploye ni trafic reel; logs d'acces non configures. Responsable: thesnake94; expiration: 2027-01-11; revue requise avant tout deploiement, aucune approbation AppSec revendiquee.
  force_destroy               = false
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  versioning {
    enabled = true
  }
}

resource "google_service_account" "app" {
  account_id   = "python-app-sa"
  display_name = "Compte de service dedie a Python Insecure App"
}

resource "google_storage_bucket_iam_member" "app_sa_access" {
  bucket = google_storage_bucket.app_uploads.name
  role   = "roles/storage.objectViewer"
  member = "serviceAccount:${google_service_account.app.email}"
}

resource "google_compute_network" "app" {
  name                    = "python-app-vpc"
  auto_create_subnetworks = false
}

# Plage privee et connexion reservees a Cloud SQL (Private Service Access).
resource "google_compute_global_address" "sql_private_range" {
  name          = "python-app-sql-private-range"
  purpose       = "VPC_PEERING"
  address_type  = "INTERNAL"
  prefix_length = 16
  network       = google_compute_network.app.id
}

resource "google_service_networking_connection" "sql" {
  network                 = google_compute_network.app.id
  service                 = "servicenetworking.googleapis.com"
  reserved_peering_ranges = [google_compute_global_address.sql_private_range.name]
}

resource "google_compute_firewall" "allow_ssh_iap" {
  name        = "python-app-allow-ssh-iap"
  network     = google_compute_network.app.name
  target_tags = ["iap-ssh"]
  allow {
    protocol = "tcp"
    ports    = ["22"]
  }
  source_ranges = ["35.235.240.0/20"]
}

resource "google_sql_database_instance" "app_db" {
  # checkov:skip=CKV_GCP_79:Exception TP uniquement - conservation de PostgreSQL 15 pour reproduire le sujet; migration majeure hors exercice. Responsable: thesnake94; expiration: 2027-01-11; revue de compatibilite et approbation requises avant production.
  name                = "python-app-postgres-prod"
  database_version    = "POSTGRES_15"
  region              = "europe-west1"
  deletion_protection = true
  depends_on          = [google_service_networking_connection.sql]
  settings {
    tier = "db-f1-micro"
    ip_configuration {
      ipv4_enabled    = false
      private_network = google_compute_network.app.id
      require_ssl     = true
    }
    backup_configuration {
      enabled                        = true
      point_in_time_recovery_enabled = true
    }
    database_flags {
      name  = "log_checkpoints"
      value = "on"
    }
    database_flags {
      name  = "log_connections"
      value = "on"
    }
    database_flags {
      name  = "log_disconnections"
      value = "on"
    }
    database_flags {
      name  = "log_lock_waits"
      value = "on"
    }
    database_flags {
      name  = "log_hostname"
      value = "on"
    }
    database_flags {
      name  = "log_duration"
      value = "on"
    }
    database_flags {
      name  = "log_min_duration_statement"
      value = "-1"
    }
    database_flags {
      name  = "log_min_error_statement"
      value = "error"
    }
    database_flags {
      name  = "log_error_verbosity"
      value = "default"
    }
    database_flags {
      name  = "log_statement"
      value = "ddl"
    }
    database_flags {
      name  = "cloudsql.enable_pgaudit"
      value = "on"
    }
  }
}
