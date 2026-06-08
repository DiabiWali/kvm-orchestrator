#!/usr/bin/env bash
set -euo pipefail

TARGET="${1:-}"

MIN=2
MAX=4

BASE_DIR="/var/lib/libvirt/images/tp-kvm"
LOCAL_DIR="$BASE_DIR/local"
ISO_DIR="$BASE_DIR/iso"
TEMPLATE_DISK="$LOCAL_DIR/kvm-template.qcow2"

if ! [[ "$TARGET" =~ ^[0-9]+$ ]]; then
  echo "Usage: $0 <nombre_web>"
  echo "Exemple: $0 3"
  exit 1
fi

if [ "$TARGET" -lt "$MIN" ] || [ "$TARGET" -gt "$MAX" ]; then
  echo "Erreur : le nombre de serveurs web doit être entre $MIN et $MAX."
  exit 1
fi

declare -A FRONT_IP=(
  ["web-01"]="10.10.10.101"
  ["web-02"]="10.10.10.102"
  ["web-03"]="10.10.10.103"
  ["web-04"]="10.10.10.104"
)

declare -A APP_IP=(
  ["web-01"]="10.10.20.101"
  ["web-02"]="10.10.20.102"
  ["web-03"]="10.10.20.103"
  ["web-04"]="10.10.20.104"
)

declare -A FRONT_MAC=(
  ["web-01"]="52:54:00:10:00:11"
  ["web-02"]="52:54:00:10:00:12"
  ["web-03"]="52:54:00:10:00:13"
  ["web-04"]="52:54:00:10:00:14"
)

declare -A APP_MAC=(
  ["web-01"]="52:54:00:20:00:11"
  ["web-02"]="52:54:00:20:00:12"
  ["web-03"]="52:54:00:20:00:13"
  ["web-04"]="52:54:00:20:00:14"
)

WEB_ORDER=("web-01" "web-02" "web-03" "web-04")

vm_exists() {
  virsh dominfo "$1" >/dev/null 2>&1
}

create_web_vm() {
  local VM_NAME="$1"
  local DISK="$LOCAL_DIR/$VM_NAME.qcow2"
  local SEED="$ISO_DIR/$VM_NAME-seed.iso"
  local USER_DATA="/tmp/$VM_NAME-user-data.yml"
  local META_DATA="/tmp/$VM_NAME-meta-data.yml"
  local NETWORK_CONFIG="/tmp/$VM_NAME-network-config.yml"

  if vm_exists "$VM_NAME"; then
    STATE=$(virsh domstate "$VM_NAME")
    if [ "$STATE" != "running" ]; then
      echo "$VM_NAME existe mais n'est pas démarrée. Démarrage..."
      virsh start "$VM_NAME"
    else
      echo "$VM_NAME existe déjà et tourne."
    fi
    return 0
  fi

  echo
  echo "==== Scale out : création de $VM_NAME ===="
  echo "IP frontale    : ${FRONT_IP[$VM_NAME]}"
  echo "IP applicative : ${APP_IP[$VM_NAME]}"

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
          <p>Serveur web ajouté automatiquement par la fonction de scalabilité horizontale.</p>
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

  echo "$VM_NAME créée."
}

delete_web_vm() {
  local VM_NAME="$1"

  echo
  echo "==== Scale in : retrait propre de $VM_NAME ===="

  if vm_exists "$VM_NAME"; then
    virsh shutdown "$VM_NAME" >/dev/null 2>&1 || true
    sleep 10
    virsh destroy "$VM_NAME" >/dev/null 2>&1 || true
    virsh undefine "$VM_NAME" --nvram >/dev/null 2>&1 || virsh undefine "$VM_NAME" >/dev/null 2>&1 || true
  else
    echo "$VM_NAME n'existe déjà plus."
  fi

  rm -f "$LOCAL_DIR/$VM_NAME.qcow2"
  rm -f "$ISO_DIR/$VM_NAME-seed.iso"

  echo "$VM_NAME retirée de la plateforme."
}

