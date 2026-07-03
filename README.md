# libvirt VM factory (Terraform)

Declaratively provision KVM/QEMU virtual machines with **libvirt** and Terraform.
Define your VMs in one small file — each gets a static IP, cloud-init, optional
extra disks, and (optionally) a project domain with self-signed TLS.

## Features

- **Single-file IPAM** — declare every VM as `name = { ip, memory, vcpu, ... }`.
- **Static IPs** via cloud-init/netplan (no DHCP dependency).
- **Per-VM sizing** — RAM, vCPU, root disk, and any number of extra data disks.
- **Fully parameterized** — image path, pool path, SSH key, network, and URI all
  live in `config.auto.tfvars`; nothing is hardcoded.
- **Optional domain + TLS** — a project domain (e.g. `web01.homelab`) with a
  self-signed CA and per-VM certs, auto-trusted inside the guests.
- **Guardrails** — validation on RAM/CPU/IP plus subnet-membership preconditions.

## Requirements

- Linux with **libvirt** + **KVM/QEMU** (`qemu:///system`)
- **Terraform** >= 1.8
- An ISO tool for cloud-init: `genisoimage`/`mkisofs` or `xorriso`
- A base cloud image, e.g. Ubuntu Noble:
  `wget https://cloud-images.ubuntu.com/noble/current/noble-server-cloudimg-amd64.img`
- A libvirt network on the subnet you plan to use (the default is usually
  `192.168.122.0/24`; this repo assumes `192.168.127.0/24` — adjust `network_cidr`).

## Quick start

```bash
cp config.auto.tfvars.example config.auto.tfvars   # paths, key, network, domain
cp vms.auto.tfvars.example    vms.auto.tfvars       # your VMs

terraform init
terraform apply

# Wire host name resolution + CA trust (you run this; Terraform never uses sudo):
sudo ./scripts/install-host.sh

ssh ali@192.168.127.2        # or ssh ali@web01.homelab after install-host.sh
```

## Defining VMs — `vms.auto.tfvars`

```hcl
vms = {
  web01 = { ip = "192.168.127.2", memory = 2048, vcpu = 2 }
  db01  = { ip = "192.168.127.10", memory = 4096, vcpu = 4, disk_gb = 40, data_disks = [100, 200] }
}
```

| field        | required | default | notes                                  |
|--------------|----------|---------|----------------------------------------|
| `ip`         | yes      | –       | unique, inside `network_cidr`          |
| `memory`     | yes      | –       | RAM in MB (512–131072)                 |
| `vcpu`       | yes      | –       | whole number, 1–32                     |
| `disk_gb`    | no       | 20      | root disk size in GB                   |
| `data_disks` | no       | `[]`    | list of extra blank disk sizes in GB   |

Secondary disks appear in the guest as `/dev/vdb`, `/dev/vdc`, … **blank** — you
format/mount them yourself (or extend the cloud-init template).

## Global config — `config.auto.tfvars`

| variable          | default          | description                                   |
|-------------------|------------------|-----------------------------------------------|
| `libvirt_uri`     | `qemu:///system` | libvirt connection URI                        |
| `project`         | `homelab`        | name for the CA and generated files           |
| `pool_name`       | `vms`            | storage pool name                             |
| `pool_path`       | –                | host dir backing the pool (absolute)          |
| `base_image_path` | –                | base cloud image qcow2 (absolute)             |
| `vm_user`         | `ubuntu`         | login user created in each VM                 |
| `ssh_public_key`  | –                | key string, or `file("~/.ssh/id_ed25519.pub")`|
| `network_name`    | `default`        | libvirt network to attach to                  |
| `network_cidr`    | –                | e.g. `192.168.127.0/24`                        |
| `gateway`         | first host       | blank = `.1` of the CIDR                       |
| `dns_servers`     | `[gateway]`      | resolver list for guests                       |
| `domain`          | `""`             | project domain; empty = hostnames only        |
| `enable_tls`      | `false`          | generate CA + per-VM certs                     |

## Domain + TLS

With `domain = "homelab"` and `enable_tls = true`:

- `web01` is reachable as `web01.homelab`.
- Terraform builds a **project CA** and a **cert per VM** (SANs: FQDN, hostname, IP).
- Guests trust the CA and receive their cert/key at
  `/etc/ssl/certs/<fqdn>.crt` and `/etc/ssl/private/<fqdn>.key`.
