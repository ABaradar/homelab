# ============================================================
# Derived values
# ============================================================
locals {
  prefix  = tonumber(split("/", var.network_cidr)[1])
  gateway = var.gateway != "" ? var.gateway : cidrhost(var.network_cidr, 1)
  dns     = length(var.dns_servers) > 0 ? var.dns_servers : [local.gateway]

  # hostname -> FQDN (falls back to bare hostname when no domain set)
  fqdn = {
    for name, _ in var.vms :
    name => var.domain != "" ? "${name}.${var.domain}" : name
  }

  # /etc/hosts block shared by host and guests
  hosts_lines = [for name, cfg in var.vms : "${cfg.ip} ${local.fqdn[name]} ${name}"]
  hosts_block = join("\n", local.hosts_lines)

  # Flatten every VM's data_disks into a single map keyed "<vm>-<index>".
  data_disks = merge([
    for vm_name, cfg in var.vms : {
      for idx, size in cfg.data_disks :
      "${vm_name}-${idx}" => { vm = vm_name, index = idx, size_gb = size }
    }
  ]...)
}

# ============================================================
# Storage
# ============================================================
resource "libvirt_pool" "vms" {
  name = var.pool_name
  type = "dir"
  target {
    path = var.pool_path
  }
}

resource "libvirt_volume" "base" {
  name   = basename(var.base_image_path)
  pool   = libvirt_pool.vms.name
  source = var.base_image_path
  format = "qcow2"
}

resource "libvirt_volume" "disk" {
  for_each = var.vms

  name           = "${each.key}.qcow2"
  pool           = libvirt_pool.vms.name
  base_volume_id = libvirt_volume.base.id
  size           = each.value.disk_gb * 1024 * 1024 * 1024
  format         = "qcow2"
}

# Blank secondary disks (no base image), one per data_disks entry.
resource "libvirt_volume" "data" {
  for_each = local.data_disks

  name   = "${each.value.vm}-data${each.value.index}.qcow2"
  pool   = libvirt_pool.vms.name
  size   = each.value.size_gb * 1024 * 1024 * 1024
  format = "qcow2"
}

# ============================================================
# Cloud-init
# ============================================================
resource "libvirt_cloudinit_disk" "init" {
  for_each = var.vms

  name = "${each.key}-cloudinit.iso"
  pool = libvirt_pool.vms.name

  user_data = templatefile("${path.module}/templates/cloud_init.cfg.tftpl", {
    hostname    = each.key
    fqdn        = local.fqdn[each.key]
    vm_user     = var.vm_user
    ssh_key     = var.ssh_public_key
    hosts_block = local.hosts_block
    tls_enabled = var.enable_tls
    project     = var.project
    ca_cert     = var.enable_tls ? tls_self_signed_cert.ca[0].cert_pem : ""
    server_cert = var.enable_tls ? tls_locally_signed_cert.vm[each.key].cert_pem : ""
    server_key  = var.enable_tls ? tls_private_key.vm[each.key].private_key_pem : ""
  })

  network_config = templatefile("${path.module}/templates/network_config.tftpl", {
    ip      = each.value.ip
    prefix  = local.prefix
    gateway = local.gateway
    dns     = join(", ", local.dns)
  })
}

# ============================================================
# Domains
# ============================================================
resource "libvirt_domain" "vm" {
  for_each = var.vms

  name   = each.key
  memory = each.value.memory
  vcpu   = each.value.vcpu

  cloudinit = libvirt_cloudinit_disk.init[each.key].id

  network_interface {
    network_name = var.network_name
    # IP is set inside the guest via cloud-init (static). No DHCP lease to wait for.
    wait_for_lease = false
  }

  disk {
    volume_id = libvirt_volume.disk[each.key].id
  }

  # Attach any secondary disks belonging to this VM.
  dynamic "disk" {
    for_each = { for k, d in local.data_disks : k => d if d.vm == each.key }
    content {
      volume_id = libvirt_volume.data[disk.key].id
    }
  }

  console {
    type        = "pty"
    target_type = "serial"
    target_port = "0"
  }

  graphics {
    type        = "spice"
    listen_type = "address"
    autoport    = true
  }

  lifecycle {
    precondition {
      condition     = cidrhost("${each.value.ip}/${local.prefix}", 0) == cidrhost(var.network_cidr, 0)
      error_message = "VM '${each.key}' ip ${each.value.ip} is outside network_cidr ${var.network_cidr}."
    }
    precondition {
      condition     = each.value.ip != local.gateway
      error_message = "VM '${each.key}' ip ${each.value.ip} collides with the gateway ${local.gateway}."
    }
  }
}

# ============================================================
# Host-side artifacts (you apply these yourself, no root needed from Terraform)
#   generated/hosts        -> /etc/hosts snippet
#   generated/<project>-ca.crt -> CA to trust on the host
# Run scripts/install-host.sh to install them.
# ============================================================
resource "local_file" "hosts_snippet" {
  filename        = "${path.module}/generated/hosts"
  file_permission = "0644"
  content         = "# ${var.project}-managed (terraform)\n${local.hosts_block}\n"
}

resource "local_file" "ca_cert" {
  count           = var.enable_tls ? 1 : 0
  filename        = "${path.module}/generated/${var.project}-ca.crt"
  file_permission = "0644"
  content         = tls_self_signed_cert.ca[0].cert_pem
}
