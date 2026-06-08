# Scénario de démonstration

## 1. État général

Lancer python3 app.py puis choisir 13.

Montrer les VM, les réseaux, les pools de stockage, HAProxy et l'inventaire.

## 2. Load balancer

Lancer plusieurs requêtes sur 127.0.0.1:8080 et montrer l'alternance entre web-01 et web-02.

## 3. Auto-remédiation

Simuler la suppression de web-02 puis lancer le choix 12.

Montrer que web-02 revient et que HAProxy fonctionne.

## 4. Scalabilité

Choisir 11, saisir 3, puis revenir à 2.

## 5. Base principale/répliquée

Choisir 10 et afficher l'état logique db-primary / db-replica.
