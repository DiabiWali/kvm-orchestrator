#!/usr/bin/env bash
set -euo pipefail

BASE_DIR="/var/lib/libvirt/images/tp-kvm"
LOCAL_DIR="$BASE_DIR/local"
ISO_DIR="$BASE_DIR/iso"
TEMPLATE_DISK="$LOCAL_DIR/kvm-template.qcow2"

delete_vm() {
  local VM="$1"

  echo "Nettoyage éventuel de $VM..."

  if virsh dominfo "$VM" >/dev/null 2>&1; then
    virsh destroy "$VM" >/dev/null 2>&1 || true
    virsh undefine "$VM" --nvram >/dev/null 2>&1 || virsh undefine "$VM" >/dev/null 2>&1 || true
  fi

  rm -f "$LOCAL_DIR/$VM.qcow2"
  rm -f "$ISO_DIR/$VM-seed.iso"
}

create_web_vm() {
  local VM_NAME="$1"
  local FRONT_IP="$2"
  local APP_IP="$3"
  local FRONT_MAC="$4"
  local APP_MAC="$5"

  local DISK="$LOCAL_DIR/$VM_NAME.qcow2"
  local SEED="$ISO_DIR/$VM_NAME-seed.iso"
  local USER_DATA="/tmp/$VM_NAME-user-data.yml"
  local META_DATA="/tmp/$VM_NAME-meta-data.yml"
  local NETWORK_CONFIG="/tmp/$VM_NAME-network-config.yml"

  echo
  echo "==== Création de $VM_NAME ===="
  echo "Front : $FRONT_IP"
  echo "App   : $APP_IP"

  qemu-img create -f qcow2 -F qcow2 -b "$TEMPLATE_DISK" "$DISK" 8G

  cat > "$USER_DATA" <<EOF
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
        <head>
          <title>$VM_NAME</title>
        </head>
        <body>
          <h1>$VM_NAME</h1>
          <p>Serveur web déployé automatiquement par le mini orchestrateur KVM.</p>
          <p>IP frontale : $FRONT_IP</p>
          <p>IP applicative : $APP_IP</p>
        </body>
      </html>

bootcmd:
  - rm -f /etc/machine-id
  - systemd-machine-id-setup

runcmd:
  - systemctl enable --now qemu-guest-agent
  - systemctl enable --now nginx
  - systemctl restart nginx
EOF

  cat > "$META_DATA" <<EOF
instance-id: $VM_NAME-$(date +%s)
local-hostname: $VM_NAME
EOF

  cat > "$NETWORK_CONFIG" <<EOF
version: 2
ethernets:
  front0:
    match:
      macaddress: "$FRONT_MAC"
    set-name: front0
    dhcp4: false
    addresses:
      - $FRONT_IP/24
    routes:
      - to: default
        via: 10.10.10.1
    nameservers:
      addresses:
        - 1.1.1.1
        - 8.8.8.8
  app0:
    match:
      macaddress: "$APP_MAC"
    set-name: app0
    dhcp4: false
    addresses:
      - $APP_IP/24
EOF

  cloud-localds --network-config="$NETWORK_CONFIG" "$SEED" "$USER_DATA" "$META_DATA"

  virt-install \
    --name "$VM_NAME" \
    --memory 768 \
    --vcpus 1 \
    --disk path="$DISK",format=qcow2,bus=virtio \
    --disk path="$SEED",device=cdrom \
    --network network=tp-front,model=virtio,mac="$FRONT_MAC" \
    --network network=tp-app,model=virtio,mac="$APP_MAC" \
    --os-variant ubuntu24.04 \
    --import \
    --graphics none \
    --noautoconsole

  echo "$VM_NAME créé."
}

mkdir -p "$LOCAL_DIR" "$ISO_DIR"

delete_vm "web-01"
delete_vm "web-02"

create_web_vm "web-01" "10.10.10.101" "10.10.20.101" "52:54:00:10:00:11" "52:54:00:20:00:11"
create_web_vm "web-02" "10.10.10.102" "10.10.20.102" "52:54:00:10:00:12" "52:54:00:20:00:12"

echo
echo "Attente du démarrage cloud-init..."
sleep 60

echo
echo "==== État VM ===="
virsh list --all

echo
echo "==== Interfaces ===="
virsh domiflist web-01
virsh domiflist web-02

echo
echo "==== Tests réseau depuis l'hôte KVM ===="
ping -c 2 10.10.10.101 || true
ping -c 2 10.10.10.102 || true

echo
echo "==== Tests HTTP ===="
curl -s --max-time 5 http://10.10.10.101 | grep -E "web-01|Serveur web" || true
curl -s --max-time 5 http://10.10.10.102 | grep -E "web-02|Serveur web" || true

python3 - <<'PY'
import json
from pathlib import Path

p = Path("/home/ubuntu/kvm-orchestrator/config/inventory.json")
data = json.loads(p.read_text())

data["vms"]["web-01"] = {
    "role": "web",
    "state": "running",
    "front_ip": "10.10.10.101",
    "app_ip": "10.10.20.101",
    "disk": "/var/lib/libvirt/images/tp-kvm/local/web-01.qcow2",
    "networks": ["tp-front", "tp-app"]
}

data["vms"]["web-02"] = {
    "role": "web",
    "state": "running",
    "front_ip": "10.10.10.102",
    "app_ip": "10.10.20.102",
    "disk": "/var/lib/libvirt/images/tp-kvm/local/web-02.qcow2",
    "networks": ["tp-front", "tp-app"]
}

data["load_balancer"]["backends"] = ["web-01", "web-02"]
data["platform"]["expected_web_instances"] = 2

p.write_text(json.dumps(data, indent=2, ensure_ascii=False))
PY

echo
echo "Clones web recréés avec IP fixes."
