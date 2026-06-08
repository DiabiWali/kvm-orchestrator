#!/usr/bin/env bash
set -euo pipefail

BASE_DIR="/var/lib/libvirt/images/tp-kvm"
LOCAL_DIR="$BASE_DIR/local"
REMOTE_DIR="$BASE_DIR/remote"
ISO_DIR="$BASE_DIR/iso"
TEMPLATE_DISK="$LOCAL_DIR/kvm-template.qcow2"

declare -A APP_IP=(
  ["db-primary"]="10.10.20.111"
  ["db-replica"]="10.10.20.112"
)

declare -A STORAGE_IP=(
  ["db-primary"]="10.10.30.111"
  ["db-replica"]="10.10.30.112"
)

declare -A REPL_IP=(
  ["db-primary"]="10.10.40.111"
  ["db-replica"]="10.10.40.112"
)

declare -A APP_MAC=(
  ["db-primary"]="52:54:00:21:00:11"
  ["db-replica"]="52:54:00:21:00:12"
)

declare -A STORAGE_MAC=(
  ["db-primary"]="52:54:00:31:00:11"
  ["db-replica"]="52:54:00:31:00:12"
)

declare -A REPL_MAC=(
  ["db-primary"]="52:54:00:41:00:11"
  ["db-replica"]="52:54:00:41:00:12"
)

vm_exists() {
  virsh dominfo "$1" >/dev/null 2>&1
}

create_db_vm() {
  local VM_NAME="$1"
  local ROLE="$2"
  local PEER="$3"

  local ROOT_DISK="$LOCAL_DIR/$VM_NAME.qcow2"
  local DATA_DISK="$REMOTE_DIR/$VM_NAME-data.qcow2"
  local SEED="$ISO_DIR/$VM_NAME-seed.iso"

  local USER_DATA="/tmp/$VM_NAME-user-data.yml"
  local META_DATA="/tmp/$VM_NAME-meta-data.yml"
  local NETWORK_CONFIG="/tmp/$VM_NAME-network-config.yml"

  echo
  echo "==== Déploiement $VM_NAME ===="
  echo "Rôle            : $ROLE"
  echo "IP app          : ${APP_IP[$VM_NAME]}"
  echo "IP stockage     : ${STORAGE_IP[$VM_NAME]}"
  echo "IP réplication  : ${REPL_IP[$VM_NAME]}"
  echo "Pair logique    : $PEER"

  if vm_exists "$VM_NAME"; then
    STATE=$(virsh domstate "$VM_NAME")
    echo "$VM_NAME existe déjà. État : $STATE"

    if [ "$STATE" != "running" ]; then
      virsh start "$VM_NAME"
    fi

    return 0
  fi

  if [ ! -f "$TEMPLATE_DISK" ]; then
    echo "ERREUR : modèle introuvable : $TEMPLATE_DISK"
    exit 1
  fi

  qemu-img create -f qcow2 -F qcow2 -b "$TEMPLATE_DISK" "$ROOT_DISK" 8G
  qemu-img create -f qcow2 "$DATA_DISK" 2G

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

disk_setup:
  /dev/vdb:
    table_type: gpt
    layout: true
    overwrite: false

fs_setup:
  - label: dbdata
    filesystem: ext4
    device: /dev/vdb1

mounts:
  - [ "LABEL=dbdata", "/srv/db-data", "ext4", "defaults,nofail", "0", "2" ]

write_files:
  - path: /opt/tp-kvm-db-role.json
    permissions: '0644'
    content: |
      {
        "vm": "$VM_NAME",
        "role": "$ROLE",
        "peer": "$PEER",
        "app_ip": "${APP_IP[$VM_NAME]}",
        "storage_ip": "${STORAGE_IP[$VM_NAME]}",
        "replication_ip": "${REPL_IP[$VM_NAME]}",
        "replication_network": "tp-replication",
        "replication_status": "logical-ready"
      }

  - path: /etc/motd
    permissions: '0644'
    content: |
      $VM_NAME - couche base de données
      Rôle : $ROLE
      Réseau applicatif : ${APP_IP[$VM_NAME]}
      Réseau stockage : ${STORAGE_IP[$VM_NAME]}
      Réseau réplication : ${REPL_IP[$VM_NAME]}
      Pair logique : $PEER

runcmd:
  - mkdir -p /srv/db-data
  - echo "$VM_NAME / $ROLE / peer=$PEER" > /srv/db-data/db-role.txt
  - echo "replication_status=logical-ready" > /srv/db-data/replication-status.txt
  - systemctl enable --now qemu-guest-agent || true
EOF

  cat > "$META_DATA" <<EOF
instance-id: $VM_NAME-$(date +%s)
local-hostname: $VM_NAME
EOF

  cat > "$NETWORK_CONFIG" <<EOF
version: 2
ethernets:
  app0:
    match:
      macaddress: "${APP_MAC[$VM_NAME]}"
    set-name: app0
    dhcp4: false
    addresses:
      - ${APP_IP[$VM_NAME]}/24

  storage0:
    match:
      macaddress: "${STORAGE_MAC[$VM_NAME]}"
    set-name: storage0
    dhcp4: false
    addresses:
      - ${STORAGE_IP[$VM_NAME]}/24

  repl0:
    match:
      macaddress: "${REPL_MAC[$VM_NAME]}"
    set-name: repl0
    dhcp4: false
    addresses:
      - ${REPL_IP[$VM_NAME]}/24
EOF

  cloud-localds --network-config="$NETWORK_CONFIG" "$SEED" "$USER_DATA" "$META_DATA"

  virt-install \
    --name "$VM_NAME" \
    --memory 768 \
    --vcpus 1 \
    --disk path="$ROOT_DISK",format=qcow2,bus=virtio \
    --disk path="$DATA_DISK",format=qcow2,bus=virtio \
    --disk path="$SEED",device=cdrom \
    --network network=tp-app,model=virtio,mac="${APP_MAC[$VM_NAME]}" \
    --network network=tp-storage,model=virtio,mac="${STORAGE_MAC[$VM_NAME]}" \
    --network network=tp-replication,model=virtio,mac="${REPL_MAC[$VM_NAME]}" \
    --os-variant ubuntu24.04 \
    --import \
    --graphics none \
    --noautoconsole

  echo "$VM_NAME créé."
}

