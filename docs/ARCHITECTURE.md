# Architecture technique

## Vue globale

Utilisateur / Démo
        |
        v
HAProxy sur l'hôte KVM
127.0.0.1:8080
        |
   web-01 / web-02
        |
      tp-app
        |
db-primary / db-replica
        |
  tp-replication

## Réseaux

- tp-front : exposition du service web
- tp-app : communication applicative interne
- tp-storage : stockage et sauvegarde
- tp-replication : réplication logique entre bases

## Stockage

- tp-local contient les disques système
- tp-remote contient les disques data
- tp-backups est prévu pour les sauvegardes
- tp-iso contient les ISO et seeds cloud-init

## Auto-remédiation

Le script 05_restore_nominal_state.sh vérifie que web-01 et web-02 existent, tournent et répondent en HTTP. Si une VM manque, elle est recréée depuis le modèle, rattachée aux bons réseaux et réinscrite dans HAProxy.

## Scalabilité

Le script 07_scale_web.sh permet de passer de 2 à 3 serveurs web, puis de revenir proprement à 2.
