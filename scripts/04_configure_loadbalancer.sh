#!/usr/bin/env bash
set -euo pipefail

echo "==== Configuration HAProxy pour le service web KVM ===="

sudo apt update >/dev/null
sudo DEBIAN_FRONTEND=noninteractive apt install -y haproxy socat >/dev/null

sudo cp /etc/haproxy/haproxy.cfg /etc/haproxy/haproxy.cfg.bak.$(date +%Y%m%d%H%M%S) 2>/dev/null || true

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

echo "Validation de la configuration HAProxy..."
sudo haproxy -c -f /etc/haproxy/haproxy.cfg

echo "Redémarrage HAProxy..."
sudo systemctl enable --now haproxy
sudo systemctl restart haproxy

echo
echo "==== État HAProxy ===="
sudo systemctl status haproxy --no-pager | sed -n '1,12p'

echo
echo "==== Tests du point d'entrée logique ===="
for i in 1 2 3 4 5 6; do
  echo -n "Requête $i -> "
  curl -s --max-time 5 http://127.0.0.1:8080 | grep -oE '<h1>[^<]+' | sed 's/<h1>//'
done

echo
echo "==== Backends actifs vus par HAProxy ===="
echo "show stat" | sudo socat stdio /run/haproxy/admin.sock | grep -E 'kvm_web_backends,(web-01|web-02)' || true

python3 - <<'PY'
import json
from pathlib import Path

p = Path("/home/ubuntu/kvm-orchestrator/config/inventory.json")
data = json.loads(p.read_text())

data["load_balancer"] = {
    "mode": "haproxy-on-host",
    "entrypoint": "http://127.0.0.1:8080",
    "stats": "http://127.0.0.1:8404/haproxy?stats",
    "algorithm": "roundrobin",
    "backends": [
        {
            "name": "web-01",
            "ip": "10.10.10.101",
            "port": 80,
            "status": "active"
        },
        {
            "name": "web-02",
            "ip": "10.10.10.102",
            "port": 80,
            "status": "active"
        }
    ]
}

p.write_text(json.dumps(data, indent=2, ensure_ascii=False))
PY

echo
echo "Load balancer configuré."