wait_http() {
  local VM_NAME="$1"
  local IP="${FRONT_IP[$VM_NAME]}"

  echo "Attente HTTP pour $VM_NAME ($IP)..."

  for i in {1..30}; do
    if ping -c 1 -W 1 "$IP" >/dev/null 2>&1 && curl -s --max-time 3 "http://$IP" | grep -q "$VM_NAME"; then
      echo "$VM_NAME opérationnelle."
      return 0
    fi
    sleep 5
  done

  echo "Attention : $VM_NAME ne répond pas encore correctement."
  return 1
}

configure_haproxy() {
  local COUNT="$1"

  echo
  echo "==== Mise à jour HAProxy avec $COUNT backend(s) ===="

  sudo tee /etc/haproxy/haproxy.cfg >/dev/null <<EOF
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
EOF

  for ((i=0; i<COUNT; i++)); do
    VM="${WEB_ORDER[$i]}"
    echo "    server $VM ${FRONT_IP[$VM]}:80 check" | sudo tee -a /etc/haproxy/haproxy.cfg >/dev/null
  done

  sudo tee -a /etc/haproxy/haproxy.cfg >/dev/null <<'EOF'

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
  local COUNT="$1"

  python3 - "$COUNT" <<'PY'
import json
import sys
from pathlib import Path

count = int(sys.argv[1])
p = Path("/home/ubuntu/kvm-orchestrator/config/inventory.json")
data = json.loads(p.read_text())

front_ips = {
    "web-01": "10.10.10.101",
    "web-02": "10.10.10.102",
    "web-03": "10.10.10.103",
    "web-04": "10.10.10.104",
}
app_ips = {
    "web-01": "10.10.20.101",
    "web-02": "10.10.20.102",
    "web-03": "10.10.20.103",
    "web-04": "10.10.20.104",
}
order = ["web-01", "web-02", "web-03", "web-04"]

data["platform"]["expected_web_instances"] = count
data["platform"]["status"] = f"scaled-{count}-web"

for vm in order:
    if vm in data["vms"] and vm not in order[:count]:
        data["vms"].pop(vm, None)

for vm in order[:count]:
    data["vms"][vm] = {
        "role": "web",
        "state": "running",
        "front_ip": front_ips[vm],
        "app_ip": app_ips[vm],
        "disk": f"/var/lib/libvirt/images/tp-kvm/local/{vm}.qcow2",
        "networks": ["tp-front", "tp-app"]
    }

data["load_balancer"] = {
    "mode": "haproxy-on-host",
    "entrypoint": "http://127.0.0.1:8080",
    "stats": "http://127.0.0.1:8404/haproxy?stats",
    "algorithm": "roundrobin",
    "backends": [
        {
            "name": vm,
            "ip": front_ips[vm],
            "port": 80,
            "status": "active"
        }
        for vm in order[:count]
    ]
}

p.write_text(json.dumps(data, indent=2, ensure_ascii=False))
PY
}

echo "=============================================="
echo " SCALABILITÉ HORIZONTALE WEB"
echo " Objectif demandé : $TARGET serveur(s) web"
echo " Bornes : min=$MIN / max=$MAX"
echo "=============================================="

for ((i=0; i<TARGET; i++)); do
  VM="${WEB_ORDER[$i]}"
  create_web_vm "$VM"
done

for ((i=TARGET; i<MAX; i++)); do
  VM="${WEB_ORDER[$i]}"
  if vm_exists "$VM"; then
    delete_web_vm "$VM"
  fi
done

echo
echo "==== Contrôle santé des backends attendus ===="
for ((i=0; i<TARGET; i++)); do
  VM="${WEB_ORDER[$i]}"
  wait_http "$VM" || true
done

configure_haproxy "$TARGET"
update_inventory "$TARGET"

echo
echo "==== État final VM ===="
virsh list --all

echo
echo "==== Test load balancer ===="
for i in 1 2 3 4 5 6 7 8; do
  echo -n "Requête $i -> "
  curl -s --max-time 5 http://127.0.0.1:8080 | grep -oE '<h1>[^<]+' | sed 's/<h1>//'
done

echo
echo "Scalabilité terminée : $TARGET serveur(s) web actif(s)."
