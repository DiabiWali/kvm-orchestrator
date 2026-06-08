#!/usr/bin/env bash
set -euo pipefail

VM="${1:-}"
ACTION="${2:-}"
SNAPSHOT="${3:-}"

usage() {
  echo "Usage:"
  echo "  $0 <vm> create <snapshot_name>"
  echo "  $0 <vm> list"
  echo "  $0 <vm> restore <snapshot_name>"
  echo "  $0 <vm> delete <snapshot_name>"
  echo
  echo "Rappel : un snapshot n'est pas une sauvegarde."
  echo "Il sert à revenir rapidement à un état précédent, mais il reste dépendant du disque et de l'hôte."
}

if [ -z "$VM" ] || [ -z "$ACTION" ]; then
  usage
  exit 1
fi

if ! virsh dominfo "$VM" >/dev/null 2>&1; then
  echo "Erreur : la VM $VM n'existe pas."
  exit 1
fi

case "$ACTION" in
  create)
    if [ -z "$SNAPSHOT" ]; then
      echo "Erreur : nom du snapshot manquant."
      usage
      exit 1
    fi

    echo "==== Création snapshot ===="
    echo "VM       : $VM"
    echo "Snapshot : $SNAPSHOT"
    echo "Rappel   : un snapshot n'est pas une sauvegarde."

    STATE=$(virsh domstate "$VM")
    if [ "$STATE" = "running" ]; then
      echo "Arrêt propre de $VM avant snapshot..."
      virsh shutdown "$VM" || true

      for i in {1..30}; do
        STATE=$(virsh domstate "$VM")
        [ "$STATE" = "shut off" ] && break
        sleep 3
      done

      STATE=$(virsh domstate "$VM")
      if [ "$STATE" != "shut off" ]; then
        echo "Arrêt forcé de $VM..."
        virsh destroy "$VM"
      fi
    fi

    virsh snapshot-create-as \
      --domain "$VM" \
      --name "$SNAPSHOT" \
      --description "Snapshot créé par le mini orchestrateur KVM" \
      --atomic

    echo "Snapshot créé."
    virsh start "$VM" >/dev/null 2>&1 || true
    ;;

  list)
    echo "==== Snapshots de $VM ===="
    virsh snapshot-list "$VM"
    echo
    echo "Rappel : un snapshot n'est pas une sauvegarde."
    ;;

  restore)
    if [ -z "$SNAPSHOT" ]; then
      echo "Erreur : nom du snapshot manquant."
      usage
      exit 1
    fi

    echo "==== Restauration snapshot ===="
    echo "VM       : $VM"
    echo "Snapshot : $SNAPSHOT"

    if [ "$(virsh domstate "$VM")" = "running" ]; then
      virsh shutdown "$VM" || true
      sleep 10
      virsh destroy "$VM" >/dev/null 2>&1 || true
    fi

    virsh snapshot-revert "$VM" "$SNAPSHOT" --running
    echo "Snapshot restauré et VM redémarrée."
    ;;

  delete)
    if [ -z "$SNAPSHOT" ]; then
      echo "Erreur : nom du snapshot manquant."
      usage
      exit 1
    fi

    echo "==== Suppression snapshot ===="
    echo "VM       : $VM"
    echo "Snapshot : $SNAPSHOT"

    virsh snapshot-delete "$VM" "$SNAPSHOT"
    echo "Snapshot supprimé."
    ;;

  *)
    usage
    exit 1
    ;;
esac
