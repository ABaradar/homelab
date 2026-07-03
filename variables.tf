# ============================================================
# Infrastructure / global settings (set in config.auto.tfvars)
# ============================================================

variable "libvirt_uri" {
  description = "libvirt connection URI."
  type        = string
  default     = "qemu:///system"
}

variable "project" {
  description = "Short project name, used for the CA name and generated files."
  type        = string
  default     = "homelab"
}

variable "pool_name" {
  description = "Name of the libvirt storage pool to create/use."
  type        = string
  default     = "vms"
}

variable "pool_path" {
  description = "Absolute host directory backing the storage pool."
  type        = string

  validation {
    condition     = can(regex("^/", var.pool_path))
    error_message = "pool_path must be an absolute path (start with '/')."
  }
}

variable "base_image_path" {
  description = "Absolute path to the base cloud image (qcow2) to clone VMs from."
  type        = string

  validation {
    condition     = can(regex("^/", var.base_image_path))
    error_message = "base_image_path must be an absolute path (start with '/')."
  }
}

variable "vm_user" {
  description = "Login user created inside every VM."
  type        = string
  default     = "ubuntu"
}

variable "ssh_public_key" {
  description = "SSH public key injected into every VM (the key string, or use file(...) in tfvars)."
  type        = string
}

# ---- Networking ----

variable "network_name" {
  description = "Existing libvirt network to attach VMs to."
  type        = string
  default     = "default"
}

variable "network_cidr" {
  description = "CIDR of the libvirt network, e.g. 192.168.127.0/24."
  type        = string

  validation {
    condition     = can(cidrhost(var.network_cidr, 0))
    error_message = "network_cidr must be valid CIDR notation, e.g. 192.168.127.0/24."
  }
}

variable "gateway" {
  description = "Gateway IP. Empty string = first host address of network_cidr."
  type        = string
  default     = ""
}

variable "dns_servers" {
  description = "DNS servers for guests. Empty list = use the gateway."
  type        = list(string)
  default     = []
}

# ---- Optional project domain + TLS ----

variable "domain" {
  description = "Optional project domain (e.g. 'homelab'). Empty = hostnames only, no FQDN."
  type        = string
  default     = ""
}

variable "enable_tls" {
  description = "Generate a project CA + per-VM certs and install them in guests."
  type        = bool
  default     = false

  validation {
    condition     = !var.enable_tls || var.domain != ""
    error_message = "enable_tls requires a non-empty domain (certs need an FQDN)."
  }
}

# ============================================================
# VM definitions (set in vms.auto.tfvars)
# ============================================================

variable "vms" {
  description = "Map of VMs to create, keyed by hostname. See vms.auto.tfvars."
  type = map(object({
    ip      = string
    memory  = number               # RAM in MB (required, set per VM)
    vcpu    = number               # number of vCPUs (required, set per VM)
    disk_gb = optional(number, 20) # root disk size in GB
    # Extra blank data disks: one list entry per disk = its size in GB.
    data_disks = optional(list(number), [])
  }))

  # RAM must be a sane amount (512 MB .. 128 GB).
  validation {
    condition     = alltrue([for v in var.vms : v.memory >= 512 && v.memory <= 131072])
    error_message = "memory (MB) must be between 512 and 131072 for every VM."
  }

  # vCPU must be a whole number, 1 .. 32.
  validation {
    condition     = alltrue([for v in var.vms : v.vcpu == floor(v.vcpu) && v.vcpu >= 1 && v.vcpu <= 32])
    error_message = "vcpu must be a whole number between 1 and 32 for every VM."
  }

  # Each IP must be syntactically valid IPv4.
  validation {
    condition     = alltrue([for v in var.vms : can(cidrhost("${v.ip}/32", 0))])
    error_message = "Every VM ip must be a valid IPv4 address."
  }

  # No two VMs may share an IP.
  validation {
    condition     = length([for v in var.vms : v.ip]) == length(distinct([for v in var.vms : v.ip]))
    error_message = "Duplicate IP in var.vms: every VM must have a unique IP."
  }
  # NOTE: subnet-membership and gateway-collision are checked in main.tf
  # (preconditions), because those need to compare against network_cidr.
}
