#!/usr/bin/env bash
set -euo pipefail

BASE_DIR="/var/lib/libvirt/images/tp-kvm"
LOCAL_DIR="$BASE_DIR/local"
ISO_DIR="$BASE_DIR/iso"
TEMPLATE_DISK="$LOCAL_DIR/kvm-template.qcow2"

create_web_vm() {
  local VM_NAME="$1"
  local DISK="$LOCAL_DIR/$VM_NAME.qcow2"
  local SEED="$ISO_DIR/$VM_NAME-seed.iso"

  echo
  echo "==== Création du clone web : $VM_NAME ===="

  if virsh dominfo "$VM_NAME" >/dev/null 2>&1; then
    echo "VM déjà existante : $VM_NAME"
    return 0
  fi

  if [ ! -f "$DISK" ]; then
    qemu-img create -f qcow2 -F qcow2 -b "$TEMPLATE_DISK" "$DISK" 8G
  fi

  cat > "/tmp/$VM_NAME-user-data.yml" <<EOF
#cloud-config
hostname: $VM_NAME
manage_etc_hosts: true

users:
  - default

ssh_pwauth: true
chpasswd:
  expire: false
  users:
    - name: ubuntu
      password: ubuntu
      type: text

package_update: false
packages:
  - nginx
  - qemu-guest-agent
  - curl

write_files:
  - path: /var/www/html/index.html
    permissions: '0644'
    content: |
      <html>
        <head><title>$VM_NAME</title></head>
        <body>
          <h1>$VM_NAME</h1>
          <p>Serveur web déployé automatiquement par le mini orchestrateur KVM.</p>
          <p>Role: backend web</p>
        </body>
      </html>

runcmd:
  - systemctl enable --now qemu-guest-agent
  - systemctl enable --now nginx
EOF

  cat > "/tmp/$VM_NAME-meta-data.yml" <<EOF
instance-id: $VM_NAME
local-hostname: $VM_NAME
EOF

  cloud-localds "$SEED" "/tmp/$VM_NAME-user-data.yml" "/tmp/$VM_NAME-meta-data.yml"

  virt-install \
    --name "$VM_NAME" \
    --memory 768 \
    --vcpus 1 \
    --disk path="$DISK",format=qcow2,bus=virtio \
    --disk path="$SEED",device=cdrom \
    --network network=tp-front,model=virtio \
    --network network=tp-app,model=virtio \
    --os-variant ubuntu24.04 \
    --import \
    --graphics none \
    --noautoconsole

  echo "Clone créé : $VM_NAME"
}

create_web_vm "web-01"
create_web_vm "web-02"

echo
echo "==== Attente DHCP des VM web ===="
sleep 20

for VM in web-01 web-02; do
  echo
  echo "---- $VM ----"
  virsh domstate "$VM"
  virsh domiflist "$VM"
  virsh domifaddr "$VM" --source lease || true
done

python3 - <<'PY'
import json
from pathlib import Path

p = Path("/home/ubuntu/kvm-orchestrator/config/inventory.json")
data = json.loads(p.read_text())

for vm in ["web-01", "web-02"]:
    data["vms"][vm] = {
        "role": "web",
        "state": "running",
        "disk": f"/var/lib/libvirt/images/tp-kvm/local/{vm}.qcow2",
        "networks": ["tp-front", "tp-app"]
    }

data["load_balancer"]["backends"] = ["web-01", "web-02"]
data["platform"]["expected_web_instances"] = 2

p.write_text(json.dumps(data, indent=2, ensure_ascii=False))
PY

echo
echo "==== VM actives ===="
virsh list --all
