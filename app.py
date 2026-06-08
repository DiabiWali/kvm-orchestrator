#!/usr/bin/env python3
import json
import os
import subprocess
from pathlib import Path

BASE_DIR = Path("/home/ubuntu/kvm-orchestrator")
INVENTORY = BASE_DIR / "config" / "inventory.json"


def run(command: str) -> None:
    print()
    print(f"$ {command}")
    subprocess.run(command, shell=True, cwd=BASE_DIR)


def pause() -> None:
    input("\nAppuie sur Entrée pour revenir au menu...")


def title(text: str) -> None:
    print("\n" + "=" * 70)
    print(text)
    print("=" * 70)


def show_inventory() -> None:
    title("Inventaire logique de la plateforme")
    if INVENTORY.exists():
        print(json.dumps(json.loads(INVENTORY.read_text()), indent=2, ensure_ascii=False))
    else:
        print("Inventaire introuvable.")


def show_global_status() -> None:
    title("État général de la plateforme")
    run("virsh list --all")
    run("virsh net-list --all")
    run("virsh pool-list --all")
    run("systemctl is-active haproxy || true")
    run("curl -s --max-time 5 http://127.0.0.1:8080 | grep -oE '<h1>[^<]+' | sed 's/<h1>//' || true")
    show_inventory()


def deploy_complete_platform() -> None:
    title("Déploiement de la plateforme complète")
    run("./scripts/01_create_socle.sh")
    run("./scripts/02_prepare_template.sh")
    run("./scripts/03_recreate_web_static.sh")
    run("./scripts/04_configure_loadbalancer.sh")
    run("./scripts/08_deploy_database_layer.sh")
    run("./scripts/05_restore_nominal_state.sh")


def create_vm() -> None:
    title("Création d'une VM")
    print("Pour ce TP, la création libre est volontairement cadrée.")
    print("Utilise plutôt les fonctions de clone web ou base de données.")
    print("Cela permet de garantir le bon rattachement réseau, stockage et inventaire.")


def create_clone_from_template() -> None:
    title("Création de clones depuis le modèle")
    print("1. Recréer web-01 et web-02")
    print("2. Scale out vers 3 serveurs web")
    print("3. Scale out vers 4 serveurs web")
    choice = input("Choix : ").strip()

    if choice == "1":
        run("./scripts/03_recreate_web_static.sh")
    elif choice == "2":
        run("timeout 240 ./scripts/07_scale_web.sh 3")
    elif choice == "3":
        run("timeout 300 ./scripts/07_scale_web.sh 4")
    else:
        print("Choix invalide.")


def manage_vms() -> None:
    title("Gestion active des VM")
    print("1. Lister les VM")
    print("2. Démarrer une VM")
    print("3. Arrêter proprement une VM")
    print("4. Redémarrer une VM")
    print("5. Supprimer une VM de test")
    print("6. Afficher les informations d'une VM")
    choice = input("Choix : ").strip()

    if choice == "1":
        run("virsh list --all")
    elif choice in ["2", "3", "4", "5", "6"]:
        vm = input("Nom de la VM : ").strip()
        if not vm:
            print("Nom vide.")
            return

        if choice == "2":
            run(f"virsh start {vm}")
        elif choice == "3":
            run(f"virsh shutdown {vm}")
        elif choice == "4":
            run(f"virsh reboot {vm}")
        elif choice == "5":
            confirm = input(f"Confirmer la suppression de {vm} ? oui/non : ").strip().lower()
            if confirm == "oui":
                run(f"virsh destroy {vm} 2>/dev/null || true")
                run(f"virsh undefine {vm} --nvram 2>/dev/null || virsh undefine {vm} 2>/dev/null || true")
            else:
                print("Suppression annulée.")
        elif choice == "6":
            run(f"virsh dominfo {vm}")
            run(f"virsh domiflist {vm}")
            run(f"virsh domblklist {vm}")
    else:
        print("Choix invalide.")


def manage_networks() -> None:
    title("Gestion des réseaux")
    print("1. Créer ou réparer les réseaux attendus")
    print("2. Afficher les réseaux")
    print("3. Afficher les baux DHCP")
    choice = input("Choix : ").strip()

    if choice == "1":
        run("./scripts/01_create_socle.sh")
    elif choice == "2":
        run("virsh net-list --all")
    elif choice == "3":
        run("virsh net-dhcp-leases tp-front || true")
        run("virsh net-dhcp-leases tp-app || true")
        run("virsh net-dhcp-leases tp-storage || true")
        run("virsh net-dhcp-leases tp-replication || true")
    else:
        print("Choix invalide.")


def manage_storage() -> None:
    title("Gestion du stockage")
    print("1. Afficher les pools")
    print("2. Afficher les volumes")
    print("3. Afficher les disques d'une VM")
    print("4. Réparer les pools de stockage")
    choice = input("Choix : ").strip()

    if choice == "1":
        run("virsh pool-list --all")
    elif choice == "2":
        run("virsh vol-list tp-local || true")
        run("virsh vol-list tp-remote || true")
        run("virsh vol-list tp-backups || true")
        run("virsh vol-list tp-iso || true")
    elif choice == "3":
        vm = input("Nom de la VM : ").strip()
        run(f"virsh domblklist {vm}")
    elif choice == "4":
        run("./scripts/01_create_socle.sh")
    else:
        print("Choix invalide.")


