# =============================================================================
# root.hcl — Shared Terragrunt configuration for all GPU lab deployments
#
# Generates:
#   - GCS backend with unique key per workload
#   - Google provider with project, region, and labels
# =============================================================================

locals {
  env_config = read_terragrunt_config(find_in_parent_folders("env.hcl"))

  project_id = local.env_config.locals.project_id
  region     = local.env_config.locals.region
  zone       = local.env_config.locals.zone

  relative_path = path_relative_to_include()
  state_prefix  = "gpu-lab/${local.relative_path}"
}

# -----------------------------------------------------------------------------
# Remote State — GCS
# -----------------------------------------------------------------------------
remote_state {
  backend = "gcs"
  generate = {
    path      = "backend.tf"
    if_exists = "overwrite_terragrunt"
  }
  config = {
    bucket   = "gpu-lab-tfstate-${local.project_id}"
    prefix   = local.state_prefix
    project  = local.project_id
    location = local.region
  }
}

# -----------------------------------------------------------------------------
# Provider — Generated into each workload directory
# -----------------------------------------------------------------------------
generate "provider" {
  path      = "provider.tf"
  if_exists = "overwrite_terragrunt"
  contents  = <<-EOF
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
      project = "${local.project_id}"
      region  = "${local.region}"
      zone    = "${local.zone}"
    }
  EOF
}

# -----------------------------------------------------------------------------
# Common inputs — injected into every workload
#
# Deliberately NOT passing project_id or region. Both reach Terraform
# through the generated provider.tf and the remote_state block above
# (${local.project_id} / ${local.region} interpolated as string
# literals, read from env.hcl's locals), not through the module's
# variable interface. Passing them as inputs here would set
# TF_VAR_project_id / TF_VAR_region on every component, which
# Terraform silently ignores when the matching variables are not
# declared — the operator-facing hazard being an `inputs = {
# project_id = "other-project" }` in a component's terragrunt.hcl
# landing resources in env.hcl's project with no warning. Keep the
# single source of truth env.hcl → generated provider/backend; do
# not reintroduce the parallel variable interface the components
# don't have. Verified with `tflint --enable-rule=
# terraform_unused_declarations` in both components at the time
# this comment was written.
# -----------------------------------------------------------------------------
inputs = {
  zone = local.zone

  # Firewall CIDRs come from env.hcl (which in turn reads env vars).
  # Passing them here means every component below root.hcl inherits
  # them automatically — the previous state left each component's
  # terragrunt.hcl having to remember to pass them, which was the
  # module-fixed-but-not-wired shape that made every apply since
  # 2026-09-12 either fail loud (good) or depend on the operator
  # remembering to set TF_VAR_* (fragile). This closes that gap.
  allowed_ssh_cidrs = local.env_config.locals.allowed_ssh_cidrs
  allowed_app_cidrs = local.env_config.locals.allowed_app_cidrs
}
