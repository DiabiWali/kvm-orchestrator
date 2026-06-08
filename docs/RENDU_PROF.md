# Synthèse de rendu — TP final KVM

## Sujet

Développer une application interactive capable de créer, déployer et administrer une plateforme KVM complète.

## Réponse apportée

Le projet fournit une application terminal app.py qui centralise les actions d'administration d'une plateforme KVM.

Elle permet de créer le socle KVM, créer les réseaux, préparer le stockage, créer une VM modèle, créer des clones web, gérer les VM, gérer les snapshots, déployer un load balancer, rétablir l'état nominal, faire de la scalabilité horizontale, déployer une base principale et une base répliquée, afficher l'état général et générer des preuves.

## Choix techniques

- KVM/libvirt
- virsh
- virt-install
- qemu-img
- cloud-init
- HAProxy
- Python
- inventaire JSON

## Résultat obtenu

La plateforme finale contient kvm-template, web-01, web-02, db-primary, db-replica, quatre réseaux virtuels, quatre pools de stockage, un load balancer fonctionnel, un inventaire logique et des preuves de fonctionnement.

## Conclusion

Le projet répond aux attendus du TP car il transforme les notions vues en outil d'administration actif. L'application ne se limite pas à afficher l'état : elle déploie, modifie, répare et fait évoluer la plateforme.
