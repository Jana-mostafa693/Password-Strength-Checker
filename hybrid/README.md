# Stage 4 - Hybrid (VM + containers + Kubernetes)

The database runs on its **own virtual machine**. The application is the **same container image** from Stage 2
(`passcheck:1.0`), run as **Pods in Kubernetes** (the Stage 3 cluster). The Pods reach the database through the in-cluster
name `vm-db`, which points to the VM's IP address.

| Technique | Role |
|---|---|
| Virtual machine | the stateful part: PostgreSQL with its own disk |
| Containers | the packaging: one image, identical everywhere |
| Kubernetes | the stateless part: replicas, self-healing, scaling |

| File | What it does |
|---|---|
| `db-vm/setup-db.sh`, `db-vm/init.sql` | run on the database VM: installs PostgreSQL, creates user, database and table, allows the cluster's network |
| `00-vm-db.yaml` | Service `vm-db` + EndpointSlice with the VM's IP (the only place the IP is written) |
| `10-config.yaml` | ConfigMap `passcheck-hybrid-config` (`ENV_NAME=hybrid`, `DB_HOST=vm-db`, ...) |
| `20-webapp.yaml` | Deployment (2 replicas) `passcheck-hybrid-deployment` + NodePort Service on port 30090 |

The password is never in a file. It lives in the Secret `passcheck-hybrid-secret`, created with `kubectl`.

## 1. Database VM (Linux Mint / Ubuntu), same VMware NAT network as the Kali VM

```bash
sudo apt update                                   # refresh the package list (a full upgrade is not required)
sudo apt install -y openssh-server open-vm-tools-desktop
hostname -I                                       # note the IP, e.g. 192.168.91.50
bash db-vm/setup-db.sh                            # or: bash db-vm/setup-db.sh 192.168.91.0/24
```

## 2. Check the network path from the cluster (on the Kali VM)

```bash
pg_isready -h <vm-ip> -p 5432                     # from the Kali VM: "accepting connections"
kubectl run nettest --rm -it --restart=Never --image=postgres:16-alpine -- pg_isready -h <vm-ip> -p 5432
```

## 3. Deploy

```bash
sed -i 's/192.168.91.50/<vm-ip>/' hybrid/00-vm-db.yaml     # put the real IP of the database VM
kubectl apply -f hybrid/00-vm-db.yaml -f hybrid/10-config.yaml
read -rs DB_PASS && kubectl create secret generic passcheck-hybrid-secret --from-literal=DB_PASSWORD="$DB_PASS"; unset DB_PASS
kubectl apply -f hybrid/20-webapp.yaml
kubectl get pods -o wide
kubectl describe service vm-db                    # Endpoints: <vm-ip>:5432
curl -s $(minikube ip):30090/ready                # {"status":"ready","database":"ok","host":"<pod name>"}
```

Browser from the Windows host: `socat TCP-LISTEN:30090,fork,reuseaddr TCP:$(minikube ip):30090` on the Kali VM,
then open `http://<kali-ip>:30090`.

## 4. Prove the data survives

```bash
for p in 'Abc#1234xyz' 'test123' 'Z9!kLm#2025qw' 'aaaaaaaa'; do
  curl -s -X POST $(minikube ip):30090/api/check -H 'Content-Type: application/json' -d "{\"password\":\"$p\"}" >/dev/null; done
# on the database VM:
sudo -u postgres psql -d passcheck -c "SELECT env, count(*) FROM stats GROUP BY env;"      # hybrid | 4
# on the Kali VM: delete every application Pod
kubectl delete pods -l app=passcheck-hybrid
kubectl get pods -w                               # new Pods appear
# on the database VM again: the same count
sudo -u postgres psql -d passcheck -c "SELECT env, count(*) FROM stats GROUP BY env;"      # hybrid | 4
```

## Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| Pods `0/1 Running` | `/ready` fails: cannot reach the VM or wrong password | `kubectl logs <pod>`; test with the `nettest` command above |
| `pg_isready` says "no response" | PostgreSQL not listening on the network, or firewall | on the VM: `ss -ltn \| grep 5432`; re-run `setup-db.sh` |
| `password authentication failed` | the Secret differs from the VM user's password | recreate the Secret, then `kubectl rollout restart deployment passcheck-hybrid-deployment` |
| `no pg_hba.conf entry` | the Kali VM's network is not allowed | re-run `setup-db.sh <network>` with the right network |
| Service `vm-db` shows no endpoints | EndpointSlice label does not match the Service name | `kubectl get endpointslice`; label must be `kubernetes.io/service-name: vm-db` |
| the VM's IP changed | DHCP gave a new address | edit `00-vm-db.yaml` and `kubectl apply -f` it again (or give the VM a static IP) |
