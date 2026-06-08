# TP final KVM — Mini orchestrateur interactif

## Objectif

Ce projet répond au TP final KVM : développer une application interactive en terminal capable de créer, déployer, administrer et faire évoluer une plateforme KVM complète.

L'application ne se limite pas à afficher l'état de l'infrastructure. Elle pilote réellement une maquette virtualisée avec KVM/libvirt : création de VM, clonage depuis une image modèle, réseaux virtuels, stockage, snapshots, load balancer, auto-remédiation, scalabilité horizontale et couche base principale/répliquée.

AWS est uniquement utilisé comme hôte Linux distant compatible KVM. Le TP reste centré sur KVM, libvirt, virsh, virt-install, qemu-img, cloud-init et HAProxy.

## Architecture finale

La plateforme contient :

- kvm-template : VM modèle arrêtée
- web-01 : serveur web, IP 10.10.10.101
- web-02 : serveur web, IP 10.10.10.102
- db-primary : base principale
- db-replica : base répliquée
- HAProxy sur l'hôte KVM
- quatre réseaux libvirt
- quatre pools de stockage
- une application interactive : app.py

## Réseaux

| Réseau | Rôle | CIDR |
|---|---|---|
| tp-front | Accès frontal web | 10.10.10.0/24 |
| tp-app | Réseau applicatif | 10.10.20.0/24 |
| tp-storage | Stockage / sauvegarde | 10.10.30.0/24 |
| tp-replication | Réplication DB | 10.10.40.0/24 |

## Stockage

| Pool | Rôle |
|---|---|
| tp-local | Disques système des VM |
| tp-remote | Disques data / stockage distant logique |
| tp-backups | Sauvegardes et exports |
| tp-iso | Images cloud-init / ISO |

## Lancement

cd /home/ubuntu/kvm-orchestrator
python3 app.py

## Fonctionnalités couvertes

- création du socle KVM
- création d'une VM modèle
- clonage de VM depuis le modèle
- gestion active des VM
- création et affichage des réseaux virtuels
- gestion des pools de stockage
- gestion des snapshots
- stockage distant logique
- load balancing HAProxy
- auto-remédiation
- scalabilité horizontale
- base principale et base répliquée
- génération de preuves

## Preuves

Les preuves sont dans le dossier proofs.

Principaux fichiers :

- 01-socle-kvm.txt
- 02-template-and-web-clones.txt
- 03-loadbalancer.txt
- 04-auto-remediation.txt
- 05-snapshots.txt
- 06b-scale-out-2-to-3.txt
- 06c-scale-in-3-to-2.txt
- 07-database-layer-final.txt
- 08-final-state.txt

## Points importants

Un snapshot n'est pas une sauvegarde. Il permet de revenir rapidement à un état précédent, mais il dépend encore du disque et de l'hôte.

La réplication base de données est représentée de manière logique afin de démontrer le rôle primaire/répliqué, le réseau dédié et l'intégration dans l'architecture.

Le load balancer est placé sur l'hôte KVM pour fiabiliser la démonstration et réduire le nombre de VM nécessaires.