def manage_snapshots() -> None:
    title("Gestion active des snapshots")
    print("Rappel important : un snapshot n'est pas une sauvegarde.")
    print("1. Créer un snapshot")
    print("2. Lister les snapshots")
    print("3. Restaurer un snapshot")
    print("4. Supprimer un snapshot")
    choice = input("Choix : ").strip()

    vm = input("Nom de la VM : ").strip()
    if not vm:
        print("Nom de VM vide.")
        return

    if choice == "1":
        snap = input("Nom du snapshot : ").strip()
        run(f"./scripts/06_manage_snapshots.sh {vm} create {snap}")
    elif choice == "2":
        run(f"./scripts/06_manage_snapshots.sh {vm} list")
    elif choice == "3":
        snap = input("Nom du snapshot : ").strip()
        run(f"./scripts/06_manage_snapshots.sh {vm} restore {snap}")
    elif choice == "4":
        snap = input("Nom du snapshot : ").strip()
        run(f"./scripts/06_manage_snapshots.sh {vm} delete {snap}")
    else:
        print("Choix invalide.")


def manage_remote_storage() -> None:
    title("Gestion du stockage distant")
    print("Le pool tp-remote représente le stockage distant/logique du TP.")
    run("virsh pool-info tp-remote")
    run("virsh vol-list tp-remote")
    run("ls -lh /var/lib/libvirt/images/tp-kvm/remote || true")


def manage_cluster_lb() -> None:
    title("Gestion du cluster web et du load balancer")
    print("1. Reconfigurer HAProxy")
    print("2. Tester le load balancer")
    print("3. Afficher les backends HAProxy")
    choice = input("Choix : ").strip()

    if choice == "1":
        run("./scripts/04_configure_loadbalancer.sh")
    elif choice == "2":
        run("for i in 1 2 3 4 5 6; do echo -n \"LB $i -> \"; curl -s --max-time 5 http://127.0.0.1:8080 | grep -oE '<h1>[^<]+' | sed 's/<h1>//'; done")
    elif choice == "3":
        run("echo 'show stat' | sudo socat stdio /run/haproxy/admin.sock | grep -E 'kvm_web_backends,(web-|db-)' || true")
    else:
        print("Choix invalide.")


def manage_database() -> None:
    title("Gestion de la base principale et répliquée")
    print("1. Déployer la couche base")
    print("2. Afficher l'état logique")
    print("3. Tester le réseau de réplication")
    choice = input("Choix : ").strip()

    if choice == "1":
        run("timeout 240 ./scripts/08_deploy_database_layer.sh")
    elif choice == "2":
        run("virsh list --all | grep -E 'db-primary|db-replica' || true")
        run("virsh domiflist db-primary || true")
        run("virsh domiflist db-replica || true")
        print("\nBase principale : db-primary")
        print("Base répliquée  : db-replica")
        print("Réseau dédié    : tp-replication")
        print("Statut logique  : logical-ready")
    elif choice == "3":
        run("ping -c 2 10.10.40.111")
        run("ping -c 2 10.10.40.112")
    else:
        print("Choix invalide.")


def scale_web() -> None:
    title("Scalabilité horizontale")
    target = input("Nombre de serveurs web souhaité entre 2 et 4 : ").strip()
    if target not in ["2", "3", "4"]:
        print("Valeur invalide. Choisir 2, 3 ou 4.")
        return
    run(f"timeout 300 ./scripts/07_scale_web.sh {target}")


def restore_nominal() -> None:
    title("Rétablir l'état nominal")
    run("./scripts/05_restore_nominal_state.sh")


def generate_proofs() -> None:
    title("Génération des preuves")
    run("mkdir -p proofs")
    run("virsh list --all | tee proofs/current-vms.txt")
    run("virsh net-list --all | tee proofs/current-networks.txt")
    run("virsh pool-list --all | tee proofs/current-storage-pools.txt")
    run("systemctl is-active haproxy | tee proofs/current-haproxy.txt")
    run("cat config/inventory.json | tee proofs/current-inventory.json")


def menu() -> None:
    while True:
        os.system("clear")
        print("==============================================================")
        print(" MINI ORCHESTRATEUR KVM - TP FINAL")
        print("==============================================================")
        print("1.  Déployer la plateforme complète")
        print("2.  Créer une VM")
        print("3.  Créer un clone depuis le modèle")
        print("4.  Gérer les VM")
        print("5.  Créer ou modifier les réseaux")
        print("6.  Gérer le stockage")
        print("7.  Gérer les snapshots")
        print("8.  Gérer le stockage distant")
        print("9.  Gérer le cluster et le load balancer")
        print("10. Gérer la base de données")
        print("11. Scalabilité horizontale")
        print("12. Rétablir l'état nominal")
        print("13. Afficher l'état général")
        print("14. Générer les preuves")
        print("0.  Quitter")
        print("==============================================================")

        choice = input("Choix : ").strip()

        if choice == "1":
            deploy_complete_platform()
        elif choice == "2":
            create_vm()
        elif choice == "3":
            create_clone_from_template()
        elif choice == "4":
            manage_vms()
        elif choice == "5":
            manage_networks()
        elif choice == "6":
            manage_storage()
        elif choice == "7":
            manage_snapshots()
        elif choice == "8":
            manage_remote_storage()
        elif choice == "9":
            manage_cluster_lb()
        elif choice == "10":
            manage_database()
        elif choice == "11":
            scale_web()
        elif choice == "12":
            restore_nominal()
        elif choice == "13":
            show_global_status()
        elif choice == "14":
            generate_proofs()
        elif choice == "0":
            print("Fin de l'orchestrateur.")
            break
        else:
            print("Choix invalide.")

        pause()


if __name__ == "__main__":
    menu()
