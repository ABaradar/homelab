output "vms" {
  description = "Name, FQDN and IP for each VM."
  value = {
    for name, cfg in var.vms : name => {
      ip   = cfg.ip
      fqdn = local.fqdn[name]
    }
  }
}

output "hosts_file" {
  description = "Path to the generated /etc/hosts snippet."
  value       = local_file.hosts_snippet.filename
}

output "ca_cert_file" {
  description = "Path to the generated project CA (trust this on clients)."
  value       = var.enable_tls ? local_file.ca_cert[0].filename : null
}

output "next_steps" {
  description = "How to wire up host resolution + TLS trust."
  value       = "Run: ./scripts/install-host.sh   (adds /etc/hosts entries${var.enable_tls ? " and trusts the CA" : ""})"
}