wait_ping() {
  local NAME="$1"
  local IP="$2"

  echo "Attente réseau pour $NAME ($IP)..."

  for i in {1..30}; do
    if ping -c 1 -W 1 "$IP" >/dev/null 2>&1; then
      echo "$NAME joignable : $IP"
      return 0
    fi
    sleep 5
  done

  echo "Attention : $NAME ne répond pas encore sur $IP"
  return 1
}

echo "=============================================="
echo " DÉPLOIEMENT COUCHE BASE DE DONNÉES"
echo " Primary / Replica / Réseau de réplication"
echo "=============================================="

mkdir -p "$LOCAL_DIR" "$REMOTE_DIR" "$ISO_DIR"

create_db_vm "db-primary" "primary" "db-replica"
create_db_vm "db-replica" "replica" "db-primary"

echo
echo "==== Contrôle réseau ===="
wait_ping "db-primary app" "${APP_IP["db-primary"]}" || true
wait_ping "db-replica app" "${APP_IP["db-replica"]}" || true
wait_ping "db-primary replication" "${REPL_IP["db-primary"]}" || true
wait_ping "db-replica replication" "${REPL_IP["db-replica"]}" || true

echo
echo "==== État logique de réplication ===="
echo "Base principale : db-primary  (${REPL_IP["db-primary"]})"
echo "Base répliquée  : db-replica  (${REPL_IP["db-replica"]})"
echo "Réseau dédié    : tp-replication"
echo "Statut logique  : logical-ready"

python3 - <<'PY'
import json
from pathlib import Path

p = Path("/home/ubuntu/kvm-orchestrator/config/inventory.json")
data = json.loads(p.read_text())

data["vms"]["db-primary"] = {
    "role": "database-primary",
    "state": "running",
    "app_ip": "10.10.20.111",
    "storage_ip": "10.10.30.111",
    "replication_ip": "10.10.40.111",
    "root_disk": "/var/lib/libvirt/images/tp-kvm/local/db-primary.qcow2",
    "data_disk": "/var/lib/libvirt/images/tp-kvm/remote/db-primary-data.qcow2",
    "networks": ["tp-app", "tp-storage", "tp-replication"]
}

data["vms"]["db-replica"] = {
    "role": "database-replica",
    "state": "running",
    "app_ip": "10.10.20.112",
    "storage_ip": "10.10.30.112",
    "replication_ip": "10.10.40.112",
    "root_disk": "/var/lib/libvirt/images/tp-kvm/local/db-replica.qcow2",
    "data_disk": "/var/lib/libvirt/images/tp-kvm/remote/db-replica-data.qcow2",
    "networks": ["tp-app", "tp-storage", "tp-replication"]
}

data["database"] = {
    "primary": "db-primary",
    "replica": "db-replica",
    "replication_network": "tp-replication",
    "replication_status": "logical-ready",
    "primary_replication_ip": "10.10.40.111",
    "replica_replication_ip": "10.10.40.112"
}

p.write_text(json.dumps(data, indent=2, ensure_ascii=False))
PY

echo
echo "==== VM ===="
virsh list --all

echo
echo "Couche base déployée."
