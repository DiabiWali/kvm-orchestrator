#!/usr/bin/env bash
set -euo pipefail

BASE_DIR="/var/lib/libvirt/images/tp-kvm"
LOCAL_DIR="$BASE_DIR/local"
ISO_DIR="$BASE_DIR/iso"
IMAGE_URL="https://cloud-images.ubuntu.com/noble/current/noble-server-cloudimg-amd64.img"
CLOUD_IMAGE="$ISO_DIR/ubuntu-24.04-cloudimg-amd64.img"
TEMPLATE_DISK="$LOCAL_DIR/kvm-template.qcow2"
TEMPLATE_SEED="$ISO_DIR/kvm-template-seed.iso"
VM_NAME="kvm-template"

echo "==== Préparation image modèle KVM ===="

mkdir -p "$LOCAL_DIR" "$ISO_DIR"

if [ ! -f "$CLOUD_IMAGE" ]; then
  echo "Téléchargement image Ubuntu Cloud..."
  wget -O "$CLOUD_IMAGE" "$IMAGE_URL"
else
  echo "Image cloud déjà présente : $CLOUD_IMAGE"
fi

if [ ! -f "$TEMPLATE_DISK" ]; then
  echo "Création du disque modèle..."
  cp "$CLOUD_IMAGE" "$TEMPLATE_DISK"
  qemu-img resize "$TEMPLATE_DISK" 8G
else
  echo "Disque modèle déjà présent : $TEMPLATE_DISK"
fi

cat > /tmp/kvm-template-user-data.yml <<'EOF'
#cloud-config
hostname: kvm-template
manage_etc_hosts: true

users:
  - default

package_update: true
packages:
  - qemu-guest-agent
  - cloud-init

runcmd:
  - systemctl enable --now qemu-guest-agent
  - cloud-init clean --logs

power_state:
  mode: poweroff
  timeout: 30
  condition: true
EOF

cat > /tmp/kvm-template-meta-data.yml <<'EOF'
instance-id: kvm-template
local-hostname: kvm-template
EOF

cloud-localds "$TEMPLATE_SEED" /tmp/kvm-template-user-data.yml /tmp/kvm-template-meta-data.yml

if virsh dominfo "$VM_NAME" >/dev/null 2>&1; then
  echo "VM modèle déjà enregistrée : $VM_NAME"
else
  echo "Création de la VM de référence : $VM_NAME"
  virt-install \
    --name "$VM_NAME" \
    --memory 1024 \
    --vcpus 1 \
    --disk path="$TEMPLATE_DISK",format=qcow2,bus=virtio \
    --disk path="$TEMPLATE_SEED",device=cdrom \
    --network network=tp-front,model=virtio \
    --os-variant ubuntu24.04 \
    --import \
    --graphics none \
    --noautoconsole
fi

echo "Attente de l'arrêt automatique de la VM modèle..."
for i in {1..60}; do
  STATE=$(virsh domstate "$VM_NAME" 2>/dev/null || echo "unknown")
  echo "État $VM_NAME : $STATE"
  if [ "$STATE" = "shut off" ]; then
    break
  fi
  sleep 10
done

STATE=$(virsh domstate "$VM_NAME")
if [ "$STATE" != "shut off" ]; then
  echo "La VM modèle n'est pas encore arrêtée. Arrêt forcé propre..."
  virsh shutdown "$VM_NAME" || true
  sleep 20
  virsh destroy "$VM_NAME" 2>/dev/null || true
fi

python3 - <<'PY'
import json
from pathlib import Path

p = Path("/home/ubuntu/kvm-orchestrator/config/inventory.json")
data = json.loads(p.read_text())
data["platform"]["template_created"] = True
data["vms"]["kvm-template"] = {
    "role": "template",
    "state": "shutoff",
    "disk": "/var/lib/libvirt/images/tp-kvm/local/kvm-template.qcow2",
    "networks": ["tp-front"]
}
p.write_text(json.dumps(data, indent=2, ensure_ascii=False))
PY

echo
echo "==== Image modèle prête ===="
virsh list --all
qemu-img info "$TEMPLATE_DISK"
