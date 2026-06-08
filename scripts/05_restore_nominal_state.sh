#!/usr/bin/env bash
set -euo pipefail

BASE_DIR="/var/lib/libvirt/images/tp-kvm"
LOCAL_DIR="$BASE_DIR/local"
ISO_DIR="$BASE_DIR/iso"
TEMPLATE_DISK="$LOCAL_DIR/kvm-template.qcow2"

declare -A FRONT_IP=(
  ["web-01"]="10.10.10.101"
  ["web-02"]="10.10.10.102"
)

declare -A APP_IP=(
  ["web-01"]="10.10.20.101"
  ["web-02"]="10.10.20.102"
)

declare -A FRONT_MAC=(
  ["web-01"]="52:54:00:10:00:11"
  ["web-02"]="52:54:00:10:00:12"
)

declare -A APP_MAC=(
  ["web-01"]="52:54:00:20:00:11"
  ["web-02"]="52:54:00:20:00:12"
)

EXPECTED_WEB=("web-01" "web-02")

vm_exists() {
  virsh dominfo "$1" >/dev/null 2>&1
}

delete_vm() {
  local VM="$1"

  echo "Nettoyage de $VM..."

  if vm_exists "$VM"; then
    virsh destroy "$VM" >/dev/null 2>&1 || true
    virsh undefine "$VM" --nvram >/dev/null 2>&1 || virsh undefine "$VM" >/dev/null 2>&1 || true
  fi

  rm -f "$LOCAL_DIR/$VM.qcow2"
  rm -f "$ISO_DIR/$VM-seed.iso"
}

create_web_vm() {
  local VM_NAME="$1"
  local DISK="$LOCAL_DIR/$VM_NAME.qcow2"
  local SEED="$ISO_DIR/$VM_NAME-seed.iso"
  local USER_DATA="/tmp/$VM_NAME-user-data.yml"
  local META_DATA="/tmp/$VM_NAME-meta-data.yml"
  local NETWORK_CONFIG="/tmp/$VM_NAME-network-config.yml"

  echo
  echo "==== Recréation de $VM_NAME depuis le modèle ===="
  echo "IP frontale   : ${FRONT_IP[$VM_NAME]}"
  echo "IP applicative: ${APP_IP[$VM_NAME]}"

  if [ ! -f "$TEMPLATE_DISK" ]; then
    echo "ERREUR : disque modèle introuvable : $TEMPLATE_DISK"
    exit 1
  fi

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
          <p>Serveur web recréé automatiquement par la fonction de remédiation.</p>
          <p>IP frontale : ${FRONT_IP[$VM_NAME]}</p>
          <p>IP applicative : ${APP_IP[$VM_NAME]}</p>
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
      macaddress: "${FRONT_MAC[$VM_NAME]}"
    set-name: front0
    dhcp4: false
    addresses:
      - ${FRONT_IP[$VM_NAME]}/24
    routes:
      - to: default
        via: 10.10.10.1
    nameservers:
      addresses:
        - 1.1.1.1
        - 8.8.8.8
  app0:
    match:
      macaddress: "${APP_MAC[$VM_NAME]}"
    set-name: app0
    dhcp4: false
    addresses:
      - ${APP_IP[$VM_NAME]}/24
EOF

  cloud-localds --network-config="$NETWORK_CONFIG" "$SEED" "$USER_DATA" "$META_DATA"

  virt-install \
    --name "$VM_NAME" \
    --memory 768 \
    --vcpus 1 \
    --disk path="$DISK",format=qcow2,bus=virtio \
    --disk path="$SEED",device=cdrom \
    --network network=tp-front,model=virtio,mac="${FRONT_MAC[$VM_NAME]}" \
    --network network=tp-app,model=virtio,mac="${APP_MAC[$VM_NAME]}" \
    --os-variant ubuntu24.04 \
    --import \
    --graphics none \
    --noautoconsole
}

