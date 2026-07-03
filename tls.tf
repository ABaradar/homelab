# ============================================================
# Optional self-signed PKI: one project CA + a server cert per VM.
# Certs are "valid" in browsers/clients once the CA is trusted
# (guests trust it automatically; install it on the host via
# scripts/install-host.sh). Only created when enable_tls = true.
# ============================================================

# ---- Project CA ----
resource "tls_private_key" "ca" {
  count     = var.enable_tls ? 1 : 0
  algorithm = "RSA"
  rsa_bits  = 4096
}

resource "tls_self_signed_cert" "ca" {
  count           = var.enable_tls ? 1 : 0
  private_key_pem = tls_private_key.ca[0].private_key_pem

  is_ca_certificate     = true
  validity_period_hours = 87600 # 10 years

  subject {
    common_name  = "${var.project} CA"
    organization = var.project
  }

  allowed_uses = ["cert_signing", "crl_signing", "digital_signature"]
}

# ---- Per-VM server cert ----
resource "tls_private_key" "vm" {
  for_each  = var.enable_tls ? var.vms : {}
  algorithm = "RSA"
  rsa_bits  = 2048
}

resource "tls_cert_request" "vm" {
  for_each        = var.enable_tls ? var.vms : {}
  private_key_pem = tls_private_key.vm[each.key].private_key_pem

  subject {
    common_name  = local.fqdn[each.key]
    organization = var.project
  }

  dns_names    = distinct([local.fqdn[each.key], each.key])
  ip_addresses = [each.value.ip]
}

resource "tls_locally_signed_cert" "vm" {
  for_each         = var.enable_tls ? var.vms : {}
  cert_request_pem = tls_cert_request.vm[each.key].cert_request_pem

  ca_private_key_pem    = tls_private_key.ca[0].private_key_pem
  ca_cert_pem           = tls_self_signed_cert.ca[0].cert_pem
  validity_period_hours = 8760 # 1 year

  allowed_uses = ["server_auth", "digital_signature", "key_encipherment"]
}
