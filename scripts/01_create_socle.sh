#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="/home/ubuntu/kvm-orchestrator"
NETWORK_DIR="$PROJECT_DIR/build/networks"

mkdir -p "$NETWORK_DIR"

create_network_xml() {
  local name="$1"
  local bridge="$2"
  local ip="$3"
  local range_start="$4"
  local range_end="$5"
  local forward_mode="$6"
  local xml_file="$NETWORK_DIR/$name.xml"

  if [ "$forward_mode" = "nat" ]; then
    cat > "$xml_file" <<EOF
<network>
  <name>$name</name>
  <bridge name='$bridge' stp='on' delay='0'/>
  <forward mode='nat'/>
  <ip address='$ip' netmask='255.255.255.0'>
    <dhcp>
      <range start='$range_start' end='$range_end'/>
    </dhcp>
  </ip>
</network>
EOF
  else
    cat > "$xml_file" <<EOF
<network>
  <name>$name</name>
  <bridge name='$bridge' stp='on' delay='0'/>
  <ip address='$ip' netmask='255.255.255.0'>
    <dhcp>
      <range start='$range_start' end='$range_end'/>
    </dhcp>
  </ip>
</network>
EOF
  fi
}

define_network() {
  local name="$1"
  local xml_file="$NETWORK_DIR/$name.xml"

  if virsh net-info "$name" >/dev/null 2>&1; then
    echo "Réseau déjà présent : $name"
  else
    virsh net-define "$xml_file"
    echo "Réseau défini : $name"
  fi

  virsh net-autostart "$name" >/dev/null 2>&1 || true
  virsh net-start "$name" >/dev/null 2>&1 || true
}

create_pool() {
  local pool="$1"
  local path="$2"

  sudo mkdir -p "$path"
  sudo chown -R ubuntu:libvirt-qemu "$path"
  sudo chmod -R 775 "$path"

  if virsh pool-info "$pool" >/dev/null 2>&1; then
    echo "Pool déjà présent : $pool"
  else
    virsh pool-define-as --name "$pool" --type dir --target "$path"
    echo "Pool défini : $pool -> $path"
  fi

  virsh pool-autostart "$pool" >/dev/null 2>&1 || true
  virsh pool-start "$pool" >/dev/null 2>&1 || true
}

echo "==== Création des réseaux virtuels ===="

create_network_xml "tp-front" "virbr10" "10.10.10.1" "10.10.10.100" "10.10.10.250" "nat"
create_network_xml "tp-app" "virbr20" "10.10.20.1" "10.10.20.100" "10.10.20.250" "isolated"
create_network_xml "tp-storage" "virbr30" "10.10.30.1" "10.10.30.100" "10.10.30.250" "isolated"
create_network_xml "tp-replication" "virbr40" "10.10.40.1" "10.10.40.100" "10.10.40.250" "isolated"

define_network "tp-front"
define_network "tp-app"
define_network "tp-storage"
define_network "tp-replication"

echo
echo "==== Création des pools de stockage ===="

create_pool "tp-local" "/var/lib/libvirt/images/tp-kvm/local"
create_pool "tp-remote" "/var/lib/libvirt/images/tp-kvm/remote"
create_pool "tp-backups" "/var/lib/libvirt/images/tp-kvm/backups"
create_pool "tp-iso" "/var/lib/libvirt/images/tp-kvm/iso"

echo
echo "==== Réseaux ===="
virsh net-list --all

echo
echo "==== Stockage ===="
virsh pool-list --all

echo
echo "Socle KVM prêt."