wait_http() {
  local VM="$1"
  local IP="${FRONT_IP[$VM]}"

  echo "Attente HTTP pour $VM ($IP)..."

  for i in {1..30}; do
    if ping -c 1 -W 1 "$IP" >/dev/null 2>&1 && curl -s --max-time 3 "http://$IP" | grep -q "$VM"; then
      echo "$VM opérationnelle."
      return 0
    fi
    sleep 5
  done

  echo "$VM ne répond pas correctement."
  return 1
}

ensure_web_vm() {
  local VM="$1"

  echo
  echo "==== Contrôle de $VM ===="

  if vm_exists "$VM"; then
    STATE=$(virsh domstate "$VM" 2>/dev/null || echo "unknown")
    echo "État actuel : $STATE"

    if [ "$STATE" != "running" ]; then
      echo "$VM existe mais n'est pas démarrée. Démarrage..."
      virsh start "$VM"
    fi
  else
    echo "$VM est absente. Recréation depuis le modèle."
    create_web_vm "$VM"
  fi

  if ! wait_http "$VM"; then
    echo "$VM semble cassée. Recréation complète..."
    delete_vm "$VM"
    create_web_vm "$VM"
    wait_http "$VM"
  fi
}

configure_haproxy() {
  echo
  echo "==== Réinscription des backends dans HAProxy ===="

  sudo tee /etc/haproxy/haproxy.cfg >/dev/null <<'EOF'
global
    log /dev/log local0
    log /dev/log local1 notice
    chroot /var/lib/haproxy
    stats socket /run/haproxy/admin.sock mode 660 level admin expose-fd listeners
    stats timeout 30s
    user haproxy
    group haproxy
    daemon

defaults
    log global
    mode http
    option httplog
    option dontlognull
    timeout connect 5s
    timeout client 30s
    timeout server 30s

frontend kvm_web_front
    bind 0.0.0.0:8080
    default_backend kvm_web_backends

backend kvm_web_backends
    balance roundrobin
    option httpchk GET /
    http-check expect status 200
    server web-01 10.10.10.101:80 check
    server web-02 10.10.10.102:80 check

listen haproxy_stats
    bind 127.0.0.1:8404
    stats enable
    stats uri /haproxy?stats
    stats refresh 5s
EOF

  sudo haproxy -c -f /etc/haproxy/haproxy.cfg
  sudo systemctl restart haproxy
}

update_inventory() {
  python3 - <<'PY'
import json
from pathlib import Path

p = Path("/home/ubuntu/kvm-orchestrator/config/inventory.json")
data = json.loads(p.read_text())

data["platform"]["status"] = "nominal"
data["platform"]["expected_web_instances"] = 2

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

data["load_balancer"] = {
    "mode": "haproxy-on-host",
    "entrypoint": "http://127.0.0.1:8080",
    "stats": "http://127.0.0.1:8404/haproxy?stats",
    "algorithm": "roundrobin",
    "backends": [
        {"name": "web-01", "ip": "10.10.10.101", "port": 80, "status": "active"},
        {"name": "web-02", "ip": "10.10.10.102", "port": 80, "status": "active"}
    ]
}

p.write_text(json.dumps(data, indent=2, ensure_ascii=False))
PY
}

echo "=============================================="
echo " RÉTABLISSEMENT DE L'ÉTAT NOMINAL"
echo " Objectif : 2 serveurs web actifs + HAProxy OK"
echo "=============================================="

for VM in "${EXPECTED_WEB[@]}"; do
  ensure_web_vm "$VM"
done

configure_haproxy
update_inventory

echo
echo "==== État final des VM ===="
virsh list --all

echo
echo "==== Tests directs ===="
curl -s --max-time 5 http://10.10.10.101 | grep -oE '<h1>[^<]+' | sed 's/<h1>//'
curl -s --max-time 5 http://10.10.10.102 | grep -oE '<h1>[^<]+' | sed 's/<h1>//'

echo
echo "==== Test load balancer ===="
for i in 1 2 3 4 5 6; do
  echo -n "Requête $i -> "
  curl -s --max-time 5 http://127.0.0.1:8080 | grep -oE '<h1>[^<]+' | sed 's/<h1>//'
done

echo
echo "État nominal rétabli."