- For your **host**, Terraform writes `generated/<project>-ca.crt` and
  `generated/hosts`; `sudo ./scripts/install-host.sh` adds the `/etc/hosts`
  entries and trusts the CA. Point your web server (nginx/apache) at the cert.

> Certs are self-signed via a private CA: they're "valid" (green padlock) on any
> client that trusts `generated/<project>-ca.crt`.

## Layout

```
provider.tf            providers + libvirt URI
variables.tf           variables + validation
config.auto.tfvars     your global settings   (gitignored)
vms.auto.tfvars        your VM definitions     (gitignored)
main.tf                pool, volumes, cloud-init, domains, host artifacts
tls.tf                 optional CA + per-VM certs
outputs.tf             IPs / FQDNs / file paths
templates/             cloud-init + netplan templates
scripts/install-host.sh host /etc/hosts + CA trust (run manually)
generated/             CA + hosts snippet written by apply (gitignored)
```

## Teardown

```bash
terraform destroy
# Then remove the block marked "# vms-managed" from /etc/hosts if you ran the script.
```

## Troubleshooting

### `Permission denied` opening the disk image (home-directory pools)

```
Could not open '/home/you/.../pool/base.img': Permission denied
```

With `qemu:///system`, each VM's QEMU process runs as the unprivileged
**`libvirt-qemu`** user. If your `pool_path` is under `$HOME`, that user can't
*traverse* your home directory (`/home/you` is typically `drwx--x---`), so it
can't reach the image — even though the file itself is readable.

**Fix (no root needed — you own the dir):** grant only `libvirt-qemu` traverse
(execute) on your home directory with an ACL:

```bash
setfacl -m u:libvirt-qemu:x /home/$USER
```

This is execute-only, so other users still can't list your home. Every deeper
directory in the path must also be traversable (`o+x`); the pool dir and files
are fine by default.

There is usually a **second** wall on Debian/Ubuntu — see AppArmor below.

**Alternative (recommended for shared/production hosts):** put the pool under
`/var/lib/libvirt/images` (allowed by AppArmor and libvirt by default) and avoid
both the traversal ACL *and* the AppArmor edit:

```hcl
# config.auto.tfvars
pool_path       = "/var/lib/libvirt/images"
base_image_path = "/var/lib/libvirt/images/noble-server-cloudimg-amd64.img"
```

(Placing the base image there needs root, but nothing else must be configured.)

### `Permission denied` even though the file is readable (AppArmor)

On Debian/Ubuntu, libvirt confines each QEMU process with **AppArmor**. The
default profile only allows disk images under `/var/lib/libvirt/images/**`, so a
pool under `$HOME` is denied **even when Unix permissions are correct** — the
symptom is an identical `Could not open '...': Permission denied` at QEMU
startup, with `ls`/`getfacl` showing the file is perfectly readable.

The profile includes a local override hook, so you can whitelist your pool
without editing the shipped profile:

```bash
sudo tee /etc/apparmor.d/local/abstractions/libvirt-qemu >/dev/null <<'EOF'
"/home/YOU/path/to/pool/**" rwk,
EOF
sudo systemctl reload apparmor
```

(Or move the pool to `/var/lib/libvirt/images`, or set
`security_driver = "none"` in `/etc/libvirt/qemu.conf` to disable confinement
entirely — least recommended.)

### `domain 'xxx' already exists` after a failed apply

The libvirt provider **defines** a domain and then **starts** it. If the start
fails (e.g. the permission issue above), libvirt keeps the *defined* domain but
Terraform never records it in state — so the next apply reports it already
exists, and `terraform destroy` can't remove it (it's not in state).

Clear the leaked definition(s), then re-apply:

```bash
virsh list --all                 # find the orphaned domain
virsh undefine <name> --nvram    # remove the stale definition
terraform apply
```

Tip: if an apply fails midway, **don't** `terraform destroy` first — fix the
cause and re-run `apply`, so state and libvirt stay in sync.

## Notes

- Terraform **never runs sudo**. Anything needing root on the host is emitted as
  files + `scripts/install-host.sh` for you to run.
- IPs are fully static; make sure they're unique and within `network_cidr`
  (enforced at plan time). Consider disabling DHCP on the libvirt network so
  nothing else hands out addresses in that range.
